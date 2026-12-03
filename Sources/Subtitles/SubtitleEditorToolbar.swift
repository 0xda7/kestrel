// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct SubtitleEditorToolbar: View {
    @ObservedObject var studio: AudioStudioController
    @Binding var searchText: String
    @Binding var replacement: String

    var body: some View {
        HStack(spacing: 8) {
            TextField("Find", text: $searchText)
                .workspaceTextField()
                .help("Filters segments by text.")
            TextField("Replace with", text: $replacement)
                .workspaceTextField()
                .help("Text that will replace all matches.")
            Button("Replace all", systemImage: "text.badge.checkmark") {
                studio.replaceAll(searchText, with: replacement)
            }
            .disabled(searchText.isEmpty)
            .help("Replaces matches in both the original and translation.")
            Button("Undo", systemImage: "arrow.uturn.backward",
                   action: studio.undoEdit)
                .labelStyle(.iconOnly)
                .disabled(!studio.canUndoEdit)
                .help("Undoes the last subtitle edit.")
            Button("Redo", systemImage: "arrow.uturn.forward",
                   action: studio.redoEdit)
                .labelStyle(.iconOnly)
                .disabled(!studio.canRedoEdit)
                .help("Redoes the last undone edit.")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
