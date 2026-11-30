// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Runs a Merlin agent loop (and M5 completion verification) against any
/// configured remote `InferenceRoute` (OpenAI-compatible or Anthropic
/// Messages API) via `RouteWire`.
///
/// Reuses `LlamaServerActor`'s tool-call parsers and failure recovery so all
/// provider dialects share the same strict ten-tool contract and transcript
/// feedback loop. Scriptable through `mockResponses` in tests without sockets.
final class RouteMerlinActor: MerlinActorWithFeedback, MerlinVerifier.Client, @unchecked Sendable {
    let route: InferenceRoute
    let apiKey: String?
    let profile: MerlinModelProfile
    let requestedMaxTokens: Int
    let temperature: Double
    private let session: MerlinActorSession

    var maxTokens: Int {
        max(profile.minCompletionTokens + MerlinModelProfile.actionHeadroom, requestedMaxTokens)
    }

    init(route: InferenceRoute,
         apiKey: String?,
         profile: MerlinModelProfile? = nil,
         maxTokens: Int = 2048,
         temperature: Double = 0,
         mockResponses: [LlamaServerActor.MockResponse]? = nil) throws {
        guard route.isConfigured, route.normalizedURL != nil else {
            throw LlamaServerActor.ProfileError("inference route '\(route.name)' is not configured")
        }
        let resolvedProfile = profile ?? MerlinProfileStore().profile(for: route.modelID)
        let floor = resolvedProfile.minCompletionTokens + MerlinModelProfile.actionHeadroom
        guard maxTokens >= floor else {
            throw LlamaServerActor.ProfileError(
                "profile '\(resolvedProfile.family)' requires max_tokens >= \(floor); configured \(maxTokens)"
            )
        }
        self.route = route
        self.apiKey = apiKey
        self.profile = resolvedProfile
        self.requestedMaxTokens = maxTokens
        self.temperature = temperature
        self.session = MerlinActorSession(apiKey: apiKey, scriptedResponses: mockResponses)
    }

    func toolCalls(prompt: String, turn: Int) async throws -> [MerlinToolCall] {
        session.upsertSystemMessage(prompt)
        session.append(["role": "user", "content": "Begin turn \(turn). Use the tool contract above."])

        let body: [String: Any] = [
            "model": route.modelID,
            "messages": session.currentMessages,
            "max_tokens": maxTokens,
            "temperature": temperature,
            "tools": MerlinToolSchema.openAIToolsPayload(),
            "tool_choice": "required",
        ]
        let wire = RouteWire.wire(body: body, port: 0, route: route,
                                  localAPIKey: nil, remoteAPIKey: apiKey)
        var wireBody = wire.body
        wireBody["stream"] = false
        if route.dialect == .anthropic {
            wireBody["tool_choice"] = ["type": "any"]
        }

        let rawObject = try await session.transmit(wireBody, to: wire.url,
                                                   rung: "route.\(route.dialect.rawValue)",
                                                   extraHeaders: wire.headers)
        let normalized = Self.normalizeResponse(rawObject, dialect: route.dialect)
        do {
            return try LlamaServerActor.parseNativeTools(normalized)
        } catch let nativeError as LlamaServerActor.ActorError {
            if let rescued = try? LlamaServerActor.parseRescue(normalized), !rescued.isEmpty {
                return rescued
            }
            throw nativeError
        }
    }

    func receive(feedback: MerlinTurnFeedback) async {
        let toolCallsWire: [[String: Any]] = feedback.outcomes.enumerated().map { index, outcome in
            [
                "id": "call_\(feedback.turn)_\(index)",
                "type": "function",
                "function": [
                    "name": outcome.call.name,
                    "arguments": outcome.call.argumentsJSON,
                ],
            ]
        }
        session.appendAssistantWithToolCalls(content: "", toolCalls: toolCallsWire)
        for (index, outcome) in feedback.outcomes.enumerated() {
            session.append([
                "role": "tool",
                "tool_call_id": "call_\(feedback.turn)_\(index)",
                "content": outcome.resultText,
                "name": outcome.call.name,
            ])
        }
        for instruction in feedback.stopAuthorityInstructions {
            session.append(["role": "user", "content": "RUNTIME: \(instruction)"])
        }
    }

    func receiveActorFailure(_ feedback: MerlinActorFailureFeedback) async {
        if let excerpt = feedback.responseExcerpt, !excerpt.isEmpty {
            session.append(["role": "assistant", "content": excerpt])
        }
        session.append(["role": "user", "content": "RUNTIME: \(feedback.instruction)"])
    }

    func verify(prompt: String) async throws -> MerlinVerifier.Answer {
        let body: [String: Any] = [
            "model": route.modelID,
            "messages": [
                ["role": "system",
                 "content": "You are a strict completion verifier. Answer with YES or NO first, then at most one sentence naming a concrete gap when the answer is NO."],
                ["role": "user", "content": prompt],
            ],
            "max_tokens": 256,
            "temperature": 0.0,
        ]
        let wire = RouteWire.wire(body: body, port: 0, route: route,
                                  localAPIKey: nil, remoteAPIKey: apiKey)
        var wireBody = wire.body
        wireBody["stream"] = false
        let raw = try await session.transmit(wireBody, to: wire.url,
                                             rung: "verifier.\(route.dialect.rawValue)",
                                             extraHeaders: wire.headers)
        let normalized = Self.normalizeResponse(raw, dialect: route.dialect)
        guard let choices = normalized["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw LlamaVerifierClient.ClientError(
                description: "remote verifier endpoint returned an unreadable response body"
            )
        }
        return MerlinVerifier.Answer(content)
    }

    /// Normalizes an Anthropic Messages response (`content: [...]`) into the
    /// OpenAI `choices[0].message` shape so shared parsers work uniformly.
    static func normalizeResponse(_ object: [String: Any], dialect: InferenceDialect) -> [String: Any] {
        guard dialect == .anthropic else { return object }
        guard let blocks = object["content"] as? [[String: Any]] else { return object }
        var textParts: [String] = []
        var toolCalls: [[String: Any]] = []
        for (idx, block) in blocks.enumerated() {
            let kind = block["type"] as? String
            if kind == "text", let text = block["text"] as? String, !text.isEmpty {
                textParts.append(text)
            } else if kind == "tool_use", let name = block["name"] as? String {
                let input = (block["input"] as? [String: Any]) ?? [:]
                let argsData = (try? JSONSerialization.data(withJSONObject: input)) ?? Data("{}".utf8)
                let argsJSON = String(decoding: argsData, as: UTF8.self)
                toolCalls.append([
                    "id": (block["id"] as? String) ?? "call_\(idx)",
                    "type": "function",
                    "function": [
                        "name": name,
                        "arguments": argsJSON,
                    ],
                ])
            }
        }
        var message: [String: Any] = ["content": textParts.joined(separator: "\n")]
        if !toolCalls.isEmpty { message["tool_calls"] = toolCalls }
        let finish = (object["stop_reason"] as? String) ?? "stop"
        return [
            "choices": [
                [
                    "message": message,
                    "finish_reason": finish,
                ],
            ],
        ]
    }
}
