// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

enum ChatSettingsDestination: Hashable {
    case general, sampling, agents, advanced, mcp
}

struct ChatSettingsView: View {
    @State private var destination: ChatSettingsDestination = .general

    var body: some View {
        VStack(spacing: 0) {
            navigation
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            content
        }
    }

    private var navigation: some View {
        HStack(spacing: 14) {
            GlassSegmentedControl(selection: $destination, segments: [
                .init(value: .general, title: "General", systemImage: "bubble.left.and.bubble.right"),
                .init(value: .sampling, title: "Sampling", systemImage: "dial.medium"),
                .init(value: .agents, title: "Agents", systemImage: "hammer"),
                .init(value: .advanced, title: "Advanced", systemImage: "slider.horizontal.3"),
                .init(value: .mcp, title: "MCP", systemImage: "point.3.connected.trianglepath.dotted")
            ])
            Spacer(minLength: 16)
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            panelHeader
            Divider().opacity(0.65)
            GeometryReader { proxy in
                HStack(alignment: .top, spacing: 0) {
                    form.frame(maxWidth: .infinity, maxHeight: .infinity)
                    if proxy.size.width >= 930 {
                        Divider().opacity(0.65)
                        SettingsCategoryGuide(content: guideContent)
                            .frame(width: 340)
                            .frame(maxHeight: .infinity)
                    }
                }
            }
        }
        .background(WorkspaceStyle.surface.opacity(0.72),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(WorkspaceStyle.border)
            .allowsHitTesting(false))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 20)
        .padding(.bottom, 18)
    }

    private var panelHeader: some View {
        HStack(spacing: 12) {
            SectionGlyph(systemName: panelCopy.icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(panelCopy.title).font(.headline)
                Text(panelCopy.subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if destination == .mcp {
                    MCPSettingsSection()
                } else {
                    ChatAdvancedSettingsSection(destination: destination)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var panelCopy: (icon: String, title: String, subtitle: String) {
        switch destination {
        case .general:
            return ("bubble.left.and.bubble.right", "Conversation",
                    "Chat behavior, text, and system prompt.")
        case .sampling:
            return ("dial.medium", "Sampling",
                    "How the model picks each word.")
        case .agents:
            return ("hammer", "Agents and attachments",
                    "Tools, memory, and files the model can use.")
        case .advanced:
            return ("slider.horizontal.3", "Advanced",
                    "Custom requests for the engine.")
        case .mcp:
            return ("point.3.connected.trianglepath.dotted", "MCP",
                    "External tool servers.")
        }
    }

    private var guideContent: SettingsGuideContent {
        switch destination {
        case .general:
            return .init(icon: "bubble.left.and.bubble.right",
                         title: "Tune your conversation",
                         detail: "Control how the chat behaves, how the text looks, and what instructions the model gets by default.",
                         note: "Changes apply to the next message you send.",
                         items: [
                            .init(icon: "arrow.down.right.and.arrow.up.left", title: "Context",
                                  detail: "Summarize old turns to keep talking."),
                            .init(icon: "textformat.size", title: "Reading",
                                  detail: "Chat text size."),
                            .init(icon: "text.quote", title: "Instructions",
                                  detail: "System prompt for every chat."),
                            .init(icon: "clock.arrow.circlepath", title: "History",
                                  detail: "Delete every conversation.")
                         ])
        case .sampling:
            return .init(icon: "dial.medium",
                         title: "How the model writes",
                         detail: "These values decide how much the model gambles on each word and how much it repeats itself.",
                         note: "If something goes wild, reset to defaults in Advanced.",
                         items: [
                            .init(icon: "dial.medium", title: "Sampling",
                                  detail: "Top P, Min P, Top K, and seed."),
                            .init(icon: "arrow.uturn.backward", title: "Penalties",
                                  detail: "Keep it from repeating."),
                            .init(icon: "thermometer.medium", title: "Temperature",
                                  detail: "Dynamic range and XTC."),
                            .init(icon: "waveform.path", title: "DRY",
                                  detail: "Cuts long text loops.")
                         ])
        case .agents:
            return .init(icon: "hammer",
                         title: "What the model can do",
                         detail: "Tools to read files, run code, and remember what was said, plus how attachments are handled.",
                         note: "Every sensitive operation asks for permission first.",
                         items: [
                            .init(icon: "hammer", title: "Tools",
                                  detail: "Read, edit, and run."),
                            .init(icon: "shippingbox", title: "Isolation",
                                  detail: "Run them off your Mac."),
                            .init(icon: "brain.head.profile", title: "Memory",
                                  detail: "Archive and recall turns."),
                            .init(icon: "paperclip", title: "Attachments",
                                  detail: "Images and PDFs you send.")
                         ])
        case .advanced:
            return .init(icon: "slider.horizontal.3",
                         title: "For specific cases",
                         detail: "Override the parameters with your own JSON and connect MCP servers to extend the chat's tools.",
                         note: "Invalid JSON is ignored until you fix it.",
                         items: [
                            .init(icon: "curlybraces", title: "Request",
                                  detail: "JSON that wins over the rest."),
                            .init(icon: "arrow.counterclockwise", title: "Reset",
                                  detail: "Back to the defaults.")
                         ])
        case .mcp:
            return .init(icon: "point.3.connected.trianglepath.dotted",
                         title: "Tools from other servers",
                         detail: "Connect MCP servers so the chat can use their tools alongside the local ones.",
                         note: "MCP tools ask for permission just like local ones.",
                         items: [
                            .init(icon: "plus.circle", title: "Servers",
                                  detail: "Add one by its address."),
                            .init(icon: "key", title: "Credentials",
                                  detail: "Stored in the Keychain."),
                            .init(icon: "hammer", title: "Tools",
                                  detail: "Added to the chat's own."),
                            .init(icon: "lock.shield", title: "Permissions",
                                  detail: "Per-call authorization.")
                         ])
        }
    }
}
