// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UniformTypeIdentifiers

/// Per-model vision control: an on/off switch plus, when on, the projector to
/// pin or auto-pair. `inline` is one compact row; `settings` is a form section.
struct VisionProjectorControl: View {
    enum Layout { case inline, settings, detail }

    let modelPath: String
    /// Anchor the switch to the leading edge (model cards, left-aligned) or the
    /// trailing edge (server card, right-aligned) so revealing the menu never
    /// shifts the switch's position.
    var switchLeading: Bool = false
    var layout: Layout = .inline
    var loadEnabled: Binding<Bool>? = nil
    @State private var version = 0

    @ViewBuilder
    var body: some View {
        let _ = version
        let override = ServerSettings.mmprojOverride(forModel: modelPath)
        let enabled = override != "" && (loadEnabled?.wrappedValue ?? true)
        let resolved = ServerSettings.mmprojPath(forModel: modelPath)
        let mismatch = resolved.map { ServerSettings.mmprojIncompatible(model: modelPath, projector: $0) } ?? false
        let current = resolved.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
            ?? "automatic"
        if layout == .settings {
            settingsRows(enabled: enabled, current: current, mismatch: mismatch)
        } else if layout == .detail {
            detailRow(override: override, current: current, mismatch: mismatch)
        } else {
            inlineRow(enabled: enabled, current: current, mismatch: mismatch)
        }
    }

    private func detailRow(override: String?, current: String, mismatch: Bool) -> some View {
        let selected = override == "" ? "off" : (override == nil ? "auto" : "custom")
        var options: [KestrelDropdown<String>.Option] = [
            .init(value: "auto", title: "Automatic", subtitle: current, systemImage: "wand.and.stars"),
            .init(value: "off", title: "Text only", subtitle: "Do not load a projector", systemImage: "eye.slash")
        ]
        if let override, !override.isEmpty {
            options.append(.init(value: "custom", title: "Custom projector",
                                 subtitle: URL(fileURLWithPath: override).lastPathComponent, systemImage: "doc"))
        }
        options.append(.init(value: "choose", title: "Choose file…",
                             subtitle: "Select an mmproj GGUF file", systemImage: "folder"))
        return KestrelDropdown(selection: Binding(get: { selected }, set: { value in
            switch value {
            case "off": set("")
            case "auto": set(nil)
            case "choose": pick()
            default: break
            }
        }), options: options,
            placeholder: mismatch ? "Incompatible projector" : "Select vision",
            width: 220, listWidth: 320)
    }

    private func inlineRow(enabled: Bool, current: String, mismatch: Bool) -> some View {
        HStack(spacing: 8) {
            if switchLeading { toggle(enabled) }
            if enabled {
                Menu {
                    Button("Choose file…") { pick() }
                    Button("Automatic") { set(nil) }
                } label: {
                    HStack(spacing: 4) {
                        Text("mmproj:").foregroundStyle(.secondary)
                        Text(current).lineLimit(1).truncationMode(.middle)
                        if mismatch {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                .help("The projector doesn't match the model's dimension; vision may fail.")
                        }
                    }
                    .font(.caption)
                }
                .menuStyle(.button).glassButton().controlSize(.small).fixedSize()
            } else {
                Text("text-only").font(.caption).foregroundStyle(.secondary)
            }
            if !switchLeading { toggle(enabled) }
        }
    }

    private func settingsRows(enabled: Bool, current: String, mismatch: Bool) -> some View {
        Group {
            Toggle("Read images",
                   isOn: Binding(get: { enabled }, set: { set($0 ? nil : "") }))
                .help("With vision off the model answers text only and the projector is not loaded.")
            if enabled {
                LabeledContent("Projector") {
                    Menu(current) {
                        Button("Automatic") { set(nil) }
                        Button("Choose file…") { pick() }
                    }
                    .fixedSize()
                }
                if mismatch {
                    Label("The projector doesn't match the model's dimension; vision may fail.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func toggle(_ enabled: Bool) -> some View {
        Toggle("", isOn: Binding(get: { enabled }, set: { set($0 ? nil : "") }))
            .labelsHidden().toggleStyle(.switch).controlSize(.small)
            .help("Turn vision on or off for this model")
    }

    private func set(_ value: String?) {
        ServerSettings.setMmprojOverride(value, forModel: modelPath)
        loadEnabled?.wrappedValue = value != ""
        // Enabling (auto or a file) re-arms the vision load path.
        if value != "" { UserDefaults.standard.set(true, forKey: SettingsKeys.loadVision) }
        version += 1
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "gguf")].compactMap { $0 }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url { set(url.path) }
    }
}
