// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

enum ChatStarterAction: Hashable {
    case ask, code, files, summarize, explore
}

/// Native empty state for a conversation with quick actions that preserve the
/// existing chat workflows without building a second card-based navigation UI.
struct ChatEmptyState: View {
    let onAction: (ChatStarterAction) -> Void

    var body: some View {
        ContentUnavailableView {
            Label("What can I help with?",
                  systemImage: "bubble.left.and.text.bubble.right")
        } description: {
            Text("Everything runs on your GPU, never leaving your machine. Attach code, text or PDF files to ask about them.")
        } actions: {
            HStack {
                Button("Ask", systemImage: "bubble.left",
                       action: { onAction(.ask) })
                    .buttonStyle(.borderedProminent)
                Button("Attach file", systemImage: "paperclip",
                       action: { onAction(.files) })
                Menu("Suggestions", systemImage: "sparkles") {
                    Button("Write code",
                           systemImage: "chevron.left.forwardslash.chevron.right",
                           action: { onAction(.code) })
                    Button("Summarize", systemImage: "text.alignleft",
                           action: { onAction(.summarize) })
                    Divider()
                    Button("More options", systemImage: "ellipsis.circle",
                           action: { onAction(.explore) })
                }
            }
        }
        .frame(maxWidth: 760)
    }
}
