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


@MainActor
final class ChatStore: ObservableObject {
    nonisolated static func reasoningBudget(for effort: String) -> Int? {
        switch effort {
        case "minimal": 128
        case "low": 512
        case "medium": 2_048
        case "high": 8_192
        default: nil
        }
    }

    /// Clamps the reasoning budget below `maxTokens` while reserving room for a
    /// visible answer, so reasoning models (e.g. MiniCPM5, Qwen3.5) close `</think>`
    /// instead of spending 100% of `max_tokens` inside thought tokens.
    nonisolated static func clampedReasoningBudget(for effort: String, maxTokens: Int) -> Int? {
        if effort == "off" { return 0 }
        guard maxTokens > 0 else { return reasoningBudget(for: effort) }
        let answerReserve = maxTokens >= 512 ? max(256, maxTokens / 4) : max(64, maxTokens / 3)
        let ceiling = max(64, maxTokens - answerReserve)
        if let explicit = reasoningBudget(for: effort) {
            return min(explicit, ceiling)
        }
        return ceiling
    }

    /// Applies a gentle, code-safe DRY repetition floor during local reasoning
    /// turns when the user has not configured custom DRY (`dryMultiplier == 0`),
    /// preventing degenerate `<think>` loops (e.g. MiniCPM5) while keeping explicit
    /// user settings and remote providers untouched.
    nonisolated static func effectiveDryParameters(
        sampling: ChatSamplingSettings,
        thinkingActive: Bool,
        remote: Bool
    ) -> (multiplier: Double, base: Double, allowedLength: Int, penaltyLastN: Int) {
        if !remote && thinkingActive && sampling.dryMultiplier == 0 {
            return (
                multiplier: 0.8,
                base: max(1.05, sampling.dryBase),
                allowedLength: max(3, sampling.dryAllowedLength),
                penaltyLastN: max(256, sampling.dryPenaltyLastN)
            )
        }
        return (
            multiplier: sampling.dryMultiplier,
            base: sampling.dryBase,
            allowedLength: sampling.dryAllowedLength,
            penaltyLastN: max(0, sampling.dryPenaltyLastN)
        )
    }
    static var configuredAgentTurnLimit: Int {
        max(1, SettingsNumericCoercion.int(SettingsKeys.chatAgenticMaxTurns, default: ChatDefaults.agenticMaxTurns))
    }
    /// Appended to the system prompt only when tools are mounted. Kept short
    /// and imperative: small context windows are the norm here.
    nonisolated static let agentDisciplinePrompt = """
    Tool use rules:
    - If the user's message is a general question, explanation, or writing request that does not require external data or an action, answer directly in plain text without calling any tool.
    - Call a tool through the function-call channel only. Never write the call as prose or inside a code fence in your reply.
    - One tool call per turn. Wait for its result before deciding the next step.
    - If a call fails, read the error and adjust the arguments; do not repeat it unchanged.
    - Verify with a tool result before stating a fact about files, dates, or commands. If you did not run a tool, say that you did not check.
    - When the task is complete, stop and write the final answer. Do not call more tools after it.
    """

