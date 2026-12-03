// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import Charts

// MARK: - Settings

enum SettingsDestination: Hashable {
    case general, models, inference, speech, advanced
}

struct SettingsView: View {
    @EnvironmentObject var server: ServerController
    @EnvironmentObject var manager: ServerManager
    @EnvironmentObject var profileStore: ProfileStore
    @EnvironmentObject var control: ControlPanelState
    @EnvironmentObject var models: ModelStore

    @AppStorage(SettingsKeys.engineKind) private var engineKind = ServerSettings.engineKind
    @AppStorage(SettingsKeys.serverBinary) private var serverBinary = ""
    @AppStorage(SettingsKeys.faAmd) private var faAmd = ServerSettings.defaultFaAmd
    @AppStorage(SettingsKeys.prefetchExperts) private var prefetchExperts = true
    @AppStorage(SettingsKeys.ubatch) private var ubatch = 0
    @AppStorage(SettingsKeys.routerMode) private var routerMode = false
    @AppStorage(SettingsKeys.dynamicMoe) private var dynamicMoe = false
    @AppStorage(SettingsKeys.dynamicMoeSlots) private var dynamicMoeSlots = 8
    @AppStorage(SettingsKeys.dynamicMoePrefetch) private var dynamicMoePrefetch = 4
    @AppStorage(SettingsKeys.dynamicMoePolicy) private var dynamicMoePolicy = "cache"
    @AppStorage(SettingsKeys.persistCache) private var persistCache = false
    @AppStorage(SettingsKeys.port) private var port = 8080
    @AppStorage(SettingsKeys.engineControlTimeoutSeconds) private var engineControlTimeoutSeconds = EngineHTTP.defaultTimeoutSeconds
    @AppStorage(SettingsKeys.ngl) private var ngl = 99
    @AppStorage(SettingsKeys.ncmoe) private var ncmoe = 0
    @AppStorage(SettingsKeys.ctx) private var ctx = 16384
    @AppStorage(SettingsKeys.threads) private var threads = 6
    @AppStorage(SettingsKeys.flashAttn) private var flashAttn = "auto"
    @AppStorage(SettingsKeys.noMmap) private var noMmap = true
    @AppStorage(SettingsKeys.jinja) private var jinja = true
    @AppStorage(SettingsKeys.vramReserve) private var vramReserve = 1024
    @AppStorage(SettingsKeys.gpuIndex) private var gpuIndex = -1
    @AppStorage(SettingsKeys.multiGPU) private var multiGPU = false
    @AppStorage(SettingsKeys.multiGPUCount) private var multiGPUCount = 0
    @AppStorage(SettingsKeys.splitMode) private var splitMode = "layer"
    @AppStorage(SettingsKeys.splitGroupSize) private var splitGroupSize = 0
    @AppStorage(SettingsKeys.mgpuEvents) private var mgpuEvents = true
    @AppStorage(SettingsKeys.mgpuPeer) private var mgpuPeer = true
    @AppStorage(SettingsKeys.gpuList) private var gpuListCSV = ""
    @AppStorage(SettingsKeys.embeddings) private var embeddings = false
    @AppStorage(SettingsKeys.forcePrivateBuffers) private var forcePrivateBuffers = false
    @AppStorage(SettingsKeys.cacheReuse) private var cacheReuse = true
    @AppStorage(SettingsKeys.cacheReuseWindowSize) private var cacheReuseWindowSize = ServerSettings.defaultCacheReuseWindowSize
    @AppStorage(SettingsKeys.extraArgs) private var extraArgs = ""
    @AppStorage(SettingsKeys.cacheTypeK) private var cacheTypeK = "f16"
    @AppStorage(SettingsKeys.cacheTypeV) private var cacheTypeV = "f16"
    @AppStorage(SettingsKeys.mlock) private var mlock = false
    @AppStorage(SettingsKeys.cacheRAM) private var cacheRAM = 2048
    @AppStorage(SettingsKeys.imageMaxTokens) private var imageMaxTokens = 0
    @AppStorage(SettingsKeys.parallelSlots) private var parallelSlots = 1
    @AppStorage(SettingsKeys.reasoningInline) private var reasoningInline = false
    @AppStorage(SettingsKeys.modelPath) private var modelPath = ""
    @AppStorage(SettingsKeys.modelsDir) private var modelsDir = ""
    @AppStorage(SettingsKeys.menuBarIcon) private var menuBarIcon = true
    @AppStorage(SettingsKeys.updateAutoCheck) private var updateAutoCheck = true
    @AppStorage(SettingsKeys.appAccent) private var appAccentRaw = AppTheme.defaultKey
    @AppStorage(SettingsKeys.menuBarGPU) private var menuBarGPU = "panel"
    @AppStorage(SettingsKeys.autoStart) private var autoStart = false
    @AppStorage(SettingsKeys.apiKeyEnabled) private var apiKeyEnabled = false
    @AppStorage(SettingsKeys.localNetworkDiscovery) private var localNetworkDiscovery = false
    /// Read once when the key row appears — never on every view-body render.
    @State private var engineAPIKey = ""
    @State private var showResetConfirm = false
    @State private var settingsTransferMessage: String?
    @State private var pendingImportData: Data?
    @State private var pendingImportRisks: [String] = []
    @State private var settingsDestination: SettingsDestination = .general

