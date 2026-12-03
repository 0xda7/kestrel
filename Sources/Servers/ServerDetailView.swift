// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct ServerDetailView: View {
    enum Tab: String, CaseIterable, Hashable {
        case configuration, performance, logs, api, integrations
    }

    @ObservedObject var server: ServerController
    @EnvironmentObject private var manager: ServerManager
    @EnvironmentObject private var models: ModelStore
    @EnvironmentObject private var vram: VRAMMonitor
    @EnvironmentObject private var control: ControlPanelState
    @State private var tab: Tab = .configuration
    @AppStorage(SettingsKeys.serverConfigurationAdvanced) private var showAdvanced = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ServerDetailHero(server: server)
            metricStrip
            navigationBar
            tabContent
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var navigationBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                ServerDetailTabs(selection: $tab)
            }
            if tab == .configuration {
                configurationModeBar
            }
        }
    }

    private var configurationModeBar: some View {
        HStack(spacing: 12) {
            Label("Configuration level",
                  systemImage: showAdvanced ? "slider.horizontal.3" : "person.fill")
                .font(.system(size: 13, weight: .semibold))
            Text(showAdvanced ? "Advanced" : "Basic")
                .font(.caption.weight(.semibold))
                .foregroundStyle(showAdvanced ? Color.appAccent : .secondary)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background((showAdvanced ? Color.appAccent : Color.secondary).opacity(0.10), in: Capsule())
            Spacer()
            Toggle("Show advanced options", isOn: $showAdvanced)
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 12, weight: .medium))
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(WorkspaceStyle.inset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(WorkspaceStyle.border))
        .help("Enables the server's technical configuration.")
    }

    private var metricStrip: some View {
        let settings = server.effectiveSettings()
        let estimate = estimatedMemory(for: settings)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 14)], spacing: 14) {
            DashboardMetric(title: "Last generation", icon: "bolt.fill",
                            value: server.genSpeed.map { String(format: "%.1f t/s", $0) } ?? "—",
                            detail: "Most recent request speed",
                            history: Array(server.genHistory.suffix(28)))
            DashboardMetric(title: "Requests", icon: "bubble.left.and.text.bubble.right",
                            value: "\(server.requestCount)",
                            detail: "Completed this session", tint: .chartSecondary)
            DashboardMetric(title: "VRAM usage", icon: "memorychip",
                            value: vram.gpus.isEmpty ? "—" : String(format: "%.1f / %.0f GB", vram.usedMB / 1024, vram.totalMB / 1024),
                            detail: String(format: "%.0f%%", vram.fraction * 100), progress: vram.fraction)
            DashboardMetric(title: "Estimated memory", icon: "gauge.with.needle",
                            value: estimate.map { String(format: "%.1f GB VRAM", $0.vramGB) } ?? "—",
                            detail: estimate.map { String(format: "%.1f GB RAM", $0.ramGB) }
                                ?? "Choose a model", tint: .chartSecondary)
            DashboardMetric(title: "Context length", icon: "doc.plaintext",
                            value: settings.contextAutomatic
                                ? "\("Auto") · \(max(settings.resolvedCtx / 1024, 1))k"
                                : "\(settings.ctx / 1024)k",
                            detail: settings.contextAutomatic
                                ? "Computed at launch: weighs the model and your VRAM"
                                : "Configured maximum",
                            progress: min(Double(settings.resolvedCtx) / 262_144, 1), tint: .chartSecondary)
        }
    }

    private func estimatedMemory(for settings: ServerSettings) -> MemoryEstimate? {
        guard let model = models.models.first(where: {
            $0.url.standardizedFileURL.path == URL(fileURLWithPath: settings.modelPath).standardizedFileURL.path
        }) else { return nil }
        return Estimator.estimate(
            spec: Catalog.spec(forLocal: model), hw: hardware, ctx: settings.resolvedCtx,
            kvScale: (Estimator.kvTypeScale(settings.cacheTypeK) + Estimator.kvTypeScale(settings.cacheTypeV)) / 2,
            multiGPU: settings.multiGPU || settings.gpuList.count >= 2,
            tensorSplit: settings.splitMode == "tensor", ncmoeOverride: settings.ncmoe)
    }

    @ViewBuilder private var tabContent: some View {
        switch tab {
        case .configuration:
            ServerConfigurationWorkspace(server: server, showAdvanced: $showAdvanced)
        case .performance:
            ServerPerformanceWorkspace(server: server)
        case .logs:
            ServerLogView(server: server)
                .frame(minHeight: 560)
                .cardSurface()
        case .api:
            ServerAPIWorkspace(server: server)
        case .integrations:
            ServerIntegrationsWorkspace(server: server)
        }
    }
}

private struct ServerDetailHero: View {
    @ObservedObject var server: ServerController
    @EnvironmentObject private var manager: ServerManager
    @EnvironmentObject private var models: ModelStore
    @EnvironmentObject private var control: ControlPanelState
    @AppStorage(SettingsKeys.modelPath) private var globalModelPath = ""
    @AppStorage(SettingsKeys.ncmoe) private var globalNcmoe = 0
    @State private var inspectedModel: LocalModel?