    @Published var conversations: [Conversation] = []
    @Published var projects: [ChatProject] = []
    @Published var currentID: UUID?
    @Published var generating = false
    /// Conversation currently streaming, so its live bubble only shows there.
    @Published var generatingConvID: UUID?
    @Published var compacting = false
    @Published var lastError: String?
    @Published var pendingToolPermission: PendingToolPermission?
    @Published var pendingAgentContinuation: PendingAgentContinuation?
    @Published var queuedMessage: QueuedChatMessage?
    let live = LiveStream()
    static let streamingSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest  = 600   // idle between bytes (covers a slow first token)
        cfg.timeoutIntervalForResource = 3600
        return URLSession(configuration: cfg)
    }()
    /// Context consumed by the current conversation's last exchange; drives the
    /// usage bar. Stored per chat, so switching conversations follows the value.
    var contextUsed: Int? { current?.contextUsed }

    func setContextUsed(_ value: Int?, for id: UUID) {
        guard let i = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[i].contextUsed = value
    }

    var task: Task<Void, Never>?
    var watchdog: Task<Void, Never>?
    /// Where the running reply is streamed from, so Stop can cancel it on the engine too.
    var activeStream: (port: Int, identity: String)?
    /// True while the current generation flows through a remote provider:
    /// engine-only paths (stream resume, engine stop, stall-kills-engine) stand down.
    var activeStreamRemote = false
    var lastStreamActivity = Date()
    var sawFirstToken = false
    var slotConvID: UUID?
    /// Exponential moving average of UTF-8 bytes/chars per prompt token,
    /// refined after each completion that reports server `prompt_tokens`.
    var calibratedCharsPerToken: Double = 3.6
    var storePathsShieldedFromOverwrite: Set<String> = []
    static let saveQueue = DispatchQueue(label: "com.northlatchlabs.kestrel.chat-save", qos: .utility)

    nonisolated static func estimateTokenCount(for text: String, charsPerToken: Double = 3.6) -> Int {
        guard !text.isEmpty else { return 0 }
        let ratio = min(6.0, max(1.5, charsPerToken))
        return max(1, Int((Double(text.utf8.count) / ratio).rounded(.up)))
    }

    func estimateTokenCount(for text: String) -> Int {
        Self.estimateTokenCount(for: text, charsPerToken: calibratedCharsPerToken)
    }

    func recordObservedPromptUsage(characterCount: Int, promptTokens: Int) {
        guard characterCount >= 32, promptTokens >= 8 else { return }
        let observed = Double(characterCount) / Double(promptTokens)
        guard observed.isFinite else { return }
        let updated = 0.7 * calibratedCharsPerToken + 0.3 * observed
        calibratedCharsPerToken = min(6.0, max(1.5, updated))
    }
    // Internal (not private) so the check suite can arrange a pending agent
    // run and pin the queued-steering delivery across the continuation-card
    // boundary; production code touches it exactly as before.
    var agentContext: AgentRunContext?

    var agentFlowActive: Bool {
        generating || pendingToolPermission != nil || pendingAgentContinuation != nil || agentContext != nil
    }

    /// Where the whole store lives in production. The check suite redirects
    /// every read and write through `storeDirectoryOverride` so no check can
    /// touch the operator's live history: on 2026-10-21, checks that ran
    /// ChatStore() against the real store leaked 106 fixture chats
    /// ("importado"/"Pregunta") into the live sidebar when the async save
    /// raced the suite's byte-restore.
    static var storeDirectoryOverride: URL?

    static func storeDirectory() -> URL {
        if let override = storeDirectoryOverride { return override }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Kestrel")
    }

    var fileURL: URL {
        let dir = Self.storeDirectory()
        // Census W8 ChatNative:425 — the persistence bootstrap must not be
        // silent: every conversation save lands inside this directory, so a
        // failed creation is logged here and re-checked once at launch below.
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            AppLog.app.error("could not create the chat store directory at \(dir.path): \(error.localizedDescription) — conversations will fail to save")
        }
        return dir.appendingPathComponent("conversations.json")
    }

    /// Projects live in their own file so conversations.json keeps its schema
    /// and older builds simply show the flat list.
    var projectsURL: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("projects.json")
    }

    /// The KV slot directory this store owns. Production: the engine's
    /// per-port cache. Under the check override: a directory beside the
    /// isolated store — pruneOrphanSlots deletes UUID-named files here, so a
    /// check running against a fresh store must never point at the real one
    /// (every live slot would read as an orphan and be pruned).
    static func slotCacheDirectory() -> URL {
        if let override = storeDirectoryOverride {
            let dir = override.appendingPathComponent("slots", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        }
        return ServerSettings.primarySlotCacheDir
    }

    init() {
        load()
        // Launch-time store check (census W8 ChatNative:425): a store
        // directory that cannot be created or written would fail every save
        // silently from here on, so it surfaces immediately.
        let storeDir = fileURL.deletingLastPathComponent()
        if !FileManager.default.isWritableFile(atPath: storeDir.path) {
            AppLog.app.error("chat store directory is not writable at launch: \(storeDir.path)")
            lastError = "The chat store directory is not writable (\(storeDir.path)). Conversations will not be saved until this is fixed."
        }
        Self.live = self
        // Open ready to type a new message: reuse the most recent empty
        // conversation or start a fresh one. Earlier chats stay one click away.
        if let empty = conversations.first(where: { $0.messages.isEmpty }) {
            currentID = empty.id
        } else {
            newConversation()
        }
        pruneOrphanSlots()
        // A fresh engine has empty KV slots: forget which conversation slot 0
        // held, so the next turn restores the active one's persisted cache.
        NotificationCenter.default.addObserver(forName: .engineDidStart, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.slotConvID = nil }
        }
    }

    var currentIndex: Int? { conversations.firstIndex { $0.id == currentID } }
    var current: Conversation? { currentIndex.map { conversations[$0] } }

    func newConversation(in projectID: UUID? = nil) {
        // Reuse an existing empty conversation in the same scope instead of
        // piling up blanks when the button is clicked repeatedly.
        if let empty = conversations.first(where: { $0.messages.isEmpty && $0.projectID == projectID }) {
            currentID = empty.id
            lastError = nil
            return
        }
        let c = Conversation(title: "", projectID: projectID)
        conversations.insert(c, at: 0)
        currentID = c.id
        lastError = nil
    }

    func delete(_ c: Conversation) {
        if generating && c.id == currentID { stop() }
        if pendingToolPermission?.conversationID == c.id {
            pendingToolPermission = nil
            agentContext = nil
            task?.cancel()
        }
        if pendingAgentContinuation?.conversationID == c.id {
            pendingAgentContinuation = nil
            agentContext = nil
        }
        if queuedMessage?.conversationID == c.id { queuedMessage = nil }
        conversations.removeAll { $0.id == c.id }
        if currentID == c.id { currentID = conversations.first?.id }
        if conversations.isEmpty { newConversation() }
        // Drop its persisted KV slot file too, and forget it if it was loaded.
        // Census W8 ChatNative:486 — a slot file that outlives its conversation
        // would be restored into another conversation's context on a later
        // turn, so a failed delete is logged, never swallowed.
        do {
            try FileManager.default.removeItem(
                at: Self.slotCacheDirectory().appendingPathComponent(Self.slotFile(c.id)))
        } catch {
            AppLog.chat.warning("failed to delete KV slot file \(Self.slotFile(c.id)): \(error.localizedDescription) — the stale slot could be restored into the wrong conversation")
        }
        if slotConvID == c.id { slotConvID = nil }
        save()
    }

    /// The live store, so the settings window (which has no access to the chat
    /// window's instance) can reach it.
    private(set) static weak var live: ChatStore?

    /// Erases the stored conversations without a store: the settings window can
    /// outlive the chat window, and then nothing holds them in memory.
    static func eraseStoredConversations() {
        let dir = Self.storeDirectory()
        // Census W8 ChatNative:501 — a store file the wipe failed to delete is
        // logged, not swallowed: a surviving conversations.json resurrects the
        // erased history on the next launch.
        do {
            try FileManager.default.removeItem(at: dir.appendingPathComponent("conversations.json"))
        } catch {
            AppLog.app.error("failed to delete conversations.json during erase: \(error.localizedDescription) — the store file survives the wipe")
        }
        let slots = Self.slotCacheDirectory()
        // Census W8 ChatNative:503 — an unscannable slot directory leaves stale
        // slots behind; the erase must say so instead of ending silently.
        guard let files = try? FileManager.default.contentsOfDirectory(at: slots,
                                                                      includingPropertiesForKeys: nil)
        else {
            AppLog.chat.warning("could not scan \(slots.path) for KV slot files — the erase leaves stale slots behind that could be restored into the wrong conversation")
            return
        }
        for f in files where f.pathExtension == "bin"
            && UUID(uuidString: f.deletingPathExtension().lastPathComponent) != nil {
            // Census W8 ChatNative:508 — a slot file that survives its erase
            // could be restored into the wrong conversation; log the failure.
            do {
                try FileManager.default.removeItem(at: f)
            } catch {
                AppLog.chat.warning("failed to delete KV slot file \(f.lastPathComponent): \(error.localizedDescription) — the stale slot survives the erase")
            }
        }
    }

    /// Drops every conversation (projects and their prompts stay). Their
    /// persisted KV slots go with them, or they would outlive their chat.
    func deleteAll() {
        if generating { stop() }
        pendingToolPermission = nil
        pendingAgentContinuation = nil
        agentContext = nil
        queuedMessage = nil
        task?.cancel()
        for c in conversations {
            // Census W8 ChatNative:522 — a slot file that survives its
            // conversation wipe could be restored into the wrong conversation
            // after the reset; log the failure instead of swallowing it.
            do {
                try FileManager.default.removeItem(
                    at: Self.slotCacheDirectory().appendingPathComponent(Self.slotFile(c.id)))
            } catch {
                AppLog.chat.warning("failed to delete KV slot file \(Self.slotFile(c.id)): \(error.localizedDescription) — the stale slot survives the reset")
            }
        }
        conversations.removeAll()
        slotConvID = nil
        currentID = nil
        newConversation()
        save()
    }

    func rename(_ c: Conversation, to title: String) {
        guard let i = conversations.firstIndex(where: { $0.id == c.id }) else { return }
        conversations[i].title = title.trimmingCharacters(in: .whitespaces)
        save()
    }

    func togglePin(_ c: Conversation) {
        guard let i = conversations.firstIndex(where: { $0.id == c.id }) else { return }
        conversations[i].pinned = !(conversations[i].pinned ?? false)
        save()
    }

    func displayTitle(_ c: Conversation) -> String {
        if !c.title.isEmpty { return c.title }
        if let first = c.messages.first(where: { $0.role == "user" }) {
            let smart = Self.smartTitle(from: first.content)
            if !smart.isEmpty { return smart }
            if let name = first.attachments?.first?.name { return name }
        }
        return "…"
    }

    /// Sidebar title derived from a message: first meaningful line, markdown
    /// markers stripped, cut at a word boundary instead of mid-word.
    nonisolated static func smartTitle(from text: String, limit: Int = 48) -> String {
        let line = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        var clean = line.drop { "#>-*• \t".contains($0) }
            .replacingOccurrences(of: "`", with: "")
        clean = clean.trimmingCharacters(in: .whitespaces)
        guard clean.count > limit else { return clean }
        let cut = String(clean.prefix(limit))
        let word = cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? cut
        return (word.count >= limit / 2 ? word : cut) + "…"
    }


    /// Splits an inline LFM thought channel out of streamed content:
    /// `<|channel>thought\n…<channel|>rest` → (`…`, `rest`). Runs when the
    /// engine serves reasoning inline (--reasoning-format none) and leaves
    /// the family's channel syntax inside `content`. A missing closing
    /// marker (truncated stream) still captures the thought; text without
    /// the channel syntax returns unchanged. Static and pure so the check
    /// suite can pin every shape.
    nonisolated static func splitInlineChannelThought(_ text: String)
        -> (reasoning: String, visible: String) {
        guard let open = text.range(of: "<|channel>thought") else { return ("", text) }
        var thought = String(text[open.upperBound...])
            .drop { $0 == "\n" || $0 == "\r" }
        // Never lose model text: anything before the channel stays visible.
        var visible = String(text[..<open.lowerBound])
        if let close = thought.range(of: "<channel|>") {
            visible += String(thought[close.upperBound...])
            thought = thought[..<close.lowerBound]
        }
        return (String(thought).trimmingCharacters(in: .whitespacesAndNewlines),
                visible)
    }
    // MARK: projects

    func project(id: UUID?) -> ChatProject? {
        guard let id else { return nil }
        return projects.first { $0.id == id }
    }

    @discardableResult
    func newProject(name: String) -> ChatProject {
        let p = ChatProject(name: name.trimmingCharacters(in: .whitespaces))
        projects.insert(p, at: 0)
        save()
        return p
    }

    func renameProject(_ p: ChatProject, to name: String) {
        guard let i = projects.firstIndex(where: { $0.id == p.id }) else { return }
        projects[i].name = name.trimmingCharacters(in: .whitespaces)
        save()
    }

    func togglePinProject(_ p: ChatProject) {
        guard let i = projects.firstIndex(where: { $0.id == p.id }) else { return }
        projects[i].pinned = !(projects[i].pinned ?? false)
        save()
    }

    func setProjectCollapsed(_ p: ChatProject, _ collapsed: Bool) {
        guard let i = projects.firstIndex(where: { $0.id == p.id }) else { return }
        projects[i].collapsed = collapsed
        save()
    }

    func setProjectPrompt(_ p: ChatProject, _ prompt: String) {
        guard let i = projects.firstIndex(where: { $0.id == p.id }) else { return }
        projects[i].systemPrompt = prompt
        save()
    }

    /// Removes the folder; its conversations survive as ungrouped.
    func deleteProject(_ p: ChatProject) {
        for i in conversations.indices where conversations[i].projectID == p.id {
            conversations[i].projectID = nil
        }
        projects.removeAll { $0.id == p.id }
        save()
    }

    func move(_ c: Conversation, toProject projectID: UUID?) {
        guard let i = conversations.firstIndex(where: { $0.id == c.id }) else { return }
        conversations[i].projectID = projectID
        save()
    }

    func setConversationPrompt(_ c: Conversation, _ prompt: String) {
        guard let i = conversations.firstIndex(where: { $0.id == c.id }) else { return }
        conversations[i].systemPrompt = prompt.isEmpty ? nil : prompt
        save()
    }

    func setConversationWorkingDirectory(_ c: Conversation, _ path: String?) {
        guard let i = conversations.firstIndex(where: { $0.id == c.id }) else { return }
        conversations[i].workingDirectory = (path?.isEmpty ?? true) ? nil : path
        save()
    }

    /// Folder picker for a project, so the menu entry is one line at each call site.
    func pickProjectWorkingDirectory(_ p: ChatProject) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let path = panel.url?.path {
            setProjectWorkingDirectory(p, path)
        }
    }

    func setProjectWorkingDirectory(_ p: ChatProject, _ path: String?) {
        guard let i = projects.firstIndex(where: { $0.id == p.id }) else { return }
        projects[i].workingDirectory = (path?.isEmpty ?? true) ? nil : path
        save()
    }

    /// System prompt actually sent: the chat's own, else its project's, else
    /// the global one. First non-empty wins.
    func effectiveSystemPrompt(global: String) -> String {
        guard let c = current else { return global }
        return Self.resolvePrompt(chat: c.systemPrompt,
                                  project: project(id: c.projectID)?.systemPrompt,
                                  global: global)
    }

    /// Working directory sent with tool calls: the chat's own, else its project's.
    func effectiveWorkingDirectory(for id: UUID?) -> String? {
        guard let c = conversations.first(where: { $0.id == (id ?? current?.id) }) else { return nil }
        func meaningful(_ s: String?) -> String? {
            guard let s, !s.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return s
        }
        return meaningful(c.workingDirectory) ?? meaningful(project(id: c.projectID)?.workingDirectory)
    }

    nonisolated static func resolvePrompt(chat: String?, project: String?, global: String) -> String {
        func meaningful(_ s: String?) -> String? {
            guard let s, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return s
        }
        return meaningful(chat) ?? meaningful(project) ?? global
    }

}
