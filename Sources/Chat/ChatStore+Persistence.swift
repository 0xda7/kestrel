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
    static func messageText(_ content: Any?) -> String {
        if let s = content as? String { return s }
        if let parts = content as? [[String: Any]] {
            return parts.compactMap { $0["text"] as? String }.joined(separator: " ")
        }
        return ""
    }

    /// Token estimate of the next request: every visible message plus the
    /// system prompt, using the same per-message estimator the compaction
    /// path trusts. The engine's exact count arrives with the response
    /// (`contextUsed`); this only needs to catch the cannot-fit class first.
    nonisolated static func estimatedRequestTokens(messages: [ChatMessage], system: String,
                                                   charsPerToken: Double = 4.0) -> Int {
        let ratio = min(6.0, max(1.5, charsPerToken))
        if abs(ratio - 4.0) < 0.001 {
            return system.utf8.count / 4 + messages.reduce(0) { $0 + $1.estimatedTokens }
        }
        let sysTokens = ChatStore.estimateTokenCount(for: system, charsPerToken: ratio)
        let msgTokens = messages.reduce(0) { sum, m in
            let text = m.role == "assistant" ? m.parts.body : m.wireContent
            let attached = (m.attachments ?? []).reduce(0) { aSum, att in
                att.mediaKind == "video" ? aSum + att.estimatedTokens
                    : aSum + ChatStore.estimateTokenCount(for: att.content, charsPerToken: ratio)
            }
            return sum + max(1, ChatStore.estimateTokenCount(for: text, charsPerToken: ratio)) + attached
        }
        return sysTokens + msgTokens
    }

    /// The response-token headroom the operator set (T3-1, census W3-3).
    /// Absent key -> the declared default; a drifted String is reported and
    /// the declared default applies, never a silent coercion.
    nonisolated static func responseMarginTokens(in defaults: UserDefaults = .standard) -> Int {
        SettingsNumericCoercion.int(SettingsKeys.chatResponseMarginTokens,
                                    default: ChatDefaults.responseMarginTokens, in: defaults)
    }

    /// Whether auto-compaction is due: the operator's trigger (T3-1, census
    /// W3-1) fraction of the live window has been consumed.
    nonisolated static func autoCompactionDue(contextUsed: Int, window: Int,
                                              in defaults: UserDefaults = .standard) -> Bool {
        guard window > 0, contextUsed >= 0 else { return false }
        let trigger = SettingsNumericCoercion.double(SettingsKeys.chatCompactionTrigger,
                                                     default: ChatDefaults.compactionTrigger,
                                                     in: defaults)
        return Double(contextUsed) / Double(window) > trigger
    }

    /// How many recent tokens auto-compaction must leave un-summarized: the
    /// operator's keep-tail fraction (T3-1, census W3-2) of the live window.
    nonisolated static func compactionKeepTailTokens(window: Int,
                                                     in defaults: UserDefaults = .standard) -> Int {
        guard window > 0 else { return 0 }
        let fraction = SettingsNumericCoercion.double(SettingsKeys.chatCompactionKeepTailFraction,
                                                      default: ChatDefaults.compactionKeepTailFraction,
                                                      in: defaults)
        return Int((Double(window) * fraction).rounded())
    }
    /// The summarize request's response budget (T3-1, census W3-7): the
    /// operator's setting, which the compaction prompt reserves too.
    nonisolated static func compactionSummaryMaxTokens(
        in defaults: UserDefaults = .standard) -> Int {
        SettingsNumericCoercion.int(SettingsKeys.chatCompactionSummaryMaxTokens,
                                    default: ChatDefaults.compactionSummaryMaxTokens,
                                    in: defaults)
    }

    /// The minimum un-summarized tail (T3-1, census W3-9): auto-compaction
    /// never summarizes away the operator's N newest messages.
    nonisolated static func compactionMinTailMessages(
        in defaults: UserDefaults = .standard) -> Int {
        SettingsNumericCoercion.int(SettingsKeys.chatCompactionMinTailMessages,
                                    default: ChatDefaults.compactionMinTailMessages,
                                    in: defaults)
    }

    /// Cap on memory_recall results (T3-1, census W3-10): the tool-contract
    /// default of 4 when the model passes no max_results stays a literal.
    nonisolated static func recallMaxResults(
        in defaults: UserDefaults = .standard) -> Int {
        SettingsNumericCoercion.int(SettingsKeys.chatRecallMaxResults,
                                    default: ChatDefaults.recallMaxResults,
                                    in: defaults)
    }

    /// Result count one memory_recall call returns (T3-1, census W3-10):
    /// the model's max_results argument, capped by the operator's setting;
    /// no argument keeps the tool-contract default of 4.
    nonisolated static func recallResultLimit(arguments: [String: Any],
                                              in defaults: UserDefaults = .standard) -> Int {
        max(1, min(recallMaxResults(in: defaults),
                   (arguments["max_results"] as? NSNumber)?.intValue ?? 4))
    }

    /// The compaction summarize request body (T3-1, census W3-7/W3-8): the
    /// response budget and sampling temperature are the operator's settings,
    /// and the compaction prompt reserves the same budget — one source per
    /// number, so the prompt reservation and the request cannot drift apart.
    nonisolated static func summarizeRequestBody(prompt: String, model: String?,
                                                 in defaults: UserDefaults = .standard) -> [String: Any] {
        let instructions = "You summarize conversations. Write a compact summary (at most ~250 words) of the conversation below, in the same language the conversation itself uses. Preserve key facts, decisions, names, numbers, code references and pending questions. Reply with the summary only."
        var body: [String: Any] = [
            "messages": [["role": "system", "content": instructions],
                         ["role": "user", "content": prompt]],
            "stream": false,
            "temperature": SettingsNumericCoercion.double(SettingsKeys.chatCompactionSummarizeTemp,
                                                          default: ChatDefaults.compactionSummarizeTemp,
                                                          in: defaults),
            "max_tokens": compactionSummaryMaxTokens(in: defaults),
            "chat_template_kwargs": ["enable_thinking": false],
        ]
        if let model { body["model"] = model }
        return body
    }


    /// A turn may never reserve more room than the window has left after the
    /// prompt: an uncapped repetition loop otherwise decodes to the window
    /// edge, the server truncates the reply into history, and the next
    /// exchange no longer fits (the 65,547-token wedge).
    nonisolated static func clampedResponseTokens(_ requested: Int, window: Int, estimatedPrompt: Int,
                                                  margin: Int = ChatDefaults.responseMarginTokens) -> Int {
        guard window > 0 else { return requested }
        return max(1, min(requested, window - estimatedPrompt - margin))
    }

    /// Truncates `text` so its UTF-8 encoding fits within `maxBytes` without
    /// breaking a UTF-8 code point or extended grapheme cluster (e.g. `👍🏿`).
    nonisolated static func utf8Prefix(_ text: String, maxBytes: Int) -> String {
        guard maxBytes > 0, !text.isEmpty else { return "" }
        if text.utf8.count <= maxBytes { return text }
        var usedBytes = 0
        var end = text.startIndex
        while end < text.endIndex {
            let next = text.index(after: end)
            let stepBytes = text[end..<next].utf8.count
            if usedBytes + stepBytes > maxBytes { break }
            usedBytes += stepBytes
            end = next
        }
        return String(text[..<end])
    }

    /// Compaction prompt that always fits the engine window. When the history
    /// to summarize is itself larger than the window (the summarize request
    /// would be refused like any other), keep the newest messages that fit,
    /// truncate a lone giant turn to fit the window, and report how many leading
    /// messages were dropped — the caller still advances summarizedCount past
    /// them, because a wedge-proof partial summary beats a permanent deadlock.
    nonisolated static func compactionPrompt(summary: String?, messages: [ChatMessage],
                                             window: Int,
                                             summaryResponseTokens: Int = ChatDefaults.compactionSummaryMaxTokens,
                                             margin: Int = ChatDefaults.responseMarginTokens,
                                             charsPerToken: Double = 4.0)
                                             -> (prompt: String, dropped: Int) {
        func line(_ m: ChatMessage) -> String {
            (m.role == "user" ? "User: " : "Assistant: ")
                + (m.role == "assistant" ? m.parts.body : m.content) + "\n\n"
        }
        let ratio = min(6.0, max(1.5, charsPerToken))
        let budget = window - summaryResponseTokens - margin
        guard budget > 0, !messages.isEmpty else {
            return ("Conversation to summarize:\n\n" + messages.map(line).joined(), 0)
        }
        var head = ""
        if let prior = summary, !prior.isEmpty { head = "Previous summary:\n" + prior + "\n\n" }
        var kept: [String] = []
        var used = Int((Double(head.utf8.count) / ratio).rounded(.down)) + 24
        var firstKept = messages.count
        while firstKept > 0 {
            let text = line(messages[firstKept - 1])
            let cost = Int((Double(text.utf8.count) / ratio).rounded(.down)) + 4
            if used + cost > budget {
                if kept.isEmpty {
                    // A single turn bigger than the window: summarize its
                    // visible prefix within the UTF-8 byte budget without
                    // splitting multi-scalar Unicode characters (e.g. 👍🏿).
                    let byteBudget = max(64, Int(Double(max(0, budget - used)) * ratio))
                    kept.insert(Self.utf8Prefix(text, maxBytes: byteBudget) + "\n\n[…]\n\n", at: 0)
                    firstKept -= 1
                }
                break
            }
            kept.insert(text, at: 0)
            used += cost
            firstKept -= 1
        }
        let omitted = firstKept > 0
            ? "\n\n[… \(firstKept) earlier message(s) omitted to fit the context window …]\n\n"
            : ""
        return (head + "Conversation to summarize:" + omitted + "\n\n" + kept.joined(), firstKept)
    }

    /// Bilingual notice for a request that cannot fit the engine's window.
    nonisolated static func contextOverflowNotice(estimated: Int, window: Int) -> String {
        "This message doesn't fit the context window (≈\(estimated) tokens > \(window)). Summarize the history (\"Recover speed\"), archive turns with the memory tool, start a new chat, or raise the context size in Settings."
    }

    /// Bilingual notice for an agent run paused because its tool-turn budget
    /// ran out (not a user stop). Names the continuation card's one-tap
    /// action so the pause reads as recoverable, not as the model going
    /// silent mid-mission.
    nonisolated static func turnBudgetExhaustedNotice(limit: Int) -> String {
        "Misión en pausa: el agente agotó su presupuesto de \(limit) turnos de herramientas antes de terminar. Pulsa «Continuar» en la tarjeta para retomarla donde quedó, con un presupuesto nuevo y el historial intacto. / Mission paused: the agent used up its \(limit) tool-turn budget before finishing. Tap \"Continue\" on the card to pick up where it left off, with a fresh budget and the transcript intact."
    }

    /// True for UI-only turn-budget pause cards so they never re-enter LLM
    /// prompt history (otherwise resuming sends a trailing assistant prefill
    /// instead of a user/tool continuation turn).
    nonisolated static func isAgentPauseNotice(_ message: ChatMessage) -> Bool {
        message.role == "assistant"
            && (message.toolCalls ?? []).isEmpty
            && message.content.hasPrefix("Misión en pausa:")
            && message.content.contains("Mission paused:")
    }

    nonisolated static func compactionCutoff(messages: [ChatMessage], alreadyCompacted: Int,
                                             keepTokens: Int = 0,
                                             minTailMessages: Int = ChatDefaults.compactionMinTailMessages) -> Int? {
        var cutoff = messages.count - minTailMessages
        if keepTokens > 0 {
            var kept = 0
            var i = messages.count - 1
            while i >= 0, kept < keepTokens {
                kept += messages[i].estimatedTokens
                i -= 1
            }
            cutoff = min(cutoff, i + 1)
        }
        while cutoff > 0 && messages[cutoff].role != "user" { cutoff -= 1 }
        guard cutoff >= alreadyCompacted + 2 else { return nil }
        return cutoff
    }



    func compactIfNeeded(conversation id: UUID, port: Int) {
        let d = UserDefaults.standard
        // Tri-state absent-means-true, registry-typed (W4-5): drift reads
        // the declared true default and is reported, never a silent false.
        let enabled = SettingsNumericCoercion.bool(SettingsKeys.chatAutoCompact, default: true, in: d)
        // The live engine's window — its own /props n_ctx when running —
        // not a fresh solver run that may no longer match the launched ctx.
        let limit = ServerSettings.liveResolvedCtx(port: port)
        guard enabled, !generating, !compacting, limit > 0,
              let i = conversations.firstIndex(where: { $0.id == id }),
              let used = conversations[i].contextUsed,
              Self.autoCompactionDue(contextUsed: used, window: limit, in: d) else { return }
        let start = conversations[i].summarizedCount ?? 0
        guard let cutoff = Self.compactionCutoff(messages: conversations[i].messages,
                                                 alreadyCompacted: start,
                                                 keepTokens: Self.compactionKeepTailTokens(window: limit, in: d),
                                                 minTailMessages: Self.compactionMinTailMessages(in: d))
        else { return }
        compact(conversation: id, index: i, from: start, through: cutoff, port: port)
    }

    func compactCurrent(port: Int) {
        guard !generating, !compacting, let i = currentIndex,
              conversations[i].messages.last?.role == "assistant" else { return }
        let start = conversations[i].summarizedCount ?? 0
        let cutoff = conversations[i].messages.count
        guard cutoff > start else { return }
        compact(conversation: conversations[i].id, index: i,
                from: start, through: cutoff, port: port)
    }

    var canCompactCurrent: Bool {
        guard !generating, !compacting, let i = currentIndex,
              conversations[i].messages.last?.role == "assistant" else { return false }
        return conversations[i].messages.count > (conversations[i].summarizedCount ?? 0)
    }

    func compact(conversation id: UUID, index i: Int,
                         from start: Int, through cutoff: Int, port: Int) {
        // The summarize request is itself subject to the engine window: once
        // the history no longer fits, summarize the newest turns that do and
        // let applyCompaction advance summarizedCount past the dropped head —
        // a partial summary instead of a conversation that can never compact.
        let built = Self.compactionPrompt(summary: conversations[i].summary,
                                          messages: Array(conversations[i].messages[start..<cutoff]),
                                          window: ServerSettings.liveResolvedCtx(port: port),
                                          summaryResponseTokens: Self.compactionSummaryMaxTokens(),
                                          margin: Self.responseMarginTokens(),
                                          charsPerToken: calibratedCharsPerToken)
        if built.dropped > 0 {
            AppLog.chat.warning("compaction prompt dropped \(built.dropped) leading message(s) to fit the window")
        }

        compacting = true
        AppLog.chat.info("compacting conversation through message \(cutoff)")
        Task.detached(priority: .utility) { [weak self] in
            let summary = await Self.summarize(prompt: built.prompt, port: port)
            let store = self
            await MainActor.run {
                store?.applyCompaction(conversation: id, cutoff: cutoff, summary: summary)
            }
        }
    }

    func applyCompaction(conversation id: UUID, cutoff: Int, summary: String?) {
        compacting = false
        guard let summary, let i = conversations.firstIndex(where: { $0.id == id }),
              cutoff <= conversations[i].messages.count else { return }
        conversations[i].summary = summary
        conversations[i].summarizedCount = cutoff
        save()
    }

    /// Merges the operator's custom sampling JSON into the request body —
    /// the one strict rule, shared with the settings gate
    /// (ChatSamplingSettings.customJSONIssue): an empty field merges nothing,
    /// a JSON object overrides key by key, anything else is a typed
    /// rejection, never a silent drop (census W8 ChatNative:1014).
    nonisolated static func mergedCustomSampling(_ body: [String: Any],
                                                 customJSON: String) throws -> [String: Any] {
        if let issue = ChatSamplingSettings.customJSONIssue(customJSON) {
            throw StreamError(message: "Custom sampling JSON \(issue). The turn was not sent; fix or clear it in Settings → Chat → Advanced.")
        }
        guard let data = customJSON.data(using: .utf8),
              let custom = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return body }
        var merged = body
        merged.merge(custom) { _, customValue in customValue }
        return merged
    }

    /// Non-streamed completion that condenses old turns. Returns nil on any
    /// failure; compaction is then retried after the next exchange.
    nonisolated static func summarize(prompt: String, port: Int) async -> String? {
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/chat/completions") else { return nil }
        // Explicit 60 s idle bound — the same one URLSession.shared gave this
        // request before it moved to the shared control session: a summarize
        // prefill of a long history legitimately takes tens of seconds on a
        // busy engine, which the session's 10 s probe default must not cut off.
        var req = EngineHTTP.request(url: url, method: "POST", timeout: 60,
                                     apiKey: ServerSettings.activeAPIKey())
        let body = Self.summarizeRequestBody(prompt: prompt,
                                             model: ServerSettings.activeRouterModel())
        // Census W8 ChatNative:2014-2017: every failure stage names itself —
        // a single opaque nil once hid whether the body encode, the send, the
        // HTTP status or the response shape failed. The wedge-proof caller
        // contract (5a455ce) is unchanged: nil leaves the conversation
        // uncompacted and retryable (pinned by ChatImportSurfacingTests).
        guard let httpBody = try? JSONSerialization.data(withJSONObject: body) else {
            AppLog.chat.error("compaction summarize failed: request body did not encode")
            return nil
        }
        req.httpBody = httpBody
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await EngineHTTP.session.data(for: req)
        } catch {
            AppLog.chat.error("compaction summarize failed: \(error.localizedDescription)")
            return nil
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode, status == 200 else {
            AppLog.chat.error("compaction summarize failed: engine answered HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
            return nil
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            AppLog.chat.error("compaction summarize failed: unreadable response body")
            return nil
        }
        // Reasoning models may emit a think block anyway; keep only the body.
        let text = ChatMessage(role: "assistant",
                               content: content.trimmingCharacters(in: .whitespacesAndNewlines)).parts.body
        if text.isEmpty {
            AppLog.chat.error("compaction summarize failed: the model returned an empty summary")
        }
        return text.isEmpty ? nil : text
    }



    /// Removes the last user message (and its response, if any) so it can be
    /// edited and resent. Returns the removed message, attachments included.
    func popLastExchange() -> ChatMessage? {
        guard !generating, let i = currentIndex else { return nil }
        if conversations[i].messages.last?.role == "assistant" {
            conversations[i].messages.removeLast()
        }
        guard conversations[i].messages.last?.role == "user" else { return nil }
        let message = conversations[i].messages.removeLast()
        Self.clampSummary(&conversations[i])
        save()
        return message
    }

    nonisolated static func clampSummary(_ c: inout Conversation) {
        c.archived = ChatMemoryService.clamped(c.archived, toCount: c.messages.count)
        guard let covered = c.summarizedCount else { return }
        if covered > c.messages.count { c.summarizedCount = c.messages.count }
        if c.summarizedCount == 0 { c.summary = nil; c.summarizedCount = nil }
    }

    func editMessage(_ messageID: UUID) -> ChatMessage? {
        guard !generating, let i = currentIndex,
              let j = conversations[i].messages.firstIndex(where: { $0.id == messageID }),
              conversations[i].messages[j].role == "user" else { return nil }
        let message = conversations[i].messages[j]
        beginAlternativeBranch(conversationIndex: i,
                               messages: Array(conversations[i].messages[..<j]))
        conversations[i].summary = nil
        conversations[i].summarizedCount = nil
        conversations[i].archived = nil
        conversations[i].updated = Date()
        conversations[i].contextUsed = nil
        save()
        return message
    }

    func deleteMessageAndFollowing(_ messageID: UUID) {
        guard !generating, let i = currentIndex,
              let j = conversations[i].messages.firstIndex(where: { $0.id == messageID }) else { return }
        conversations[i].messages.removeSubrange(j...)
        conversations[i].summary = nil
        conversations[i].summarizedCount = nil
        conversations[i].archived = nil
        conversations[i].updated = Date()
        conversations[i].contextUsed = nil
        save()
    }

    var currentBranchPosition: (index: Int, count: Int)? {
        guard let c = current, let branches = c.branches, branches.count > 1,
              let active = c.activeBranchID,
              let index = branches.firstIndex(where: { $0.id == active }) else { return nil }
        return (index + 1, branches.count)
    }

    func switchBranch(_ branchID: UUID) {
        guard !generating, let i = currentIndex,
              conversations[i].activateBranch(branchID) else { return }
        conversations[i].summary = nil
        conversations[i].summarizedCount = nil
        conversations[i].archived = nil
        conversations[i].updated = Date()
        conversations[i].contextUsed = nil
        save()
    }

    func toggleTool(_ name: String, allTools: [BuiltinToolInfo]) {
        guard let i = currentIndex else { return }
        var selected = Set(conversations[i].enabledToolNames ?? allTools.map(\.name))
        if selected.contains(name) { selected.remove(name) } else { selected.insert(name) }
        conversations[i].enabledToolNames = selected.sorted()
        save()
    }

    func enableAllTools() {
        guard let i = currentIndex else { return }
        conversations[i].enabledToolNames = nil
        save()
    }

    func beginAlternativeBranch(conversationIndex i: Int, messages: [ChatMessage]) {
        conversations[i].beginAlternativeBranch(messages: messages)
    }

    @discardableResult
    func forkConversation(at messageID: UUID, title: String? = nil,
                          includeAttachments: Bool = true) -> Conversation? {
        guard let source = current,
              let j = source.messages.firstIndex(where: { $0.id == messageID }) else { return nil }
        var messages = Array(source.messages[...j])
        if !includeAttachments {
            for index in messages.indices {
                messages[index].attachments = nil
                messages[index].imageURIs = nil
            }
        }
        let proposed = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = proposed?.isEmpty == false ? proposed! : "Fork of \(displayTitle(source))"
        let fork = Conversation(title: name, messages: messages, created: Date(), updated: Date(),
                                projectID: source.projectID, systemPrompt: source.systemPrompt)
        conversations.insert(fork, at: 0)
        currentID = fork.id
        save()
        return fork
    }

    func updateDraft(conversationID: UUID, text: String,
                     attachments: [ChatAttachment], imageURIs: [String]) {
        guard let i = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        let draft = ChatDraft(text: text, attachments: attachments, imageURIs: imageURIs)
        conversations[i].draft = draft.isEmpty ? nil : draft
        save()
    }

    // MARK: persistence

    /// How one store-file read ended. Census W8 ChatNative:2213/2217 — a
    /// missing file is a benign fresh start, but a file that exists and cannot
    /// be read or decoded is never silently dropped: it is moved aside to
    /// `<name>.unreadable` (the recovery path) so the next save cannot destroy
    /// the user's data, and the failure is surfaced. When even the move fails,
    /// the unreadable file stays in place and writes to that path are skipped.
    enum StoreReadOutcome<Value: Decodable> {
        case absent
        case value(Value)
        /// The unreadable file was moved aside to `preservedAt`.
        case unreadable(errorText: String, preservedAt: URL)
        /// The unreadable file could not be moved aside and still sits at the
        /// store path; writes to that path must be skipped.
        case unreadableUnpreserved(errorText: String, at: URL)
    }

    /// Reads and decodes one store file. Internal (not private) so
    /// ChatStoreSurfacingTests can pin the behavior against temp directories.
    nonisolated static func readStoreFile<Value: Decodable>(_ url: URL,
                                                            as type: Value.Type) -> StoreReadOutcome<Value> {
        guard FileManager.default.fileExists(atPath: url.path) else { return .absent }
        do {
            let data = try Data(contentsOf: url)
            return .value(try JSONDecoder().decode(Value.self, from: data))
        } catch {
            let decodeText = error.localizedDescription
            let aside = url.appendingPathExtension("unreadable")
            let fm = FileManager.default
            do {
                if fm.fileExists(atPath: aside.path) { try fm.removeItem(at: aside) }
                try fm.moveItem(at: url, to: aside)
                return .unreadable(errorText: decodeText, preservedAt: aside)
            } catch {
                AppLog.app.error("could not move the unreadable store file \(url.lastPathComponent) aside: \(error.localizedDescription) — writes to it are skipped so the file is preserved")
                return .unreadableUnpreserved(errorText: decodeText, at: url)
            }
        }
    }

    /// User-facing surfacing for an unreadable store file (English-only per
    /// product doctrine): names the file and the recovery option.
    nonisolated static func storeUnreadableMessage(fileName: String, preserved: Bool) -> String {
        preserved
            ? "The \(fileName) file could not be read and was moved aside to \(fileName).unreadable. Your previous chats are preserved in that file; new conversations start fresh."
            : "The \(fileName) file could not be read and was kept in place unreadable. Your previous chats are preserved in that file; writing new history is paused so nothing is deleted."
    }

    func loadAndSurface<Value: Decodable>(_ url: URL, as type: Value.Type,
                                                  into assign: (Value) -> Void) {
        switch Self.readStoreFile(url, as: type) {
        case .absent:
            break
        case .value(let decoded):
            assign(decoded)
        case .unreadable(let errorText, let preservedAt):
            AppLog.app.error("chat store \(url.lastPathComponent) is unreadable (\(errorText)) — moved aside to \(preservedAt.lastPathComponent); the previous history is preserved there")
            lastError = Self.storeUnreadableMessage(fileName: url.lastPathComponent, preserved: true)
        case .unreadableUnpreserved(let errorText, _):
            AppLog.app.error("chat store \(url.lastPathComponent) is unreadable (\(errorText)) and could not be moved aside — writes to it are skipped so the file is preserved")
            lastError = Self.storeUnreadableMessage(fileName: url.lastPathComponent, preserved: false)
            storePathsShieldedFromOverwrite.insert(url.path)
        }
    }

    func load() {
        loadAndSurface(fileURL, as: [Conversation].self) { conversations = $0 }
        loadAndSurface(projectsURL, as: [ChatProject].self) { projects = $0 }
    }

    /// How one store write ended (census W8 ChatNative:2245/2248 — both the
    /// encode and the write result are checked and surfaced, never swallowed).
    enum StoreWriteOutcome: Equatable {
        case written
        case encodeFailed
        case writeFailed
        case skippedShielded
    }

    /// Writes one store snapshot owner-only. Internal (not private) so
    /// ChatStoreSurfacingTests can pin the surfacing behavior.
    nonisolated static func writeStore<Value: Encodable>(_ value: Value, to url: URL,
                                                         shielded: Bool) -> StoreWriteOutcome {
        if shielded {
            AppLog.app.error("skipped overwriting \(url.lastPathComponent): the unreadable store file is preserved in place for recovery")
            return .skippedShielded
        }
        guard let data = try? JSONEncoder().encode(value) else {
            AppLog.app.error("failed to encode the \(url.lastPathComponent) snapshot — this cycle's snapshot is not on disk")
            return .encodeFailed
        }
        if OwnerOnlyFile.write(data, to: url) {
            return .written
        }
        AppLog.app.error("failed to write \(url.lastPathComponent) — the previous store file is untouched")
        return .writeFailed
    }

    func save() {
        for i in conversations.indices {
            guard let active = conversations[i].activeBranchID,
                  let j = conversations[i].branches?.firstIndex(where: { $0.id == active }) else { continue }
            conversations[i].branches?[j].messages = conversations[i].messages
        }
        let snapshot = conversations
        let projectsSnapshot = projects
        let url = fileURL
        let pURL = projectsURL
        let shielded = storePathsShieldedFromOverwrite
        Self.saveQueue.async {
            // conversations.json holds the full chat history; projects.json the
            // project config. Both are written owner-only (0600) via the one
            // atomic owner-only writer — the previous write-then-chmod pair
            // left a window (default-mode temp renamed in, chmod after) where
            // the history sat world-readable. The enclosing Application
            // Support folder is already 0700; this keeps the store unreadable
            // to other local accounts even if the folder permission drifts.
            // Failures surface inside writeStore (census W8 2245/2248); a
            // shielded path is skipped so an unreadable original is preserved.
            _ = Self.writeStore(snapshot, to: url, shielded: shielded.contains(url.path))
            _ = Self.writeStore(projectsSnapshot, to: pURL, shielded: shielded.contains(pURL.path))
        }
    }

    func exportText(_ c: Conversation, _ loc: Localizer) -> String {
        let user = loc.t("Tú", "You")
        let assistant = loc.t("Asistente", "Assistant")
        return c.messages.map { m in
            let who = m.role == "user" ? user : assistant
            return "## \(who)\n\n\(m.role == "assistant" ? m.parts.body : m.content)"
        }.joined(separator: "\n\n---\n\n")
    }

    func exportArchiveData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(ChatArchive(conversations: conversations, projects: projects))
    }

    func exportJSONLData() throws -> Data {
        try ChatJSONL.encode(conversations)
    }

    /// Import ladder, most specific first: full archive → legacy flat
    /// [Conversation] → llama.app JSONL. The ladder is exhaustive because the
    /// final rung throws the typed ChatArchiveError.unsupported (census W8
    /// ChatNative:2278-2282 — comment-only conversion). The JSONL rung also
    /// reports the malformed lines it skipped so a partial import is visible.
    func importArchiveData(_ data: Data) throws -> (imported: Int, skippedLines: Int) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let imported: ChatArchive
        var skippedLines = 0
        if let archive = try? decoder.decode(ChatArchive.self, from: data) {
            imported = archive
        } else if let legacy = try? JSONDecoder().decode([Conversation].self, from: data) {
            imported = ChatArchive(conversations: legacy, projects: [])
        } else if let jsonl = try? ChatJSONL.decode(data) {
            imported = ChatArchive(conversations: jsonl.conversations, projects: [])
            skippedLines = jsonl.skippedLines
        } else {
            throw ChatArchiveError.unsupported
        }

        let existingConversationIDs = Set(conversations.map(\.id))
        var additions = imported.conversations.filter { !existingConversationIDs.contains($0.id) }
        additions = Self.neutralizedWorkingDirectories(additions)
        let existingProjectIDs = Set(projects.map(\.id))
        projects.append(contentsOf: imported.projects.filter { !existingProjectIDs.contains($0.id) })
        conversations.insert(contentsOf: additions, at: 0)
        if currentID == nil { currentID = conversations.first?.id }
        save()
        return (additions.count, skippedLines)
    }

    /// KES-07: a transcript authored elsewhere can aim the agent tools at any
    /// directory via its stored working directory; an import never adopts it
    /// silently. The directory is dropped and the user re-picks one
    /// deliberately in conversation settings if they want one.
    nonisolated static func neutralizedWorkingDirectories(_ conversations: [Conversation]) -> [Conversation] {
        conversations.map { conversation in
            guard let cwd = conversation.workingDirectory, !cwd.isEmpty else { return conversation }
            var copy = conversation
            copy.workingDirectory = nil
            return copy
        }
    }
}
