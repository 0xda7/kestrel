// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct QueuedMessageBanner: View {
    let message: QueuedChatMessage
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.turn.down.right")
                .foregroundStyle(Color.appAccent)
            VStack(alignment: .leading, spacing: 2) {
                Text("Steering message queued")
                    .font(.caption.weight(.semibold))
                Text(summary).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Button("Cancel steering message",
                   systemImage: "xmark", action: cancel)
                       .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Color.appAccent.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.appAccent.opacity(0.22)))
    }

    private var summary: String {
        let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let files = message.attachments.count + message.imageURIs.count
        if text.isEmpty { return "\(files) attachment(s)" }
        return files == 0 ? text : "\(text) · \(files) attachment(s)"
    }
}
