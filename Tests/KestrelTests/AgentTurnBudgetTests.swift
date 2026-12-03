// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
@testable import KestrelCore

/// Turn-budget exhaustion must read as a recoverable pause, not as the model
/// going silent mid-mission: the transcript notice names the configured
/// budget and the one-tap continue action in English, and the parked
/// continuation carries the real limit so the card never claims a hardcoded
/// turn count the operator isn't running.
final class AgentTurnBudgetTests: CheckCase {
    func testExhaustionNoticeNamesLimitAndContinueAction() {
        for limit in [1, 7, 10, 64] {
            let notice = ChatStore.turnBudgetExhaustedNotice(limit: limit)
            XCTAssertTrue(notice.contains("\(limit)"), "the notice must name the configured limit \(limit)")
            XCTAssertTrue(notice.contains("\"Continue\""), "the notice must name the one-tap continue action")
            XCTAssertTrue(notice.contains("Mission paused"), "the pause phrase must be present")
            XCTAssertFalse(notice.contains(" / "), "no bilingual pair marker in: \(notice)")
            for accent in "áéíóúñ¿¡«»" {
                XCTAssertFalse(notice.contains(accent), "no Spanish text in: \(notice)")
            }
        }
    }

    func testExhaustionNoticeNamesAFreshBudgetAndKeptTranscript() {
        let notice = ChatStore.turnBudgetExhaustedNotice(limit: 7)
        XCTAssertTrue(notice.contains("fresh budget"))
        XCTAssertTrue(notice.contains("transcript intact"))
    }

    func testPauseNoticeMatchesCurrentAndLegacyFormats() {
        let current = ChatMessage(role: "assistant", content: ChatStore.turnBudgetExhaustedNotice(limit: 10))
        let legacy = ChatMessage(role: "assistant", content: "Legacy prefix / Mission paused: the agent used up its 10 tool-turn budget.")
        let regular = ChatMessage(role: "assistant", content: "Here is your answer.")
        XCTAssertTrue(ChatStore.isAgentPauseNotice(current))
        XCTAssertTrue(ChatStore.isAgentPauseNotice(legacy))
        XCTAssertFalse(ChatStore.isAgentPauseNotice(regular))
    }

    func testPendingContinuationCarriesTheRealTurnLimit() {
        let pending = PendingAgentContinuation(conversationID: UUID(), turnsUsed: 7,
                                               turnLimit: 7, toolsExecuted: 3)
        XCTAssertEqual(pending.turnLimit, 7)
        XCTAssertEqual(pending.turnsUsed, 7)
        XCTAssertEqual(pending.toolsExecuted, 3)
    }
}

// MARK: - Generated registration (port from XCTest)
extension AgentTurnBudgetTests {
    @MainActor static let __checkSet = CheckSet(
        suite: "AgentTurnBudgetTests",
        instance: { AgentTurnBudgetTests() },
        checks: [
            .init(name: "testExhaustionNoticeNamesLimitAndContinueAction") { $0.testExhaustionNoticeNamesLimitAndContinueAction() },
            .init(name: "testExhaustionNoticeNamesAFreshBudgetAndKeptTranscript") { $0.testExhaustionNoticeNamesAFreshBudgetAndKeptTranscript() },
            .init(name: "testPauseNoticeMatchesCurrentAndLegacyFormats") { $0.testPauseNoticeMatchesCurrentAndLegacyFormats() },
            .init(name: "testPendingContinuationCarriesTheRealTurnLimit") { $0.testPendingContinuationCarriesTheRealTurnLimit() },
        ])
}