    private var availableKVTypes: [String] {
        // Only f16/q8_0/q4_0 have an FA-AMD KV kernel; the rest fall back to a much
        // slower path. An already-selected type stays listed so the field is not blank.
        if ServerSettings.isAppleSilicon { return ["f16", "q8_0", "q4_0"] }
        var types = ["f16", "q8_0", "q4_0"]
        if !modelPath.isEmpty && ServerSettings.modelSupportsTurboKV(at: modelPath) {
            types += ["turbo4", "turbo3"]
        }
        for t in [cacheTypeK, cacheTypeV] where !types.contains(t) { types.append(t) }
        return types
    }
    /// Why the chosen Turbo combination cannot run, so the warning names the actual cause
    /// instead of listing every reason Turbo might be unavailable.
    private var turboKVIncompatibleReason: String? {
        guard turboKVSelected else { return nil }
        if ServerSettings.isAppleSilicon {
            return "TurboQuant KV is only available on cards without unified memory."
        }
        if !ServerSettings.modelSupportsTurboKV(at: modelPath) {
            return "This model does not support TurboQuant KV: its attention heads do not pad to a multiple of 128."
        }
        if cacheTypeV.hasPrefix("turbo") && !cacheTypeK.hasPrefix("turbo") &&
            ServerSettings.modelUsesMLA(at: modelPath) {
            return "This model keeps keys and values in a single cache, so both must use the same type."
        }
        return nil
    }
    private var turboKVIncompatible: Bool { turboKVIncompatibleReason != nil }
    private var turboKVSelected: Bool {
        cacheTypeK.hasPrefix("turbo") || cacheTypeV.hasPrefix("turbo")
    }
    /// Quantizing the keys is what costs quality; values tolerate 4 bits. Measured
    /// within 0.5% of f16 on 4B, 8B and 35B, at 25% less cache than q8_0/q8_0.
    private var kvSuggestion: (k: String, v: String)? {
        guard !ServerSettings.isAppleSilicon, !modelPath.isEmpty,
              ServerSettings.modelSupportsTurboKV(at: modelPath),
              !ServerSettings.modelUsesMLA(at: modelPath) else { return nil }
        return ("q8_0", "turbo4")
    }
    private var serverIsStopped: Bool {
        if case .stopped = server.state { return true }
        if case .failed = server.state { return true }
        return false
    }
    // Networking is a launch flag, so restart the running server to apply it now.
    private func setDiscoverable(_ on: Bool) {
        localNetworkDiscovery = on
        if !serverIsStopped { server.restart(.fromDefaults()) }
    }
    private var currentModelIsVision: Bool {
        ModelTraitsCache.cached(for: modelPath)?.hasVision == true
    }
    private var splitSelection: [Int] { ServerSettings.gpuList(fromCSV: gpuListCSV) }
    private var peerGroupShortcuts: [(label: String, indices: [Int])] {
        GPUPeerTopology.groups(of: hardware.gpus)
    }
    /// GPUs the split will actually use, which is what decides whether a tensor split
    /// still holds its generation speed.
    private var splitTargetCount: Int {
        if splitSelection.count >= 2 { return splitSelection.count }
        return multiGPUCount > 0 ? min(multiGPUCount, hardware.gpus.count) : hardware.gpus.count
    }
    /// Widths that divide the split evenly and leave more than one row; two GPUs
    /// have none.
    private var splitGroupOptions: [Int] {
        let n = splitTargetCount
        guard n > 2 else { return [] }
        return (2..<n).filter { n % $0 == 0 }
    }
    /// macOS exposes the bridge nowhere else: linked GPUs share a Metal peer group.
    private var hasPeerLink: Bool { !hardware.peerGroups.isEmpty }
    private func toggleSplitGPU(_ i: Int) {
        var sel = Set(splitSelection)
        if sel.contains(i) { sel.remove(i) } else { sel.insert(i) }
        gpuListCSV = sel.sorted().map(String.init).joined(separator: ",")
    }
    private var kvNeedsFlashAttention: Bool { cacheTypeK != "f16" || cacheTypeV != "f16" }
    private var amdFlashActive: Bool { faAmd }
    private var dynamicMoeUIUnlocked: Bool {
        ShellWords.split(extraArgs).contains("KESTREL_MOE_UI=1")
    }
    private func dynamicMoeSlotBinding(settings: ServerSettings) -> Binding<Int> {
        Binding(
            get: { settings.effectiveDynamicMoeSlots },
            set: { v in
                guard let info = settings.dynamicMoeModelInfo else { dynamicMoeSlots = v; return }
                let floor = min(max(info.activeExpertCount, 1), info.expertCount)
                dynamicMoeSlots = min(max(v, floor), info.expertCount)
            })
    }
    private func gibLabel(_ bytes: UInt64) -> String {
        String(format: "%.2f GiB", Double(bytes) / 1_073_741_824)
    }
    private func dynamicMoeIsEffective(settings: ServerSettings) -> Bool {
        dynamicMoe && dynamicMoeUIUnlocked
            && (dynamicMoePolicy != "auto" || settings.dynamicMoeAutoRoute == .cache)
    }
    private func dynamicMoeAutoMessage(settings: ServerSettings) -> String {
        switch settings.dynamicMoeAutoRoute {
        case .cache:
            if let profile = settings.dynamicMoeOptimizationProfile {
                return profile.route == .split
                    ? "Auto uses the optimized split profile K\(profile.slots) + ring\(profile.ringSlots). The map keeps adapting during use."
                    : "Auto uses the direct K\(profile.slots) profile because the expert bank fits in the Metal window."
            }
            return "Auto selected dynamic cache: the model does not fit in VRAM with headroom and enough RAM is available."
        case .normalDense:
            return "Auto selected normal: the model is not MoE."
        case .normalFitsVRAM:
            return "Auto selected normal: the model fits in VRAM with the configured headroom."
        case .normalInsufficientRAM:
            return "Auto selected normal: there is not enough physical RAM to pin the expert bank."
        case .normalUnsupportedGPU:
            return "Auto selected normal: a compatible discrete GPU is required."
        case .normalMissingModel:
            return "Auto is waiting for a valid model before deciding."
        case .normalSplitOrRouter:
            return "Auto selected normal: Dynamic MoE does not support split or router yet."
        case .normalMissingMetadata:
            return "Auto selected normal: the GGUF does not declare layers, total experts, and active experts."
        case .normalInsufficientVRAM:
            return "Auto selected normal: even the minimum expert cache does not fit with the configured headroom."
        case .normalNoCacheBenefit:
            return "Auto selected normal: every expert in the layer is active, so the cache would not reduce VRAM."
        case .normalOversizedHostBank:
            return "Auto selected normal: the expert bank exceeds the validated Metal window for this GPU."
        }
    }

    private var engineSelection: Binding<String> {
        Binding(
            get: { engineKind },
            set: { kind in
                engineKind = kind
                if kind == "bundled" {
                    serverBinary = ""
                    faAmd = ServerSettings.defaultFaAmd
                } else {
                    faAmd = false
                    dynamicMoe = false
                }
            })
    }

