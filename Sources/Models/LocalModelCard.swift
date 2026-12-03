// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// A downloaded model in the local library; its settings live in the popover.
struct LocalModelCard: View {
    let model: LocalModel
    @Binding var pendingDelete: LocalModel?
    @Binding var pendingUpdate: LocalModel?
    @EnvironmentObject var models: ModelStore
    @EnvironmentObject var modelUpdates: ModelUpdateChecker
    @AppStorage(SettingsKeys.modelPath) private var modelPath = ""
    @State private var showingSettings = false

    var body: some View {
        let path = model.url.path
        let traits = ModelTraitsCache.cached(for: path) ?? .unknown
        let parsed = ModelName.forPath(path)
        let est = Estimator.estimateCurrent(spec: Catalog.spec(forLocal: model), hw: hardware,
                                            ncmoeOverride: ServerSettings.recalledNcmoe(forModel: path))
        let active = modelPath == path
        let updatable = modelUpdates.state(for: model).isAvailable
            && models.downloadItem(fileName: model.name) == nil

        HStack(spacing: 16) {
            identity(parsed: parsed, traits: traits, active: active)
                .frame(minWidth: 270, maxWidth: .infinity, alignment: .leading)
            metric(est.expectedSpeed, label: "Speed", icon: "bolt")
                .frame(width: 115, alignment: .leading)
            metric(model.sizeGB, label: "Size", icon: "internaldrive")
                .frame(width: 85, alignment: .leading)
            actions(path: path, traits: traits, active: active, updatable: updatable)
                .frame(width: 142, alignment: .trailing)
        }
        .padding(.horizontal, 15).padding(.vertical, 12)
        .frame(minHeight: 60)
        .background(active ? Color.green.opacity(0.055) : WorkspaceStyle.surface)
    }

    private func identity(parsed: ModelName, traits: ModelTraits, active: Bool) -> some View {
        HStack(spacing: 12) {
            ModelBrandIcon(name: model.name, size: 36)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Text(parsed.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    if active {
                        Label("Active", systemImage: "checkmark.circle.fill")
                            .font(.caption).foregroundStyle(.green)
                    }
                }
                HStack(spacing: 7) {
                    if !parsed.quant.isEmpty {
                        Text(parsed.quant).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    ModelTraitBadges(traits: traits)
                }
            }
        }
        .help(model.name)
    }

    private func metric(_ value: String, label: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(value, systemImage: icon).font(.system(size: 11, weight: .medium)).lineLimit(1)
            Text(label).font(.system(size: 10)).foregroundStyle(.tertiary)
        }
    }

    private func actions(path: String, traits: ModelTraits, active: Bool, updatable: Bool) -> some View {
        HStack(spacing: 8) {
            if !active {
                UseModelButton(path: path, modelName: model.name).controlSize(.small)
            }
            if updatable {
                Button("Update", systemImage: "arrow.down.circle") {
                    pendingUpdate = model
                }
                .glassButton().controlSize(.small)
            }
            if traits.hasDflash || ServerSettings.mightSupportVision(modelPath: path) {
                Button { showingSettings = true } label: {
                    Label("Model settings", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.borderless).labelStyle(.iconOnly)
                .iconHelp("Model settings")
                .popover(isPresented: $showingSettings, arrowEdge: .bottom) {
                    LocalModelSettingsPopover(model: model, traits: traits)
                }
            }
            LocalModelMenu(model: model, traits: traits, updatable: updatable,
                           pendingDelete: $pendingDelete, pendingUpdate: $pendingUpdate)
        }
        .fixedSize()
    }
}

private struct LocalModelMenu: View {
    let model: LocalModel
    let traits: ModelTraits
    let updatable: Bool
    @Binding var pendingDelete: LocalModel?
    @Binding var pendingUpdate: LocalModel?
    @EnvironmentObject var models: ModelStore

    var body: some View {
        Menu("More actions", systemImage: "ellipsis") {
            Button("Reveal in Finder", systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([model.url])
            }
            if updatable {
                Button("Update model", systemImage: "arrow.down.circle") {
                    pendingUpdate = model
                }
            }
            if let visionCatalog = models.missingVisionProjector(for: model) {
                Button("Download vision file",
                       systemImage: "photo.badge.arrow.down") {
                    models.downloadProjector(for: visionCatalog)
                }
            }
            Divider()
            Button("Delete…", systemImage: "trash", role: .destructive) {
                pendingDelete = model
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
            .labelStyle(.iconOnly)
        .fixedSize()
        .help("Reveal in Finder, update or delete this model.")
    }
}

private struct LocalModelSettingsPopover: View {
    let model: LocalModel
    let traits: ModelTraits

    var body: some View {
        let parsed = ModelName.forPath(model.url.path)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(parsed.title).font(.headline).lineLimit(1)
                Text(parsed.quant.isEmpty ? model.sizeGB : "\(parsed.quant) · \(model.sizeGB)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)

            Form {
                if ServerSettings.mightSupportVision(modelPath: model.url.path) {
                    Section {
                        VisionProjectorControl(modelPath: model.url.path, layout: .settings)
                    } header: {
                        Text("Vision")
                    } footer: {
                        Text("The projector (mmproj) is the file that turns an image into something the model understands. Automatic pairs the one in this folder.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if traits.hasMTP {
                    Section {
                        MTPControl(modelPath: model.url.path, layout: .settings)
                    } header: {
                        Text("MTP")
                    } footer: {
                        Text("The model drafts several tokens per step with its own head. On text it accepts rarely it can run slower than without it.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if traits.hasDflash {
                    Section {
                        DflashControl(modelPath: model.url.path, layout: .settings)
                    } header: {
                        Text("DFlash")
                    } footer: {
                        Text("A small model drafts tokens this one verifies. Auto only uses it when memory allows.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section {
                    ModelExtraArgsControl(modelPath: model.url.path)
                } header: {
                    Text("Extra arguments")
                } footer: {
                    Text("Added to the ones in Settings and applied to this model only, an MTP head in a separate file for instance.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
        }
        .frame(width: 360)
    }
}
