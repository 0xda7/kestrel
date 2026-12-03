// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Reveal a file in Finder, or its folder when it does not exist yet: a fresh
/// session writes its file lazily.
@MainActor func revealInFinder(file: URL, folder: URL) {
    if FileManager.default.fileExists(atPath: file.path) {
        NSWorkspace.shared.activateFileViewerSelecting([file])
    } else {
        NSWorkspace.shared.open(folder)
    }
}

enum Section_: String, CaseIterable, Identifiable {
    case dashboard, chat, models, benchmarks, docs, logs, chatSettings, settings, about
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .dashboard: return "house"
        case .chat: return "bubble.left.and.bubble.right"
        case .models: return "shippingbox"
        case .benchmarks: return "speedometer"
        case .docs: return "book"
        case .logs: return "list.bullet.rectangle"
        case .chatSettings: return "bubble.left.and.text.bubble.right"
        case .settings: return "slider.horizontal.3"
        case .about: return "info.circle"
        }
    }
    var title: String {
        switch self {
        case .dashboard: return "Home"
        case .chat: return "Chat"
        case .models: return "Models"
        case .benchmarks: return "Benchmarks"
        case .docs: return "Docs"
        case .logs: return "Logs"
        case .chatSettings: return "Chat Settings"
        case .settings: return "Settings"
        case .about: return "About"
        }
    }
}

let hardware = HardwareInfo.detect()

/// The management window: hardware dashboard, models, benchmarks, docs and
/// settings. The chat lives in its own (main) window.
struct ControlPanelView: View {
    @EnvironmentObject var control: ControlPanelState
    @EnvironmentObject private var manager: ServerManager
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @AppStorage(SettingsKeys.appAccent) private var accentRaw = AppTheme.defaultKey
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            WorkspaceSidebar()
                .navigationSplitViewColumnWidth(min: 220, ideal: 244, max: 290)
        } detail: {
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    if selectedServer != nil {
                        Button {
                            control.serverAnchor = nil
                        } label: {
                            Label("Back to servers", systemImage: "chevron.left")
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 13, weight: .medium))
                    } else {
                        SectionGlyph(systemName: control.section.icon)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(selectedServerTitle).font(.title2.bold())
                            Text(subtitle).font(.system(size: 13)).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 12)
                    ServerStatsToolbar().environmentObject(selectedServer ?? manager.servers[0])
                }
                .padding(.horizontal, 24).padding(.vertical, 16)
                Divider().padding(.horizontal, 24)
                WorkspaceDestinationView(section: control.section, serverID: control.serverAnchor)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .scrollContentBackground(.hidden)
            }
            .background(WorkspaceStyle.canvas)
        }
        .tint(AppTheme.accent(accentRaw))
        .id(accentRaw)
        .navigationTitle("Kestrel")
    }

    private var selectedServer: ServerController? {
        guard control.section == .dashboard, let id = control.serverAnchor else { return nil }
        return manager.servers.first { $0.id == id }
    }

    private var selectedServerTitle: String {
        selectedServer.map { manager.displayName(for: $0) }
            ?? control.section.title
    }

    private var subtitle: String {
        if selectedServer != nil { return "Model and settings for this instance." }
        switch control.section {
        case .dashboard, .chat: return "Your machine and AI status at a glance."
        case .models: return "Discover, download and manage your local models."
        case .benchmarks: return "Measure performance on your hardware."
        case .settings, .chatSettings: return "Fine-tune your local AI experience."
        case .logs: return "Engine activity and diagnostics."
        case .docs: return "Kestrel guides and reference."
        case .about: return "Local AI, built for your Mac."
        }
    }

}

/// First-run guidance shown when no models are installed yet.
struct OnboardingSheet: View {
    let onGoToModels: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                KestrelLogo(size: 58)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Welcome to Kestrel")
                        .font(.system(size: 22, weight: .bold))
                    Text("Language models on your GPU, with no cloud or accounts.")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(WorkspaceStyle.surface)

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                step("1", icon: "arrow.down.circle",
                     "Download a model from the catalog. Kestrel shows which ones fit your machine.")
                step("2", icon: "slider.horizontal.3",
                     "Press “Use” to configure its parameters automatically.")
                step("3", icon: "bubble.left.and.bubble.right",
                     "Return to Chat, start the server, and begin typing.")
            }
            .padding(20)

            Divider()

            HStack(spacing: 10) {
                Button(action: onDismiss) {
                    Label("Explore on my own",
                          systemImage: "arrow.right")
                }
                .glassButton()
                .controlSize(.large)
                .help("Closes this guide and continues to Chat.")
                Spacer()
                Button {
                    onGoToModels()
                } label: {
                    Label("Pick my first model",
                          systemImage: "shippingbox")
                }
                .glassButton(prominent: true)
                .controlSize(.large)
                .help("Opens the catalog to choose a compatible model.")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .background(WorkspaceStyle.surface)
        }
        .frame(width: 540)
        .background(WorkspaceStyle.canvas)
    }

    private func step(_ number: String, icon: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Text(number)
                .font(.system(.callout, design: .rounded).bold())
                .frame(width: 28, height: 28)
                .foregroundStyle(.white)
                .background(Color.appAccent, in: Circle())
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.appAccent)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(WorkspaceStyle.inset,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(WorkspaceStyle.border))
    }
}

// MARK: - Stats bar

/// Server telemetry for the toolbar, so the stats share the glass title bar.
struct ServerStatsToolbar: View {
    @EnvironmentObject var server: ServerController
    @EnvironmentObject var vram: VRAMMonitor

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                stat("Prompt", server.promptSpeed)
                stat("Generation", server.genSpeed)
                Divider().frame(height: 18)
                statusBadge
            }
            .fixedSize()
            statusBadge.fixedSize()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .glassSurface(in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(WorkspaceStyle.border))
    }

    private func stat(_ label: String, _ value: Double?) -> some View {
        HStack(spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value.map { String(format: "%.0f", $0) } ?? "—")
                .font(.system(size: 12, design: .monospaced).weight(.semibold))
        }
        .help("\(label): last request speed in tokens per second.")
    }

    private var statusBadge: some View {
        // a failed engine used to spill its whole diagnosis across the toolbar; the
        // word is enough here and the detail belongs in the tooltip
        let (text, color): (String, Color) = {
            switch server.state {
            case .stopped: return ("Stopped", .secondary)
            case .starting: return ("Loading…", .orange)
            case .running: return ("Running", .green)
            case .failed: return ("Error", .red)
            }
        }()
        var detail = text
        if case .failed(let msg) = server.state { detail = msg }
        return HStack(spacing: 5) {
            if case .failed = server.state {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.red)
            } else {
                Circle().fill(color).frame(width: 8, height: 8)
            }
            Text(text).font(.caption).lineLimit(1)
        }
        .help(detail)
    }
}
