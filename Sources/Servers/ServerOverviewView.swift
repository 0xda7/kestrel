// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct ServerOverviewView: View {
    @ObservedObject var server: ServerController
    let configure: () -> Void
    var onDelete: (() -> Void)?
    @EnvironmentObject private var models: ModelStore
    @EnvironmentObject private var bench: BenchmarkController
    @AppStorage(SettingsKeys.modelPath) private var modelPath = ""
    @AppStorage(SettingsKeys.ctx) private var context = 16384
    @AppStorage(SettingsKeys.port) private var port = 8080
    @AppStorage(SettingsKeys.localNetworkDiscovery) private var discovery = false

    var body: some View {
        let settings = server.effectiveSettings()
        let path = server.profile == nil ? modelPath : settings.modelPath
        let name = ModelName.forPath(path)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(server.state == .running
                     ? "ACTIVE SERVER"
                     : (server.profile == nil ? "PRIMARY SERVER" : "SERVER"))
                    .font(.system(size: 10, weight: .semibold)).tracking(1.7)
                    .foregroundStyle(server.state == .running ? .green : .secondary)
                Spacer()
                ServerStateBadge(state: server.state)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) {
                    identity(name, path: path, router: settings.routerMode)
                    Spacer(minLength: 10)
                    connection(settings)
                }
                VStack(alignment: .leading, spacing: 16) {
                    identity(name, path: path, router: settings.routerMode)
                    connection(settings)
                }
            }
            Divider()
            HStack(spacing: 30) {
                metric("bolt.fill", value: server.genSpeed.map { String(format: "%.1f tok/s", $0) } ?? "—", label: "Last generation")
                Spacer(minLength: 0)
                metric("text.bubble", value: "\(server.requestCount)", label: "Requests")
                Spacer(minLength: 0)
                metric("square.stack.3d.up", value: name.quant.isEmpty ? "—" : name.quant, label: "Quantization")
                Spacer(minLength: 0)
                metric("cpu", value: ServerSettings.engineKind == "bundled" ? "llama.cpp" : "Custom", label: "Configured engine")
            }
            Divider()
            HStack(spacing: 22) {
                ServerTelemetryView()
                    .frame(maxWidth: 480)
                Spacer(minLength: 0)
                GlassActionGroup {
                    ServerWebUIButton(server: server)
                        .glassButton().controlSize(.large)
                    // One-shot speed measurement of the model the server will
                    // actually start with, feeding the calibration pre-fill.
                    if !bench.running {
                        Button {
                            bench.run(settings: server.effectiveSettings())
                        } label: {
                            Label("Measure speed", systemImage: "speedometer")
                        }
                        .glassButton().controlSize(.large)
                        .disabled(server.state == .running || server.state == .starting
                                  || (settings.routerMode ? models.models.isEmpty : path.isEmpty))
                        .help("Runs a short speed benchmark for the selected model.")
                    } else {
                        Button { bench.cancel() } label: {
                            Label("Stop benchmark", systemImage: "stop.circle")
                        }
                        .glassButton().controlSize(.large)
                    }
                    if let onDelete {
                        ServerDeleteButton(presentation: .labeled, action: onDelete)
                    }
                    Button(action: configure) {
                        Label("Configure", systemImage: "slider.horizontal.3")
                    }
                    .glassButton().controlSize(.large)
                    if server.state == .running || server.state == .starting {
                        Button { server.stop() } label: {
                            Label("Stop server", systemImage: "stop.circle")
                        }
                        .glassButton(prominent: true).controlSize(.large)
                    } else {
                        Button { server.start(server.effectiveSettings()) } label: {
                            Label("Start server", systemImage: "play.fill")
                        }
                        .glassButton(prominent: true).controlSize(.large)
                        .disabled(settings.routerMode ? models.models.isEmpty : path.isEmpty)
                    }
                }
            }
        }
        .padding(18)
        .cardSurface()
    }

    private func identity(_ name: ModelName, path: String, router: Bool) -> some View {
        HStack(spacing: 14) {
            ModelBrandIcon(name: path, size: 46)
            VStack(alignment: .leading, spacing: 6) {
                if router {
                    Text("Model router")
                        .font(.system(size: 19, weight: .semibold))
                } else {
                    ServerModelPicker(server: server, prominent: true)
                        .frame(maxWidth: 360, alignment: .leading)
                }
                Text(path.isEmpty ? "Configure your server to get started" : ([name.quant] + name.badges).filter { !$0.isEmpty }.joined(separator: "  ·  "))
                    .font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }
    }

    private func connection(_ settings: ServerSettings) -> some View {
        HStack(spacing: 18) {
            Label(String(server.profile == nil ? port : settings.port), systemImage: "network")
            Divider().frame(height: 24)
            Text("\((server.profile == nil ? context : settings.ctx) / 1024)k " + "context")
            Divider().frame(height: 24)
            Label((server.profile == nil ? discovery : settings.localNetworkDiscovery) ? "Local network" : "This Mac only", systemImage: "wifi")
        }
        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize()
    }

    private func metric(_ icon: String, value: String, label: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 5) {
                Text(value).font(.system(size: 15, weight: .semibold)).monospacedDigit()
                Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }
}