    private func chooseModelsFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.directoryURL = models.directory
        if panel.runModal() == .OK, let url = panel.url {
            modelsDir = url.path
            models.refresh()
        }
    }

    var body: some View {

        VStack(spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) {
                        settingsNavigation
                        Spacer(minLength: 16)
                        settingsActions
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        ScrollView(.horizontal) { settingsNavigation }
                            .scrollIndicators(.hidden)
                        HStack { Spacer(minLength: 0); settingsActions }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)

                if manager.servers.count > 1 {
                    Label("Added servers inherit these settings except what you change in their configuration.",
                          systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 24).padding(.bottom, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

            settingsContent
        }
        .confirmationDialog(
            "Reset all options to their defaults?",
            isPresented: $showResetConfirm, titleVisibility: .visible
        ) {
            Button("Reset", role: .destructive) {
                SettingsKeys.resetOptionsToDefaults()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your downloaded models and models folder are kept.")
        }
        .alert("Settings",
               isPresented: Binding(get: { settingsTransferMessage != nil },
                                    set: { if !$0 { settingsTransferMessage = nil } })) {
            Button("OK") { settingsTransferMessage = nil }
        } message: {
            Text(settingsTransferMessage ?? "")
        }
        .confirmationDialog("This configuration spawns processes",
                            isPresented: Binding(get: { pendingImportData != nil },
                                                 set: { if !$0 { pendingImportData = nil } })) {
            Button("Import anyway") {
                if let data = pendingImportData { applyImportedSettings(data) }
                pendingImportData = nil
                pendingImportRisks = []
            }
            Button("Cancel", role: .cancel) {
                pendingImportData = nil
                pendingImportRisks = []
            }
        } message: {
            Text(("Importing would make Kestrel run:" + "\n\n")
                 + pendingImportRisks.joined(separator: "\n"))
        }
    }

    private var settingsNavigation: some View {
        GlassSegmentedControl(selection: $settingsDestination, segments: [
            .init(value: .general, title: "General", systemImage: "gearshape"),
            .init(value: .models, title: "Models", systemImage: "shippingbox"),
            .init(value: .inference, title: "Inference", systemImage: "point.3.connected.trianglepath.dotted"),
            .init(value: .speech, title: "Speech & Audio", systemImage: "waveform"),
            .init(value: .advanced, title: "Advanced", systemImage: "slider.horizontal.3")
        ])
    }

    private var settingsActions: some View {
        GlassActionGroup {
            Button("Import", systemImage: "square.and.arrow.down") {
                importSettings()
            }
            .glassButton()
            Button("Export", systemImage: "square.and.arrow.up") {
                exportSettings()
            }
            .glassButton()
            Button(role: .destructive) { showResetConfirm = true } label: {
                Label("Reset to defaults",
                      systemImage: "arrow.counterclockwise")
            }
            .glassButton()
            .tint(.red)
            .help("Returns every option (engine, GPU, inference, chat) to its default value. It does not delete models or change the models folder.")
        }
    }

    private var settingsContent: some View {
        VStack(spacing: 0) {
            settingsPanelHeader
            Divider().opacity(0.65)
            // ViewThatFits would build the whole form once per candidate, doubling
            // every control and leaving hover state on the copy that is not shown.
            GeometryReader { proxy in
                HStack(alignment: .top, spacing: 0) {
                    settingsForm
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if proxy.size.width >= 930 {
                        Divider().opacity(0.65)
                        settingsCategoryGuide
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

    private var settingsPanelHeader: some View {
        let content = categoryPanelContent
        return HStack(spacing: 12) {
            SectionGlyph(systemName: content.icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(content.title).font(.headline)
                Text(content.subtitle)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var settingsCategoryGuide: some View {
        SettingsCategoryGuide(content: settingsDestination.guideContent())
    }

    private var categoryPanelContent: (icon: String, title: String, subtitle: String) {
        switch settingsDestination {
        case .general:
            return ("desktopcomputer",
                    "Application",
                    "General application settings and behavior.")
        case .models:
            return ("memorychip",
                    "Models, GPU & memory",
                    "Profiles and options for loading models on your hardware.")
        case .inference:
            return ("square.stack.3d.up",
                    "Inference & context",
                    "Context, cache, and generation behavior.")
        case .speech:
            return ("waveform",
                    "Speech & transcription",
                    "Local audio input and transcription.")
        case .advanced:
            return ("slider.horizontal.3",
                    "Services & engine",
                    "Engine, network, embeddings, and additional options.")
        }
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Kestrel Settings.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try SettingsArchive.exportData().write(to: url, options: .atomic)
            settingsTransferMessage = "Settings exported successfully."
        } catch {
            settingsTransferMessage = error.localizedDescription
        }
    }
    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            // KES-06: a settings file can carry process-spawning config —
            // binaries, MCP commands, engine flags. Show exactly what would
            // run and require explicit approval before applying any of it.
            switch SettingsArchive.importDecision(for: data) {
            case .applyNow:
                applyImportedSettings(data)
            case .needsApproval(let risks):
                pendingImportRisks = risks
                pendingImportData = data
            case .declined(let message):
                // Census W8 (T2-2 chunk D): an archive that cannot be
                // summarized must never read as "nothing would spawn" — it
                // is declined, never auto-applied.
                settingsTransferMessage = message
            }
        } catch {
            settingsTransferMessage = error.localizedDescription
        }
    }

    private func applyImportedSettings(_ data: Data) {
        do {
            let count = try SettingsArchive.importData(data)
            settingsTransferMessage = "Imported \(count) settings. Restart the server to apply engine changes."
        } catch {
            settingsTransferMessage = error.localizedDescription
        }
    }

    @ViewBuilder private var settingsForm: some View {
        switch settingsDestination {
        case .general: generalSettings
        case .advanced: advancedSettings
        default: otherSettingsForm
        }
    }

    private var advancedSettings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {

                SettingsRowGroup {
                    SettingsRow(icon: "number", title: "Port",
                                help: "Local server port (OpenAI-compatible API and web chat).") {
                        DeferredSettingsIntegerField(value: $port, in: 1...65_535, width: 120)
                    }
                    SettingsRow(icon: "clock.badge.exclamationmark",
                                title: "Engine control timeout (s)",
                                help: "Idle bound for the engine's control requests (health probes, stream stop, slot save/restore): with no bytes for this long, the engine counts as wedged. Longer paths such as summarize pass their own explicit timeouts. Applies on next launch.") {
                        DeferredSettingsIntegerField(value: $engineControlTimeoutSeconds, in: 2...120, width: 120)
                    }
                    SettingsRow(icon: "engine.combustion",
                                title: "Inference engine",
                                help: "Bundled: official llama.cpp with the Metal kernels for AMD, recommended. External: any llama-server of yours.") {
                        KestrelDropdown(selection: engineSelection, options: [
                            .init(value: "bundled", title: "Bundled (official)"),
                            .init(value: "custom", title: "External…")
                        ], width: 200)
                    }
                    if engineSelection.wrappedValue != "custom" {
                        SettingsRow(icon: "externaldrive",
                                    title: "Remember conversations (disk cache)",
                                    help: "Saves each conversation's KV cache to disk, so reopening a chat or restarting the app skips re-processing the prompt (saves several seconds per turn on long prompts). Requires the AMD Flash Attention kernel; with quantized KV (q8_0/q4_0) the file is smaller and restore is faster. Files live in Application Support and are removed when you delete the conversation.") {
                            SettingsToggle(isOn: $persistCache)
                                .disabled(!amdFlashActive)
                        }
                    }
                    if engineSelection.wrappedValue == "custom" {
                        SettingsRow(icon: "terminal",
                                    title: "External llama-server path",
                                    help: "Path to an alternative llama-server to test other builds.") {
                            DeferredSettingsTextField("", text: $serverBinary,
                                                      width: 240, monospaced: true)
                        }
                    }
                    SettingsRow(icon: "point.3.connected.trianglepath.dotted",
                                title: "Embeddings server (--embeddings)",
                                help: "Serves /v1/embeddings for RAG clients (e.g. Obsidian Copilot), which otherwise get a 501 error. Note: llama-server dedicates the process to embeddings, so enable it with an embedding model; to keep chatting, add a second server on Home with this option.") {
                        SettingsToggle(isOn: $embeddings)
                    }
                    SettingsRow(icon: "terminal",
                                title: "Extra arguments",
                                help: "Additional llama-server arguments, space-separated. A KEY=VALUE token is applied as an environment variable. To reveal the private Dynamic MoE settings, enter KESTREL_MOE_UI=1. On GCN/Vega cards with corrupted text, GGML_METAL_WAVE64_SAFEMODE=1 forces the safe path.") {
                        DeferredSettingsTextField("", text: $extraArgs,
                                                  width: 240, monospaced: true)
                    }
                }

                if engineSelection.wrappedValue != "custom" {
                    if currentModelIsVision {
                        Label("Silently skipped while vision is on (the eye): llama.cpp cannot save/restore slots with mmproj loaded. With the eye off it works normally.",
                              systemImage: "info.circle")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if !amdFlashActive {
                        Label("Requires enabling the AMD Flash Attention kernel (above).",
                              systemImage: "info.circle")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text("Changes take effect when the server restarts.")
                    .font(.caption).foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Server log")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                    Button { control.section = .logs } label: {
                        Label("Open full log",
                              systemImage: "list.bullet.rectangle")
                    }
                    .glassButton()
                    .infoTip("The server log — with search, filters and export — lives in the Logs tab.")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// General is laid out by hand: the platform form cannot give rows a glyph or
    /// the workspace field surfaces the rest of the window uses.
    private var generalSettings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SettingsRowGroup {
                    SettingsRow(icon: "paintpalette",
                                title: "App color",
                                help: "Brand color for buttons, icons and controls across the app. Independent from the system accent color.") {
                        KestrelDropdown(selection: $appAccentRaw, options: AppTheme.palette.map {
                            .init(value: $0.key, title: AppTheme.label($0.key),
                                  swatch: AppTheme.swatchImage($0.color))
                        })
                    }
                    SettingsRow(icon: "menubar.rectangle",
                                title: "Menu bar icon",
                                help: "Shows a menu bar icon with server status and quick controls, even with the window closed.") {
                        SettingsToggle(isOn: $menuBarIcon)
                    }
                    SettingsRow(icon: "memorychip",
                                title: "GPU VRAM in the menu bar",
                                help: "Where to show VRAM usage: next to the icon (aggregate percentage) or as per-GPU bars when the panel opens.") {
                        KestrelDropdown(selection: $menuBarGPU, options: [
                            .init(value: "off", title: "Hidden"),
                            .init(value: "icon", title: "In the icon"),
                            .init(value: "panel", title: "In the panel")
                        ])
                        .disabled(!menuBarIcon)
                    }
                    SettingsRow(icon: "play.circle",
                                title: "Start server on app launch",
                                help: "Automatically starts the last configured model when Kestrel opens.") {
                        SettingsToggle(isOn: $autoStart)
                    }
                    SettingsRow(icon: "arrow.triangle.2.circlepath",
                                title: "Check for updates hourly",
                                help: "Besides the launch check, silently re-checks every hour while the app is open and lights the update badge when a new version exists. Never downloads or installs on its own.") {
                        SettingsToggle(isOn: $updateAutoCheck)
                    }
                    SettingsRow(icon: "key",
                                title: "Protect the API with a key",
                                help: "The key (stored in the app's local secret store: a 0600 file in a private folder) is required by the server on every request, always; the in-app chat uses it automatically. This switch additionally authorizes the server on the local network: without it, local discovery refuses to start.") {
                        SettingsToggle(isOn: $apiKeyEnabled)
                    }
                    SettingsRow(icon: "network",
                                title: "Discoverable on local network",
                                help: "Makes the server listen on the local network over plaintext HTTP and advertises it with Bonjour as 'Kestrel API'. An API key is required — the server refuses to start without one. The key itself travels unencrypted, so use trusted networks only. Restarts the server if it's running.") {
                        SettingsToggle(isOn: Binding(get: { localNetworkDiscovery },
                                                     // Trampolined through a closure: the
                                                     // bare method value is not Sendable,
                                                     // which the @Sendable `set` requires.
                                                     set: { setDiscoverable($0) }))
                    }
                    SettingsRow(icon: "folder",
                                title: "Models folder",
                                subtitle: models.directory.path,
                                help: "Folder where .gguf models are downloaded, scanned and deleted. Defaults to ~/models. When you change it, models already in the old folder are not moved; move them yourself if you want them in the new one.") {
                        HStack(spacing: 8) {
                            if !modelsDir.isEmpty {
                                Button("Reset") {
                                    modelsDir = ""
                                    models.refresh()
                                }
                                .glassButton()
                            }
                            Button("Change…") { chooseModelsFolder() }
                                .glassButton()
                        }
                    }
                }

                if localNetworkDiscovery && !apiKeyEnabled {
                    Label("Required: the server will not start on the local network without 'Protect the API with a key'. Enable it to use local discovery.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Text("Key").foregroundStyle(.secondary)
                    Text(engineAPIKey)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(engineAPIKey, forType: .string)
                    } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Copy the key")
                        .infoTip("Copy to use from other clients (Authorization: Bearer …).")
                }
                .font(.caption)
                .onAppear { engineAPIKey = Keychain.apiKey() }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
    }

    @ViewBuilder private var otherSettingsForm: some View {
        Form {
            if settingsDestination == .speech {
                SpeechModelsSettingsSection()
            }
            if settingsDestination == .models {
                modelsSettingsSections
            }
            if settingsDestination == .inference {
                inferenceSettingsSections
            }
        }
        .formStyle(.grouped)
        .toggleStyle(SettingsCompactToggleStyle())
        .scrollContentBackground(.hidden)
        .frame(maxWidth: .infinity)
    }

    /// The old single Form builder was one 460-line view function — big
    /// enough to blow up IRGen under Swift 6 — so each destination is its
    /// own computed view now.
    @ViewBuilder private var modelsSettingsSections: some View {
            let dynamicSettings = ServerSettings.fromDefaults()
            let dynamicRoute = dynamicSettings.dynamicMoeAutoRoute
            let dynamicInfo = dynamicSettings.dynamicMoeModelInfo
            let dynamicPlan = dynamicSettings.dynamicMoeSlotPlan()
            let effectiveSlots = dynamicSettings.effectiveDynamicMoeSlots
            let slotBinding = dynamicMoeSlotBinding(settings: dynamicSettings)
            Section("Profiles") {
                ProfileNameField()
                ForEach(profileStore.profiles) { p in
                    HStack(spacing: 10) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .background(WorkspaceStyle.field, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(WorkspaceStyle.border))
                            .allowsHitTesting(false)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(p.name).fontWeight(.medium)
                            Text(URL(fileURLWithPath: p.modelPath).lastPathComponent)
                                .font(.caption2).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 12)
                        Button("Apply") { profileStore.apply(p) }
                            .glassButton()
                            .fixedSize()
                            .infoTip("Loads this configuration. Restart the server to use it.")
                        Button(role: .destructive) { profileStore.delete(p) } label: {
                            Label("Delete", systemImage: "trash")
                        }
                            .labelStyle(.iconOnly)
                            .glassButton()
                            .tint(.red)
                            .accessibilityLabel("Delete the profile")
                    }
                }
            }

            Section("GPU & memory") {
                LabeledContent("GPU (Metal)") {
                    KestrelDropdown(selection: $gpuIndex, options: [.init(value: -1, title: "Default")]
                        + hardware.gpus.map {
                            .init(value: $0.index, title: "\($0.index): \($0.name) · \($0.vramGB) GB")
                        }, width: 220)
                }
                .settingsGlyph("cpu")
                .infoTip("Which GPU the server uses if you have several. 'Default' lets Metal choose.")
                .disabled(multiGPU)
                if hardware.gpus.count > 1 {
                    Toggle("Split model across all GPUs (experimental)", isOn: $multiGPU)
                        .onChange(of: multiGPU) { _, on in
                            if !on { gpuListCSV = "" }
                        }
                        .settingsGlyph("square.split.2x1")
                        .infoTip("Splits the model across all detected GPUs (--split-mode) instead of using one, e.g. to load a model that doesn't fit on a single card. Overrides the picker above.")
                    if multiGPU && hardware.gpus.count > 2 && splitSelection.count < 2 {
                        LabeledContent("GPUs to use") {
                            KestrelDropdown(selection: $multiGPUCount, options: [.init(value: 0, title: "All (\(hardware.gpus.count))")]
                                + (2...hardware.gpus.count).map { .init(value: $0, title: "\($0)") }, width: 130)
                        }
                        .settingsGlyph("number")
                        .infoTip("How many GPUs to split across. More GPUs = faster prompt; fewer GPUs = faster generation (less cross-card sync).")
                    }
                    if multiGPU {
                        LabeledContent("Split GPUs") {
                            GPUMultiPicker(
                                label: splitSelection.count >= 2
                                    ? "\(splitSelection.count) selected"
                                    : "All",
                                selection: Set(splitSelection),
                                defaultTitle: "All",
                                onDefault: { gpuListCSV = "" },
                                onSelect: { gpuListCSV = $0.sorted().map(String.init).joined(separator: ",") },
                                onToggle: toggleSplitGPU)
                        }
                        .infoTip("Which specific GPUs take part in the split (e.g. 0 and 6, skipping the rest). With 'All', the first N from the picker above are used, and each 'Fabric' shortcut picks every card behind one bridge at once.")
                        if splitSelection.count == 1 {
                            Label("Pick at least 2 GPUs for the split; with only one, all are used.",
                                  systemImage: "info.circle")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Label("⚠️ Experimental and unvalidated on AMD/Metal: cross-GPU splitting is a different path that could produce wrong output or hang the engine. Check that generation is coherent and watch stability. Needs more testing.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .labelStyle(.titleAndIcon)
                        LabeledContent("How to split it") {
                            KestrelDropdown(selection: $splitMode, options: [
                                .init(value: "layer", title: "By layers"),
                                .init(value: "tensor", title: "By tensors")
                            ])
                        }
                        .settingsGlyph("square.split.2x2")
                        .infoTip("By layers: each GPU keeps whole layers and they take turns. Fastest at generating, and the best tested. By tensors: both GPUs work at once inside every layer, so they read the prompt much faster, but they sync up on every layer and that wait costs the same on each generated token: on a small model it eats the gain, on a big one (tens of GB) it wins at both.")
                        if splitMode == "tensor" && !splitGroupOptions.isEmpty {
                            LabeledContent("TensorMesh: mesh width") {
                                KestrelDropdown(selection: $splitGroupSize, options: [.init(value: 0, title: "No mesh")]
                                    + splitGroupOptions.map { .init(value: $0, title: "\($0)") }, width: 130)
                            }
                            .settingsGlyph("grid")
                            .infoTip("Arranges the GPUs as a mesh: inside a row the model is cut by tensors, between rows by layers. Each card then waits only for the others in its row instead of all of them, which is what sinks generation when going from two cards to four. Measured on four Radeon Pro W6800X with an 8B: rows of two generate 57 against 30 with all four together. What it buys is four cards at the speed of two, not more speed than two: a row of two matches a plain tensor split on two cards (1624 against 1667 reading, 57 against 58 generating). Use it to get the VRAM of four without their slowdown.")
                        }
                        Toggle("Fast hand-off between GPUs", isOn: $mgpuEvents)
                            .settingsGlyph("bolt.horizontal")
                            .infoTip("Hands data from one GPU to the other without draining both queues on every copy. It changes nothing when splitting by layers; when splitting by tensors it is most of the generation speed (measured +59% on two GPUs). Turn it off only to diagnose.")
                        Toggle("Infinity Fabric Link between GPUs", isOn: $mgpuPeer)
                            .disabled(!hasPeerLink)
                            .settingsGlyph("link")
                            .infoTip("If two GPUs in the split share an Infinity Fabric bridge (the two halves of a W6800X Duo or Vega II Duo, or two cards joined by the external bridge), copies activations directly between them instead of through system RAM. When splitting by tensors it reads the prompt 16% faster at no cost to generation, measured on four Radeon Pro Vega II. It needs the fast hand-off on: on its own it halves generation. If the machine doesn't support it, the copy falls back to the safe path on its own.")
                        if !hasPeerLink {
                            Label("No bridge is detected between these GPUs, so there is nothing to turn on. Metal would put them in the same peer group if there were one.",
                                  systemImage: "info.circle")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if splitMode == "tensor" && splitTargetCount > 2 {
                            Label("With more than two GPUs a tensor split reads the prompt almost twice as fast but generates slower: every layer makes the GPUs wait for each other, and that wait grows with each GPU you add. Measured on four Vega II: 207 against 109 reading, 13.2 against 16.2 generating. With two GPUs it loses nothing.",
                                  systemImage: "info.circle")
                                .font(.caption).foregroundStyle(.orange)
                        }
                        if mgpuPeer && splitMode != "tensor" {
                            Label("With a layer split it does nothing: the bridge speeds up the reduction that only exists when splitting by tensors.",
                                  systemImage: "info.circle")
                                .font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
                // Covers the case the picker cannot: macOS choosing the eGPU on its own.
                if ServerController.hasExternalGPU() {
                    Toggle("VRAM-resident weights (recommended for eGPU)", isOn: $forcePrivateBuffers)
                        .settingsGlyph("internaldrive")
                        .infoTip("The Metal backend uses shared (system) memory on external GPUs, which streams weights over Thunderbolt every op and tanks speed (~0.8 t/s). This forces private VRAM buffers. If you pin an eGPU in the picker above it's automatic; use this when you leave 'Default' and macOS picks the eGPU.")
                }
                Stepper("GPU layers (-ngl): \(ngl)",
                        value: $ngl, in: 0...99)
                    .settingsGlyph("square.3.layers.3d")
                    .infoTip("How many model layers go to the GPU. 99 = all (recommended if they fit in VRAM); lower it only if VRAM overflows.")
                let modelIsMoE = modelPath.isEmpty || ServerSettings.modelIsMoE(at: modelPath)
                Stepper(modelIsMoE
                            ? "MoE experts on CPU: \(ncmoe)"
                            : "MoE experts on CPU: N/A (dense model)",
                        value: Binding(get: { ncmoe }, set: { v in
                            ncmoe = v
                            ServerSettings.rememberNcmoe(v, forModel: modelPath)
                        }), in: 0...99)
                    .settingsGlyph("cpu")
                    .infoTip("MoE models only: layers whose 'experts' live in RAM and run on the CPU. Auto-set when picking a model; raise if VRAM saturates, lower if you have headroom. (Disabled on dense models, where the engine ignores it.)")
                    .disabled(!modelIsMoE || dynamicMoeIsEffective(settings: dynamicSettings))
                if engineSelection.wrappedValue != "custom" && dynamicMoeUIUnlocked {
                    Toggle("Dynamic MoE (experimental)",
                           isOn: $dynamicMoe)
                        .disabled(!modelIsMoE)
                        .settingsGlyph("wand.and.stars")
                        .infoTip("Keeps all quantized experts in RAM and a small cache in VRAM. It is off by default. Enabling it applies ncmoe 1, mlock, and the required Metal override; turn it off to return to the normal path with the same binary.")
                    if dynamicMoe {
                        LabeledContent("Policy") {
                            KestrelDropdown(selection: $dynamicMoePolicy, options: [
                                .init(value: "auto", title: "Automatic"),
                                .init(value: "cache", title: "Manual cache")
                            ])
                        }
                        .settingsGlyph("slider.horizontal.3")
                        .infoTip("Auto reuses the profile measured by Optimize dMoE. It can choose the direct route when the bank fits or the split route for large models. Without a profile it uses a conservative configuration; Manual cache remains available for experiments.")
                        if dynamicMoePolicy == "auto" {
                            Label(dynamicMoeAutoMessage(settings: dynamicSettings),
                                  systemImage: dynamicRoute == .cache ? "bolt.horizontal.fill" : "checkmark.shield")
                                .font(.caption)
                                .foregroundStyle(dynamicRoute == .cache ? .orange : .secondary)
                            if dynamicRoute == .cache, let plan = dynamicPlan {
                                Label("Auto uses K\(plan.automaticSlots) of \(plan.maximumSlots) experts per layer (top-\(plan.minimumSlots)); estimated \(gibLabel(plan.estimatedVRAMBytes(slots: plan.automaticSlots))) VRAM.",
                                      systemImage: "memorychip")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } else {
                            if let info = dynamicInfo {
                                HStack {
                                    Text("VRAM slots (K, of \(info.expertCount))")
                                    Spacer()
                                    DeferredSettingsIntegerField(
                                        value: slotBinding,
                                        in: info.activeExpertCount...info.expertCount,
                                        width: 64)
                                    Stepper("", value: slotBinding,
                                            in: info.activeExpertCount...info.expertCount)
                                        .labelsHidden()
                                }
                                    .infoTip("K is per layer. The minimum is the experts active per token (top-\(String(info.activeExpertCount))); the maximum is the GGUF's real total (\(String(info.expertCount))).")
                                if let plan = dynamicPlan {
                                    let overBudget = effectiveSlots > plan.recommendedMaximumSlots
                                    Label("Estimate: \(gibLabel(plan.estimatedVRAMBytes(slots: effectiveSlots))) · recommended maximum K\(plan.recommendedMaximumSlots).",
                                          systemImage: overBudget ? "exclamationmark.triangle.fill" : "memorychip")
                                        .font(.caption)
                                        .foregroundStyle(overBudget ? .orange : .secondary)
                                } else {
                                    Label("The minimum top-\(info.activeExpertCount) cache exceeds the estimated budget; manual mode still allows testing it, but it may exhaust VRAM.",
                                          systemImage: "exclamationmark.triangle.fill")
                                        .font(.caption).foregroundStyle(.orange)
                                }
                            } else {
                                Label("This GGUF does not declare the metadata needed to calculate K safely.",
                                      systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                            LabeledContent("Dynamic MoE prefetch") {
                                KestrelDropdown(selection: $dynamicMoePrefetch, options: [0, 1, 2, 3, 4, 5, 6, 8, 12, 16].map {
                                    .init(value: $0, title: "\($0)")
                                }, width: 130)
                            }
                            .settingsGlyph("arrow.down.circle")
                            .infoTip("Number of banks prefetched during prompt processing. Four was the measured optimum for K8; the other values let you repeat the sweep from Benchmarks.")
                        }
                        Label(dynamicMoePolicy == "auto"
                                ? "Auto: measured profile with continuous adaptation"
                                : "Effective configuration: cache · mlock · NCB8",
                              systemImage: "flask.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                Stepper("VRAM reserve: \(vramReserve) MB",
                        value: $vramReserve, in: 256...4096, step: 256)
                    .settingsGlyph("gauge.with.needle")
                    .infoTip("VRAM left free for the system and UI. 1024 MB is a safe margin.")
                Toggle("Copy weights to VRAM (--no-mmap, recommended)", isOn: $noMmap)
                    .settingsGlyph("arrow.down.to.line")
                    .infoTip("Copies weights into VRAM instead of reading them over PCIe per token. On a discrete GPU this multiplies speed (~6×). Disable only for debugging.")
                Toggle("Lock model in RAM (--mlock)", isOn: $mlock)
                    .settingsGlyph("lock")
                    .infoTip("Prevents macOS from swapping or compressing the model: consistent speed. Useful with large MoE models; requires enough free RAM.")
                LabeledContent("Prompt cache in RAM") {
                    KestrelDropdown(selection: $cacheRAM, options: [
                        .init(value: 0, title: "Disabled"),
                        .init(value: 1024, title: "1 GB"), .init(value: 2048, title: "2 GB"),
                        .init(value: 4096, title: "4 GB"), .init(value: 8192, title: "8 GB")
                    ])
                }
                .settingsGlyph("memorychip")
                .infoTip("Extra RAM where the engine remembers recent conversations to avoid reprocessing them when switching chats or clients. Unlimited, the engine uses up to 8 GB: next to a large model that pushes the machine into swap and speed degrades over time. 2 GB is a good balance.")

                LabeledContent("Image token cap") {
                    KestrelDropdown(selection: $imageMaxTokens, options: [
                        .init(value: 0, title: "Model's"),
                        .init(value: 4096, title: "4096"), .init(value: 2048, title: "2048"),
                        .init(value: 1024, title: "1024")
                    ])
                }
                .settingsGlyph("photo")
                .infoTip("How many tokens one image may take on vision models. The model decides by default. The vision encoder's memory grows with the square of this number, so lowering it cuts memory a lot at the cost of detail: it is what makes a vision model load on cards where that buffer does not fit.")
            }
            }

    @ViewBuilder private var inferenceSettingsSections: some View {
            Section {
                LabeledContent("Context") {
                    KestrelDropdown(selection: $ctx, options: [4096, 8192, 16384, 32768, 65536, 131072, 262144].map {
                        .init(value: $0, title: "\($0 / 1024)k tokens")
                    })
                }
                .settingsGlyph("text.alignleft")
                .infoTip("Maximum conversation size in tokens. More context = more KV cache memory (see the types below to compensate).")
                if ctx >= 131072 {
                    Label("Very large context (for testing). The KV cache may not fit in VRAM/RAM; on AMD GPUs without Flash Attention generation slows with depth. Quantize keys (q8_0) to compensate; 16–32k is fine for normal use.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                LabeledContent("KV cache: keys (-ctk)") {
                    KestrelDropdown(selection: $cacheTypeK, options: availableKVTypes.map { .init(value: $0, title: $0) }, width: 120)
                }
                .settingsGlyph("key")
                .infoTip(amdFlashActive
                    ? "Quantization for KV cache keys. With the AMD Flash Attention kernel, any standard combination (f16/q8_0/q4_0 for keys and values) runs on the GPU at full speed, including the fast long-prompt route. For maximum memory savings: q8_0/q8_0 (half, recommended) or q4_0/q4_0 (a quarter); to compress only the keys while keeping values at full precision: q8_0/f16 or q4_0/f16."
                    : "Quantization for KV cache keys. On AMD GPUs (without the AMD Flash Attention kernel): q8_0 halves key memory at almost no speed cost (recommended), keeping values at f16; q4_0 quarters it.")
                LabeledContent("KV cache: values (-ctv)") {
                    KestrelDropdown(selection: $cacheTypeV, options: availableKVTypes.map { .init(value: $0, title: $0) }, width: 120)
                }
                .settingsGlyph("number.square")
                .infoTip(amdFlashActive
                    ? "Quantization for KV cache values. With the AMD Flash Attention kernel any standard value type (f16/q8_0/q4_0) runs on the GPU at full speed, including the fast long-prompt route. Quantizing values saves more memory; keeping them at f16 (with quantized keys) preserves more quality... both run equally fast."
                    : "Quantization for KV cache values. ⚠️ On AMD GPUs (without the AMD Flash Attention kernel) this forces Flash Attention onto the CPU: generation drops ~3× (from ~50 to ~15-19 t/s on an 8B). Use only when you need huge context; otherwise keep f16 and quantize keys only.")
                if !turboKVIncompatible, let s = kvSuggestion, cacheTypeK != s.k || cacheTypeV != s.v {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: "sparkles")
                            .font(.body)
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Measured suggestion: \(s.k) keys, \(s.v) values")
                                .font(.callout.weight(.medium))
                            Text("Quality indistinguishable from f16, and 25% less cache than q8_0 on both.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Button("Apply") { cacheTypeK = s.k; cacheTypeV = s.v }
                            .glassButton()
                            .controlSize(.small)
                            .help("Sets keys to \(s.k) and values to \(s.v).")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .glassSurface(in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                if let reason = turboKVIncompatibleReason {
                    HStack(alignment: .center, spacing: 12) {
                        Label(reason,
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                        if let s = kvSuggestion {
                            Spacer(minLength: 8)
                            Button("Use \(s.k) / \(s.v)") {
                                cacheTypeK = s.k; cacheTypeV = s.v
                            }
                            .glassButton()
                            .controlSize(.small)
                            .help("Switches to a valid, measured combination.")
                        }
                    }
                } else if turboKVSelected {
                    Label("Turbo on the keys is what costs quality, the more so the smaller the model. With keys at q8_0, values take Turbo4 with no appreciable loss at any size, and Turbo3 nearly so; Turbo on both is only worth it on large models.",
                          systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Prompt cache reuse (fast)", isOn: $cacheReuse)
                    .settingsGlyph("arrow.triangle.2.circlepath")
                    .infoTip("When the prompt is rewritten/edited (coding assistants) or the reasoning is trimmed between turns, it reuses the cache by shifting it instead of reprocessing — much faster. It's an approximation: output stays coherent but can differ slightly from an exact recompute. Turn it off for identical, reproducible results.")
                Stepper("Cache reuse window (tokens): \(cacheReuseWindowSize)",
                        value: $cacheReuseWindowSize, in: 16...8192, step: 16)
                    .settingsGlyph("arrow.triangle.2.circlepath")
                    .infoTip("Chunk size for prompt-cache reuse (--cache-reuse): how much of a shifted prompt is reprocessed in one piece when it diverges mid-way. Applies when prompt cache reuse is on and no projector is loaded.")
                Stepper("CPU threads: \(threads)",
                        value: $threads, in: 1...max(1, hardware.logicalCores))
                    .settingsGlyph("cpu")
                    .infoTip("Threads for the CPU side (MoE experts, tokenization). Your machine has \(String(hardware.logicalCores)) threads; physical cores (\(String(hardware.physicalCores))) are usually optimal; more threads won't help if RAM bandwidth is the limit.")
                    .onAppear { if threads > hardware.logicalCores { threads = max(1, hardware.logicalCores) } }
                LabeledContent("Standard Flash Attention (CPU)") {
                    KestrelDropdown(selection: $flashAttn, options: ["auto", "on", "off"].map { .init(value: $0, title: $0) }, width: 120)
                }
                .disabled(amdFlashActive || kvNeedsFlashAttention)
                .infoTip("Standard llama.cpp Flash Attention path. On AMD GPUs it falls back to CPU; it is forced to 'on' when KV is quantized. For GPU attention use the AMD kernel below.")
                if engineSelection.wrappedValue != "custom" {
                    Toggle("AMD Flash Attention kernel (GPU)", isOn: $faAmd)
                        .infoTip("Custom Metal kernel, on by default, that runs attention (prompt and generation) on the AMD GPU: standard heads 64/72/128/256/512 and TurboQuant padded heads 128/256/384/512/640. If you turn it off, quantized KV still requires Flash Attention but uses the standard CPU path.")
                    Label(amdFlashActive
                            ? "Using the AMD GPU kernel; Flash Attention is forced to 'on'."
                            : kvNeedsFlashAttention
                              ? "Quantized KV requires Flash Attention: with the AMD kernel off, it uses standard FA on CPU."
                              : "Standard Flash Attention runs on CPU on AMD GPUs; enable the AMD kernel to use the GPU.",
                          systemImage: amdFlashActive ? "bolt.fill" : "cpu")
                        .font(.caption).foregroundStyle(amdFlashActive ? .green : .secondary)
                }
                if !modelPath.isEmpty && ServerSettings.modelUsesMTP(at: modelPath) {
                    Label("Automatic MTP active",
                          systemImage: "hare.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                        .infoTip("MTP turns on automatically whenever the GGUF includes the head, for both dense and MoE models.")
                }
                if engineSelection.wrappedValue != "custom" {
                    Toggle("MoE expert prefetch (prompt)", isOn: $prefetchExperts)
                        .infoTip("For MoE models with experts in RAM (ncmoe > 0): uploads expert weights to the GPU through a parallel Metal queue, overlapping the upload with compute. Measured 1.8×-4.4× prompt speed (35B, gemma-4-26B, gpt-oss) at no generation cost; the first prompt after loading the model is slightly slower while buffers warm up.")
                    if routerMode || ServerSettings.modelIsMoE(at: modelPath) {
                        LabeledContent("Prompt micro-batch") {
                            KestrelDropdown(selection: $ubatch, options: ServerSettings.ubatchOptions.map {
                                .init(value: $0, title: ServerSettings.ubatchLabel($0))
                            })
                        }
                        .infoTip("How many prompt tokens the GPU processes at once. It only helps MoE models, and how much depends on where the experts live. With experts on the CPU every micro-batch uploads them over the bus, so a larger one pays that trip fewer times: measured on a Radeon RX 6700 XT, reading 2048 tokens goes from 475 to 886 tokens per second on a 35B, and from 546 to 1133 on a 30B. With the model whole on the card the gain is around 10%, the same on one GPU as split across several. Generation is unchanged in every case. In exchange it takes VRAM, around 0.5 GB per 512 tokens of micro-batch, so if you are tight you will have to lower the experts on CPU to make room.")
                        if ServerSettings.fromDefaults().ubatchOverflow {
                            Label("The chosen micro-batch does not fit in VRAM next to weights, KV and compute at the current window; lower the micro-batch or the context.",
                                  systemImage: "exclamationmark.triangle.fill")
                                .font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
                LabeledContent("Concurrent requests") {
                    KestrelDropdown(selection: $parallelSlots, options: [
                        .init(value: 1, title: "1 (recommended)"),
                        .init(value: 2, title: "2"), .init(value: 4, title: "4"),
                        .init(value: 0, title: "Auto")
                    ])
                }
                .infoTip("How many requests the engine processes at once. With 1, requests queue instead of competing for the GPU, and a huge prompt interrupted by a client timeout (VS Code) resumes where it was on retry. Raise it only if several clients use the server at the same time.")
                Toggle("Reasoning as plain text (external clients)", isOn: $reasoningInline)
                    .settingsGlyph("brain")
                    .infoTip("Sends the reasoning inline in the response (<think>…) instead of the separate reasoning_content field. Enable it if an external client (VS Code, plugins) appears stuck 'thinking' showing nothing. The in-app chat understands both formats.")
                Toggle("Chat template (--jinja)", isOn: $jinja)
                    .infoTip("Uses the model's official chat template (message format, tools). Keep it on unless a specific model misbehaves.")
            }

            RemoteProvidersSection()
            }
    }

/// Each appearance has one small shared bitmap. The selected 720 px image is
/// loaded lazily and reused by every guide, avoiding category-specific images.
struct SettingsGuideArtwork: View {
    @Environment(\.colorScheme) private var colorScheme
    private static let darkImage: NSImage? = Bundle.main
        .url(forResource: "settings-guide", withExtension: "jpg")
        .flatMap(NSImage.init(contentsOf:))
    private static let lightImage: NSImage? = Bundle.main
        .url(forResource: "settings-guide-light", withExtension: "jpg")
        .flatMap(NSImage.init(contentsOf:))

    private var image: NSImage? {
        colorScheme == .light ? (Self.lightImage ?? Self.darkImage) : Self.darkImage
    }

    var body: some View {
        GeometryReader { proxy in
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
            } else {
                WorkspaceStyle.surface
            }
        }
        .accessibilityHidden(true)
        // scaledToFill overflows the frame and clipped() does not clip hit-testing,
        // so without this the artwork swallows clicks on the form beside it.
        .allowsHitTesting(false)
    }
}

// MARK: - InfoTip

/// A styled, pinnable explanation next to a setting, since the native `.help()`
/// tooltip cannot be styled.
struct InfoTip: View {
    let text: String
    /// When false (hover-reveal mode) the ⓘ is hidden until the host row is hovered
    /// or the popover is open — used outside Settings so the icon doesn't clutter.
    var forceVisible: Bool = true
    @State private var shown = false
    @State private var pinned = false
    @State private var pointerOnIcon = false
    @State private var hoverWork: DispatchWorkItem?

    private var visible: Bool { forceVisible || shown || pointerOnIcon }

    var body: some View {
        Image(systemName: "info.circle")
            .imageScale(.medium)
            .foregroundStyle(shown ? Color.accentColor : .secondary)
            .opacity(visible ? 1 : 0)
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
            // Hidden it still occupies the row, so let clicks reach the control
            // next to it. The tracker below keeps reporting hover regardless.
            .allowsHitTesting(visible)
            .background(
                HoverTracker { inside in
                    hoverWork?.cancel()
                    pointerOnIcon = inside
                    if inside {
                        let work = DispatchWorkItem { shown = true }
                        hoverWork = work
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
                    } else if !pinned {
                        shown = false
                    }
                }
            )
            .onTapGesture {
                hoverWork?.cancel()
                pinned.toggle()
                shown = pinned
            }
            .popover(isPresented: $shown, arrowEdge: .bottom) {
                Text(text)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(14)
                    .frame(width: 320)
                    .onHover { inside in
                        hoverWork?.cancel()
                        if !inside && !pinned { shown = false }
                    }
                    .onDisappear { pinned = false }
            }
            .accessibilityLabel(Text(text))
    }

    private func scheduleDismiss(after delay: TimeInterval) {
        hoverWork?.cancel()
        let work = DispatchWorkItem {
            if !pinned { shown = false }
        }
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

extension View {
    /// Drop-in replacement for `.help(_:)`. Pass `revealOnHover: false` where the ⓘ
    /// must stay visible at rest.
    func infoTip(_ text: String, revealOnHover: Bool = true) -> some View {
        InfoTipRow(text: text, revealOnHover: revealOnHover) { self }
    }
}

/// Hosts a view plus its ⓘ, tracking row hover so the icon can be revealed on demand.
private struct InfoTipRow<Content: View>: View {
    let text: String
    let revealOnHover: Bool
    @ViewBuilder var content: Content
    @State private var hovering = false
    @State private var hideWork: DispatchWorkItem?

    var body: some View {
        HStack(spacing: 8) {
            content
            InfoTip(text: text, forceVisible: !revealOnHover || hovering)
        }
        // In a background layer that never changes: tracking the row would reinstall
        // the tracking area as the ⓘ appears, and AppKit answers that with an exit.
        .background(
            HoverTracker { inside in
                hovering = inside
            }
        )
    }
}
