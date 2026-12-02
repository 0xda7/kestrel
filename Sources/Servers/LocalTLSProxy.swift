// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Network
import Security
import os

/// TLS 1.2+ terminating reverse proxy built on macOS Network.framework.
/// Fronts local `llama-server` instances on loopback with an encrypted HTTPS
/// listener so Bearer API keys and prompts never cross a LAN interface in
/// cleartext (KES-01 / CWE-319).
final class LocalTLSProxy: @unchecked Sendable {
    enum ProxyError: LocalizedError {
        case identityGenerationFailed(String)
        case identityImportFailed(OSStatus)
        case listenerFailed(String)

        var errorDescription: String? {
            switch self {
            case .identityGenerationFailed(let detail):
                return "Could not generate local TLS certificate: \(detail)"
            case .identityImportFailed(let status):
                return "Could not import local TLS identity (OSStatus \(status))"
            case .listenerFailed(let detail):
                return "Local TLS proxy listener failed: \(detail)"
            }
        }
    }

    private let queue = DispatchQueue(label: "com.northlatchlabs.kestrel.tls-proxy", qos: .userInitiated)
    private let stateLock = OSAllocatedUnfairLock<State>(initialState: State())

    private struct State {
        var listener: NWListener?
        var activeConnections: [UUID: (client: NWConnection, upstream: NWConnection)] = [:]
        var actualPort: UInt16?
        var stopped = false
    }

    static let defaultMaxConcurrentConnections = 64

    let listenPort: UInt16
    let upstreamHost: String
    let upstreamPort: UInt16
    let maxConcurrentConnections: Int

    init(listenPort: UInt16 = 0, upstreamHost: String = "127.0.0.1", upstreamPort: UInt16,
         maxConcurrentConnections: Int = LocalTLSProxy.defaultMaxConcurrentConnections) {
        self.listenPort = listenPort
        self.upstreamHost = upstreamHost
        self.upstreamPort = upstreamPort
        self.maxConcurrentConnections = max(1, maxConcurrentConnections)
    }

    static func shouldAcceptConnection(stopped: Bool, activeCount: Int, limit: Int) -> Bool {
        !stopped && activeCount < max(1, limit)
    }

    /// Starts accepting TLS connections and returns the bound local port.
    func start(identityDirectory: URL? = nil, waitTimeoutSeconds: TimeInterval = 5) throws -> UInt16 {
        let identity = try Self.loadOrCreateIdentity(in: identityDirectory)
        let tlsOptions = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tlsOptions.securityProtocolOptions, identity)
        sec_protocol_options_set_min_tls_protocol_version(tlsOptions.securityProtocolOptions, .TLSv12)

        let parameters = NWParameters(tls: tlsOptions, tcp: NWProtocolTCP.Options())
        let listener: NWListener
        if listenPort > 0, let port = NWEndpoint.Port(rawValue: listenPort) {
            listener = try NWListener(using: parameters, on: port)
        } else {
            listener = try NWListener(using: parameters)
        }

        let readySemaphore = DispatchSemaphore(value: 0)
        let outcome = OSAllocatedUnfairLock<Result<UInt16, Error>?>(initialState: nil)

        listener.stateUpdateHandler = { [weak self] newState in
            switch newState {
            case .ready:
                let bound = listener.port?.rawValue ?? 0
                if let self {
                    self.stateLock.withLock { $0.actualPort = bound }
                }
                outcome.withLock {
                    if $0 == nil { $0 = .success(bound) }
                }
                readySemaphore.signal()
            case .failed(let error):
                outcome.withLock {
                    if $0 == nil { $0 = .failure(ProxyError.listenerFailed(error.localizedDescription)) }
                }
                readySemaphore.signal()
            case .cancelled:
                outcome.withLock {
                    if $0 == nil { $0 = .failure(ProxyError.listenerFailed("listener cancelled")) }
                }
                readySemaphore.signal()
            default:
                break
            }
        }

        listener.newConnectionHandler = { [weak self] clientConnection in
            self?.handleIncoming(clientConnection)
        }

