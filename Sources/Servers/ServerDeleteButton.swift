// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// One deletion flow for server cards and sidebar rows.
struct ServerDeleteButton: View {
    enum Presentation { case icon, labeled }

    let presentation: Presentation
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirming = false
    @State private var hovering = false

    var body: some View {
        Group {
            if presentation == .icon {
                deleteButton.buttonStyle(.plain)
            } else {
                deleteButton.glassButton()
            }
        }
        .foregroundStyle(presentation == .icon
                         ? (hovering ? Color.red : Color.secondary.opacity(0.65))
                         : Color.secondary)
        .fixedSize()
        .iconHelp("Delete this server")
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
        .confirmationDialog(
            "Delete this server?",
            isPresented: $confirming,
            titleVisibility: .visible
        ) {
            Button("Delete server", role: .destructive, action: action)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The server will stop and its configuration will be removed. Downloaded models will be kept.")
        }
    }

    private var deleteButton: some View {
        Button(role: .destructive) { confirming = true } label: {
            if presentation == .labeled {
                Label("Delete server", systemImage: "trash")
            } else {
                Image(systemName: "trash")
                    .symbolRenderingMode(.hierarchical)
                    .frame(width: 24, height: 24)
                    .background(hovering ? Color.red.opacity(0.10) : .clear, in: Circle())
            }
        }
    }
}
