// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import os
import AppKit
import PDFKit
import Vision
import UniformTypeIdentifiers
import AVFoundation


extension ChatStore {
    // MARK: sending

    func send(text: String, attachments: [ChatAttachment] = [], images: [String] = [],
              port: Int, temperature: Double,
              maxTokens: Int, system: String, thinking: Bool,
              sampling: ChatSamplingSettings = ChatSamplingSettings(),
              modalities: ModelModalities? = nil) {
        guard !generating, let i = currentIndex else { return }
        lastError = nil
        pendingAgentContinuation = nil
        queuedMessage = nil
        agentContext = nil
        conversations[i].messages.append(ChatMessage(role: "user", content: text,
                                                     attachments: attachments.isEmpty ? nil : attachments,
                                                     imageURIs: images.isEmpty ? nil : images))
        if conversations[i].title.isEmpty {
            let smart = Self.smartTitle(from: text)
            conversations[i].title = smart.isEmpty ? (attachments.first?.name ?? "…") : smart
        }
        stream(into: i, port: port, temperature: temperature, maxTokens: maxTokens,
               system: system, thinking: thinking, sampling: sampling, modalities: modalities)
    }

    func regenerate(port: Int, temperature: Double, maxTokens: Int, system: String, thinking: Bool,
                    sampling: ChatSamplingSettings = ChatSamplingSettings(),
                    modalities: ModelModalities? = nil) {
        guard !generating, let i = currentIndex,
              conversations[i].messages.last?.role == "assistant" else { return }
        let path = Array(conversations[i].messages.dropLast())
        beginAlternativeBranch(conversationIndex: i, messages: path)
        stream(into: i, port: port, temperature: temperature, maxTokens: maxTokens,
               system: system, thinking: thinking, sampling: sampling, modalities: modalities)
    }

    func continueResponse(port: Int, temperature: Double, maxTokens: Int,
                          system: String, thinking: Bool,
                          sampling: ChatSamplingSettings = ChatSamplingSettings(),
                          modalities: ModelModalities? = nil) {
        guard !generating, let i = currentIndex,
              conversations[i].messages.last?.role == "assistant" else { return }
        stream(into: i, port: port, temperature: temperature, maxTokens: maxTokens,
               system: system, thinking: thinking,
               sampling: sampling, modalities: modalities,
               continuationInstruction: "Continue exactly where the previous response stopped. Do not repeat any text.")
    }

