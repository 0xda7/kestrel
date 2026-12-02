// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
@testable import KestrelCore

/// Pins the Phase 2–3 hardening controls across MCP stdio isolation,
/// release updater integrity/origin verification, and LocalTLSProxy bounds.
final class SecurityHardeningModernizationTests: CheckCase {
    func testMCPStdioEnvironmentStripsAmbientSecretsAndAppliesOverrides() {
        let ambient: [String: String] = [
            "HOME": "/Users/tester",
            "TMPDIR": "/tmp",
            "PATH": "/usr/bin:/bin",
            "OPENAI_API_KEY": "sk-ambient-leak",
            "AWS_SECRET_ACCESS_KEY": "aws-secret-leak",
            "GITHUB_TOKEN": "ghp_ambient_leak",
            "SSH_AUTH_SOCK": "/tmp/ssh-agent.sock",
        ]
        let overrides = ["MCP_SERVICE_TOKEN": "scoped-token"]

        let env = MCPStdioTransport.sanitizedEnvironment(base: ambient, overrides: overrides)

        XCTAssertEqual(env["HOME"], "/Users/tester")
        XCTAssertEqual(env["TMPDIR"], "/tmp")
        XCTAssertEqual(env["MCP_SERVICE_TOKEN"], "scoped-token")
        XCTAssertTrue((env["PATH"] ?? "").contains("/usr/bin"))
        XCTAssertTrue((env["PATH"] ?? "").contains("/opt/homebrew/bin"))
        XCTAssertNil(env["OPENAI_API_KEY"], "ambient API credentials must not leak to MCP subprocesses")
        XCTAssertNil(env["AWS_SECRET_ACCESS_KEY"])
        XCTAssertNil(env["GITHUB_TOKEN"])
        XCTAssertNil(env["SSH_AUTH_SOCK"])
    }

    func testMCPStdioDrainLinesHandlesPartialChunksAndRejectsOversizedFrames() throws {
        var buffer = Data()
        let first = try MCPStdioTransport.drainLines(
            buffer: &buffer, chunk: Data("{\"id\":1".utf8), maxBytes: 64)
        XCTAssertTrue(first.isEmpty)

        let second = try MCPStdioTransport.drainLines(
            buffer: &buffer, chunk: Data(",\"result\":{}}\n{\"id\":2}\n".utf8), maxBytes: 64)
        XCTAssertEqual(second.count, 2)
        XCTAssertEqual(String(decoding: second[0], as: UTF8.self), "{\"id\":1,\"result\":{}}")
        XCTAssertEqual(String(decoding: second[1], as: UTF8.self), "{\"id\":2}")
        XCTAssertTrue(buffer.isEmpty)

        do {
            _ = try MCPStdioTransport.drainLines(
                buffer: &buffer, chunk: Data(repeating: 0x41, count: 65), maxBytes: 64)
            XCTFail("expected oversized frame without newline to fail closed")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("frame limit"))
        }
    }

    func testMCPStdioStderrSanitizesCredentialBearingURLs() {
        let scrubbed = SecretRedactor.url("connected to https://user:supersecret@mcp.example.com/sse?token=abc123")
        XCTAssertFalse(scrubbed.contains("supersecret"))
        XCTAssertFalse(scrubbed.contains("abc123"))
        XCTAssertTrue(scrubbed.contains("***"))
    }

    func testUpdateCheckerStrictSHA256RejectsSubstringAndMalformedDigests() {
        let shaA = String(repeating: "a", count: 64)
        let shaB = String(repeating: "b", count: 64)
        let listing = """
        \(shaA)  Kestrel-v0.93.0.dmg.sig
        not-a-sha-digest  Kestrel-v0.93.0-short.dmg
        \(shaB)  *Kestrel-v0.93.0.dmg
        """

        XCTAssertEqual(
            UpdateChecker.validatedSHA256Checksum(in: listing, forDMGBasename: "Kestrel-v0.93.0.dmg"),
            shaB,
            "strict parser must require exact basename match and 64-hex SHA-256 digest"
        )
        XCTAssertNil(
            UpdateChecker.validatedSHA256Checksum(in: listing, forDMGBasename: "Kestrel-v0.93.0-short.dmg"),
            "non-64-hex digest lines must fail closed"
        )
        XCTAssertNil(
            UpdateChecker.validatedSHA256Checksum(in: listing, forDMGBasename: "Kestrel-v0.93.dmg"),
            "substring prefixes must never match a longer filename"
        )
    }

    func testUpdateCheckerReleaseURLRejectsNonHTTPSAndForeignHosts() throws {
        XCTAssertTrue(UpdateChecker.isTrustedReleaseAssetURL(
            try XCTUnwrap(URL(string: "https://github.com/0xda7/kestrel/releases/download/v0.93.0/Kestrel-v0.93.0.dmg"))))
        XCTAssertTrue(UpdateChecker.isTrustedReleaseAssetURL(
            try XCTUnwrap(URL(string: "https://objects.githubusercontent.com/github-production-release-asset/foo"))))
        XCTAssertFalse(UpdateChecker.isTrustedReleaseAssetURL(
            try XCTUnwrap(URL(string: "http://github.com/0xda7/kestrel/releases/latest"))))
        XCTAssertFalse(UpdateChecker.isTrustedReleaseAssetURL(
            try XCTUnwrap(URL(string: "https://evil.example.com/Kestrel.dmg"))))
    }

    func testLocalTLSProxyConnectionCapAdmission() {
        let proxy = LocalTLSProxy(listenPort: 0, upstreamPort: 8080, maxConcurrentConnections: 4)
        XCTAssertEqual(proxy.maxConcurrentConnections, 4)
        XCTAssertEqual(LocalTLSProxy.defaultMaxConcurrentConnections, 64)

        XCTAssertTrue(LocalTLSProxy.shouldAcceptConnection(stopped: false, activeCount: 0, limit: 4))
        XCTAssertTrue(LocalTLSProxy.shouldAcceptConnection(stopped: false, activeCount: 3, limit: 4))
        XCTAssertFalse(LocalTLSProxy.shouldAcceptConnection(stopped: false, activeCount: 4, limit: 4))
        XCTAssertFalse(LocalTLSProxy.shouldAcceptConnection(stopped: true, activeCount: 0, limit: 4))
    }
}

extension SecurityHardeningModernizationTests {
    @MainActor static let __checkSet = CheckSet(
        suite: "SecurityHardeningModernizationTests",
        instance: { SecurityHardeningModernizationTests() },
        checks: [
            .init(name: "testMCPStdioEnvironmentStripsAmbientSecretsAndAppliesOverrides") { $0.testMCPStdioEnvironmentStripsAmbientSecretsAndAppliesOverrides() },
            .init(name: "testMCPStdioDrainLinesHandlesPartialChunksAndRejectsOversizedFrames") { try $0.testMCPStdioDrainLinesHandlesPartialChunksAndRejectsOversizedFrames() },
            .init(name: "testMCPStdioStderrSanitizesCredentialBearingURLs") { $0.testMCPStdioStderrSanitizesCredentialBearingURLs() },
            .init(name: "testUpdateCheckerStrictSHA256RejectsSubstringAndMalformedDigests") { $0.testUpdateCheckerStrictSHA256RejectsSubstringAndMalformedDigests() },
            .init(name: "testUpdateCheckerReleaseURLRejectsNonHTTPSAndForeignHosts") { try $0.testUpdateCheckerReleaseURLRejectsNonHTTPSAndForeignHosts() },
            .init(name: "testLocalTLSProxyConnectionCapAdmission") { $0.testLocalTLSProxyConnectionCapAdmission() },
        ])
}
