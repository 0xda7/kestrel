// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct AgentContinuationCard: View {
    let continueAction: () -> Void
    let stopAction: () -> Void
    var turnsUsed: Int?
    var turnLimit: Int?
    var toolsExecuted: Int?

    private var summary: String? {
        guard let turnsUsed else { return nil }
        let tools = toolsExecuted ?? 0
        return "It used \(turnsUsed) turns and \(tools) tools."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("The agent reached its \(turnLimit ?? turnsUsed ?? 0)-turn limit. Continue?",
                  systemImage: "arrow.clockwise.circle")
                .font(.callout)
            if let summary {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Continue", systemImage: "play.fill",
                       action: continueAction)
                    .buttonStyle(.borderedProminent)
                Button("Stop", systemImage: "stop.fill",
                       role: .destructive, action: stopAction)
                    .glassButton()
            }
        }
        .padding(12)
        .frame(maxWidth: 560, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.secondary.opacity(0.25)))
        .accessibilityElement(children: .contain)
    }
}
