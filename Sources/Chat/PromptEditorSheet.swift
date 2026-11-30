// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Shared editor for project and per-conversation system prompts.
struct PromptEditorSheet: View {
    @EnvironmentObject var loc: Localizer
    @Environment(\.dismiss) private var dismiss
    let title: String
    let hint: String
    let initial: String
    let onSave: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 13) {
                SectionGlyph(systemName: "text.bubble")
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.title3.weight(.semibold))
                        .lineLimit(2)
                    Text(loc.t("Instrucciones para esta parte del chat.",
                               "Instructions for this part of Chat."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .background(WorkspaceStyle.surface)

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                TextEditor(text: $text)
                    .font(.system(size: 13))
                    .focused($focused)
                    .frame(height: 190)
                    .workspaceFieldSurface(cornerRadius: 10)
                Label(hint, systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(WorkspaceStyle.inset,
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(WorkspaceStyle.border))
            }
            .padding(18)

            Divider()

            HStack(spacing: 10) {
                Spacer()
                Button(loc.t("Cancelar", "Cancel")) { dismiss() }
                    .glassButton()
                    .keyboardShortcut(.cancelAction)
                Button(loc.t("Guardar", "Save"), systemImage: "checkmark") {
                    onSave(text)
                    dismiss()
                }
                .glassButton(prominent: true)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            .background(WorkspaceStyle.surface)
        }
        .frame(width: 540)
        .background(WorkspaceStyle.canvas)
        .onAppear {
            text = initial
            Task { await Task.yield(); focused = true }
        }
    }
}