    var body: some View {
        let settings = server.effectiveSettings()
        let model = ModelName.forPath(settings.modelPath)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 22) {
                identity(model, settings: settings)
                Divider().frame(height: 116)
                statusAndActions(settings)
            }
            VStack(alignment: .leading, spacing: 18) {
                identity(model, settings: settings)
                Divider()
                statusAndActions(settings)
            }
        }
        .padding(20)
        .cardSurface()
        .sheet(item: $inspectedModel) { model in
            LocalModelDetailsSheet(model: model)
        }
    }

    private func identity(_ model: ModelName, settings: ServerSettings) -> some View {
        HStack(alignment: .top, spacing: 16) {
            ModelBrandIcon(name: settings.modelPath, size: 54)
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Text(settings.modelPath.isEmpty ? "No model" : model.title)
                        .font(.system(size: 23, weight: .bold))
                    modelMenu
                }
                Text(model.quant.isEmpty ? "Configure a model for this instance" : model.quant)
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                HStack(spacing: 7) {
                    if let params = model.paramsB { chip(String(format: "%.1fB params", params), "atom") }
                    chip(model.badges.contains("Vision") ? "Vision" : "Text & Chat", "bubble.left")
                    chip(model.family, "cpu")
                    chip("GGUF", "shippingbox")
                }
                Text(description(for: model))
                    .font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(2)
                if let local = localModel(at: settings.modelPath) {
                    Button("View model details" + "  →") {
                        inspectedModel = local
                    }
                    .buttonStyle(.plain).foregroundStyle(Color.appAccent).font(.system(size: 13, weight: .medium))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chip(_ text: String, _ icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(WorkspaceStyle.inset, in: Capsule())
            .overlay(Capsule().strokeBorder(WorkspaceStyle.border))
    }

    private func description(for model: ModelName) -> String {
        if model.badges.contains("Coder") {
            return "Local model specialized in coding and tool-driven work."
        }
        if model.badges.contains("Vision") {
            return "Local multimodal model for text, images and conversation."
        }
        return "Local model for chat, writing and everyday tasks."
    }

    private func localModel(at path: String) -> LocalModel? {
        guard !path.isEmpty else { return nil }
        let target = URL(fileURLWithPath: path).standardizedFileURL.path
        if let model = models.models.first(where: { $0.url.standardizedFileURL.path == target }) {
            return model
        }
        guard FileManager.default.fileExists(atPath: target) else { return nil }
        let url = URL(fileURLWithPath: target)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        return LocalModel(url: url, name: url.lastPathComponent, sizeBytes: size)
    }

    private func statusAndActions(_ settings: ServerSettings) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 20) {
                statusSummary
                Spacer(minLength: 12)
                serverActions(settings)
            }
            VStack(alignment: .leading, spacing: 14) {
                statusSummary
                serverActions(settings)
            }
        }
        .frame(minWidth: 410, maxWidth: 520, alignment: .leading)
    }

    private var statusSummary: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            VStack(alignment: .leading, spacing: 3) {
                ServerStateBadge(state: server.state)
                    .font(.system(size: 15, weight: .semibold))
                if let started = server.startedAt {
                    Text("Uptime \(duration(from: started, to: context.date))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func serverActions(_ settings: ServerSettings) -> some View {
        GlassActionGroup {
            ServerWebUIButton(server: server)
                .glassButton()
            Button { server.restart(server.effectiveSettings()) } label: {
                Label("Restart", systemImage: "arrow.clockwise")
            }
            .glassButton()
            .disabled(server.state != .running)
            .opacity(server.state == .running ? 1 : 0.48)
            .help(server.state == .running
                  ? "Restart this server"
                  : "Available while the server is running")
            if server.state == .running || server.state == .starting {
                Button { server.stop() } label: {
                    Label("Stop server", systemImage: "stop.fill")
                }.glassButton(prominent: true)
            } else {
                Button { server.start(settings) } label: {
                    Label("Start server", systemImage: "play.fill")
                }.glassButton(prominent: true)
                    .disabled(settings.routerMode ? models.models.isEmpty : settings.modelPath.isEmpty)
            }
            if server.state == .running || server.profile != nil {
                Menu {
                    if server.profile != nil {
                        Button("Delete server", systemImage: "trash", role: .destructive) {
                            manager.removeServer(server.id)
                            control.serverAnchor = nil
                        }
                    }
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).glassButton()
            }
        }
    }

    private var modelMenu: some View {
        // Read once: inside the ForEach this was one full settings read per model.
        let current = server.effectiveSettings().modelPath
        return Menu {
            if models.models.isEmpty {
                Text("No downloaded models")
            } else {
                ForEach(ModelFamilyGroup.grouped(models.models)) { group in
                    Section(group.isOther ? "Others" : group.family) {
                        ForEach(group.models) { local in
                            Button {
                                selectModel(local.url.path)
                            } label: {
                                Label(ModelName.forPath(local.url.path).display,
                                      systemImage: current == local.url.path ? "checkmark" : "cube")
                            }
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .disabled(server.state == .running || server.state == .starting)
        .help("Change this server's model")
    }

    private func selectModel(_ path: String) {
        let suggested = Estimator.ncmoeForSelection(path: path, models: models.models)
        let threads = Estimator.threadsForSelection(path: path)
        if server.profile == nil {
            globalModelPath = path
            globalNcmoe = suggested
            if let threads { UserDefaults.standard.set(threads, forKey: SettingsKeys.threads) }
        } else {
            server.profile?.selectInstanceModel(path: path, ncmoe: suggested, threads: threads)
            manager.persist()
        }
    }

    private func duration(from start: Date, to end: Date) -> String {
        let minutes = max(Int(end.timeIntervalSince(start)) / 60, 0)
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}

private struct ServerDetailTabs: View {
    @Binding var selection: ServerDetailView.Tab

    var body: some View {
        GlassSegmentedControl(selection: $selection, segments: [
            .init(value: .configuration, title: "Configuration", systemImage: "slider.horizontal.3"),
            .init(value: .performance, title: "Performance", systemImage: "chart.xyaxis.line"),
            .init(value: .logs, title: "Logs", systemImage: "doc.text"),
            .init(value: .api, title: "API", systemImage: "chevron.left.forwardslash.chevron.right"),
            .init(value: .integrations, title: "Integrations", systemImage: "point.3.connected.trianglepath.dotted")
        ])
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct ServerConfigurationWorkspace: View {
    @ObservedObject var server: ServerController
    @Binding var showAdvanced: Bool
    @EnvironmentObject private var manager: ServerManager
    @EnvironmentObject private var models: ModelStore
    @EnvironmentObject private var profileStore: ProfileStore

    @AppStorage(SettingsKeys.modelPath) private var globalModelPath = ""
    @AppStorage(SettingsKeys.port) private var globalPort = 8080
    @AppStorage(SettingsKeys.ctx) private var globalContext = 16384
    @AppStorage(SettingsKeys.contextAutomatic) private var globalContextAutomatic = false
    @AppStorage(SettingsKeys.gpuIndex) private var globalGPU = -1
    @AppStorage(SettingsKeys.gpuList) private var globalGPUList = ""
    @AppStorage(SettingsKeys.localNetworkDiscovery) private var globalDiscovery = false
    @AppStorage(SettingsKeys.parallelSlots) private var globalParallel = 1
    @AppStorage(SettingsKeys.embeddings) private var globalEmbeddings = false
    @AppStorage(SettingsKeys.uiMcpProxy) private var globalMCP = false
    @AppStorage(SettingsKeys.routerMode) private var globalRouter = false
    @AppStorage(SettingsKeys.routerModelsMax) private var globalRouterMax = 1
    @AppStorage(SettingsKeys.extraArgs) private var globalExtraArgs = ""
    @AppStorage(SettingsKeys.ubatch) private var globalUbatch = 0
    @AppStorage(SettingsKeys.ncmoe) private var globalNcmoe = 0
    @AppStorage(SettingsKeys.loadVision) private var globalVision = true
    @AppStorage(SettingsKeys.flashAttn) private var globalFlashAttention = "auto"
    @AppStorage(SettingsKeys.faAmd) private var globalAMDFlashAttention = ServerSettings.defaultFaAmd
    @State private var profileSelection = "current"

    private var busy: Bool { server.state == .running || server.state == .starting }
    var body: some View {
        let settings = server.effectiveSettings()
        VStack(alignment: .leading, spacing: 14) {
            AdaptiveTwoUp(threshold: 900) {
                serverSettingsCard(settings)
            } second: {
                engineCard(settings)
            }
            modelConfigurationCard(settings)
            if showAdvanced {
                HStack {
                    if server.profile != nil {
                        ServerDeleteButton(presentation: .labeled) {
                            manager.removeServer(server.id)
                        }
                    }
                    Spacer()
                    Button { resetOverrides() } label: {
                        Label("Reset to defaults", systemImage: "arrow.counterclockwise")
                    }.glassButton()
                    Button { manager.persist() } label: {
                        Label("Save changes", systemImage: "checkmark")
                    }.glassButton(prominent: true)
                }
            }
        }
    }

    private func serverSettingsCard(_ settings: ServerSettings) -> some View {
        DetailPanel(title: "Server settings",
                    subtitle: "Core settings for this server instance.", icon: "server.rack", fill: true) {
            ServerSettingRow(icon: "shippingbox", title: "Model") {
                KestrelDropdown(selection: modelSelection(settings), options: modelOptions,
                             placeholder: "Choose a model", listWidth: 390)
            }
            if showAdvanced {
                ServerSettingRow(icon: "number.square", title: "Port") {
                    TextField("", value: port(settings), format: .number.grouping(.never))
                        .multilineTextAlignment(.trailing).workspaceTextField(width: 126)
                        .accessibilityLabel("Port")
                }
            }
            ServerSettingRow(icon: "doc.plaintext", title: "Context length") {
                KestrelDropdown(selection: contextChoice(settings), options: contextOptions, width: 180)
            }
            ServerSettingRow(icon: "wifi", title: "Discoverable on local network") {
                Toggle("Discoverable on local network",
                       isOn: discovery(settings)).labelsHidden().toggleStyle(.switch)
            }
            if showAdvanced {
                ServerSettingRow(icon: "number", title: "Request limit",
                                 detail: "Requests processed in parallel") {
                    requestLimitMenu(settings)
                }
            }
        }
        .disabled(busy)
    }

    private func engineCard(_ settings: ServerSettings) -> some View {
        DetailPanel(title: "Engine and hardware",
                    subtitle: "Execution profile and acceleration.", icon: "gearshape", fill: true) {
            if showAdvanced {
                ServerSettingRow(icon: "slider.horizontal.3", title: "Engine profile") {
                    profileMenu
                }
            }
            ServerSettingRow(icon: "cpu", title: "GPU") {
                GPUSelectionMenu(gpuIndex: gpu(settings), gpuList: gpuList(settings))
            }
            ServerSettingRow(icon: "arrow.triangle.2.circlepath", title: "Router (multi-model)",
                             detail: "Routes requests across local models") {
                Toggle("Multi-model router",
                       isOn: router(settings)).labelsHidden().toggleStyle(.switch)
            }
            if router(settings).wrappedValue {
                ServerSettingRow(icon: "square.stack.3d.up", title: "Models loaded at once") {
                    Stepper("\(routerMax(settings).wrappedValue)", value: routerMax(settings), in: 1...4).fixedSize()
                }
            }
            if showAdvanced {
                Divider().padding(.vertical, 3)
                Label("Services and advanced options", systemImage: "slider.horizontal.3")
                    .font(.system(size: 14, weight: .semibold))
                ServerSettingRow(icon: "point.3.connected.trianglepath.dotted", title: "Embeddings server",
                                 detail: server.profile == nil
                                 ? "Only on a dedicated second server (Servers → Add): the primary serves chat and never launches embeddings-only."
                                 : "Exposes an OpenAI-compatible endpoint") {
                    Toggle("Embeddings server",
                           isOn: embeddings(settings)).labelsHidden().toggleStyle(.switch)
                        // The launch-args guard drops --embeddings on the
                        // primary port (Server.swift): that server must never
                        // stop serving chat. The control is inert there, so it
                        // is disabled with a pointer to add a second server
                        // instead of silently ignoring the flip.
                        .disabled(server.profile == nil)
                }
                ServerSettingRow(icon: "network", title: "MCP proxy for the web interface",
                                 detail: "Allows MCP through the web interface") {
                    Toggle("MCP proxy for the web interface",
                           isOn: mcpProxy(settings)).labelsHidden().toggleStyle(.switch)
                }
                ServerSettingRow(icon: "terminal", title: "Extra arguments") {
                    TextField("--no-warmup -np 2", text: extraArgs(settings))
                        .font(.system(.callout, design: .monospaced))
                        .workspaceTextField(width: 330)
                }
            }
        }
        .disabled(busy)
    }

    private func modelConfigurationCard(_ settings: ServerSettings) -> some View {
        DetailPanel(title: "Model configuration",
                    subtitle: "Model-specific parameters for the selected model.", icon: "cube") {
            if showAdvanced || ServerSettings.modelIsMoE(at: settings.modelPath) {
                AdaptiveTwoUp(threshold: 820, spacing: 12) {
                    modelRuntimeGroup(settings)
                } second: {
                    modelAccelerationGroup(settings)
                }
            } else {
                modelAccelerationGroup(settings)
            }
            if !settings.modelPath.isEmpty {
                HStack(spacing: 10) {
                    Label("Detected", systemImage: "checkmark.seal")
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            TagBadge(text: ModelName.forPath(settings.modelPath).quant.isEmpty ? "GGUF" : ModelName.forPath(settings.modelPath).quant,
                                     icon: "shippingbox", color: .secondary)
                            if ServerSettings.modelIsMoE(at: settings.modelPath) { TagBadge(text: "MoE", icon: "square.stack.3d.up", color: .purple) }
                            if ServerSettings.mightSupportVision(modelPath: settings.modelPath) { TagBadge(text: "Vision", icon: "eye", color: .purple) }
                            if showAdvanced && ServerSettings.modelUsesMTP(at: settings.modelPath) { TagBadge(text: "MTP", icon: "hare.fill", color: .green) }
                            if showAdvanced && ServerSettings.dflashDraftPath(forModel: settings.modelPath) != nil { TagBadge(text: "DFlash", icon: "bolt.fill", color: .orange) }
                        }
                    }
                    Spacer(minLength: 8)
                    Label(settings.ncmoe > 0 && ServerSettings.modelIsMoE(at: settings.modelPath)
                          ? "RAM limited"
                          : "VRAM limited",
                          systemImage: "gauge.with.needle")
                        .font(.caption).foregroundStyle(.secondary).fixedSize()
                }
                .padding(.horizontal, 12).frame(minHeight: 42)
                .background(WorkspaceStyle.inset, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                SpecMetricsView(port: settings.port)
            }
        }
        .disabled(busy)
    }

    private func modelRuntimeGroup(_ settings: ServerSettings) -> some View {
        ModelConfigurationGroup(title: "Runtime", icon: "memorychip") {
            if showAdvanced {
                ServerSettingRow(icon: "square.stack.3d.down.right", title: "Micro-batch",
                                 detail: "Balances throughput and memory") {
                    KestrelDropdown(selection: ubatch(settings), options: ubatchOptions, width: 184, listWidth: 250)
                }
                if settings.ubatchOverflow {
                    Label("The chosen micro-batch does not fit in VRAM next to weights, KV and compute at the current window; lower the micro-batch or the context.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            if ServerSettings.modelIsMoE(at: settings.modelPath) {
                if showAdvanced { Divider() }
                ServerSettingRow(icon: "cpu", title: "MoE experts on CPU",
                                 detail: "Trades system memory for lower VRAM use") {
                    CompactIntegerStepper(value: ncmoe(settings), range: 0...99)
                }
            }
        }
    }

    private func modelAccelerationGroup(_ settings: ServerSettings) -> some View {
        ModelConfigurationGroup(title: "Capabilities and acceleration", icon: "bolt.horizontal") {
            if ServerSettings.mightSupportVision(modelPath: settings.modelPath) {
                ServerSettingRow(icon: "photo", title: "Vision model",
                                 detail: "Visual projector used for images") {
                    VisionProjectorControl(modelPath: settings.modelPath, layout: .detail,
                                           loadEnabled: vision(settings))
                }
            }
            if settings.serverBinary == ServerSettings.defaultBinary {
                if ServerSettings.mightSupportVision(modelPath: settings.modelPath) { Divider() }
                ServerSettingRow(icon: "bolt.horizontal.fill", title: "Flash Attention",
                                 detail: "AMD acceleration through Metal") {
                    Toggle("Flash Attention", isOn: amdFlashAttention(settings))
                        .labelsHidden().toggleStyle(.switch)
                }
            } else {
                if ServerSettings.mightSupportVision(modelPath: settings.modelPath) { Divider() }
                ServerSettingRow(icon: "bolt.horizontal.fill", title: "Flash Attention",
                                 detail: "External engine configuration") {
                    KestrelDropdown(selection: flashAttention(settings), options: flashAttentionOptions, width: 150)
                }
            }
            if showAdvanced && ServerSettings.modelUsesMTP(at: settings.modelPath) {
                Divider()
                ServerSettingRow(icon: "hare.fill", title: "MTP",
                                 detail: "Multi-token prediction") {
                    MTPControl(modelPath: settings.modelPath)
                }
            }
            if showAdvanced && ServerSettings.dflashDraftPath(forModel: settings.modelPath) != nil {
                Divider()
                ServerSettingRow(icon: "bolt.fill", title: "DFlash",
                                 detail: "Speculative draft decoding") {
                    DflashControl(modelPath: settings.modelPath, layout: .detail)
                        .environmentObject(server)
                }
            }
            if showAdvanced && !ServerSettings.mightSupportVision(modelPath: settings.modelPath) &&
                !ServerSettings.modelUsesMTP(at: settings.modelPath) &&
                ServerSettings.dflashDraftPath(forModel: settings.modelPath) == nil {
                Label("This model does not declare optional accelerators.",
                      systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary).padding(.vertical, 9)
            }
        }
    }

    private var profileMenu: some View {
        KestrelDropdown(selection: $profileSelection, options: profileOptions)
        .onChange(of: profileSelection) { _, value in
            guard value != "current",
                  let profile = profileStore.profiles.first(where: { $0.id.uuidString == value }) else { return }
            applyProfile(profile)
        }
    }

    private func requestLimitMenu(_ settings: ServerSettings) -> some View {
        KestrelDropdown(selection: parallel(settings), options: requestLimitOptions)
    }

    private var modelOptions: [KestrelDropdown<String>.Option] {
        [.init(value: "", title: "No model", systemImage: "nosign")] +
        models.models.map { local in
            let parsed = ModelName.forPath(local.url.path)
            return .init(value: local.url.path, title: parsed.display,
                         subtitle: URL(fileURLWithPath: local.url.path).lastPathComponent,
                         systemImage: "cube")
        }
    }

    private var profileOptions: [KestrelDropdown<String>.Option] {
        [.init(value: "current", title: "Current settings", systemImage: "slider.horizontal.3")] +
        profileStore.profiles.map { .init(value: $0.id.uuidString, title: $0.name, systemImage: "person.crop.circle") }
    }

    private var contextOptions: [KestrelDropdown<String>.Option] {
        [.init(value: "automatic", title: "Automatic",
               subtitle: "Computed at launch from model and VRAM", systemImage: "wand.and.stars")] +
        [8192, 16384, 32768, 65536].map {
            .init(value: String($0), title: "\($0 / 1024)k", systemImage: "doc.plaintext")
        }
    }

    private var flashAttentionOptions: [KestrelDropdown<String>.Option] {
        [
            .init(value: "auto", title: "Automatic"),
            .init(value: "on", title: "On"),
            .init(value: "off", title: "Off")
        ]
    }

    private var requestLimitOptions: [KestrelDropdown<Int>.Option] {
        [.init(value: 0, title: "Unlimited")] + (1...8).map { value in
            .init(value: value, title: value == 1 ? "1 request" : "\(value) requests")
        }
    }

    private var ubatchOptions: [KestrelDropdown<Int>.Option] {
        ServerSettings.ubatchOptions.map { .init(value: $0, title: ServerSettings.ubatchLabel($0)) }
    }


    private func hardwareTile(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.title3).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(WorkspaceStyle.inset, in: RoundedRectangle(cornerRadius: 8))
    }

    private func applyProfile(_ profile: Profile) {
        if server.profile == nil {
            profileStore.apply(profile)
        } else {
            var copy = profile
            copy.name = server.name
            copy.port = server.profile?.port ?? profile.port
            server.profile = copy
            manager.schedulePersist()
        }
    }

    private func resetOverrides() {
        guard var profile = server.profile else {
            globalContext = 16384; globalGPU = -1; globalGPUList = ""; globalDiscovery = false
            globalContextAutomatic = false; globalFlashAttention = "auto"; globalAMDFlashAttention = ServerSettings.defaultFaAmd
            globalParallel = 1; globalEmbeddings = false; globalMCP = false; globalRouter = false
            globalRouterMax = 1; globalExtraArgs = ""; globalUbatch = 0
            return
        }
        profile.pinned = [Profile.Pin.model]
        server.profile = profile
        manager.persist()
    }

    private func addedBinding<T>(_ keyPath: WritableKeyPath<Profile, T>, fallback: T,
                                 pin key: String? = nil) -> Binding<T> {
        Binding(get: { server.profile?[keyPath: keyPath] ?? fallback }, set: { value in
            server.profile?[keyPath: keyPath] = value
            if let key { pin(key) }
            manager.schedulePersist()
        })
    }

    private func pin(_ key: String) {
        guard var pins = server.profile?.pinned else { return }
        if !pins.contains(key) { pins.append(key); server.profile?.pinned = pins }
    }

    private func port(_ settings: ServerSettings) -> Binding<Int> {
        server.profile == nil ? $globalPort : addedBinding(\.port, fallback: settings.port)
    }
    private func modelSelection(_ settings: ServerSettings) -> Binding<String> {
        Binding(get: { settings.modelPath }, set: { path in
            server.selectModel(path: path,
                               ncmoe: Estimator.ncmoeForSelection(path: path, models: models.models),
                               threads: Estimator.threadsForSelection(path: path))
            manager.schedulePersist()
        })
    }
    private func contextChoice(_ settings: ServerSettings) -> Binding<String> {
        Binding(get: {
            settings.contextAutomatic ? "automatic" : String(settings.ctx)
        }, set: { value in
            let automatic = value == "automatic"
            // Auto keeps the configured value as the solver's ceiling — it
            // no longer rewrites 16384 behind the operator's back; the
            // launch path computes what actually fits (ServerSettings.resolvedCtx).
            let amount = automatic ? settings.ctx : (Int(value) ?? settings.ctx)
            if server.profile == nil {
                globalContextAutomatic = automatic
                globalContext = amount
            } else {
                server.profile?.contextAutomatic = automatic
                server.profile?.ctx = amount
                pin(Profile.Pin.ctx)
                manager.schedulePersist()
            }
        })
    }
    private func flashAttention(_ settings: ServerSettings) -> Binding<String> {
        server.profile == nil
            ? $globalFlashAttention
            : addedBinding(\.flashAttn, fallback: settings.flashAttn, pin: Profile.Pin.flashAttention)
    }
    private func amdFlashAttention(_ settings: ServerSettings) -> Binding<Bool> {
        server.profile == nil
            ? $globalAMDFlashAttention
            : addedBinding(\.faAmd, fallback: settings.faAmd, pin: Profile.Pin.flashAttention).optionalValue(default: ServerSettings.defaultFaAmd)
    }
    private func discovery(_ settings: ServerSettings) -> Binding<Bool> { server.profile == nil ? $globalDiscovery : addedBinding(\.localNetworkDiscovery, fallback: settings.localNetworkDiscovery, pin: Profile.Pin.discovery).optionalValue(default: false) }
    private func parallel(_ settings: ServerSettings) -> Binding<Int> { server.profile == nil ? $globalParallel : addedBinding(\.parallelSlots, fallback: settings.parallelSlots, pin: Profile.Pin.parallelSlots).optionalValue(default: 1) }
    private func embeddings(_ settings: ServerSettings) -> Binding<Bool> { server.profile == nil ? $globalEmbeddings : addedBinding(\.embeddings, fallback: settings.embeddings, pin: Profile.Pin.embeddings).optionalValue(default: false) }
    private func mcpProxy(_ settings: ServerSettings) -> Binding<Bool> { server.profile == nil ? $globalMCP : addedBinding(\.uiMcpProxy, fallback: settings.uiMcpProxy, pin: Profile.Pin.uiMcpProxy).optionalValue(default: false) }
    private func router(_ settings: ServerSettings) -> Binding<Bool> { server.profile == nil ? $globalRouter : addedBinding(\.routerMode, fallback: settings.routerMode, pin: Profile.Pin.router).optionalValue(default: false) }
    private func routerMax(_ settings: ServerSettings) -> Binding<Int> { server.profile == nil ? $globalRouterMax : addedBinding(\.routerModelsMax, fallback: settings.routerModelsMax, pin: Profile.Pin.router).optionalValue(default: 1) }
    private func extraArgs(_ settings: ServerSettings) -> Binding<String> { server.profile == nil ? $globalExtraArgs : addedBinding(\.extraArgs, fallback: settings.extraArgs, pin: Profile.Pin.extraArgs) }
    private func ubatch(_ settings: ServerSettings) -> Binding<Int> { server.profile == nil ? $globalUbatch : addedBinding(\.ubatch, fallback: settings.ubatch, pin: Profile.Pin.ubatch).optionalValue(default: 0) }
    private func ncmoe(_ settings: ServerSettings) -> Binding<Int> { server.profile == nil ? $globalNcmoe : addedBinding(\.ncmoe, fallback: settings.ncmoe, pin: Profile.Pin.moe) }
    private func vision(_ settings: ServerSettings) -> Binding<Bool> { server.profile == nil ? $globalVision : addedBinding(\.loadVision, fallback: settings.loadVision, pin: Profile.Pin.vision).optionalValue(default: true) }
    private func gpu(_ settings: ServerSettings) -> Binding<Int> { server.profile == nil ? $globalGPU : addedBinding(\.gpuIndex, fallback: settings.gpuIndex, pin: Profile.Pin.gpu) }
    private func gpuList(_ settings: ServerSettings) -> Binding<[Int]> {
        if server.profile == nil {
            return Binding(get: { ServerSettings.gpuList(fromCSV: globalGPUList) },
                           set: { globalGPUList = $0.map(String.init).joined(separator: ",") })
        }
        return addedBinding(\.gpuList, fallback: settings.gpuList, pin: Profile.Pin.gpu).optionalValue(default: [])
    }
}

private extension Binding {
    /// `Wrapped` must be Sendable: both closures of the produced Binding are
    /// @Sendable and capture the value.
    func optionalValue<Wrapped: Sendable>(default defaultValue: Wrapped) -> Binding<Wrapped> where Value == Wrapped? {
        Binding<Wrapped>(get: { wrappedValue ?? defaultValue }, set: { wrappedValue = $0 })
    }
}

private struct ServerSettingRow<Control: View>: View {
    let icon: String
    let title: String
    var detail: String? = nil
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: icon).frame(width: 19).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                if let detail {
                    Text(detail).font(.caption2).foregroundStyle(.secondary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            control
        }.frame(minHeight: detail == nil ? 36 : 44)
    }
}

private struct DetailPanel<Content: View>: View {
    let title: String
    let subtitle: String
    let icon: String
    var fill = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.system(size: 16, weight: .semibold))
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
            Divider()
            content
        }.padding(16).frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil, alignment: .topLeading).cardSurface()
    }
}

private struct ModelConfigurationGroup<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 2)
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(WorkspaceStyle.inset, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(WorkspaceStyle.border.opacity(0.7)))
    }
}

private struct CompactIntegerStepper: View {
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        HStack(spacing: 0) {
            stepButton("minus", enabled: value > range.lowerBound) { value -= 1 }
            Text("\(value)")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .frame(width: 42)
            stepButton("plus", enabled: value < range.upperBound) { value += 1 }
        }
        .frame(height: 32)
        .background(WorkspaceStyle.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(WorkspaceStyle.border))
    }

    private func stepButton(_ image: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: image).font(.system(size: 10, weight: .bold)).frame(width: 30, height: 30)
        }
        .buttonStyle(.plain).foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.35))
        .disabled(!enabled)
    }
}

