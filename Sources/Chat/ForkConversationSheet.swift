// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct ForkConversationSheet: View {
    let sourceTitle: String
    let confirm: (String?, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var includeAttachments = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Fork conversation",
                  systemImage: "arrow.triangle.branch")
                .font(.title2.weight(.semibold))
            Text("Creates an independent conversation through this message. The original conversation is unchanged.")
                .foregroundStyle(.secondary)
            TextField("Title (optional)", text: $title,
                      prompt: Text("Fork of \(sourceTitle)"))
                .workspaceTextField()
            Toggle("Include files, images, audio and video",
                   isOn: $includeAttachments)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Create fork") {
                    let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    confirm(value.isEmpty ? nil : value, includeAttachments)
                    dismiss()
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 500)
    }
}
