// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Network
import Security
@testable import KestrelCore

/// Pins KES-01 LAN TLS reverse proxy behavior: persistent `0600` local PKCS#12
/// RSA-2048 identity generation and real TLS 1.2+ forwarding to an upstream TCP socket.
final class LocalTLSProxyTests: CheckCase {
    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kestrel-tls-tests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        super.tearDown()
    }

    func testLoadOrCreateIdentityCreatesOwnerOnlyPKCS12AndReusesIt() throws {
        _ = try LocalTLSProxy.loadOrCreateIdentity(in: tempDir)
        let p12URL = tempDir.appendingPathComponent("lan-tls-identity.p12")
        let passURL = tempDir.appendingPathComponent("lan-tls-passphrase")
        XCTAssertTrue(FileManager.default.fileExists(atPath: p12URL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: passURL.path))
        let attrs = try FileManager.default.attributesOfItem(atPath: p12URL.path)
        let perms = attrs[.posixPermissions] as? Int
        XCTAssertEqual(perms, 0o600, "TLS private key PKCS#12 must be owner-only (0600)")
        let firstBytes = try Data(contentsOf: p12URL)
        _ = try LocalTLSProxy.loadOrCreateIdentity(in: tempDir)
        let secondBytes = try Data(contentsOf: p12URL)
        XCTAssertEqual(firstBytes, secondBytes, "subsequent loads must reuse the persisted identity")
    }

    func testProxyForwardsTLSConnectionToLoopbackUpstream() throws {
        let queue = DispatchQueue(label: "test.tls.upstream")
        let upstreamListener = try NWListener(using: .tcp)
        let listenerReady = DispatchSemaphore(value: 0)
        upstreamListener.stateUpdateHandler = { state in
            if case .ready = state { listenerReady.signal() }
        }
        upstreamListener.newConnectionHandler = { conn in
            conn.start(queue: queue)
            conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
                let payload = data ?? Data()
                let reply = Data("TLS_OK:".utf8) + payload
                conn.send(content: reply, completion: .contentProcessed { _ in
                    conn.cancel()
                })
            }
        }
        upstreamListener.start(queue: queue)
        XCTAssertEqual(listenerReady.wait(timeout: .now() + 5), .success)
        defer { upstreamListener.cancel() }

        let upstreamPort = try XCTUnwrap(upstreamListener.port?.rawValue)
        let proxy = LocalTLSProxy(listenPort: 0, upstreamHost: "127.0.0.1", upstreamPort: upstreamPort)
        let tlsPort = try proxy.start(identityDirectory: tempDir)
        defer { proxy.stop() }
        XCTAssertGreaterThan(Int(tlsPort), 0)

        let clientTLS = NWProtocolTLS.Options()
        sec_protocol_options_set_verify_block(clientTLS.securityProtocolOptions, { _, _, complete in
            // Self-signed local identity is expected in loopback tests.
            complete(true)
        }, queue)
        let clientParams = NWParameters(tls: clientTLS, tcp: NWProtocolTCP.Options())
        let client = NWConnection(host: "127.0.0.1",
                                  port: try XCTUnwrap(NWEndpoint.Port(rawValue: tlsPort)),
                                  using: clientParams)
        let receivedDone = DispatchSemaphore(value: 0)
        var echoed = ""
        client.stateUpdateHandler = { state in
            if case .ready = state {
                client.send(content: Data("PING".utf8), completion: .contentProcessed { _ in
                    client.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
                        if let data { echoed = String(decoding: data, as: UTF8.self) }
                        receivedDone.signal()
                    }
                })
            }
        }
        client.start(queue: queue)
        defer { client.cancel() }
        XCTAssertEqual(receivedDone.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(echoed, "TLS_OK:PING")
    }

    func testSanitizedSANHostRejectsInjectionAndNormalizesEdgeCases() {
        XCTAssertEqual(LocalTLSProxy.sanitizedSANHost("Mac-Pro.local"), "Mac-Pro.local")
        XCTAssertEqual(LocalTLSProxy.sanitizedSANHost("-evil..host-"), nil)
        XCTAssertEqual(LocalTLSProxy.sanitizedSANHost("localhost"), nil)
        XCTAssertEqual(LocalTLSProxy.sanitizedSANHost("LOCALHOST"), nil)
        // Newlines, quotes, commas, and semicolons cannot survive into OpenSSL config.
        XCTAssertEqual(LocalTLSProxy.sanitizedSANHost("box\n[req]\nx=1"), "boxreqx1")
        XCTAssertEqual(LocalTLSProxy.sanitizedSANHost("---"), nil)
        XCTAssertEqual(LocalTLSProxy.sanitizedSANHost(nil), nil)
    }

    func testLoadOrCreateIdentityHandlesMetacharacterPassphraseViaStdin() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let passURL = tempDir.appendingPathComponent("lan-tls-passphrase")
        // Previously a disk-read passphrase flowed into OpenSSL argv (`-passout pass:...`).
        // With `-passout stdin`, metacharacters never touch argv and PKCS#12 round-trips cleanly.
        // Confirm `SecPKCS12Import` + `sec_identity_create` succeeded cleanly,
        // no shell metacharacters executed, and deleting + re-minting works.
        try "$(touch /tmp/kestrel_pwn_test);'\"pass#1".write(to: passURL, atomically: true, encoding: .utf8)
        _ = try LocalTLSProxy.loadOrCreateIdentity(in: tempDir)
        let p12URL = tempDir.appendingPathComponent("lan-tls-identity.p12")
        XCTAssertTrue(fm.fileExists(atPath: p12URL.path))
        XCTAssertFalse(fm.fileExists(atPath: "/tmp/kestrel_pwn_test"))
        let original = try Data(contentsOf: p12URL)
        try fm.removeItem(at: p12URL)
        _ = try LocalTLSProxy.loadOrCreateIdentity(in: tempDir)
        XCTAssertTrue(fm.fileExists(atPath: p12URL.path))
        XCTAssertNotEqual(try Data(contentsOf: p12URL), original,
                          "re-minting must generate a fresh keypair using the persisted passphrase")
    }
}

extension LocalTLSProxyTests {
    @MainActor static let __checkSet = CheckSet(
        suite: "LocalTLSProxyTests",
        instance: { LocalTLSProxyTests() },
        checks: [
            .init(name: "testLoadOrCreateIdentityCreatesOwnerOnlyPKCS12AndReusesIt") { try $0.testLoadOrCreateIdentityCreatesOwnerOnlyPKCS12AndReusesIt() },
            .init(name: "testProxyForwardsTLSConnectionToLoopbackUpstream") { try $0.testProxyForwardsTLSConnectionToLoopbackUpstream() },
            .init(name: "testSanitizedSANHostRejectsInjectionAndNormalizesEdgeCases") { $0.testSanitizedSANHostRejectsInjectionAndNormalizesEdgeCases() },
            .init(name: "testLoadOrCreateIdentityHandlesMetacharacterPassphraseViaStdin") { try $0.testLoadOrCreateIdentityHandlesMetacharacterPassphraseViaStdin() },
        ])
}