private struct ServerPerformanceWorkspace: View {
    @ObservedObject var server: ServerController
    @EnvironmentObject private var vram: VRAMMonitor

    var body: some View {
        AdaptiveTwoUp(threshold: 820) { throughput } second: { resources }
    }

    private var throughput: some View {
        DetailPanel(title: "Inference performance",
                    subtitle: "Measurements from the current session.", icon: "chart.xyaxis.line") {
            ServerSettingRow(icon: "text.alignleft", title: "Prompt processing") {
                Text(server.promptSpeed.map { String(format: "%.1f t/s", $0) } ?? "—").monospacedDigit()
            }
            ServerSettingRow(icon: "bolt.fill", title: "Generation") {
                Text(server.genSpeed.map { String(format: "%.1f t/s", $0) } ?? "—").monospacedDigit()
            }
            ServerSettingRow(icon: "checkmark.circle", title: "Completed requests") {
                Text("\(server.requestCount)").monospacedDigit()
            }
            if server.genHistory.count > 1 {
                DashboardMetric(title: "Generation history", icon: "waveform.path.ecg",
                                value: server.genSpeed.map { String(format: "%.1f t/s", $0) } ?? "—",
                                detail: "Latest measurements",
                                history: Array(server.genHistory.suffix(28)))
            }
        }
    }