    func stream(into i: Int, port: Int, temperature: Double, maxTokens: Int,
                        system: String, thinking: Bool,
                        sampling: ChatSamplingSettings = ChatSamplingSettings(),
                        modalities: ModelModalities? = nil,
                        continuationInstruction: String? = nil,
                        agentRun: AgentRunContext? = nil) {
        generating = true
        generatingConvID = conversations[i].id
        live.reset()
        startWatchdog(port: port)
        // The user can switch or delete conversations mid-stream; the result
        // must land in the one this request started from, found by id.
        let convID = conversations[i].id
        let toolCwd = effectiveWorkingDirectory(for: convID)
        activeStream = (port, ChatStreamIdentity.value(conversationID: convID,
                                                       model: ServerSettings.activeRouterModel()))
        // Read once per send: a configured remote route bypasses llama-server
        // for this generation (engine stop/resume/stall paths stand down).
        let sendRoute = InferenceRoutes.active()
        activeStreamRemote = sendRoute?.isConfigured == true
        let remoteRoute = sendRoute?.isConfigured == true
        let localSupportsToolRole = remoteRoute
            ? true
            : EngineToolTemplate.activeModelSupportsToolRole(ToolSupport.currentModelIdentity ?? "")
        let localSupportsThinking = remoteRoute
            ? true
            : EngineToolTemplate.activeModelSupportsThinking(ToolSupport.currentModelIdentity ?? "")
        let usesSlashNoThink = remoteRoute
            ? false
            : EngineToolTemplate.activeModelUsesSlashNoThinkSwitch(ToolSupport.currentModelIdentity ?? "")
        let toolsEnabled = SettingsNumericCoercion.bool(SettingsKeys.agentToolsEnabled, default: false)
        let javaScriptEnabled = SettingsNumericCoercion.bool(SettingsKeys.jsSandboxEnabled, default: false)
        let memoryToolsEnabled = ChatMemoryService.isEnabled
        let agentTurnLimit = Self.configuredAgentTurnLimit
        let enabledToolNames = conversations[i].enabledToolNames
        let convMessageCount = conversations[i].messages.count
        let convHasArchived = !(conversations[i].archived ?? []).isEmpty
        // Note: agentDisciplinePrompt and tool notes are appended AFTER
        // availableTools is filtered below so a chat with no surviving tools
        // (or no working folder) never prompts the model to invent tool calls.
        let systemWithCwd = toolCwd.map {
            (system.isEmpty ? "" : system + "\n\n")
            + "File tools work inside \($0). Use paths relative to it, and never call them for text that only exists in this conversation."
        } ?? system

        var history = Self.requestHistory(system: systemWithCwd,
                                          summary: conversations[i].summary,
                                          messages: conversations[i].messages,
                                          from: conversations[i].summarizedCount ?? 0,
                                          archived: conversations[i].archived,
                                          modalities: modalities,
                                          supportsToolRole: localSupportsToolRole)
        if let continuationInstruction {
            history.append(["role": "user", "content": continuationInstruction])
            if !localSupportsToolRole {
                history = Self.enforceStrictAlternation(history, ensureLeadingUser: true)
            }
        }

        // Reasoning off can come from the toggle or a typed /no_think; a typed
        // switch overrides the toggle for this turn. Literal `/no_think` is
        // only injected for templates that actually understand that Qwen switch.
        var reasoningOff = !thinking || sampling.reasoningEffort == "off"
        if let last = history.lastIndex(where: { ($0["role"] as? String) == "user" }) {
            let typed = Self.messageText(history[last]["content"])
            if typed.contains("/no_think") { reasoningOff = true }
            else if typed.contains("/think") { reasoningOff = false }

            if reasoningOff, !typed.contains("/no_think"), usesSlashNoThink {
                if let s = history[last]["content"] as? String {
                    history[last]["content"] = s + "\n/no_think"
                } else if var parts = history[last]["content"] as? [[String: Any]] {
                    if let ti = parts.firstIndex(where: { ($0["type"] as? String) == "text" }) {
                        parts[ti]["text"] = ((parts[ti]["text"] as? String) ?? "") + "\n/no_think"
                    } else {
                        parts.insert(["type": "text", "text": "/no_think"], at: 0)
                    }
                    history[last]["content"] = parts
                }
            }
        }

        let sentPromptCharacters = history.reduce(0) { $0 + Self.messageText($1["content"]).utf8.count }

        // Context-trap guard: the engine answers a request bigger than its
        // window with send_error and nothing streams (the live 70,871-token
        // failure). Refuse here instead — the turn stays in the transcript
        // and the notice names the ways out. Remote routes are exempt: the
        // provider's window, not the local engine's, applies there.
        let sentMaxTokens: Int
        if sendRoute?.isConfigured != true {
            // The live engine's window, not a solver recomputation: the engine
            // keeps the ctx it launched with while free VRAM keeps moving.
            let window = ServerSettings.liveResolvedCtx(port: port)
            let estimate = Self.estimatedRequestTokens(messages: conversations[i].messages,
                                                       system: systemWithCwd,
                                                       charsPerToken: calibratedCharsPerToken)
            let margin = Self.responseMarginTokens()
            if window > 0, estimate + margin >= window {
                conversations[i].messages.append(ChatMessage(
                    role: "assistant", content: Self.contextOverflowNotice(
                        estimated: estimate, window: window)))
                conversations[i].updated = Date()
                generating = false
                generatingConvID = nil
                live.reset()
                save()
                return
            }
            sentMaxTokens = Self.clampedResponseTokens(maxTokens, window: window, estimatedPrompt: estimate,
                                                       margin: margin)
        } else {
            sentMaxTokens = maxTokens
        }

        conversations[i].messages.append(ChatMessage(role: "assistant", content: ""))

        let buffer = StreamBuffer()
        let pump = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let snap = buffer.take() else {
                    try? await Task.sleep(for: .milliseconds(40))
                    continue
                }
                if snap.done { break }   // finish() publishes the final transcript
                self?.live.update(reasoning: snap.reasoning, visible: snap.visible, speed: snap.speed)
                let prefilling = snap.reasoning.isEmpty && snap.visible.isEmpty && !snap.hasToolCall
                self?.live.setPrefillProgress(prefilling ? snap.progress : nil)
                self?.noteStreamActivity(generatedToken: !prefilling)
                let n = snap.visible.count
                let ms = n > 12000 ? 600 : n > 6000 ? 350 : n > 2500 ? 180 : 80
                try? await Task.sleep(for: .milliseconds(ms))
            }
        }

        // Boxed handoff: `history` is built on the MainActor and only read
        // inside the detached task, but [[String: Any]] cannot carry Sendable
        // status on its own.
        let historyBox = HistoryPayload(values: history)
        task = Task.detached(priority: .userInitiated) { [weak self, buffer, pump, historyBox] in
            let history = historyBox.values
            var nTokens = 0
            let tSent = Date()
            var tFirst: Date?
            // Token arrival times within the last seconds; drives the live
            // t/s as an instantaneous reading instead of a cumulative average.
            var stamps: [Date] = []
            var accumulator = ChatStreamAccumulator()
            var availableTools = agentRun?.tools ?? []
            var lastFlush = Date.distantPast
            var cancelled = false
            var reportedError = false
            var bytesReceived = 0
            // Set when a remote route served this turn: the persisted model
            // field then names the route's model, not the local router alias.
            var remoteModelID: String?
            // Set when this turn's request carried the tool-turn envelope
            // schema (mission C1): finalization then unwraps the envelope
            // instead of running the legacy text-side rescue.
            var grammarConstrained = false

            func flush() {
                let now = Date()
                let interval: TimeInterval = {
                    let n = accumulator.visible.count
                    return n > 12000 ? 0.6 : n > 6000 ? 0.35 : n > 2500 ? 0.18 : 0.08
                }()
                guard now.timeIntervalSince(lastFlush) > interval else { return }
                lastFlush = now
                if let cut = stamps.firstIndex(where: { now.timeIntervalSince($0) < 3 }) {
                    stamps.removeFirst(cut)
                } else {
                    stamps.removeAll()
                }
                var speed: Double?
                if let first = stamps.first, stamps.count > 4 {
                    let dt = now.timeIntervalSince(first)
                    if dt > 0.3 { speed = Double(stamps.count - 1) / dt }
                }
                let (inline, clean) = Self.splitInlineChannelThought(accumulator.visible)
                buffer.write(reasoning: accumulator.reasoning + inline,
                             visible: clean, speed: speed,
                             hasToolCall: !accumulator.toolCalls.isEmpty)
            }

            func drain(_ bytes: URLSession.AsyncBytes) async throws -> Bool {
                for try await line in bytes.lines {
                    if Task.isCancelled { throw CancellationError() }
                    bytesReceived += line.utf8.count + 1
                    guard let event = try accumulator.consume(line) else { continue }
                    if let progress = event.progress { buffer.writeProgress(progress) }
                    if event.receivedContent || event.receivedToolCall {
                        let now = Date()
                        if tFirst == nil { tFirst = now }
                        nTokens += 1
                        stamps.append(now)
                        flush()
                    }
                    if event.completed { return true }
                }
                return false
            }

            do {
                // A configured remote route bypasses llama-server entirely:
                // no slot prep, no engine tool discovery, no engine resume.
                let route = InferenceRoutes.active()
                let remote = route?.isConfigured == true
                if remote { remoteModelID = route?.modelID }
                if !remote {
                    // Restore this conversation's persisted KV (if any) so the slot
                    // holds the unchanged history and only the new turn is prefilled.
                    await self?.prepareSlot(convID: convID, port: port)
                }

                if availableTools.isEmpty {
                    if toolsEnabled, !remote {
                        do {
                            availableTools = try await ChatToolsService.list(port: port)
                            // Without a selected conversation/project folder, remove
                            // all cwd-scoped tools (read/glob/grep/get_info/edit/write/shell)
                            // so the engine never inspects macOS root `/`.
                            if toolCwd == nil {
                                availableTools.removeAll { $0.usesCwd }
                            }
                        } catch {
                            AppLog.chat.warning("engine /tools unavailable (continuing with built-in/MCP tools): \(error.localizedDescription)")
                        }
                    }
                    if toolsEnabled {
                        availableTools.append(ChatToolsService.builtinDatetimeTool)
                        availableTools.append(ChatToolsService.builtinWebSearchTool)
                        availableTools.append(ChatToolsService.builtinWebFetchTool)
                    }
                    if javaScriptEnabled { availableTools.append(JavaScriptSandboxService.tool) }
                    if memoryToolsEnabled {
                        if convMessageCount >= 6 {
                            availableTools.append(contentsOf: ChatMemoryService.tools.filter {
                                $0.name != ChatMemoryService.recallName
                            })
                        }
                        if convHasArchived,
                           let recallTool = ChatMemoryService.tools.first(where: { $0.name == ChatMemoryService.recallName }) {
                            availableTools.append(recallTool)
                        }
                    }
                    availableTools += await KestrelMCPService.shared.discoverTools()
                    if ToolSupport.isBlocked(ToolSupport.currentModelIdentity) { availableTools = [] }
                    if let enabledToolNames {
                        let selected = Set(enabledToolNames)
                        availableTools.removeAll { !selected.contains($0.name) }
                    }
                }

                let activeModel = ServerSettings.activeRouterModel()
                // The engine keys resume/stop by this header; remote routes have
                // no engine to key, so it stays local-only.
                let streamIdentity = ChatStreamIdentity.value(conversationID: convID, model: activeModel)
                var requestMessages = history

                func appendSystemNote(_ note: String) {
                    let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    if let sysIdx = requestMessages.firstIndex(where: { ($0["role"] as? String) == "system" }) {
                        let existing = (requestMessages[sysIdx]["content"] as? String) ?? ""
                        requestMessages[sysIdx]["content"] = existing.isEmpty ? trimmed : existing + "\n\n" + trimmed
                    } else {
                        requestMessages.insert(["role": "system", "content": trimmed], at: 0)
                    }
                }

                let nativeToolCalls = EngineToolTemplate.activeModelSpeaksNativeToolCalls(
                    ToolSupport.currentModelIdentity ?? "")
                let grammarMode = UserDefaults.standard.string(
                    forKey: SettingsKeys.toolGrammarMode) ?? "auto"

                if !availableTools.isEmpty {
                    appendSystemNote(Self.agentDisciplinePrompt)
                }

                var shouldSendToolsOnWire = !availableTools.isEmpty
                var toolDefinitions: [[String: Any]] = []
                if !availableTools.isEmpty {
                    toolDefinitions = availableTools.compactMap(\.openAIDefinition)
                    let constrain = ToolTurnEnvelope.shouldConstrain(
                        remote: remote,
                        engineKind: ServerSettings.engineKind,
                        toolCount: toolDefinitions.count,
                        nativeToolCalls: nativeToolCalls,
                        mode: grammarMode,
                        supportsToolRole: localSupportsToolRole)

                    if !remote, !localSupportsToolRole {
                        // Templates without a `tools` block (like Gemma 3) never
                        // render the OpenAI `tools` array into the prompt; give
                        // the model concise descriptions in the system block.
                        let toolSummaryLines = availableTools.compactMap { info -> String? in
                            guard let fn = info.openAIDefinition?["function"] as? [String: Any],
                                  let name = fn["name"] as? String else { return nil }
                            let desc = (fn["description"] as? String) ?? info.displayName
                            let props = ((fn["parameters"] as? [String: Any])?["properties"] as? [String: Any])?.keys.sorted() ?? []
                            let argHint = props.isEmpty ? "no arguments" : "args: " + props.joined(separator: ", ")
                            return "- \(name) (\(argHint)): \(desc)"
                        }
                        if !toolSummaryLines.isEmpty {
                            appendSystemNote("Available tools:\n" + toolSummaryLines.joined(separator: "\n"))
                        }
                        if constrain, let format = ToolTurnEnvelope.responseFormat(definitions: toolDefinitions) {
                            appendSystemNote(ToolTurnEnvelope.systemPromptInstruction)
                            // Defer adding to body until body is declared below via grammarConstrained flag
                            grammarConstrained = true
                            _ = format
                        } else {
                            shouldSendToolsOnWire = false
                            appendSystemNote("""
                            Only when a tool is genuinely needed, call it by outputting:
                            <tool_call>
                            {"name": "tool_name", "arguments": {...}}
                            </tool_call>
                            Otherwise answer directly in plain text.
                            """)
                        }
                    } else if constrain {
                        appendSystemNote(ToolTurnEnvelope.systemPromptInstruction)
                        grammarConstrained = true
                    }
                }
                let dry = Self.effectiveDryParameters(
                    sampling: sampling,
                    thinkingActive: localSupportsThinking && !reasoningOff,
                    remote: remote)
                var body: [String: Any] = [
                    "messages": requestMessages,
                    "stream": true,
                    "temperature": temperature,
                    "top_p": sampling.topP,
                    "min_p": sampling.minP,
                    "top_k": sampling.topK,
                    "repeat_penalty": sampling.repeatPenalty,
                    "repeat_last_n": max(0, sampling.repeatLastN),
                    "dynatemp_range": sampling.dynatempRange,
                    "dynatemp_exponent": sampling.dynatempExponent,
                    "xtc_probability": sampling.xtcProbability,
                    "xtc_threshold": sampling.xtcThreshold,
                    "typ_p": sampling.typicalP,
                    "presence_penalty": sampling.presencePenalty,
                    "frequency_penalty": sampling.frequencyPenalty,
                    "dry_multiplier": dry.multiplier,
                    "dry_base": dry.base,
                    "dry_allowed_length": dry.allowedLength,
                    // settings saved before the engine rejected negatives still hold -1
                    "dry_penalty_last_n": dry.penaltyLastN,
                    "backend_sampling": sampling.backendSampling,
                    "seed": sampling.seed,
                    "max_tokens": sentMaxTokens,
                    // Reuse the server-side KV cache for the unchanged history
                    // prefix so each turn only processes the new tokens.
                    "cache_prompt": true,
                    // Ask for a final usage chunk to drive the context meter.
                    "stream_options": ["include_usage": true],
                    // Stream prompt-processing progress (in `prompt_progress`).
                    "return_progress": true,
                    "timings_per_token": true,
                ]
                let samplerOrder = sampling.samplers.split(separator: ";")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if !samplerOrder.isEmpty { body["samplers"] = samplerOrder }
                // Stop sequences: comma/newline separated in settings, sent as
                // an array. The Anthropic wire transform remaps this key to
                // `stop_sequences`; llama-server and OpenAI take `stop` as-is.
                let stopList = sampling.stopSequences
                    .split(whereSeparator: { $0 == "," || $0.isNewline })
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if !stopList.isEmpty { body["stop"] = stopList }
                if let activeModel { body["model"] = activeModel }
                if shouldSendToolsOnWire, !toolDefinitions.isEmpty {
                    body["tools"] = toolDefinitions
                    body["tool_choice"] = "auto"
                    // Grammar-enforced one-call-per-turn for local engines (qwen3-coder/
                    // Nemotron/LFM/Gemma4): prevents runaway speculative 20-call bursts.
                    if !remote { body["parallel_tool_calls"] = false }
                    if grammarConstrained,
                       let format = ToolTurnEnvelope.responseFormat(definitions: toolDefinitions) {
                        body["response_format"] = format
                    } else {
                        grammarConstrained = false
                    }
                } else {
                    grammarConstrained = false
                }
                if localSupportsThinking {
                    if reasoningOff {
                        body["chat_template_kwargs"] = ["enable_thinking": false]
                        // For templates that ignore enable_thinking (Qwen3.6 still
                        // prefills <think>): 0 forces the reasoning block to close now.
                        body["thinking_budget_tokens"] = 0
                    } else {
                        var kwargs: [String: Any] = ["enable_thinking": true]
                        // "default" leaves the value out so the template picks its own.
                        if sampling.reasoningEffort != "default" {
                            kwargs["reasoning_effort"] = sampling.reasoningEffort
                        }
                        body["chat_template_kwargs"] = kwargs
                        if let budget = Self.clampedReasoningBudget(for: sampling.reasoningEffort,
                                                                   maxTokens: sentMaxTokens) {
                            body["thinking_budget_tokens"] = budget
                        }
                        body["reasoning_control"] = true
                    }
                }
                // Pin to slot 0 so the saved/restored KV always matches the chat.
                if self?.slotPersistEnabled == true { body["id_slot"] = 0 }
                // Census W8 ChatNative:1014: the operator's custom sampling is
                // never silently dropped — the same strict rule the settings
                // gate enforces, and a miss (stale or imported value) fails
                // the turn instead of sending different sampling.
                body = try Self.mergedCustomSampling(body, customJSON: sampling.customJSON)
                func makeRequest(_ wireBody: [String: Any]) throws -> URLRequest {
                    let w = RouteWire.wire(body: wireBody, port: port, route: remote ? route : nil,
                                           localAPIKey: ServerSettings.activeAPIKey(),
                                           remoteAPIKey: remote
                                               ? route.map(InferenceRoutes.apiKey(for:)) : nil)
                    var r = URLRequest(url: w.url)
                    r.httpMethod = "POST"
                    for (field, value) in w.headers {
                        r.setValue(value, forHTTPHeaderField: field)
                    }
                    r.timeoutInterval = 600
                    if !remote {
                        r.setValue(streamIdentity, forHTTPHeaderField: "X-Conversation-Id")
                    }
                    // The wire transform is the body of record: it strips llama-only
                    // fields for remote dialects, forces the route's model id, and
                    // reshapes messages for Anthropic. Sending the pre-transform
                    // dictionary here would bypass the seam entirely.
                    r.httpBody = try JSONSerialization.data(withJSONObject: w.body)
                    return r
                }
                // C4 fallback: one retry without the envelope grammar when the
                // engine cannot compile it (shouldRetryWithoutGrammar). The retry
                // re-clears grammarConstrained so finalization runs the legacy
                // text-side tool-call rescue instead of envelope unwrapping.
                var sentBody = body
                var grammarAttemptDone = false
                var streamBytes: URLSession.AsyncBytes?
                var streamResponse: URLResponse?
                var streamStatus = 0
                var streamErrorBody = ""
                while streamBytes == nil {
                    let request = try makeRequest(sentBody)
                    let (bytes, response) = try await ChatStore.streamingSession.bytes(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    if status == 200 {
                        streamBytes = bytes
                        streamResponse = response
                        streamStatus = status
                        break
                    }
                    var raw = ""
                    for try await line in bytes.lines {
                        raw += line
                        if raw.count > 4000 { break }
                    }
                    if Self.shouldRetryWithoutGrammar(status: status, errorBody: raw,
                                                      grammarConstrained: grammarConstrained,
                                                      alreadyRetried: grammarAttemptDone) {
                        grammarAttemptDone = true
                        grammarConstrained = false
                        sentBody.removeValue(forKey: "response_format")
                        AppLog.chat.notice("engine rejected the tool-call grammar; retrying the turn without it")
                        continue
                    }
                    streamBytes = bytes
                    streamResponse = response
                    streamStatus = status
                    streamErrorBody = raw
                    break
                }
                guard let bytes = streamBytes, streamResponse != nil else {
                    throw StreamError(message: "The request could not be sent")
                }
                let status = streamStatus
                guard status == 200 else {
                    // The error body explains the cause (e.g. context overflow);
                    // surface it instead of a generic "bad server response".
                    throw StreamError(message: Self.describeServerError(status: status, body: streamErrorBody))
                }

                var completed = false
                var resumeError: Error?
                do {
                    completed = try await drain(bytes)
                } catch {
                    if error is CancellationError { throw error }
                    resumeError = error
                }

                var attempts = 0
                // The engine can replay a keyed stream from a byte offset; a
                // remote provider cannot, so a dropped remote stream just fails.
                let canResume = !remote
                while !completed, canResume, attempts < 3, !Task.isCancelled {
                    attempts += 1
                    let before = bytesReceived
                    do {
                        guard let url = ChatStreamIdentity.resumeURL(
                            port: port, identity: streamIdentity, from: bytesReceived)
                        else { throw StreamError(message: "Invalid stream identity") }
                        var resumeRequest = URLRequest(url: url)
                        resumeRequest.timeoutInterval = 30
                        if let key = ServerSettings.activeAPIKey() {
                            resumeRequest.setValue("Bearer " + key,
                                                   forHTTPHeaderField: "Authorization")
                        }
                        let (resumeBytes, resumeResponse) = try await ChatStore.streamingSession.bytes(for: resumeRequest)
                        let resumeStatus = (resumeResponse as? HTTPURLResponse)?.statusCode ?? 0
                        guard resumeStatus == 200 else {
                            throw StreamError(message: "Stream resume failed (HTTP \(resumeStatus))")
                        }
                        completed = try await drain(resumeBytes)
                        if !completed, bytesReceived == before {
                            throw StreamError(message: "Stream resume returned no new data")
                        }
                    } catch {
                        if error is CancellationError { throw error }
                        resumeError = error
                    }
                }
                if !completed {
                    throw resumeError ?? StreamError(message: "The response stream ended before completion")
                }
            } catch {
                if error is CancellationError {
                    cancelled = true
                } else {
                    reportedError = true
                    AppLog.chat.error("stream failed: \(error.localizedDescription)")
                    let store = self
                    let raw = error.localizedDescription
                    // W6-1 doctrine (mission C1): the engine kills the turn when
                    // the model writes the call in the wrong shape, and it does it
                    // on every tool, so the model stops getting them. Remaining
                    // trigger post-C1: CUSTOM engine binaries only — one that
                    // predates json_schema support or still synthesizes the
                    // buggy generic grammar ("peg-native"). For the bundled
                    // 0.89.5 engine the 500 is unreachable: the envelope
                    // schema skips the generic tools branch that produces it,
                    // and named template families use their own handlers.
                    let rejected = raw.contains("peg-native") && !availableTools.isEmpty
                    if rejected { ToolSupport.block(ToolSupport.currentModelIdentity) }
                    let message = rejected ? Self.toolsRejectedMessage : raw
                    await MainActor.run { store?.lastError = message }
                }
            }

            // Tell the pump to stop; the final transcript is published below.
            buffer.finish()

            let finalSpeed: Double? = tFirst.flatMap { start in
                let dt = Date().timeIntervalSince(start)
                return dt > 0.4 && nTokens > 1 ? Double(nTokens) / dt : nil
            }
            let ttft: Double? = tFirst.map { $0.timeIntervalSince(tSent) * 1000 }
            let finalized = Self.finalizedStreamedText(visible: accumulator.visible,
                                                       reasoning: accumulator.reasoning)
            let hasVisibleAnswer = finalized.hasVisibleAnswer
            let streamedText = finalized.text
            let finalUsage = accumulator.usage
            let finalAccept = accumulator.mtpAccept
            let finalTimings: ChatTimings? = {
                var t = accumulator.timings
                t?.timeToFirstTokenMilliseconds = ttft
                return t
            }()
            let finalFinishReason = accumulator.finishReason
            let wasCancelled = cancelled
            let didReportError = reportedError
            let hadReasoning = finalized.hadReasoning
            var rescuedToolCalls = accumulator.toolCalls.filter { !$0.name.isEmpty }
            var displayText = streamedText
            if ToolCallRescue.shouldRescue(channelToolCalls: accumulator.toolCalls,
                                           cancelled: wasCancelled, reportedError: didReportError) {
                // Unwrap/rescue from the visible answer only: a call the model
                // merely reasoned about inside <think> must not fire a real tool.
                let visible = hadReasoning
                    ? displayText.split(separator: "</think>", maxSplits: 1,
                                        omittingEmptySubsequences: false).last.map(String.init) ?? displayText
                    : displayText
                let names = Set(availableTools.map(\.name))
                if grammarConstrained {
                    // Mission C1: the bound grammar already forced the answer
                    // into the envelope; unwrap it. A tool branch becomes the
                    // pending call (the envelope JSON never enters the
                    // transcript — the call card is the answer); a reply
                    // branch becomes the displayed text. Anything else is the
                    // expected prose of a named-family template (its own
                    // grammar wins over the schema) and displays untouched.
                    switch ToolTurnEnvelope.unwrap(text: visible, toolNames: names) {
                    case .calls(let calls):
                        rescuedToolCalls = calls
                        displayText = ""
                    case .reply(let reply):
                        displayText = reply
                    case nil:
                        AppLog.chat.notice("tool turn carried no JSON envelope (expected for named-family templates, anomalous for generic ones): \(String(visible.prefix(200)))")
                    }
                } else {
                    // Legacy unconstrained path (remote providers, custom
                    // engine binaries, non-tool templates): small models write
                    // the call as a fenced JSON blob or `<tool_call>` tag.
                    // Salvage those into real pending calls and strip the raw
                    // call markup so it doesn't clutter the visible bubble.
                    rescuedToolCalls = ToolCallRescue.rescuedCalls(text: visible, toolNames: names)
                    if !rescuedToolCalls.isEmpty {
                        let cleanVisible = ToolCallRescue.strippingRescuedCalls(from: visible)
                        if hadReasoning {
                            let thoughtPrefix = displayText.split(separator: "</think>", maxSplits: 1,
                                                                  omittingEmptySubsequences: false).first.map(String.init) ?? ""
                            let rawReasoning = thoughtPrefix.hasPrefix("<think>")
                                ? String(thoughtPrefix.dropFirst(7))
                                : accumulator.reasoning
                            displayText = rawReasoning.isEmpty
                                ? cleanVisible
                                : "<think>" + rawReasoning + "</think>" + cleanVisible
                        } else {
                            displayText = cleanVisible
                        }
                    }
                }
            }
            let finalText = displayText
            // Immutable snapshots: the MainActor.run closure below is @Sendable,
            // so it must not reference vars this task has mutated.
            let finalToolCalls = rescuedToolCalls
            let finalModelID = remoteModelID
            let nextAgentRun = AgentRunContext(
                port: port, temperature: temperature, maxTokens: sentMaxTokens,
                system: system, thinking: thinking, sampling: sampling,
                modalities: modalities,
                remainingTurns: agentRun?.remainingTurns ?? agentTurnLimit,
                tools: availableTools, workingDirectory: toolCwd)
            let store = self
            let shouldDeliverQueued: Bool = await MainActor.run {
                if !wasCancelled && !didReportError && hadReasoning && !hasVisibleAnswer
                    && finalToolCalls.isEmpty {
                    store?.lastError = Self.emptyResponseMessage(finishReason: finalFinishReason)
                }
                if let finalUsage {
                    store?.setContextUsed(finalUsage.prompt + finalUsage.completion, for: convID)
                    store?.recordObservedPromptUsage(characterCount: sentPromptCharacters,
                                                     promptTokens: finalUsage.prompt)
                }
                store?.finish(conversation: convID, text: finalText, speed: finalSpeed,
                              mtpAccept: finalAccept, timings: finalTimings,
                              toolCalls: finalToolCalls, model: finalModelID)
                let shouldDeliverQueued = store?.queuedMessage?.conversationID == convID
                if shouldDeliverQueued {
                    if !finalToolCalls.isEmpty { store?.interruptPendingToolCalls(conversation: convID) }
                } else if !wasCancelled && !didReportError && !finalToolCalls.isEmpty {
                    store?.beginToolPermissions(conversation: convID, context: nextAgentRun)
                } else {
                    store?.agentContext = nil
                    store?.compactIfNeeded(conversation: convID, port: port)
                }
                return shouldDeliverQueued
            }
            // Persist the conversation's KV after a real answer, so reopening it
            // (or restarting the engine) skips re-prefilling the history.
            if !wasCancelled && !didReportError && hasVisibleAnswer {
                await self?.saveSlot(convID: convID, port: port)
            }
            if shouldDeliverQueued {
                await MainActor.run {
                    store?.deliverQueuedMessage(conversation: convID, context: nextAgentRun)
                }
            }
            pump.cancel()
        }
    }

    func finish(conversation id: UUID, text: String, speed: Double?,
                        mtpAccept: Double? = nil, timings: ChatTimings? = nil,
                        toolCalls: [ChatToolCall] = [],
                        model: String? = nil) {
        if let i = conversations.firstIndex(where: { $0.id == id }) {
            if let j = conversations[i].messages.indices.last,
               conversations[i].messages[j].role == "assistant" {
                if text.isEmpty && toolCalls.isEmpty {
                    conversations[i].messages.removeLast()
                    Self.clampSummary(&conversations[i])
                } else {
                    conversations[i].messages[j].content = text
                    conversations[i].messages[j].genSpeed = speed
                    conversations[i].messages[j].mtpAccept = mtpAccept
                    conversations[i].messages[j].timings = timings
                    conversations[i].messages[j].toolCalls = toolCalls.isEmpty ? nil : toolCalls
                    conversations[i].messages[j].model = model ?? ServerSettings.activeRouterModel()
                }
            }
            conversations[i].updated = Date()
        }
        // Publish the completed transcript before replacing StreamingBubble.
        // Otherwise SwiftUI can briefly create and retain an empty bubble.
        generating = false
        generatingConvID = nil
        live.reset()
        task = nil
        watchdog?.cancel()
        watchdog = nil
        save()
    }

    /// Tool calls that actually finished (completed or failed), for the
    /// continuation card's summary. Reasoned-about or rescued-but-rejected
    /// calls are not counted.
    func executedToolCount(conversation id: UUID) -> Int {
        guard let conversation = conversations.first(where: { $0.id == id }) else { return 0 }
        return conversation.messages.reduce(0) { total, message in
            total + (message.toolCalls?.filter {
                $0.state == .completed || $0.state == .failed
            }.count ?? 0)
        }
    }

    /// Ends an agent run on turn-budget exhaustion (never a user stop): the
    /// transcript gets the pause notice naming the one-tap continue action,
    /// and the run parks on the continuation card so "Continue" resumes it
    /// with a fresh budget over the same history.
    func pauseForTurnExhaustion(conversation id: UUID, turnsUsed: Int) {
        let limit = Self.configuredAgentTurnLimit
        if pendingAgentContinuation == nil,
           let i = conversations.firstIndex(where: { $0.id == id }) {
            conversations[i].messages.append(ChatMessage(
                role: "assistant", content: Self.turnBudgetExhaustedNotice(limit: limit)))
            conversations[i].updated = Date()
            save()
        }
        pendingAgentContinuation = PendingAgentContinuation(
            conversationID: id,
            turnsUsed: turnsUsed,
            turnLimit: limit,
            toolsExecuted: executedToolCount(conversation: id))
    }


    // MARK: KV slot persistence

    /// Launch truth first (census W5-2): slot save/restore only works when
    /// THIS engine started with --slot-save-path, so the decision follows
    /// the published launch value; the Settings toggle re-applies at the
    /// next engine start. Without a live engine the current toggle stands.
    nonisolated var slotPersistEnabled: Bool {
        let d = UserDefaults.standard
        if let launched = ServerSettings.launchSlotPersistCache(port: ServerSettings.fromDefaults().port) {
            guard launched else { return false }
        } else {
            guard SettingsNumericCoercion.bool(SettingsKeys.persistCache, default: false, in: d) else { return false }
        }
        guard SettingsNumericCoercion.bool(SettingsKeys.faAmd, default: ServerSettings.defaultFaAmd, in: d) else { return false }
        // Only an actually loaded projector blocks slot save/restore; with the
        // vision eye off the model runs text-only and persistence works.
        guard SettingsNumericCoercion.bool(SettingsKeys.loadVision, default: true, in: d) else { return true }
        return ServerSettings.mmprojPath(forModel: d.string(forKey: SettingsKeys.modelPath) ?? "") == nil
    }

    nonisolated static func slotFile(_ id: UUID) -> String { "\(id.uuidString).bin" }

    /// POST /slots/0?action=save|restore. BUG-SHIELD doctrine (census W8
    /// ChatNative:1524): llama.cpp cannot save or restore slots while a
    /// mmproj projector is loaded, and the engine flakes on slot actions
    /// even under the launcher's gates (SettingsTab disables the controls
    /// for multimodal models; Server.slotAction carries the same
    /// best-effort rationale). The request is therefore deliberately
    /// best-effort with NO surfaced error: a missing file on restore just
    /// means a cold prefill, which is harmless, and a failed save only
    /// means the next engine start falls back to a cold prefill too.
    /// Surfacing here would turn a harmless degradation into a chat error
    /// card for a request the engine may refuse for reasons outside this
    /// conversation's control. The swallow is bounded (30 s) and pinned by
    /// ChatToolPathDoctrineTests ("no error surfaced on slot-action
    /// failure"). Same shared request the server controller issues.
    /// Internal (not private) so the doctrine pin can call it directly.
    nonisolated func slotAction(_ action: String, convID: UUID, port: Int) async {
        guard let req = EngineHTTP.slotRequest(port: port, action: action,
                                               filename: Self.slotFile(convID), timeout: 30) else { return }
        _ = try? await EngineHTTP.session.data(for: req)
    }

    /// Before a turn: if slot 0 doesn't already hold this conversation, restore
    /// its persisted KV so only the new tokens get prefilled.
    func prepareSlot(convID: UUID, port: Int) async {
        guard slotPersistEnabled, slotConvID != convID else { return }
        // No file yet (new conversation or KV layout change): skip the failing restore.
        let file = ServerSettings.primarySlotCacheDir.appendingPathComponent(Self.slotFile(convID))
        guard FileManager.default.fileExists(atPath: file.path) else { slotConvID = convID; return }
        await slotAction("restore", convID: convID, port: port)
        slotConvID = convID
    }

    /// After a turn completes: persist the conversation's KV to disk.
    nonisolated func saveSlot(convID: UUID, port: Int) async {
        guard slotPersistEnabled else { return }
        await slotAction("save", convID: convID, port: port)
    }

    /// Drop slot files with no matching conversation (deleted while disabled, or
    /// left over). Bounds disk use to the conversations that still exist.
    func pruneOrphanSlots() {
        let dir = Self.slotCacheDirectory()
        // Census W8 ChatNative:1548 — an unscannable slot directory leaves
        // orphaned slots in place; the prune must say so instead of ending
        // silently.
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            AppLog.chat.warning("could not scan \(dir.path) for orphaned KV slot files — stale slots keep their disk space and could be restored into the wrong conversation")
            return
        }
        let ids = Set(conversations.map { $0.id.uuidString })
        for f in files where f.pathExtension == "bin" {
            let base = f.deletingPathExtension().lastPathComponent
            // Only prune per-conversation slot files (named by UUID); leave other
            // files like the external-client prefix (external.bin) untouched.
            guard UUID(uuidString: base) != nil else { continue }
            if !ids.contains(base) {
                // Census W8 ChatNative:1555 — a failed prune leaves the orphan
                // behind; it is retried on the next launch, so surface it.
                do {
                    try FileManager.default.removeItem(at: f)
                } catch {
                    AppLog.chat.warning("failed to delete orphaned KV slot file \(f.lastPathComponent): \(error.localizedDescription) — it will be retried on the next launch")
                }
            }
        }
    }

    // MARK: stall watchdog

    nonisolated static func watchdogTimeoutSeconds(sawFirstToken: Bool) -> TimeInterval {
        sawFirstToken ? 30 : 180
    }

    /// Refreshes the stall watchdog timer. Only flips `sawFirstToken` once
    /// actual generated tokens (visible or reasoning) arrive so slow prompt
    /// prefills retain the full 180 s prefill window instead of collapsing to
    /// the 30 s inter-token limit on the first `prompt_progress` event.
    func noteStreamActivity(generatedToken: Bool = true) {
        lastStreamActivity = Date()
        if generatedToken {
            sawFirstToken = true
        }
    }

    func startWatchdog(port: Int) {
        watchdog?.cancel()
        lastStreamActivity = Date()
        sawFirstToken = false
        watchdog = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(5))
                guard let self, !Task.isCancelled, self.generating else { return }
                let idle = Date().timeIntervalSince(self.lastStreamActivity)
                let limit = Self.watchdogTimeoutSeconds(sawFirstToken: self.sawFirstToken)
                if idle > limit {
                    // A remote provider stall must not stop the local engine.
                    if self.activeStreamRemote {
                        AppLog.chat.error("remote stream stalled")
                        self.lastError = "The remote response stopped arriving"
                        // Cancel the stalled stream task, exactly like the
                        // local stall path: without this, the abandoned task
                        // later runs finish() with empty text, which deletes
                        // the NEXT turn's just-appended reply slot and nils
                        // the task handle so stop() can no longer cancel.
                        self.task?.cancel()
                        self.task = nil
                        self.generating = false
                        self.generatingConvID = nil
                        self.live.reset()
                        self.save()
                        self.watchdog = nil
                        return
                    }
                    self.handleStreamStall()
                    return
                }
            }
        }
    }

    /// The engine stopped producing tokens while alive: treat it as a driver
    /// deadlock, stop the engine to free its memory, and tell the user.
    func handleStreamStall() {
        AppLog.chat.error("stream stalled; stopping engine")
        task?.cancel()
        task = nil
        watchdog = nil
        ServerManager.shared.active.stop()
        lastError = Self.stallMessage
        generating = false
        generatingConvID = nil
        live.reset()
        save()
    }

    nonisolated static var stallMessage: String {
        "The engine stopped responding and was stopped to free memory. This happens with large MoE models on AMD GPUs: use a dense model (8B) or raise 'MoE experts on CPU'."
    }

    // MARK: auto-compaction

    nonisolated static func requestHistory(system: String, summary: String?,
                                           messages: [ChatMessage], from start: Int,
                                           archived: [ArchivedBlock]? = nil,
                                           modalities: ModelModalities? = nil,
                                           supportsToolRole: Bool = true) -> [[String: Any]] {
        var history: [[String: Any]] = []
        var sys = system.trimmingCharacters(in: .whitespaces)
        if let summary, !summary.isEmpty {
            sys += (sys.isEmpty ? "" : "\n\n")
                + "Summary of the earlier part of this conversation:\n" + summary
        }
        if !sys.isEmpty { history.append(["role": "system", "content": sys]) }
        let safeStart = min(max(0, start), messages.count)
        let skipped = ChatMemoryService.archivedIndices(archived)
        var toolNamesByCallID: [String: String] = [:]
        if !supportsToolRole {
            for message in messages {
                for call in message.toolCalls ?? [] {
                    let key = call.serverID ?? call.id.uuidString
                    toolNamesByCallID[key] = call.name
                }
            }
        }
        history += messages[safeStart...].enumerated().compactMap { offset, m -> [String: Any]? in
            guard !skipped.contains(safeStart + offset),
                  !Self.isAgentPauseNotice(m) else { return nil }
            if m.role == "tool", let callID = m.toolCallID {
                if supportsToolRole {
                    return ["role": "tool", "tool_call_id": callID, "content": m.content]
                }
                let toolLabel = toolNamesByCallID[callID] ?? callID
                return ["role": "user", "content": "Tool result (\(toolLabel)):\n\(m.content)"]
            }
            let text = m.role == "assistant" ? m.parts.body : m.wireContent
            if m.role == "assistant", let calls = m.toolCalls, !calls.isEmpty {
                if supportsToolRole {
                    let payload: [[String: Any]] = calls.map { call in
                        ["id": call.serverID ?? call.id.uuidString,
                         "type": "function",
                         "function": ["name": call.name,
                                      "arguments": ChatToolsService.wireSafeArgumentsJSON(from: call.arguments)]]
                    }
                    return ["role": "assistant", "content": text, "tool_calls": payload]
                }
                let callLines = calls.map { call -> String in
                    let normalizedArgs = ChatToolsService.wireSafeArgumentsJSON(from: call.arguments)
                    let nameData = try? JSONSerialization.data(withJSONObject: [call.name])
                    let encodedName = nameData.flatMap { String(data: $0, encoding: .utf8) }
                        .map { String($0.dropFirst().dropLast()) } ?? "\"\(call.name)\""
                    return "<tool_call>\n{\"name\": \(encodedName), \"arguments\": \(normalizedArgs)}\n</tool_call>"
                }.joined(separator: "\n")
                let combined = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? callLines
                    : text + "\n" + callLines
                return ["role": "assistant", "content": combined]
            }
            guard m.role != "assistant" || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return nil }
            // A user turn with images uses the OpenAI multimodal content array
            // (text part + image_url parts); everything else stays a plain string.
            let media = m.attachments?.filter { $0.mediaKind != nil && $0.base64Payload != nil } ?? []
            if m.role == "user", !(m.imageURIs ?? []).isEmpty || !media.isEmpty {
                var parts: [[String: Any]] = []
                if !text.isEmpty { parts.append(["type": "text", "text": text]) }
                if modalities?.vision != false {
                    for uri in m.imageURIs ?? [] {
                        parts.append(["type": "image_url", "image_url": ["url": uri]])
                    }
                }
                for attachment in media {
                    guard let data = attachment.base64Payload else { continue }
                    if attachment.mediaKind == "audio" {
                        guard modalities?.audio != false else { continue }
                        parts.append(["type": "input_audio",
                                      "input_audio": ["data": data, "format": attachment.audioInputFormat]])
                    } else if modalities?.video != false {
                        parts.append(["type": "input_video",
                                      "input_video": ["data": data, "format": attachment.videoInputFormat]])
                    }
                }
                return ["role": m.role, "content": parts]
            }
            return ["role": m.role, "content": text]
        }
        return enforceStrictAlternation(history, ensureLeadingUser: !supportsToolRole)
    }

    /// Merges consecutive same-role user/assistant turns across both plain
    /// strings and multimodal content arrays, and optionally ensures the first
    /// non-system turn is always `"user"` for strict-alternating templates.
    nonisolated static func enforceStrictAlternation(_ history: [[String: Any]],
                                                     ensureLeadingUser: Bool = false) -> [[String: Any]] {
        var normalized: [[String: Any]] = []
        for message in history {
            guard let role = message["role"] as? String else {
                normalized.append(message)
                continue
            }
            let canMergeUser = role == "user" && (normalized.last?["role"] as? String) == "user"
            let hasCalls = ((message["tool_calls"] as? [[String: Any]])?.isEmpty == false)
            let lastHasCalls = ((normalized.last?["tool_calls"] as? [[String: Any]])?.isEmpty == false)
            let canMergeAssistant = role == "assistant"
                && (normalized.last?["role"] as? String) == "assistant"
                && !hasCalls && !lastHasCalls
            if (canMergeUser || canMergeAssistant), let prev = normalized.last {
                normalized[normalized.count - 1]["content"] = mergeContent(prev["content"], with: message["content"])
            } else {
                normalized.append(message)
            }
        }
        if ensureLeadingUser {
            let firstNonSystem = normalized.first?["role"] as? String == "system" ? 1 : 0
            if firstNonSystem < normalized.count,
               (normalized[firstNonSystem]["role"] as? String) == "assistant" {
                normalized.insert(["role": "user", "content": "(continued)"], at: firstNonSystem)
            }
        }
        return normalized
    }

    private nonisolated static func mergeContent(_ lhs: Any?, with rhs: Any?) -> Any {
        if let a = lhs as? String, let b = rhs as? String {
            if a.isEmpty { return b }
            if b.isEmpty { return a }
            return a + "\n\n" + b
        }
        func asParts(_ value: Any?) -> [[String: Any]] {
            if let parts = value as? [[String: Any]] { return parts }
            if let text = value as? String, !text.isEmpty { return [["type": "text", "text": text]] }
            return []
        }
        return asParts(lhs) + asParts(rhs)
    }

    /// Per-conversation usage rollup (roadmap item 6). Prompt tokens are
    /// re-read from the window every turn, so honest totals are: generated
    /// tokens summed, turns counted, and the peak window occupancy seen —
    /// the basis for "what has this conversation cost" that was previously
    /// only visible one message at a time.
    nonisolated static func usageRollup(messages: [ChatMessage])
        -> (generatedTokens: Int, turns: Int, peakWindow: Int)? {
        var generated = 0, turns = 0, peak = 0
        for message in messages {
            guard let timings = message.timings else { continue }
            turns += 1
            generated += timings.generatedTokens ?? 0
            peak = max(peak, (timings.promptTokens ?? 0) + (timings.generatedTokens ?? 0))
        }
        guard turns > 0 else { return nil }
        return (generated, turns, peak)
    }

    /// Plain text of a message's content, whether it's a string or the
    /// multimodal parts array. Used to detect a typed /no_think | /think switch.

    /// C4 fallback (live failure, task 4080 on 2026-11-16): a grammar the engine
    /// cannot turn into a sampler fails sampler init server-side
    /// ("Failed to initialize samplers: std::exception") and kills the whole turn.
    /// When this turn was grammar-constrained, one retry without the envelope
    /// grammar beats a dead turn: an unconstrained tool call can still be
    /// rescued by the text-side path, a plain reply always answers.
    /// Pure so the retry contract is unit-testable.
    nonisolated static func shouldRetryWithoutGrammar(status: Int,
                                                      errorBody: String,
                                                      grammarConstrained: Bool,
                                                      alreadyRetried: Bool) -> Bool {
        guard status != 200, grammarConstrained, !alreadyRetried else { return false }
        let message = errorBody.lowercased()
        return message.contains("failed to initialize samplers")
            || message.contains("grammar sampler")
            || message.contains("parse grammar")
            || message.contains("invalid grammar")
    }

    /// Maps llama-server HTTP errors ({"error":{"message":…}}) to readable,
    /// actionable, English-only text (agent-reaching strings never carry a
    /// second language).
    nonisolated static func describeServerError(status: Int, body: String) -> String {
        var message = body
        if let data = body.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = obj["error"] as? [String: Any],
           let m = err["message"] as? String {
            message = m
        }
        if message.lowercased().contains("reasoning effort")
            || message.lowercased().contains("reasoning_effort") {
            return "The model does not accept that reasoning effort; pick another one or “Model default” in the chat settings. The engine answered: \(message.prefix(200))"
        }
        if message.lowercased().contains("context") {
            return "Context full: your message, attached files and history together exceed the context. Raise the context size in Settings, attach less, or start a new chat."
        }
        // std::bad_function_call comes from both a context overflow on a tool turn
        // and a missing ffmpeg/ffprobe on video; name both, not just video.
        if message.contains("bad_function_call") {
            return "The request failed. With tools enabled this is usually the file or conversation exceeding the context: raise it in Settings or use a smaller file. If you attached a video, make sure ffmpeg and ffprobe are available."
        }
        if message.lowercased().contains("failed to parse tool call arguments as json") {
            return "The model wrote malformed or truncated JSON inside a tool call (often from hitting Max Tokens mid-call). Raise Max Tokens in Chat Settings or start a fresh turn with smaller edits."
        }
        return "HTTP \(status): \(message.prefix(600))"
    }

    nonisolated static func streamedError(from object: [String: Any]) -> String? {
        guard let error = object["error"] else { return nil }
        if let details = error as? [String: Any],
           let message = details["message"] as? String, !message.isEmpty {
            return message
        }
        if let message = error as? String, !message.isEmpty { return message }
        return "The engine interrupted the response."
    }

    /// The model's tool calls arrive malformed and the engine cut the turn:
    /// tools are disabled for the model and the user is told why (and that
    /// resending now works). English-only: agent-reaching text.
    nonisolated static let toolsRejectedMessage =
        "This model writes tool calls in the wrong shape and the engine stopped the answer; tools are now off for it — send again."

    nonisolated static func finalizedStreamedText(visible: String, reasoning: String)
        -> (text: String, hasVisibleAnswer: Bool, hadReasoning: Bool) {
        // Inline reasoning (the engine runs --reasoning-format none for these
        // models) leaves the LFM thought channel inside `content`. Split it so
        // the transcript stores a clean answer and the thought collapses into
        // the UI's thought bubble instead of showing raw channel syntax.
        let (inlineThought, cleanVisible) = splitInlineChannelThought(visible)
        let combinedReasoning = reasoning + inlineThought
        let hasVisibleAnswer = !cleanVisible.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hadReasoning = !combinedReasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !hasVisibleAnswer && !hadReasoning {
            return ("", false, false)
        }
        if !hadReasoning {
            return (cleanVisible, true, false)
        }
        // Always close `</think>` even when `cleanVisible` is empty so
        // `ChatMessage.parts` extracts `thinking` cleanly and `requestHistory`
        // (which reads `m.parts.body`) omits reasoning-only turns from future prompts.
        return ("<think>" + combinedReasoning + "</think>" + cleanVisible,
                hasVisibleAnswer,
                true)
    }

    nonisolated static func emptyResponseMessage(finishReason: String?) -> String {
        if finishReason == "length" {
            return "The model used all max tokens while reasoning; raise Max or disable Reasoning."
        }
        return "The model finished reasoning without a visible answer; regenerate or disable Reasoning."
    }

    func stop() {
        watchdog?.cancel()
        watchdog = nil
        task?.cancel()
        if let stream = activeStream, !activeStreamRemote,
           let url = ChatStreamIdentity.stopURL(port: stream.port, identity: stream.identity) {
            activeStream = nil
            // Fire-and-forget on purpose: stop() runs synchronously from the UI
            // and must not suspend; the 5 s bound keeps the detached task from
            // outliving the turn by much.
            let req = EngineHTTP.request(url: url, method: "DELETE", timeout: 5,
                                         apiKey: ServerSettings.activeAPIKey())
            Task.detached { _ = try? await EngineHTTP.session.data(for: req) }
        }
    }
}
