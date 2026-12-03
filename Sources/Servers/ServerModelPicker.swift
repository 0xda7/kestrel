// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct ServerModelPicker: View {
    @ObservedObject var server: ServerController
    @EnvironmentObject private var models: ModelStore
    @EnvironmentObject private var manager: ServerManager
    @AppStorage(SettingsKeys.modelPath) private var globalModelPath = ""

    var prominent = false

    var body: some View {
        let path = server.profile == nil ? globalModelPath : server.effectiveSettings().modelPath
        Menu {
            Button("No model") { select("") }
            ForEach(models.modelGroups) { group in
                Section(group.isOther ? "Others" : group.family) {
                    ForEach(group.models) { model in
                        Button { select(model.url.path) } label: {
                            if model.url.path == path {
                                Label(ModelName.forPath(model.url.path).display, systemImage: "checkmark")
                            } else {
                                Text(ModelName.forPath(model.url.path).display)
                            }
                        }
                    }
                }
            }
        } label: {
            Text(path.isEmpty ? "Choose a model" : ModelName.forPath(path).title)
                .font(prominent ? .system(size: 19, weight: .semibold) : .body)
                .lineLimit(2)
        }
        .menuStyle(.borderlessButton)
        .disabled(server.state == .running || server.state == .starting)
        .accessibilityLabel("Model for this instance")
        .help("Select this server’s model. Stop this instance to change it.")
    }

    private func select(_ path: String) {
        server.selectModel(path: path,
                           ncmoe: Estimator.ncmoeForSelection(path: path, models: models.models),
                           threads: Estimator.threadsForSelection(path: path))
        manager.persist()
    }
}