    private var resources: some View {
        DetailPanel(title: "Resources",
                    subtitle: "Lightweight telemetry reported by the system.", icon: "gauge.with.needle") {
            ServerSettingRow(icon: "memorychip", title: "VRAM") {
                Text(String(format: "%.1f / %.0f GB", vram.usedMB / 1024, vram.totalMB / 1024)).monospacedDigit()
            }
            ProgressView(value: vram.fraction).tint(Color.appAccent)
            ServerSettingRow(icon: "cpu", title: "GPU activity") {
                Text(vram.activityPercent.map { String(format: "%.0f%%", $0) } ?? "Unavailable")
                    .monospacedDigit()
            }
            ServerSettingRow(icon: "internaldrive", title: "System memory") {
                Text(String(format: "%.1f / %.0f GB", vram.memoryUsedMB / 1024, vram.memoryTotalMB / 1024)).monospacedDigit()
            }
            ProgressView(value: vram.memoryFraction).tint(Color.chartSecondary)
        }
    }
}

private struct ServerAPIWorkspace: View {
    @ObservedObject var server: ServerController

    var body: some View {
        let settings = server.effectiveSettings()
        AdaptiveTwoUp(threshold: 820) { endpointCard(settings) } second: { routesCard }
    }

    private func endpointCard(_ settings: ServerSettings) -> some View {
        DetailPanel(title: "API connection",
                    subtitle: "Compatible with OpenAI clients.", icon: "network") {
            ServerSettingRow(icon: "link", title: "Base URL") {
                Text(verbatim: "http://127.0.0.1:\(settings.port)/v1")
                    .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
            }
            ServerSettingRow(icon: "wifi", title: "Access") {
                Text(settings.localNetworkDiscovery ? "Local network" : "This Mac only")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString("http://127.0.0.1:\(settings.port)/v1", forType: .string) } label: {
                    Label("Copy URL", systemImage: "doc.on.doc")
                }.glassButton()
                ServerWebUIButton(server: server)
                    .glassButton(prominent: true)
            }
        }
    }

    private var routesCard: some View {
        DetailPanel(title: "Available routes",
                    subtitle: "Endpoints exposed by llama.cpp.", icon: "chevron.left.forwardslash.chevron.right") {
            apiRoute("POST", "/v1/chat/completions", "Chat and generation")
            apiRoute("GET", "/v1/models", "Available models")
            apiRoute("POST", "/v1/embeddings", "Embedding vectors")
            apiRoute("GET", "/health", "Server health")
        }
    }

    private func apiRoute(_ method: String, _ path: String, _ detail: String) -> some View {
        HStack(spacing: 10) {
            Text(method).font(.caption2.bold()).foregroundStyle(Color.appAccent).frame(width: 34)
            Text(path).font(.system(.caption, design: .monospaced))
            Spacer()
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical, 5)
    }
}