        stateLock.withLock {
            $0.stopped = false
            $0.listener = listener
        }
        listener.start(queue: queue)

        if readySemaphore.wait(timeout: .now() + waitTimeoutSeconds) == .timedOut {
            stop()
            throw ProxyError.listenerFailed("timed out waiting for TLS listener to bind")
        }

        switch outcome.withLock({ $0 }) {
        case .success(let port)?:
            return port
        case .failure(let error)?:
            stop()
            throw error
        case nil:
            stop()
            throw ProxyError.listenerFailed("listener did not report a bound port")
        }
    }

    var boundPort: UInt16? {
        stateLock.withLock { $0.actualPort }
    }

    func stop() {
        let (listener, pairs) = stateLock.withLock { state -> (NWListener?, [(NWConnection, NWConnection)]) in
            state.stopped = true
            let l = state.listener
            state.listener = nil
            state.actualPort = nil
            let conns = state.activeConnections.values.map { ($0.client, $0.upstream) }
            state.activeConnections.removeAll()
            return (l, conns)
        }
        listener?.cancel()
        for (client, upstream) in pairs {
            client.cancel()
            upstream.cancel()
        }
    }

    // MARK: - Bidirectional forwarding

    private func handleIncoming(_ client: NWConnection) {
        let id = UUID()
        guard let port = NWEndpoint.Port(rawValue: upstreamPort) else {
            client.cancel()
            return
        }
        let upstream = NWConnection(host: NWEndpoint.Host(upstreamHost), port: port, using: .tcp)
        let accepted = stateLock.withLock { state -> Bool in
            guard Self.shouldAcceptConnection(
                stopped: state.stopped,
                activeCount: state.activeConnections.count,
                limit: maxConcurrentConnections
            ) else { return false }
            state.activeConnections[id] = (client, upstream)
            return true
        }
        guard accepted else {
            client.cancel()
            return
        }

        let teardown: @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            let pair = self.stateLock.withLock { $0.activeConnections.removeValue(forKey: id) }
            pair?.client.cancel()
            pair?.upstream.cancel()
        }

        client.stateUpdateHandler = { state in
            if case .failed = state { teardown() }
            else if case .cancelled = state { teardown() }
        }
        upstream.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.pump(from: client, to: upstream, onClose: teardown)
                self.pump(from: upstream, to: client, onClose: teardown)
            case .failed, .cancelled:
                teardown()
            default:
                break
            }
        }

        client.start(queue: queue)
        upstream.start(queue: queue)
    }

    private func pump(from source: NWConnection, to destination: NWConnection, onClose: @escaping @Sendable () -> Void) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                destination.send(content: data, completion: .contentProcessed { sendError in
                    if sendError != nil {
                        onClose()
                        return
                    }
                    if isComplete || error != nil {
                        onClose()
                    } else {
                        self.pump(from: source, to: destination, onClose: onClose)
                    }
                })
                return
            }
            if isComplete || error != nil {
                onClose()
            } else {
                self.pump(from: source, to: destination, onClose: onClose)
            }
        }
    }

    // MARK: - Persistent local RSA-2048 identity

    /// Loads or mints a persistent self-signed TLS certificate + private key in a
    /// `0600` PKCS#12 file stored beside Kestrel's local secret store.
    static func loadOrCreateIdentity(in directory: URL? = nil) throws -> sec_identity_t {
        let dir = directory ?? LocalSecretStore.url("lan-tls").deletingLastPathComponent()
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        let p12URL = dir.appendingPathComponent("lan-tls-identity.p12")
        let passURL = dir.appendingPathComponent("lan-tls-passphrase")

        let passphrase: String
        if let existingPass = try? String(contentsOf: passURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           !existingPass.isEmpty {
            passphrase = existingPass
        } else {
            let generated = UUID().uuidString + UUID().uuidString
            try generated.write(to: passURL, atomically: true, encoding: .utf8)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: passURL.path)
            passphrase = generated
        }

        if !fm.fileExists(atPath: p12URL.path) {
            try generatePKCS12(to: p12URL, passphrase: passphrase)
        }

        do {
            return try importPKCS12(from: p12URL, passphrase: passphrase)
        } catch {
            // Re-mint cleanly if an earlier file was truncated or corrupted.
            try? fm.removeItem(at: p12URL)
            try generatePKCS12(to: p12URL, passphrase: passphrase)
            return try importPKCS12(from: p12URL, passphrase: passphrase)
        }
    }

    /// Restricts the optional DNS SAN suffix to safe ASCII hostname characters
    /// so `Host.current().localizedName` cannot inject OpenSSL config lines or flags.
    static func sanitizedSANHost(_ rawHost: String?) -> String? {
        guard let rawHost else { return nil }
        let filtered = String(rawHost.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") })
            .trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
        guard !filtered.isEmpty,
              !filtered.contains(".."),
              filtered.caseInsensitiveCompare("localhost") != .orderedSame else {
            return nil
        }
        return filtered
    }

    private static func generatePKCS12(to p12URL: URL, passphrase: String) throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kestrel-tls-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var sanEntries = ["DNS:localhost", "IP:127.0.0.1"]
        if let safeHost = sanitizedSANHost(Host.current().localizedName) {
            sanEntries.append("DNS:\(safeHost)")
        }
        let san = sanEntries.joined(separator: ",")
        let cnf = """
        [req]
        prompt = no
        distinguished_name = dn
        x509_extensions = v3_ext

        [dn]
        CN = Kestrel Local AI

        [v3_ext]
        subjectAltName = \(san)
        """
        let cnfURL = tempDir.appendingPathComponent("openssl.cnf")
        try cnf.write(to: cnfURL, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cnfURL.path)

        // All OpenSSL invocations run inside the private 0700 tempDir with
        // compile-time static literal arguments; user/file paths and the
        // PKCS#12 passphrase never enter process argv (CWE-078 / CWE-214).
        try runOpenSSL(
            workingDirectory: tempDir,
            arguments: [
                "req", "-x509", "-newkey", "rsa:2048",
                "-keyout", "key.pem",
                "-out", "cert.pem",
                "-days", "825", "-nodes",
                "-config", "openssl.cnf",
            ]
        )

        let cleanPass = passphrase.replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
        try runOpenSSL(
            workingDirectory: tempDir,
            arguments: [
                "pkcs12", "-export",
                "-inkey", "key.pem",
                "-in", "cert.pem",
                "-out", "identity.p12",
                "-passout", "stdin",
            ],
            stdinData: Data((cleanPass + "\n").utf8)
        )

        let p12Data = try Data(contentsOf: tempDir.appendingPathComponent("identity.p12"))
        try p12Data.write(to: p12URL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: p12URL.path)
    }

    private static func runOpenSSL(workingDirectory: URL, arguments: [String], stdinData: Data? = nil) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        proc.currentDirectoryURL = workingDirectory
        proc.arguments = arguments
        let errPipe = Pipe()
        if let stdinData {
            let inPipe = Pipe()
            proc.standardInput = inPipe
            inPipe.fileHandleForWriting.write(stdinData)
            try? inPipe.fileHandleForWriting.close()
        } else {
            proc.standardInput = FileHandle.nullDevice
        }
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw ProxyError.identityGenerationFailed(err.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private static func importPKCS12(from p12URL: URL, passphrase: String) throws -> sec_identity_t {
        let data = try Data(contentsOf: p12URL)
        let options: NSDictionary = [kSecImportExportPassphrase as NSString: passphrase]
        var items: CFArray?
        let status = SecPKCS12Import(data as CFData, options, &items)
        guard status == errSecSuccess,
              let list = items as? [[String: Any]],
              let first = list.first,
              let identityObj = first[kSecImportItemIdentity as String] else {
            throw ProxyError.identityImportFailed(status)
        }
        let secIdentity = identityObj as! SecIdentity
        guard let nwIdentity = sec_identity_create(secIdentity) else {
            throw ProxyError.identityImportFailed(errSecParam)
        }
        return nwIdentity
    }
}
