// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct SystemPromptCard: View {
    let prompt: String
    let edit: () -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label("System", systemImage: "text.bubble.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button("Edit", systemImage: "pencil", action: edit)
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            Text(prompt)
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(expanded ? nil : 4)
                .textSelection(.enabled)
            if prompt.count > 240 {
                Button(expanded ? "Show less"
                       : "Show full") { expanded.toggle() }
                    .buttonStyle(.link).font(.caption)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
    }
}
