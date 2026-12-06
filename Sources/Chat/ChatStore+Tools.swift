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
    func beginToolPermissions(conversation id: UUID, context: AgentRunContext) {
        guard context.remainingTurns > 0 else {
            agentContext = context
            pauseForTurnExhaustion(
                conversation: id,
                turnsUsed: Self.configuredAgentTurnLimit - max(0, context.remainingTurns))
            return
        }
        agentContext = context
        advanceToolPermissions(conversation: id)
    }

    func advanceToolPermissions(conversation id: UUID) {
        if queuedMessage?.conversationID == id, let context = agentContext {
            interruptPendingToolCalls(conversation: id)
            deliverQueuedMessage(conversation: id, context: context)
            return
        }
        guard let conversationIndex = conversations.firstIndex(where: { $0.id == id }),
              let messageIndex = conversations[conversationIndex].messages.lastIndex(where: {
                  $0.role == "assistant" && !($0.toolCalls ?? []).isEmpty
              }) else {
            agentContext = nil
            return
        }
        let message = conversations[conversationIndex].messages[messageIndex]
        if let call = message.toolCalls?.first(where: { $0.state == .pending }) {
            let info = agentContext?.tools.first(where: { $0.name == call.name })
            let request = PendingToolPermission(
                conversationID: id, messageID: message.id, callID: call.id,
                // Census W5-4: the run's port rides on the request. The
                // degenerate no-context case cannot execute a tool anyway
                // (the execute path guards on agentContext); the fallback
                // only keeps the deny path honest.
                port: agentContext?.port ?? ServerSettings.fromDefaults().port,
                name: call.name, displayName: info?.displayName ?? call.name,
                arguments: call.arguments, writesData: info?.writesData ?? true,
                serverID: info?.mcpServerID,
                serverName: info?.mcpServerID.flatMap { serverID in
                    MCPServerStore.load().first(where: { $0.id == serverID })?.name
                })
            pendingToolPermission = request
            updateToolCall(request, state: .awaitingPermission)
            if ChatToolsService.isAlwaysAllowed(call.name) || call.name == ChatToolsService.datetimeToolName {
                respondToToolPermission(.once)
            }
            return
        }

        guard var context = agentContext else { return }
        context.remainingTurns -= 1
        agentContext = context
        guard context.remainingTurns > 0 else {
            pauseForTurnExhaustion(conversation: id, turnsUsed: Self.configuredAgentTurnLimit)
            return
        }
        stream(into: conversationIndex, port: context.port, temperature: context.temperature,
               maxTokens: context.maxTokens, system: context.system, thinking: context.thinking,
               sampling: context.sampling, modalities: context.modalities, agentRun: context)
    }

    func queueMessage(text: String, attachments: [ChatAttachment], images: [String]) {
        guard let conversationID = currentID,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !attachments.isEmpty || !images.isEmpty else { return }
        queuedMessage = QueuedChatMessage(conversationID: conversationID, text: text,
                                          attachments: attachments, imageURIs: images)
        if !generating, pendingToolPermission?.conversationID == conversationID,
           let context = agentContext {
            interruptPendingToolCalls(conversation: conversationID)
            deliverQueuedMessage(conversation: conversationID, context: context)
        }
    }

    func cancelQueuedMessage() {
        queuedMessage = nil
    }

    func interruptPendingToolCalls(conversation id: UUID) {
        pendingToolPermission = nil
        guard let i = conversations.firstIndex(where: { $0.id == id }),
              let j = conversations[i].messages.lastIndex(where: {
                  $0.role == "assistant" && !($0.toolCalls ?? []).isEmpty
              }) else { return }
        let interruption = "Tool execution was interrupted by a new user message."
        var resultMessages: [ChatMessage] = []
        for index in conversations[i].messages[j].toolCalls?.indices ?? 0..<0 {
            guard conversations[i].messages[j].toolCalls?[index].state == .pending
                    || conversations[i].messages[j].toolCalls?[index].state == .awaitingPermission else { continue }
            conversations[i].messages[j].toolCalls?[index].state = .denied
            conversations[i].messages[j].toolCalls?[index].result = interruption
            conversations[i].messages[j].toolCalls?[index].finishedAt = Date()
            if let call = conversations[i].messages[j].toolCalls?[index] {
                resultMessages.append(ChatMessage(role: "tool", content: interruption,
                                                  toolCallID: call.serverID ?? call.id.uuidString))
            }
        }
        conversations[i].messages.append(contentsOf: resultMessages)
        save()
    }

    func deliverQueuedMessage(conversation id: UUID, context: AgentRunContext) {
        guard let queued = queuedMessage, queued.conversationID == id,
              let i = conversations.firstIndex(where: { $0.id == id }) else { return }
        queuedMessage = nil
        pendingToolPermission = nil
        pendingAgentContinuation = nil
        agentContext = nil
        conversations[i].messages.append(ChatMessage(
            role: "user", content: queued.text,
            attachments: queued.attachments.isEmpty ? nil : queued.attachments,
            imageURIs: queued.imageURIs.isEmpty ? nil : queued.imageURIs))
        stream(into: i, port: context.port, temperature: context.temperature,
               maxTokens: context.maxTokens, system: context.system, thinking: context.thinking,
               sampling: context.sampling, modalities: context.modalities)
    }

    func respondToAgentContinuation(_ shouldContinue: Bool) {
        guard let pending = pendingAgentContinuation else { return }
        pendingAgentContinuation = nil
        lastError = nil
        guard shouldContinue, var context = agentContext,
              let conversationIndex = conversations.firstIndex(where: { $0.id == pending.conversationID }) else {
            // Declining ends the agent run here. A steering message queued
            // while the continuation card waited must not be orphaned by
            // that: the next manual send() clears queuedMessage — the exact
            // silent drop the turn-end delivery exists to prevent — so it
            // starts its own turn now with this run's parameters, the same
            // delivery the engine stop path performs. With nothing queued (or
            // no conversation left to deliver into) this reduces to the old
            // behavior: clear the context and stop.
            if let context = agentContext,
               conversations.contains(where: { $0.id == pending.conversationID }) {
                deliverQueuedMessage(conversation: pending.conversationID, context: context)
            } else {
                agentContext = nil
            }
            return
        }
        context.remainingTurns = Self.configuredAgentTurnLimit
        agentContext = context
        stream(into: conversationIndex, port: context.port, temperature: context.temperature,
               maxTokens: context.maxTokens, system: context.system, thinking: context.thinking,
               sampling: context.sampling, modalities: context.modalities,
               continuationInstruction: "Continue the task from the tool results above. If you already have enough information, provide your final answer now.",
               agentRun: context)
    }

    func respondToToolPermission(_ decision: ToolPermissionDecision) {
        guard let request = pendingToolPermission else { return }
        pendingToolPermission = nil
        if decision == .deny {
            let result = "Tool execution was denied by the user."
            completeToolCall(request, result: result, state: .denied)
            advanceToolPermissions(conversation: request.conversationID)
            return
        }
        if decision == .always {
            ChatToolsService.allowAlways(request.name)
        } else if decision == .alwaysServer, let serverID = request.serverID,
                  let context = agentContext {
            // Snapshot of the server's CURRENT tools only (KES-05): tools it
            // registers later still prompt, and allowAlways itself refuses
            // the shell, so a server-wide grant can never whitewash exec.
            for tool in context.tools where tool.mcpServerID == serverID {
                ChatToolsService.allowAlways(tool.name)
            }
        }
        updateToolCall(request, state: .running, startedAt: Date())
        task = Task { [weak self] in
            do {
                let arguments = try ChatToolsService.parseArguments(request.arguments)
                guard let context = self?.agentContext else { return }
                let result: ToolExecutionResult
                if let tool = context.tools.first(where: { $0.name == request.name }),
                   let serverID = tool.mcpServerID, let remoteName = tool.remoteName {
                    result = try await KestrelMCPService.shared.call(
                        serverID: serverID, name: remoteName, arguments: arguments)
                } else if request.name == JavaScriptSandboxService.toolName {
                    result = await JavaScriptSandboxService.execute(arguments: arguments)
                } else if request.name == ChatToolsService.datetimeToolName {
                    result = ChatToolsService.executeDatetime(arguments: arguments)
                } else if request.name == ChatToolsService.webSearchToolName {
                    result = await ChatToolsService.executeWebSearch(arguments: arguments)
                } else if request.name == ChatToolsService.webFetchToolName {
                    result = await ChatToolsService.executeWebFetch(arguments: arguments)
                } else if ChatMemoryService.toolNames.contains(request.name) {
                    result = await MainActor.run {
                        self?.runMemoryTool(request.name, arguments: arguments)
                            ?? ToolExecutionResult(content: "No open conversation.", isError: true)
                    }
                } else if request.name == "exec_shell_command" {
                    result = try await ChatToolsService.executeStreaming(
                        name: request.name, arguments: arguments, port: context.port,
                        workingDirectory: context.workingDirectory
                    ) { [weak self] partial in
                        // Immutable local: the weak capture is mutable storage,
                        // which a nested @Sendable closure may not reference.
                        let inner = self
                        await MainActor.run { inner?.updateToolCallResult(request, result: partial) }
                    }
                } else {
                    result = try await ChatToolsService.execute(
                        name: request.name, arguments: arguments, port: context.port,
                        workingDirectory: context.workingDirectory,
                        writesData: request.writesData)
                }
                guard !Task.isCancelled else { return }
                self?.completeToolCall(request, result: result.content,
                                       state: result.isError ? .failed : .completed)
                self?.advanceToolPermissions(conversation: request.conversationID)
            } catch {
                guard !Task.isCancelled else { return }
                let errorText: String
                if case ChatToolsError.invalidResponse = error {
                    errorText = "Tool call arguments could not be parsed as JSON (likely truncated by Max Tokens or unescaped characters). Retry with concise valid JSON arguments, or raise Max Tokens in Chat Settings."
                } else {
                    errorText = error.localizedDescription
                }
                self?.completeToolCall(request, result: errorText, state: .failed)
                self?.advanceToolPermissions(conversation: request.conversationID)
            }
        }
    }

    func updateToolCall(_ request: PendingToolPermission, state: ChatToolCallState,
                                startedAt: Date? = nil) {
        guard let i = conversations.firstIndex(where: { $0.id == request.conversationID }),
              let j = conversations[i].messages.firstIndex(where: { $0.id == request.messageID }),
              let k = conversations[i].messages[j].toolCalls?.firstIndex(where: { $0.id == request.callID })
        else { return }
        conversations[i].messages[j].toolCalls?[k].state = state
        if let startedAt { conversations[i].messages[j].toolCalls?[k].startedAt = startedAt }
        save()
    }

    func completeToolCall(_ request: PendingToolPermission, result: String,
                                  state: ChatToolCallState) {
        guard let i = conversations.firstIndex(where: { $0.id == request.conversationID }),
              let j = conversations[i].messages.firstIndex(where: { $0.id == request.messageID }),
              let k = conversations[i].messages[j].toolCalls?.firstIndex(where: { $0.id == request.callID })
        else { return }
        conversations[i].messages[j].toolCalls?[k].state = state
        conversations[i].messages[j].toolCalls?[k].result = result
        conversations[i].messages[j].toolCalls?[k].finishedAt = Date()
        let serverID = conversations[i].messages[j].toolCalls?[k].serverID ?? request.callID.uuidString
        // Cap what re-enters the context: a giant dump starves small models
        // and eats the KV budget the rest of the run still needs. The cap
        // scales with the window's remaining headroom, not a fixed number —
        // and the window is the one the request's own engine serves
        // (census W5-4), not a defaults-port guess.
        let contextResult = Self.toolResultContext(
            result, port: request.port,
            usedTokens: conversations[i].contextUsed ?? 0)
        conversations[i].messages.append(ChatMessage(role: "tool", content: contextResult, toolCallID: serverID))
        conversations[i].updated = Date()
        save()
    }

    /// The tool-result text that re-enters the conversation: the result
    /// clamped to the window's remaining headroom, where the window is the
    /// one published by the engine the request's own run targets (census
    /// W5-4 — the old code probed ServerSettings.fromDefaults().port, so an
    /// engine serving on a non-default port was capped against the wrong
    /// window). Static and pure so LiveWindowTruthTests can pin the
    /// threading (testToolResultCapFollowsTheConversationsPortNotTheDefaultsPort).
    nonisolated static func toolResultContext(_ result: String, port: Int,
                                              usedTokens: Int) -> String {
        let window = ServerSettings.liveResolvedCtx(port: port)
        return ChatToolsService.clampedToolResult(
            result, cap: ChatToolsService.dynamicToolResultCap(windowTokens: window,
                                                               usedTokens: usedTokens))
    }

    func updateToolCallResult(_ request: PendingToolPermission, result: String) {
        guard let i = conversations.firstIndex(where: { $0.id == request.conversationID }),
              let j = conversations[i].messages.firstIndex(where: { $0.id == request.messageID }),
              let k = conversations[i].messages[j].toolCalls?.firstIndex(where: { $0.id == request.callID })
        else { return }
        conversations[i].messages[j].toolCalls?[k].result = result
    }



    func runMemoryTool(_ name: String, arguments: [String: Any]) -> ToolExecutionResult {
        guard ChatMemoryService.isEnabled else {
            return ToolExecutionResult(content: "Conversation memory tools are turned off.", isError: true)
        }
        guard let i = currentIndex else {
            return ToolExecutionResult(content: "No open conversation.", isError: true)
        }
        switch name {
        case ChatMemoryService.listName:   return memoryList(i)
        case ChatMemoryService.archiveName: return memoryArchive(i, arguments: arguments)
        case ChatMemoryService.recallName:  return memoryRecall(i, arguments: arguments)
        default:
            return ToolExecutionResult(content: "Unknown memory tool.", isError: true)
        }
    }

    private func memoryList(_ i: Int) -> ToolExecutionResult {
        let c = conversations[i]
        let skipped = ChatMemoryService.archivedIndices(c.archived)
        var lines: [String] = []
        if let covered = c.summarizedCount, covered > 0 {
            lines.append("0-\(covered - 1): already summarized, cannot be archived")
        }
        for (index, m) in c.messages.enumerated() where index >= (c.summarizedCount ?? 0) {
            let text = m.role == "assistant" ? m.parts.body : m.wireContent
            let state = skipped.contains(index) ? " [archived]" : ""
            lines.append("\(index) \(m.role)\(state): \(ChatMemoryService.preview(text))")
        }
        if let blocks = c.archived, !blocks.isEmpty {
            lines.append("")
            lines.append("Archived ranges:")
            for b in blocks { lines.append("  \(b.from)-\(b.to - 1): \(b.note)") }
        }
        return ToolExecutionResult(content: lines.joined(separator: "\n"), isError: false)
    }

    private func memoryArchive(_ i: Int, arguments: [String: Any]) -> ToolExecutionResult {
        guard let from = (arguments["from_index"] as? NSNumber)?.intValue,
              let to = (arguments["to_index"] as? NSNumber)?.intValue else {
            return ToolExecutionResult(content: "from_index and to_index are required.", isError: true)
        }
        let note = (arguments["note"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let range = ChatMemoryService.validate(from: from, to: to,
                                                     messageCount: conversations[i].messages.count,
                                                     summarized: conversations[i].summarizedCount ?? 0) else {
            return ToolExecutionResult(
                content: "That range cannot be archived: it must be inside the conversation and leave the last exchange in place.",
                isError: true)
        }
        var blocks = conversations[i].archived ?? []
        blocks.append(ArchivedBlock(from: range.from, to: range.to,
                                    note: note.isEmpty ? "archived" : note))
        conversations[i].archived = blocks
        conversations[i].updated = Date()
        save()
        AppLog.chat.info("archived messages \(range.from)..<\(range.to)")
        // The turns leave the context here, so this is the one moment an external index can
        // still see them without reading the transcript file.
        MemoryArchiveHook.send(
            conversationID: conversations[i].id.uuidString,
            title: conversations[i].title,
            from: range.from, to: range.to,
            note: note.isEmpty ? "archived" : note,
            messages: conversations[i].messages[range.from..<range.to].enumerated().map {
                (index: range.from + $0.offset,
                 role: $0.element.role,
                 content: $0.element.role == "assistant" ? $0.element.parts.body : $0.element.wireContent)
            })
        let freed = conversations[i].messages[range.from..<range.to]
            .reduce(0) { $0 + $1.estimatedTokens }
        return ToolExecutionResult(
            content: "Archived turns \(range.from)-\(range.to - 1), about \(freed) tokens freed. Use memory_recall to bring them back.",
            isError: false)
    }

    private func memoryRecall(_ i: Int, arguments: [String: Any]) -> ToolExecutionResult {
        guard let query = (arguments["query"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty else {
            return ToolExecutionResult(content: "query is required.", isError: true)
        }
        let limit = Self.recallResultLimit(arguments: arguments)
        let c = conversations[i]
        guard let blocks = c.archived, !blocks.isEmpty else {
            return ToolExecutionResult(content: "Nothing has been archived in this conversation.",
                                       isError: false)
        }
        var texts: [Int: String] = [:]
        for index in ChatMemoryService.archivedIndices(blocks) where index < c.messages.count {
            let m = c.messages[index]
            texts[index] = m.role == "assistant" ? m.parts.body : m.wireContent
        }
        let hits = ChatMemoryService.matches(query: query, in: blocks, texts: texts, limit: limit)
        guard !hits.isEmpty else {
            return ToolExecutionResult(content: "No archived turn matches \"\(query)\".", isError: false)
        }
        var out = ""
        for index in hits {
            let line = "[\(index)] \(c.messages[index].role): \(texts[index] ?? "")\n\n"
            if out.count + line.count > ChatMemoryService.recallCharacterCap() { break }
            out += line
        }
        return ToolExecutionResult(content: out, isError: false)
    }
}