private struct ServerIntegrationsWorkspace: View {
    @ObservedObject var server: ServerController
    @EnvironmentObject private var models: ModelStore

    var body: some View {
        let settings = server.effectiveSettings()
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 310), spacing: 14)], spacing: 14) {
            integration("point.3.connected.trianglepath.dotted", "Embeddings",
                        "Semantic search and RAG applications.",
                        // Same condition the launch-args builder uses: the
                        // primary server never launches --embeddings, so its
                        // card must not claim Enabled for the flag alone.
                        settings.embeddings && settings.port != ServerSettings.fromDefaults().port,
                        rows: [("Endpoint", "POST /v1/embeddings"),
                               ("Model", ModelName.forPath(settings.modelPath).title),
                               ("Format", "OpenAI compatible")])
            integration("network", "MCP", "Tool bridge for the engine web interface.", settings.uiMcpProxy,
                        rows: [("Transport", "HTTP / SSE"),
                               ("Scope", settings.localNetworkDiscovery ? "Local network" : "This Mac only"),
                               ("Client", "Engine web interface")])
            integration("arrow.triangle.2.circlepath", "Model router",
                        "Model selection on each request.", settings.routerMode,
                        rows: [("Local models", "\(models.models.count)"),
                               ("Loaded at once", "\(settings.routerModelsMax)"),
                               ("Discovery", "GET /v1/models")])
            integration("safari", "Web interface",
                        "Web chat bundled with the engine.", server.state == .running,
                        rows: [("URL", "http://127.0.0.1:\(settings.port)"),
                               ("Status", server.state == .running ? "Available" : "Start the server to use"),
                               ("Access", settings.localNetworkDiscovery ? "Local network" : "This Mac only")],
                        openWeb: true)
        }
    }

    private func integration(_ icon: String, _ title: String, _ description: String, _ enabled: Bool,
                             rows: [(String, String)], openWeb: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: icon).font(.title2).foregroundStyle(Color.appAccent)
                Spacer()
                Label(enabled ? "Enabled" : "Disabled",
                      systemImage: enabled ? "checkmark.circle.fill" : "circle")
                    .font(.caption.weight(.medium)).foregroundStyle(enabled ? .green : .secondary)
            }
            Text(title).font(.headline)
            Text(description).font(.callout).foregroundStyle(.secondary)
            Divider()
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline) {
                    Text(row.0).foregroundStyle(.secondary)
                    Spacer(minLength: 10)
                    Text(row.1).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }.font(.system(size: 12))
            }
            if openWeb {
                ServerWebUIButton(server: server)
                    .glassButton(prominent: true)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }.padding(16).frame(maxWidth: .infinity, minHeight: 230, alignment: .topLeading).cardSurface()
    }
}
