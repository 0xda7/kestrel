// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
@testable import KestrelCore

/// The context-overflow wedge class of 2026-10-19: a 64K engine, a turn that
/// reserved more response tokens than the window had room for, a summarize
/// request that could no longer fit, and a conversation that could never
/// recover. These checks pin the three guards that kill it.
final class CompactionWindowTests: CheckCase {
    private func msg(_ role: String, _ text: String) -> ChatMessage {
        ChatMessage(role: role, content: text)
    }

    func testClampedResponseTokensNeverExceedWindowAfterPrompt() {
        XCTAssertEqual(ChatStore.clampedResponseTokens(65_536, window: 65_536, estimatedPrompt: 15_000),
                       65_536 - 15_000 - 256)
        XCTAssertEqual(ChatStore.clampedResponseTokens(1_024, window: 65_536, estimatedPrompt: 15_000),
                       1_024)
        // Unknown window: the request stands as configured.
        XCTAssertEqual(ChatStore.clampedResponseTokens(8_192, window: 0, estimatedPrompt: 15_000), 8_192)
        // Window already consumed down to the margin: one token, not zero or negative.
        XCTAssertEqual(ChatStore.clampedResponseTokens(4_096, window: 1_000, estimatedPrompt: 900), 1)
    }

    func testCompactionPromptKeepsEverythingWhenItFits() {
        let messages = (0..<8).map { msg($0.isMultiple(of: 2) ? "user" : "assistant", "turn \($0) with a little text") }
        let built = ChatStore.compactionPrompt(summary: "prior summary", messages: messages, window: 65_536)
        XCTAssertEqual(built.dropped, 0)
        XCTAssertTrue(built.prompt.contains("turn 0 with a little text"))
        XCTAssertTrue(built.prompt.contains("turn 7 with a little text"))
        XCTAssertTrue(built.prompt.contains("Previous summary:"))
    }

    func testCompactionPromptDropsOldestWhenHistoryExceedsWindow() {
        // ~46 characters ≈ 15 tokens per turn once roled; a 300-token budget
        // keeps only the tail.
        let messages = (0..<20).map { msg("user", String(repeating: "a", count: 36) + " \($0)") }
        let built = ChatStore.compactionPrompt(summary: nil, messages: messages,
                                               window: 300 + 512 + 256)
        XCTAssertGreaterThan(built.dropped, 0)
        // The newest turns survive, the oldest do not, and the prompt itself
        // fits the budget it was given.
        XCTAssertTrue(built.prompt.contains("aaa 19"))
        XCTAssertFalse(built.prompt.contains("aaa 0"))
        XCTAssertLessThanOrEqual(built.prompt.utf8.count / 4, 340)
    }

    func testCompactionPromptTruncatesLoneGiantTurnInsteadOfFailing() {
        let giant = msg("assistant", String(repeating: "x", count: 40_000))
        let built = ChatStore.compactionPrompt(summary: nil, messages: [giant], window: 2_048)
        // The turn is partially summarized, not dropped; the deadlock is gone.
        XCTAssertEqual(built.dropped, 0)
        XCTAssertTrue(built.prompt.contains("[…]"))
        XCTAssertLessThan(built.prompt.utf8.count, 6_000)
    }

    func testCompactionPromptWithoutWindowFallsBackToFullHistory() {
        let messages = [msg("user", "hello"), msg("assistant", "hi there")]
        let built = ChatStore.compactionPrompt(summary: nil, messages: messages, window: 0)
        XCTAssertEqual(built.dropped, 0)
        XCTAssertTrue(built.prompt.contains("hello"))
        XCTAssertTrue(built.prompt.contains("hi there"))
    }

