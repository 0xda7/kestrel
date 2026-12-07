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

    func testNonToolTemplateHistoryFoldsToolCallsAndEnforcesAlternation() throws {
        let call = ChatToolCall(serverID: "call_1", name: "get_datetime", arguments: "{}",
                                result: "2026-11-30", state: .completed)
        let messages = [
            ChatMessage(role: "user", content: "What time is it?", imageURIs: ["data:image/png;base64,AAA"]),
            ChatMessage(role: "user", content: "Also check UTC."),
            ChatMessage(role: "assistant", content: "", toolCalls: [call]),
            ChatMessage(role: "tool", content: "{\"timezone\":\"UTC\"}", toolCallID: "call_1"),
            ChatMessage(role: "user", content: "And tomorrow?"),
            ChatMessage(role: "assistant", content: "First reply"),
            ChatMessage(role: "assistant", content: "Second reply"),
        ]

        let folded = ChatStore.requestHistory(
            system: "Sys",
            summary: nil,
            messages: messages,
            from: 0,
            supportsToolRole: false
        )
        // Expected roles: system, user (merged multimodal + text), assistant (tool_call text),
        // user (merged tool result + "And tomorrow?"), assistant (merged replies).
        XCTAssertEqual(folded.map { $0["role"] as? String ?? "" },
                       ["system", "user", "assistant", "user", "assistant"])
        let asstCallText = try XCTUnwrap(folded[2]["content"] as? String)
        XCTAssertTrue(asstCallText.contains("get_datetime"), asstCallText)
        XCTAssertNil(folded[2]["tool_calls"])
        let mergedToolAndUser = try XCTUnwrap(folded[3]["content"] as? String)
        XCTAssertTrue(mergedToolAndUser.contains("Tool result (get_datetime):"), mergedToolAndUser)
        XCTAssertTrue(mergedToolAndUser.contains("And tomorrow?"), mergedToolAndUser)
        let mergedAsst = try XCTUnwrap(folded[4]["content"] as? String)
        XCTAssertTrue(mergedAsst.contains("First reply\n\nSecond reply"), mergedAsst)

        // Leading assistant turn inserts synthetic "(continued)" user message when non-tool-role.
        let leadingAssistant = ChatStore.requestHistory(
            system: "Sys",
            summary: nil,
            messages: [ChatMessage(role: "assistant", content: "Orphan assistant")],
            from: 0,
            supportsToolRole: false
        )
        XCTAssertEqual(leadingAssistant.map { $0["role"] as? String ?? "" }, ["system", "user", "assistant"])

        // When supportsToolRole == true, standard OpenAI tool_calls & tool role survive unchanged.
        let openAIHistory = ChatStore.requestHistory(
            system: "",
            summary: nil,
            messages: [
                ChatMessage(role: "assistant", content: "", toolCalls: [call]),
                ChatMessage(role: "tool", content: "ok", toolCallID: "call_1"),
            ],
            from: 0,
            supportsToolRole: true
        )
        XCTAssertEqual(openAIHistory.map { $0["role"] as? String ?? "" }, ["assistant", "tool"])
    }

    func testEngineToolTemplateDetectsGemma3AsNonToolRoleAndQwenAsToolRole() {
        let gemma3 = """
        {{ bos_token }}{%- for message in loop_messages -%}{%- if (message['role'] == 'user') != (loop.index0 % 2 == 0) -%}{{ raise_exception("Conversation roles must alternate") }}{%- endif -%}{%- endfor -%}
        """
        XCTAssertFalse(EngineToolTemplate.supportsToolRole(template: gemma3, toolUseTemplate: nil))

        let qwen = "{% for message in messages %}{% if message.tool_calls %}{{ message.tool_calls }}{% endif %}{% if message.role == 'tool' %}r{% endif %}{% endfor %}"
        XCTAssertTrue(EngineToolTemplate.supportsToolRole(template: qwen, toolUseTemplate: nil))

        let gemma4 = "{%- if tool_calls -%}<|tool_call>call:foo{}<tool_call|>{%- endif -%}"
        XCTAssertTrue(EngineToolTemplate.supportsToolRole(template: gemma4, toolUseTemplate: nil))
    }

    func testPauseNoticeSkippedAndRescuedToolCallsStrippedFromDisplayText() {
        let notice = ChatMessage(role: "assistant", content: ChatStore.turnBudgetExhaustedNotice(limit: 10))
        let messages = [
            ChatMessage(role: "user", content: "find files"),
            notice,
        ]
        let history = ChatStore.requestHistory(
            system: "Sys",
            summary: nil,
            messages: messages,
            from: 0,
            supportsToolRole: true
        )
        XCTAssertEqual(history.map { $0["role"] as? String ?? "" }, ["system", "user"])

        let wrapped = "Checking date.\n<tool_call>\n{\"name\": \"get_datetime\", \"arguments\": {}}\n</tool_call>"
        XCTAssertEqual(ToolCallRescue.strippingRescuedCalls(from: wrapped), "Checking date.")

        let bareCall = "<tool_call>\n{\"name\": \"get_datetime\", \"arguments\": {}}\n</tool_call>"
        XCTAssertEqual(ToolCallRescue.strippingRescuedCalls(from: bareCall), "")

        XCTAssertTrue(ChatStore.agentDisciplinePrompt.contains("answer directly in plain text without calling any tool"))
    }

    func testSolveSafeNglClampsOversizedDenseModelAndPreservesFittingOrExplicitNgl() {
        // 6.66 GB Gemma 4 12B on an 8 GB internal GPU (~0.24 GB KV + 0.16 GB proj + 0.5 GB compute = 7.56 GB <= 8 GB)
        // preserves full offload (99) unless strictPrivateVRAM is enabled (eGPU / private buffers).
        let safe12BInternal = ServerSettings.solveSafeNgl(
            requestedNgl: 99, totalLayers: 48,
            vramGB: 8.0, reserveGB: 1.0, weightsGB: 6.66, projectorGB: 0.16,
            kvPerToken: 7_864, ctx: 32768, ubatch: 512, isMoE: false, ncmoe: 0,
            strictPrivateVRAM: false)
        XCTAssertEqual(safe12BInternal, 99)

        let safe12BStrict = ServerSettings.solveSafeNgl(
            requestedNgl: 99, totalLayers: 48,
            vramGB: 8.0, reserveGB: 1.0, weightsGB: 6.66, projectorGB: 0.16,
            kvPerToken: 7_864, ctx: 32768, ubatch: 512, isMoE: false, ncmoe: 0,
            strictPrivateVRAM: true)
        XCTAssertLessThan(safe12BStrict, 48)
        XCTAssertGreaterThan(safe12BStrict, 0)

        // Genuinely oversized dense models (14B 8.5 GB, 27B 16 GB) on an 8 GB internal GPU clamp safely.
        let safe14B = ServerSettings.solveSafeNgl(
            requestedNgl: 99, totalLayers: 48,
            vramGB: 8.0, reserveGB: 1.0, weightsGB: 8.5, projectorGB: 0.0,
            kvPerToken: 16_384, ctx: 16384, ubatch: 512, isMoE: false, ncmoe: 0,
            strictPrivateVRAM: false)
        XCTAssertLessThan(safe14B, 48)
        XCTAssertGreaterThan(safe14B, 0)

        let safe27B = ServerSettings.solveSafeNgl(
            requestedNgl: 99, totalLayers: 62,
            vramGB: 8.0, reserveGB: 1.0, weightsGB: 16.0, projectorGB: 0.0,
            kvPerToken: 32_768, ctx: 8192, ubatch: 512, isMoE: false, ncmoe: 0,
            strictPrivateVRAM: false)
        XCTAssertLessThan(safe27B, 62)
        XCTAssertGreaterThan(safe27B, 0)

        // 2.3 GB Gemma 3 4B fits comfortably inside 8 GB VRAM -> preserves 99.
        let safe4B = ServerSettings.solveSafeNgl(
            requestedNgl: 99, totalLayers: 34,
            vramGB: 8.0, reserveGB: 1.0, weightsGB: 2.3, projectorGB: 0.8,
            kvPerToken: 65_536, ctx: 8192, ubatch: 512, isMoE: false, ncmoe: 0)
        XCTAssertEqual(safe4B, 99)

        // MoE with ncmoe > 0 and explicit partial ngl (< 99) stay verbatim.
        XCTAssertEqual(ServerSettings.solveSafeNgl(
            requestedNgl: 99, totalLayers: 40, vramGB: 8.0, reserveGB: 1.0,
            weightsGB: 12.0, projectorGB: 0, kvPerToken: 65_536, ctx: 8192, ubatch: 512,
            isMoE: true, ncmoe: 24), 99)
        XCTAssertEqual(ServerSettings.solveSafeNgl(
            requestedNgl: 24, totalLayers: 48, vramGB: 8.0, reserveGB: 1.0,
            weightsGB: 6.6, projectorGB: 0, kvPerToken: 65_536, ctx: 8192, ubatch: 512,
            isMoE: false, ncmoe: 0), 24)
    }

    @MainActor
    func testWatchdogPrefillProgressKeepsPrefillTimeoutUntilFirstToken() {
        XCTAssertEqual(ChatStore.watchdogTimeoutSeconds(sawFirstToken: false), 180)
        XCTAssertEqual(ChatStore.watchdogTimeoutSeconds(sawFirstToken: true), 30)

        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("kestrel-watchdog-\(UUID().uuidString)", isDirectory: true)
        let previous = ChatStore.storeDirectoryOverride
        ChatStore.storeDirectoryOverride = scratch
        defer {
            ChatStore.storeDirectoryOverride = previous
            try? FileManager.default.removeItem(at: scratch)
        }
        let store = ChatStore()
        store.sawFirstToken = false

        // Prompt-prefill progress ticks refresh activity without collapsing the 180s prefill window to 30s.
        store.noteStreamActivity(generatedToken: false)
        XCTAssertFalse(store.sawFirstToken)

        // First actual generated/reasoning token switches the watchdog to the 30s inter-token window.
        store.noteStreamActivity(generatedToken: true)
        XCTAssertTrue(store.sawFirstToken)
    }

    func testStreamBufferToolCallsAdvanceWatchdogOutOfPrefillState() throws {
        let buffer = StreamBuffer()
        buffer.writeProgress(0.5)
        let prefillSnap = try XCTUnwrap(buffer.take())
        XCTAssertFalse(prefillSnap.hasToolCall)

        // Direct tool_call streaming with empty visible/reasoning text must still flag hasToolCall
        // so pump() marks sawFirstToken and keeps refreshing lastStreamActivity.
        buffer.write(reasoning: "", visible: "", speed: nil, hasToolCall: true)
        let toolSnap = try XCTUnwrap(buffer.take())
        XCTAssertTrue(toolSnap.hasToolCall)
    }

    func testWireSafeArgumentsJSONAndRequestHistoryPreventParseError500() throws {
        // Valid JSON passes through, trailing comma repairs cleanly, and truncated JSON wraps safely.
        XCTAssertEqual(ChatToolsService.wireSafeArgumentsJSON(from: "   "), "{}")
        XCTAssertEqual(ChatToolsService.wireSafeArgumentsJSON(from: "{\"a\":1}"), "{\"a\":1}")
        XCTAssertEqual(ChatToolsService.wireSafeArgumentsJSON(from: "{\"a\":1,}"), "{\"a\":1}")

        let truncated = "{\"path\":\"/Users/admin/openGym/.gitkeep\",\"start_line\":1,\"end_line\":1"
        let wrapped = ChatToolsService.wireSafeArgumentsJSON(from: truncated)
        let wrappedData = try XCTUnwrap(wrapped.data(using: .utf8))
        let parsed = try XCTUnwrap(JSONSerialization.jsonObject(with: wrappedData) as? [String: Any])
        XCTAssertEqual(parsed["_malformed_arguments"] as? String, truncated)

        let badCall = ChatToolCall(serverID: "call_trunc", name: "read_file", arguments: truncated, state: .failed)
        let openAIHistory = ChatStore.requestHistory(
            system: "",
            summary: nil,
            messages: [
                ChatMessage(role: "user", content: "Check files"),
                ChatMessage(role: "assistant", content: "", toolCalls: [badCall]),
                ChatMessage(role: "tool", content: "parse failed", toolCallID: "call_trunc"),
            ],
            from: 0,
            supportsToolRole: true
        )
        let wireCalls = try XCTUnwrap(openAIHistory[1]["tool_calls"] as? [[String: Any]])
        let wireFn = try XCTUnwrap(wireCalls.first?["function"] as? [String: Any])
        let wireArgs = try XCTUnwrap(wireFn["arguments"] as? String)
        let wireObj = try JSONSerialization.jsonObject(with: try XCTUnwrap(wireArgs.data(using: .utf8))) as? [String: Any]
        XCTAssertEqual(wireObj?["_malformed_arguments"] as? String, truncated)
    }

    func testUnsupportedArchCacheInvalidatedWhenEngineBinaryChanges() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kestrel-arch-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let engineURL = tmpDir.appendingPathComponent("llama-server")
        let modelPath = tmpDir.appendingPathComponent("Inkling-2-Mini-UD-IQ1_S.gguf").path
        let savedList = SettingsNumericCoercion.stringArray(SettingsKeys.unsupportedArchModels)
        defer { UserDefaults.standard.set(savedList, forKey: SettingsKeys.unsupportedArchModels) }

        try Data("v1".utf8).write(to: engineURL)
        ServerSettings.recordUnsupportedArchitecture(model: modelPath, engine: engineURL.path)
        XCTAssertTrue(ServerSettings.isUnsupportedArchitecture(model: modelPath, engine: engineURL.path))

        // Rebuilding the engine binary (changed byte count) must invalidate the cached refusal.
        try Data("v2-inkling2".utf8).write(to: engineURL)
        XCTAssertFalse(ServerSettings.isUnsupportedArchitecture(model: modelPath, engine: engineURL.path))
    }

    func testInklingTemplateSpeaksNativeToolCalls() {
        let inklingTemplate = """
        <|start_prompt|><|message_user|><|content_image|><|content_text|>hi<|end_message|>
        <|message_assistant|><|content_tool_json|>{"name": "fn", "args": {}}<|end_message|>
        """
        XCTAssertTrue(EngineToolTemplate.speaksNativeToolCalls(template: inklingTemplate))
    }

    private func writeMinimalArchGGUF(at url: URL, architecture: String, chatTemplate: String? = nil) throws {
        var data = Data("GGUF".utf8)
        func u32(_ value: UInt32) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        func u64(_ value: UInt64) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        func string(_ value: String) {
            u64(UInt64(value.utf8.count)); data.append(contentsOf: value.utf8)
        }
        u32(3); u64(0); u64(chatTemplate == nil ? 1 : 2)
        string("general.architecture"); u32(8); string(architecture)
        if let chatTemplate {
            string("tokenizer.chat_template"); u32(8); string(chatTemplate)
        }
        try data.write(to: url)
    }

    func testEstimatorExcludesLazyPLEAndUsesExpertPoolOn8GBGPU() {
        let hw = HardwareInfo(
            cpuBrand: "Intel Core i9-9980HK",
            physicalCores: 8,
            logicalCores: 16,
            ramGB: 32,
            arch: "x86_64",
            model: "MacBookPro16,1",
            osVersion: "15.0",
            gpus: [GPUDevice(index: 1, name: "AMD Radeon Pro 5500M", vramMB: 8192)]
        )
        let qwen4Spec = ModelSpec(
            fileGB: 24.89,
            paramsB: 14.16 / 0.57,
            layers: 40,
            isMoE: true,
            activeParamsB: 3.0,
            kvBytesPerToken: 20480,
            lazyCPUBytesGB: 10.73,
            expertPoolGB: 12.19
        )
        let est = Estimator.estimate(spec: qwen4Spec, hw: hw, ctx: 16384, kvScale: 0.415)
        XCTAssertGreaterThan(est.suggestedNcmoe, 24)
        XCTAssertLessThan(est.suggestedNcmoe, 34)
        XCTAssertEqual(est.suggestedNcmoe, 28)
    }

    func testStrataPLESidecarFilteredFromModels() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kestrel-sidecar-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let sidecar = tmpDir.appendingPathComponent("Qwen4-35B-A3B-PLE-Q4.gguf")
        let regular = tmpDir.appendingPathComponent("Qwen4-35B-A3B.gguf")
        try writeMinimalArchGGUF(at: sidecar, architecture: "strata-ple")
        try writeMinimalArchGGUF(at: regular, architecture: "qwen4exp")

        XCTAssertTrue(GGUFFile.isSidecar(sidecar.path))
        XCTAssertFalse(GGUFFile.isSidecar(regular.path))
    }

    func testLoopedArchitectureCapsMicroBatchOn8GBVRAM() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kestrel-looped-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let looped = tmpDir.appendingPathComponent("Inkling-2-Mini.gguf")
        try writeMinimalArchGGUF(at: looped, architecture: "inkling2-loop")

        XCTAssertTrue(ServerSettings.modelIsLooped(at: looped.path))
        XCTAssertEqual(ServerSettings.loopedUbatchCap(forModel: looped.path, gpuVRAMMB: 8192), 256)
        XCTAssertNil(ServerSettings.loopedUbatchCap(forModel: looped.path, gpuVRAMMB: 16384))
    }

    func testMiniCPM5TemplateSpeaksNativeToolCalls() {
        let minicpm5Template = """
        Tool usage guidelines:
        - When calling a function, return an XML object within <function ... </function> using:
        <function name="function-name"><param name="param-name">param-value</param></function>
        """
        XCTAssertTrue(EngineToolTemplate.speaksNativeToolCalls(template: minicpm5Template))
    }

    @MainActor
    func testFinalizedStreamedTextPreservesReasoningOnlyCompletion() {
        let finalized = ChatStore.finalizedStreamedText(visible: "", reasoning: "Step 1: factor 24.")
        XCTAssertFalse(finalized.hasVisibleAnswer)
        XCTAssertTrue(finalized.hadReasoning)
        XCTAssertEqual(finalized.text, "<think>Step 1: factor 24.</think>")

        let msg = ChatMessage(role: "assistant", content: finalized.text)
        XCTAssertEqual(msg.parts.thinking, "Step 1: factor 24.")
        XCTAssertEqual(msg.parts.body, "")

        // ChatStore.finish must retain the reasoning-only message rather than deleting it,
        // while requestHistory omits empty-body turns from subsequent wire prompts.
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("kestrel-thinkonly-\(UUID().uuidString)", isDirectory: true)
        let previous = ChatStore.storeDirectoryOverride
        ChatStore.storeDirectoryOverride = scratch
        defer {
            ChatStore.storeDirectoryOverride = previous
            try? FileManager.default.removeItem(at: scratch)
        }
        let store = ChatStore()
        store.newConversation()
        let convID = store.conversations[0].id
        store.conversations[0].messages.append(ChatMessage(role: "user", content: "Solve it"))
        store.conversations[0].messages.append(ChatMessage(role: "assistant", content: ""))
        store.finish(conversation: convID, text: finalized.text, speed: nil)

        XCTAssertEqual(store.conversations[0].messages.count, 2)
        XCTAssertEqual(store.conversations[0].messages[1].parts.thinking, "Step 1: factor 24.")
        XCTAssertEqual(store.conversations[0].messages[1].parts.body, "")

        let history = ChatStore.requestHistory(
            system: "Sys",
            summary: nil,
            messages: store.conversations[0].messages,
            from: 0,
            supportsToolRole: true
        )
        XCTAssertEqual(history.count, 2) // system + user; empty-body thinking turn omitted
    }

    func testClearStaleLanguageAlsoRemovesLegacyChatAgentEngineKey() {
        let suiteName = "kestrel-stale-keys-\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: suiteName)!
        defer { suite.removePersistentDomain(forName: suiteName) }

        suite.set("es", forKey: "lang")
        suite.set("merlin", forKey: "chatAgentEngine")
        SettingsKeys.clearStaleLanguage(in: suite)

        XCTAssertNil(suite.object(forKey: "lang"))
        XCTAssertNil(suite.object(forKey: "chatAgentEngine"))
    }

    func testBuiltinWebToolsSchemaSSRFAndHTMLMarkdownExtraction() throws {
        XCTAssertEqual(ChatToolsService.schemaProblems(for: ChatToolsService.builtinWebSearchTool), [])
        XCTAssertEqual(ChatToolsService.schemaProblems(for: ChatToolsService.builtinWebFetchTool), [])
        XCTAssertFalse(ChatToolsService.builtinWebSearchTool.writesData)
        XCTAssertFalse(ChatToolsService.builtinWebFetchTool.writesData)
        XCTAssertFalse(ChatToolsService.builtinWebSearchTool.usesCwd)
        XCTAssertFalse(ChatToolsService.builtinWebFetchTool.usesCwd)

        let blockedURLs = [
            "http://127.0.0.1:8080/v1/models",
            "http://localhost:3000",
            "http://169.254.169.254/latest/meta-data/",
            "http://192.168.1.1/admin",
            "http://10.0.0.5/",
            "http://[::1]:8080/",
            "http://[::ffff:127.0.0.1]/",
            "file:///etc/passwd",
        ]
        for raw in blockedURLs {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertNotNil(ChatWebTools.validatePublicHTTPURL(url, resolveHost: { _ in [] }),
                            "Expected SSRF guard to block \(raw)")
        }

        let publicURL = try XCTUnwrap(URL(string: "https://example.com/docs"))
        XCTAssertNil(ChatWebTools.validatePublicHTTPURL(publicURL, resolveHost: { _ in ["93.184.216.34"] }))
        XCTAssertNotNil(ChatWebTools.validatePublicHTTPURL(publicURL, resolveHost: { _ in ["127.0.0.1"] }),
                        "DNS rebinding to loopback must be blocked")

        let html = """
        <html><head><title>Example &amp; Guide</title>
        <style>body{display:none}</style></head>
        <body><script>alert('x')</script>
        <h1>Main Title</h1>
        <p>Read <a href="https://example.com/a">the docs</a> carefully.</p>
        <pre>swift test</pre>
        </body></html>
        """
        let parsed = ChatWebTools.htmlToMarkdown(html)
        XCTAssertEqual(parsed.title, "Example & Guide")
        XCTAssertTrue(parsed.markdown.contains("# Main Title"))
        XCTAssertTrue(parsed.markdown.contains("[the docs](https://example.com/a)"))
        XCTAssertTrue(parsed.markdown.contains("```\nswift test\n```"))
        XCTAssertFalse(parsed.markdown.contains("alert"))
        XCTAssertFalse(parsed.markdown.contains("display:none"))

        let malformedHTML = """
        <p>Safe lead</p>
        <script>evil1()</script >
        <SCRIPT type="text/javascript">evil2()</SCRIPT\n\t foo>
        <!-- hidden comment --!>
        <p>Middle text &amp;lt;script&amp;gt;</p>
        <script>leaked_tail()
        """
        let malformedParsed = ChatWebTools.htmlToMarkdown(malformedHTML)
        XCTAssertTrue(malformedParsed.markdown.contains("Safe lead"))
        XCTAssertTrue(malformedParsed.markdown.contains("Middle text &lt;script&gt;"))
        XCTAssertFalse(malformedParsed.markdown.contains("evil1"))
        XCTAssertFalse(malformedParsed.markdown.contains("evil2"))
        XCTAssertFalse(malformedParsed.markdown.contains("hidden comment"))
        XCTAssertFalse(malformedParsed.markdown.contains("leaked_tail"))
        XCTAssertEqual(ChatWebTools.decodeHTMLEntities("&amp;lt;script&amp;gt;"), "&lt;script&gt;")

        let ddgSample = """
        <div class="result"><a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fswift.org%2F&amp;rut=abc">Swift.org</a>
        <a class="result__snippet">The Swift Programming Language &amp; Compiler</a></div>
        """
        let hits = ChatWebTools.parseDuckDuckGoHTML(ddgSample, maxResults: 5)
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].title, "Swift.org")
        XCTAssertEqual(hits[0].url, "https://swift.org/")
        XCTAssertEqual(hits[0].snippet, "The Swift Programming Language & Compiler")
    }

    func testPrimaryPortEmbeddingsFlagDoesNotStripAgentToolsOrJinja() throws {
        let primaryPort = ServerSettings.fromDefaults().port
        var primary = makeSettings(modelPath: "/tmp/model.gguf", ctx: 8192, automatic: false)
        primary.port = primaryPort
        primary.embeddings = true
        primary.agentToolsEnabled = true
        primary.uiMcpProxy = true
        primary.jinja = false

        let args = primary.arguments
        XCTAssertFalse(args.contains("--embeddings"), "primary port never runs as embeddings-only")
        XCTAssertTrue(args.contains("--jinja"), "primary port with agent tools must pass --jinja even when embeddings=true")
        XCTAssertTrue(args.contains("--tools"), "primary port with agent tools must pass --tools")
        let toolsIdx = try XCTUnwrap(args.firstIndex(of: "--tools"))
        XCTAssertEqual(args[toolsIdx + 1], "all")
        XCTAssertTrue(args.contains("--ui-mcp-proxy"))
    }

    func testClampedReasoningBudgetAndDryAntiLoopFloor() {
        XCTAssertEqual(ChatStore.clampedReasoningBudget(for: "off", maxTokens: 4096), 0)
        XCTAssertEqual(ChatStore.clampedReasoningBudget(for: "high", maxTokens: 4096), 3072)
        XCTAssertEqual(ChatStore.clampedReasoningBudget(for: "default", maxTokens: 4096), 3072)
        XCTAssertEqual(ChatStore.clampedReasoningBudget(for: "low", maxTokens: 4096), 512)
        XCTAssertEqual(ChatStore.clampedReasoningBudget(for: "high", maxTokens: 16384), 8192)

        let defaultSampling = ChatSamplingSettings()
        let localThinking = ChatStore.effectiveDryParameters(
            sampling: defaultSampling, thinkingActive: true, remote: false)
        XCTAssertEqual(localThinking.multiplier, 0.8, accuracy: 0.001)
        XCTAssertEqual(localThinking.base, 1.75, accuracy: 0.001)
        XCTAssertEqual(localThinking.allowedLength, 3)
        XCTAssertEqual(localThinking.penaltyLastN, 256)

        var customSampling = ChatSamplingSettings()
        customSampling.dryMultiplier = 1.2
        customSampling.dryAllowedLength = 4
        customSampling.dryPenaltyLastN = 128
        let explicit = ChatStore.effectiveDryParameters(
            sampling: customSampling, thinkingActive: true, remote: false)
        XCTAssertEqual(explicit.multiplier, 1.2, accuracy: 0.001)
        XCTAssertEqual(explicit.allowedLength, 4)
        XCTAssertEqual(explicit.penaltyLastN, 128)

        let nonThinking = ChatStore.effectiveDryParameters(
            sampling: defaultSampling, thinkingActive: false, remote: false)
        XCTAssertEqual(nonThinking.multiplier, 0.0, accuracy: 0.001)

        let remoteThinking = ChatStore.effectiveDryParameters(
            sampling: defaultSampling, thinkingActive: true, remote: true)
        XCTAssertEqual(remoteThinking.multiplier, 0.0, accuracy: 0.001)
    }

    func testEffectiveCacheTypesDowngradesTurboAndEqualizesOnAppleSiliconAndNonFaAmd() {
        let appleSilicon = ServerSettings.effectiveCacheTypes(
            forModel: "/tmp/MiniCPM5-15B-A2.5B.gguf",
            k: "q8_0", v: "turbo4", faAmd: true, isAppleSilicon: true)
        XCTAssertEqual(appleSilicon.k, "q8_0")
        XCTAssertEqual(appleSilicon.v, "q8_0")

        let noFaAmd = ServerSettings.effectiveCacheTypes(
            forModel: "/tmp/MiniCPM5-15B-A2.5B.gguf",
            k: "q8_0", v: "turbo4", faAmd: false, isAppleSilicon: false)
        XCTAssertEqual(noFaAmd.k, "q8_0")
        XCTAssertEqual(noFaAmd.v, "q8_0")

        let amdFa = ServerSettings.effectiveCacheTypes(
            forModel: "/tmp/MiniCPM5-15B-A2.5B.gguf",
            k: "q8_0", v: "turbo4", faAmd: true, isAppleSilicon: false)
        XCTAssertEqual(amdFa.k, "q8_0")
        XCTAssertEqual(amdFa.v, "turbo4")
    }

    func testIntegratedIntelGPUForcesCPUOffload() {
        let offloaded = ServerSettings.solveSafeNgl(
            requestedNgl: 99,
            totalLayers: 32,
            vramGB: 1.5,
            reserveGB: 0.25,
            weightsGB: 1.1,
            projectorGB: 0,
            kvPerToken: 16384,
            ctx: 2048,
            ubatch: 512,
            isMoE: false,
            ncmoe: 0,
            strictPrivateVRAM: false,
            isIntegratedGPU: true
        )
        XCTAssertEqual(offloaded, 0)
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
            .init(name: "testNonToolTemplateHistoryFoldsToolCallsAndEnforcesAlternation") { try $0.testNonToolTemplateHistoryFoldsToolCallsAndEnforcesAlternation() },
            .init(name: "testEngineToolTemplateDetectsGemma3AsNonToolRoleAndQwenAsToolRole") { $0.testEngineToolTemplateDetectsGemma3AsNonToolRoleAndQwenAsToolRole() },
            .init(name: "testPauseNoticeSkippedAndRescuedToolCallsStrippedFromDisplayText") { $0.testPauseNoticeSkippedAndRescuedToolCallsStrippedFromDisplayText() },
            .init(name: "testSolveSafeNglClampsOversizedDenseModelAndPreservesFittingOrExplicitNgl") { $0.testSolveSafeNglClampsOversizedDenseModelAndPreservesFittingOrExplicitNgl() },
            .init(name: "testWatchdogPrefillProgressKeepsPrefillTimeoutUntilFirstToken") { $0.testWatchdogPrefillProgressKeepsPrefillTimeoutUntilFirstToken() },
            .init(name: "testStreamBufferToolCallsAdvanceWatchdogOutOfPrefillState") { try $0.testStreamBufferToolCallsAdvanceWatchdogOutOfPrefillState() },
            .init(name: "testWireSafeArgumentsJSONAndRequestHistoryPreventParseError500") { try $0.testWireSafeArgumentsJSONAndRequestHistoryPreventParseError500() },
            .init(name: "testUnsupportedArchCacheInvalidatedWhenEngineBinaryChanges") { try $0.testUnsupportedArchCacheInvalidatedWhenEngineBinaryChanges() },
            .init(name: "testInklingTemplateSpeaksNativeToolCalls") { $0.testInklingTemplateSpeaksNativeToolCalls() },
            .init(name: "testEstimatorExcludesLazyPLEAndUsesExpertPoolOn8GBGPU") { $0.testEstimatorExcludesLazyPLEAndUsesExpertPoolOn8GBGPU() },
            .init(name: "testStrataPLESidecarFilteredFromModels") { try $0.testStrataPLESidecarFilteredFromModels() },
            .init(name: "testLoopedArchitectureCapsMicroBatchOn8GBVRAM") { try $0.testLoopedArchitectureCapsMicroBatchOn8GBVRAM() },
            .init(name: "testMiniCPM5TemplateSpeaksNativeToolCalls") { $0.testMiniCPM5TemplateSpeaksNativeToolCalls() },
            .init(name: "testFinalizedStreamedTextPreservesReasoningOnlyCompletion") { $0.testFinalizedStreamedTextPreservesReasoningOnlyCompletion() },
            .init(name: "testClearStaleLanguageAlsoRemovesLegacyChatAgentEngineKey") { $0.testClearStaleLanguageAlsoRemovesLegacyChatAgentEngineKey() },
            .init(name: "testBuiltinWebToolsSchemaSSRFAndHTMLMarkdownExtraction") { try $0.testBuiltinWebToolsSchemaSSRFAndHTMLMarkdownExtraction() },
            .init(name: "testPrimaryPortEmbeddingsFlagDoesNotStripAgentToolsOrJinja") { try $0.testPrimaryPortEmbeddingsFlagDoesNotStripAgentToolsOrJinja() },
            .init(name: "testClampedReasoningBudgetAndDryAntiLoopFloor") { $0.testClampedReasoningBudgetAndDryAntiLoopFloor() },
            .init(name: "testEffectiveCacheTypesDowngradesTurboAndEqualizesOnAppleSiliconAndNonFaAmd") { $0.testEffectiveCacheTypesDowngradesTurboAndEqualizesOnAppleSiliconAndNonFaAmd() },
            .init(name: "testIntegratedIntelGPUForcesCPUOffload") { $0.testIntegratedIntelGPUForcesCPUOffload() },
        ])
}
