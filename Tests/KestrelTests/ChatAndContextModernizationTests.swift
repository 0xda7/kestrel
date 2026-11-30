// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
@testable import KestrelCore

/// Pins Phase 3 modernization guarantees: mixed-KV scale in `ubatchOverflow`,
/// `resolvedCtx` memoization, adaptive prompt token-per-char calibration in `ChatStore`,
/// and built-in `get_datetime` tool schema & execution.
final class ChatAndContextModernizationTests: CheckCase {
    private func makeSettings(modelPath: String, ctx: Int, automatic: Bool,
                              cacheTypeK: String = "f16", cacheTypeV: String = "f16",
                              ubatch: Int = 512) -> ServerSettings {
        var s = ServerSettings(
            serverBinary: "/usr/bin/true",
            modelPath: modelPath,
            port: 8080,
            ngl: 99,
            ncmoe: 0,
            ctx: ctx,
            threads: 6,
            flashAttn: "auto",
            noMmap: true,
            jinja: true,
            vramReserveMB: 1024,
            gpuIndex: -1,
            extraArgs: "",
            cacheTypeK: cacheTypeK,
            cacheTypeV: cacheTypeV,
            mlock: false
        )
        s.contextAutomatic = automatic
        s.ubatch = ubatch
        return s
    }

    func testMixedKVPairUsesMeanKVScaleAcrossGemmaAndNonGemma() {
        let f16Only = ServerSettings.kvScale(k: "f16", v: "f16")
        let mixed = ServerSettings.kvScale(k: "f16", v: "q4_0")
        XCTAssertLessThan(mixed, f16Only, "f16/q4_0 pair must reserve less KV per token than f16/f16")
        XCTAssertGreaterThan(mixed, Estimator.kvTypeScale("q4_0"))

        let gemmaEffective = ServerSettings.effectiveCacheTypes(forModel: "/models/gemma-4-12b.gguf", k: "f16", v: "q4_0")
        XCTAssertEqual(gemmaEffective.k, "q4_0")
        XCTAssertEqual(gemmaEffective.v, "q4_0")

        let qwenEffective = ServerSettings.effectiveCacheTypes(forModel: "/models/qwen-3-8b.gguf", k: "f16", v: "q4_0")
        XCTAssertEqual(qwenEffective.k, "f16")
        XCTAssertEqual(qwenEffective.v, "q4_0")
    }

    func testResolvedCtxMemoizationCachesAndInvalidates() {
        ServerSettings.invalidateResolvedCtxCache()
        let settings = makeSettings(modelPath: "/tmp/nonexistent-memo-test.gguf", ctx: 32768, automatic: true)
        let first = settings.resolvedCtx
        let second = settings.resolvedCtx
        XCTAssertEqual(first, second)
        ServerSettings.invalidateResolvedCtxCache()
        let third = settings.resolvedCtx
        XCTAssertEqual(first, third)
    }

    @MainActor
    func testChatStoreTokenCalibrationConvergesAndClampsBounds() {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("kestrel-tokcal-\(UUID().uuidString)", isDirectory: true)
        let previous = ChatStore.storeDirectoryOverride
        ChatStore.storeDirectoryOverride = scratch
        defer {
            ChatStore.storeDirectoryOverride = previous
            try? FileManager.default.removeItem(at: scratch)
        }
        let store = ChatStore()
        XCTAssertEqual(store.calibratedCharsPerToken, 3.6, accuracy: 0.001)

        // Ignored tiny sample (< 32 chars or < 8 promptTokens)
        store.recordObservedPromptUsage(characterCount: 16, promptTokens: 4)
        XCTAssertEqual(store.calibratedCharsPerToken, 3.6, accuracy: 0.001)

        // Code-heavy sample (~2.0 chars/token) pulls EMA downward
        for _ in 0..<25 {
            store.recordObservedPromptUsage(characterCount: 2000, promptTokens: 1000)
        }
        XCTAssertEqual(store.calibratedCharsPerToken, 2.0, accuracy: 0.05)
        let codeTokens = store.estimateTokenCount(for: String(repeating: "x", count: 200))
        XCTAssertEqual(Double(codeTokens), 100.0, accuracy: 5.0)

        // Extreme outlier clamps strictly to [1.5, 6.0]
        for _ in 0..<30 {
            store.recordObservedPromptUsage(characterCount: 100, promptTokens: 200)
        }
        XCTAssertEqual(store.calibratedCharsPerToken, 1.5, accuracy: 0.001)

        for _ in 0..<40 {
            store.recordObservedPromptUsage(characterCount: 20_000, promptTokens: 100)
        }
        XCTAssertEqual(store.calibratedCharsPerToken, 6.0, accuracy: 0.001)
    }

    func testBuiltinDatetimeToolSchemaAndExecution() throws {
        let tool = ChatToolsService.builtinDatetimeTool
        XCTAssertEqual(tool.name, "get_datetime")
        XCTAssertFalse(tool.writesData)
        XCTAssertEqual(ChatToolsService.schemaProblems(for: tool), [])

        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000) // 2023-11-14T22:13:20Z
        let utcResult = ChatToolsService.executeDatetime(arguments: ["timezone": "UTC"], now: fixedDate)
        XCTAssertFalse(utcResult.isError)
        let utcData = try XCTUnwrap(utcResult.content.data(using: .utf8))
        let utcJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: utcData) as? [String: Any])
        XCTAssertEqual(utcJSON["timezone"] as? String, "UTC")
        XCTAssertEqual(utcJSON["utcOffsetSeconds"] as? Int, 0)
        XCTAssertEqual(utcJSON["unixTimestamp"] as? Int, 1_700_000_000)
        XCTAssertEqual(utcJSON["localDateTime"] as? String, "2023-11-14 22:13:20")
        XCTAssertEqual(utcJSON["dayOfWeek"] as? String, "Tuesday")

        let nyResult = ChatToolsService.executeDatetime(arguments: ["timezone": "America/New_York"], now: fixedDate)
        XCTAssertFalse(nyResult.isError)
        XCTAssertTrue(nyResult.content.contains("America/New_York"))

        let invalid = ChatToolsService.executeDatetime(arguments: ["timezone": "Mars/Olympus_Mons"], now: fixedDate)
        XCTAssertTrue(invalid.isError)
        XCTAssertTrue(invalid.content.contains("Unknown IANA timezone"))
    }
}

extension ChatAndContextModernizationTests {
    @MainActor static let __checkSet = CheckSet(
        suite: "ChatAndContextModernizationTests",
        instance: { ChatAndContextModernizationTests() },
        checks: [
            .init(name: "testMixedKVPairUsesMeanKVScaleAcrossGemmaAndNonGemma") { $0.testMixedKVPairUsesMeanKVScaleAcrossGemmaAndNonGemma() },
            .init(name: "testResolvedCtxMemoizationCachesAndInvalidates") { $0.testResolvedCtxMemoizationCachesAndInvalidates() },
            .init(name: "testChatStoreTokenCalibrationConvergesAndClampsBounds") { $0.testChatStoreTokenCalibrationConvergesAndClampsBounds() },
            .init(name: "testBuiltinDatetimeToolSchemaAndExecution") { try $0.testBuiltinDatetimeToolSchemaAndExecution() },
        ])
}