    func testUTF8PrefixNeverSplitsGraphemeClustersAndRespectsByteBudget() {
        // 👍🏿 is 1 Swift Character, 2 Unicode scalars (U+1F44D + U+1F3FF), and 8 UTF-8 bytes.
        let emoji = "👍🏿"
        XCTAssertEqual(emoji.count, 1)
        XCTAssertEqual(emoji.utf8.count, 8)
        let repeated = String(repeating: emoji, count: 10) // 80 UTF-8 bytes
        XCTAssertEqual(ChatStore.utf8Prefix(repeated, maxBytes: 0), "")
        XCTAssertEqual(ChatStore.utf8Prefix(repeated, maxBytes: 7), "")
        XCTAssertEqual(ChatStore.utf8Prefix(repeated, maxBytes: 8), emoji)
        XCTAssertEqual(ChatStore.utf8Prefix(repeated, maxBytes: 15), emoji)
        XCTAssertEqual(ChatStore.utf8Prefix(repeated, maxBytes: 16), emoji + emoji)
        XCTAssertEqual(ChatStore.utf8Prefix(repeated, maxBytes: 80), repeated)

        // Family ZWJ sequence is 1 Swift Character with 25 UTF-8 bytes.
        let zwj = "👨\u{200D}👩\u{200D}👧\u{200D}👦"
        XCTAssertEqual(zwj.count, 1)
        let mixed = "ok-" + zwj + "-end"
        XCTAssertEqual(ChatStore.utf8Prefix(mixed, maxBytes: 3 + zwj.utf8.count - 1), "ok-")
        XCTAssertEqual(ChatStore.utf8Prefix(mixed, maxBytes: 3 + zwj.utf8.count), "ok-" + zwj)
    }

    func testCompactionPromptRespectsUTF8ByteBudgetForMultiScalarEmoji() {
        // 500 x "👍🏿" = 500 Characters, 4,000 UTF-8 bytes (> 256-token budget = ~1,024 UTF-8 bytes).
        // Previously, byte-derived charBudget fed into String.prefix(_:) kept far more UTF-8 bytes.
        let giantEmojiTurn = msg("assistant", String(repeating: "👍🏿", count: 500))
        let built = ChatStore.compactionPrompt(
            summary: nil,
            messages: [giantEmojiTurn],
            window: 256 + 512 + 256, // 256-token budget -> ~928 UTF-8 bytes after framing
            summaryResponseTokens: 512,
            margin: 256,
            charsPerToken: 4.0
        )
        XCTAssertEqual(built.dropped, 0)
        XCTAssertTrue(built.prompt.contains("[…]"))
        // Must respect the ~1 KiB budget in UTF-8 bytes rather than keeping 500 emojis (4,000 bytes).
        XCTAssertLessThan(built.prompt.utf8.count, 1_150)
        // Every surviving emoji cluster must remain intact (no orphaned U+1F44D without U+1F3FF).
        let survivingLines = built.prompt.components(separatedBy: "Assistant: ").last ?? ""
        let prefixEmojis = survivingLines.components(separatedBy: "\n\n[…]").first ?? ""
        XCTAssertGreaterThan(prefixEmojis.count, 0)
        for scalarOrCluster in prefixEmojis {
            XCTAssertEqual(String(scalarOrCluster), "👍🏿")
        }
    }
}

// MARK: - Generated registration (port from XCTest)
extension CompactionWindowTests {
    @MainActor static let __checkSet = CheckSet(
        suite: "CompactionWindowTests",
        instance: { CompactionWindowTests() },
        checks: [
            .init(name: "testClampedResponseTokensNeverExceedWindowAfterPrompt") { $0.testClampedResponseTokensNeverExceedWindowAfterPrompt() },
            .init(name: "testCompactionPromptKeepsEverythingWhenItFits") { $0.testCompactionPromptKeepsEverythingWhenItFits() },
            .init(name: "testCompactionPromptDropsOldestWhenHistoryExceedsWindow") { $0.testCompactionPromptDropsOldestWhenHistoryExceedsWindow() },
            .init(name: "testCompactionPromptTruncatesLoneGiantTurnInsteadOfFailing") { $0.testCompactionPromptTruncatesLoneGiantTurnInsteadOfFailing() },
            .init(name: "testCompactionPromptWithoutWindowFallsBackToFullHistory") { $0.testCompactionPromptWithoutWindowFallsBackToFullHistory() },
            .init(name: "testUTF8PrefixNeverSplitsGraphemeClustersAndRespectsByteBudget") { $0.testUTF8PrefixNeverSplitsGraphemeClustersAndRespectsByteBudget() },
            .init(name: "testCompactionPromptRespectsUTF8ByteBudgetForMultiScalarEmoji") { $0.testCompactionPromptRespectsUTF8ByteBudgetForMultiScalarEmoji() },
        ])
}
