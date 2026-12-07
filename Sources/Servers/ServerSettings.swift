// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import os
import Metal

extension Notification.Name {
    /// Posted when a fresh engine process has launched (KV slots are empty).
    static let engineDidStart = Notification.Name("kestrelEngineDidStart")
}

struct GPUDevice: Identifiable, Hashable {
    let index: Int
    let name: String
    let vramMB: Int
    var isExternal: Bool = false   // eGPU (MTLDeviceLocation.external)
    var isIntegrated: Bool = false // iGPU (MTLDevice.isLowPower); never auto-selected
    /// Metal peer group: 0 when the card has no Infinity Fabric link, shared with
    /// the other members when it has one.
    var peerGroupID: UInt64 = 0
    var peerCount: Int = 0
    /// Metal exposes bf16 only from the Metal 3 family up; older cards abort on a bf16 weight.
    var supportsBF16: Bool = true
    var id: Int { index }
    /// Rounded, since Metal reports a working set a little off the nominal size.
    var vramGB: Int { Int((Double(vramMB) / 1024).rounded()) }
}

enum DynamicMoeAutoRoute: Equatable {
    case cache
    case normalDense
    case normalFitsVRAM
    case normalInsufficientRAM
    case normalUnsupportedGPU
    case normalMissingModel
    case normalSplitOrRouter
    case normalMissingMetadata
    case normalInsufficientVRAM
    case normalNoCacheBenefit
    case normalOversizedHostBank
}

struct DynamicMoeModelInfo: Equatable {
    let layerCount: Int
    let expertCount: Int
    let activeExpertCount: Int
}

struct DynamicMoeSlotPlan: Equatable {
    let model: DynamicMoeModelInfo
    /// Smallest cache that can hold every expert selected by one decoded token.
    let minimumSlots: Int
    /// Largest valid K for this architecture, regardless of memory pressure.
    let maximumSlots: Int
    /// Largest K estimated to fit after fixed weights, runtime and transfer buffers.
    let recommendedMaximumSlots: Int
    let automaticSlots: Int
    let estimatedBytesPerSlot: UInt64
    let estimatedFixedVRAMBytes: UInt64

    func clamped(_ slots: Int) -> Int {
        min(max(slots, minimumSlots), maximumSlots)
    }

    func estimatedVRAMBytes(slots: Int) -> UInt64 {
        estimatedFixedVRAMBytes + UInt64(clamped(slots)) * estimatedBytesPerSlot
    }
}

struct ServerSettings {
    var serverBinary: String
    var modelPath: String
    var port: Int
    var ngl: Int
    var ncmoe: Int
    var ctx: Int
    var contextAutomatic: Bool = false
    var threads: Int
    var flashAttn: String      // auto | on | off
    var noMmap: Bool
    var jinja: Bool
    var vramReserveMB: Int
    var gpuIndex: Int          // -1 = system default
    /// Explicit set of physical GPUs to split across (2+ entries). Overrides
    /// `gpuIndex` and the all/N `multiGPU` split.
    var gpuList: [Int] = []
    var extraArgs: String
    /// Serve /v1/embeddings (--embeddings). llama-server restricts the process
    /// to embedding use, so it's meant for a dedicated embedding-model server.
    var embeddings: Bool = false
    var agentToolsEnabled: Bool = false
    var uiMcpProxy: Bool = false
    /// `--tools-runtime` target (`docker:image`, `podman:image`, `ssh:host`...). Empty
    /// runs the tools in the app's own environment, which is the engine default.
    var toolsRuntime: String = ""
    var cacheTypeK: String     // f16 | q8_0 | q5_x | q4_x | iq4_nl
    var cacheTypeV: String
    var mlock: Bool
    /// Host-RAM prompt cache cap in MiB (0 disables). The engine's own 8192 default
    /// grows with use and pushes a big model into swap, degrading speed per session.
    var cacheRAM: Int = 2048
    /// Emit reasoning inline in `content` (<think>…) instead of the separate
    /// `reasoning_content` field, for external clients that ignore the latter.
    var reasoningInline: Bool = false
    /// Server slots (0 = engine auto). With 1, requests queue instead of competing
    /// for the GPU, and a prefill aborted by a client timeout stays in the slot so
    /// the retry resumes where it left off.
    var parallelSlots: Int = 1
    var apiKeyEnabled: Bool = false
    /// Serve beyond loopback and advertise with Bonjour. Off by default: it opens
    /// the API to the whole local network, so it wants `apiKeyEnabled` alongside.
    var localNetworkDiscovery: Bool = false
    /// Legacy profile field kept for decoding older saved settings. MTP is now
    /// selected automatically from model capability and expert offload.
    /// T4-2 H3 decision: KEPT as A2-documented-excluded — profile-format
    /// versioning does not exist (Profiles.swift decodes per-field optionals),
    /// so dropping the field breaks importing older saved profiles. Sunset
    /// condition (census W6-5): drop only when profile-format versioning
    /// exists; decode pinned by LegacyKeyMigrationTests before any removal.
    var specMTP: Bool = false
    /// Route attention through the AMD Metal Flash-Attention kernel (KESTREL_FA_AMD).
    var faAmd: Bool = true
    /// MoE-offload prefill boost: overlap expert uploads with compute
    /// (GGML_SCHED_PREFETCH_EXPERTS) and keep CPU experts unpacked so their
    /// matmuls can offload (GGML_CPU_NO_REPACK).
    var prefetchExperts: Bool = true
    /// Prefill micro-batch (--ubatch-size); 0 leaves the engine's 512. Only worth
    /// raising with experts on CPU: each micro-batch pays one expert upload over
    /// the bus, so a long prompt pays it once per batch instead of once per token.
    /// Costs VRAM linearly (~0.5 GiB per 512 on a 35B), so it is not a default.
    var ubatch: Int = 0
    /// Experimental bounded-VRAM expert cache. Compiled into the bundled engine,
    /// but completely inert unless this persisted user choice is enabled.
    var dynamicMoe: Bool = false
    var dynamicMoeSlots: Int = 8
    var dynamicMoePrefetch: Int = 4
    var dynamicMoePolicy: String = "cache" // cache | auto
    /// Router mode (`--models-preset`): one process auto-loads/unloads whichever
    /// model a request's "model" field names, instead of the fixed `modelPath`.
    var routerMode: Bool = false
    /// Models the router keeps loaded at once (LRU); 1 is safest on a single GPU.
    var routerModelsMax: Int = 1
    /// Persist each conversation's KV cache to disk (`--slot-save-path`). Needs the
    /// AMD FA kernel: without it the V cache is transposed and save/restore copies
    /// it row-by-row, unusably slow.
    var persistCache: Bool = false
    /// EXPERIMENTAL: split one model across all detected GPUs. Unvalidated on
    /// AMD/Metal: cross-GPU copies take a different path than the staging the
    /// patch covers and could corrupt or hang.
    var multiGPU: Bool = false
    /// How many GPUs to split across when `multiGPU` is on. 0 = all detected.
    /// Fewer GPUs trade prompt speed for generation speed (less cross-card sync).
    var multiGPUCount: Int = 0
    /// How the split divides the model (`--split-mode`): `layer` gives each GPU
    /// whole layers, `tensor` splits every matmul so both work on the same token,
    /// which costs one allreduce per layer and only pays off on a big model.
    var splitMode: String = "layer"
    /// GPUs per tensor-parallel group when splitting by tensors. 0 or 1 means one
    /// group with every card, which is the plain tensor split. A smaller group
    /// splits tensors inside it and layers between groups, which keeps most of the
    /// prompt speed without paying the per-layer wait across every card.
    var splitGroupSize: Int = 0
    /// Hand off activations between GPUs with shared Metal events instead of
    /// draining both queues on every copy (KESTREL_MGPU_EVENTS). Inert on a layer
    /// split; on a tensor split it is most of the generation speed.
    var mgpuEvents: Bool = true
    /// When two split GPUs share a Metal peer group (Infinity Fabric Link, e.g. a
    /// W6800X/Vega II Duo), copy activations die-to-die instead of via host
    /// (KESTREL_MGPU_PEER). Worth 16% of the prefill, and only safe alongside mgpuEvents.
    var mgpuPeer: Bool = true
    /// Force VRAM-resident (private) Metal buffers. The backend forces shared ones
    /// for external GPUs, which streams weights over Thunderbolt every op; this
    /// covers the default-GPU case, where the app can't tell macOS picked an eGPU.
    var forcePrivateBuffers: Bool = false
    /// Reuse shifted KV chunks across mid-prompt divergences (agent edits, a
    /// stripped <think>). Fast but approximate, hence user-toggleable.
    var cacheReuse: Bool = true
    /// The declared --cache-reuse chunk size (T3-1, census W3-4). One source:
    /// the struct default, fromDefaults' typed read, and the UI binding all
    /// reference it, so the two writers (argv and router preset) can never
    /// disagree about what the engine runs.
    static let defaultCacheReuseWindowSize = 256
    /// The chunk size passed as --cache-reuse when `cacheReuse` is on and no
    /// projector is loaded. Read by both writers.
    var cacheReuseWindowSize: Int = ServerSettings.defaultCacheReuseWindowSize
    /// Load the multimodal projector (mmproj) for vision-capable models. Off skips it
    /// so a vision model runs text-only and frees the VRAM the image encoder would use.
    var loadVision: Bool = true
    /// Cap on the tokens one image may take. 0 keeps the model's own limit; lowering it
    /// shrinks the vision encoder's attention quadratically, which is what rescues a
    /// card that cannot allocate that buffer.
    var imageMaxTokens: Int = 0
    /// llama-bench workload sizes: prompt tokens (-p → ppN), generated tokens
    /// (-n → tgN) and context depth (-d, tokens already in the KV cache before
    /// measuring). Benchmark-only; llama-server ignores them.
    var benchPP: Int = 512
    var benchTG: Int = 128
    var benchDepth: Int = 0

    /// One model served across several GPUs, either by the all/N toggle or by an
    /// explicit selection of at least two cards.
    var isSplitting: Bool { multiGPU || gpuList.count >= 2 }
    /// Guards against a stale or hand-edited value: llama.cpp only takes these two,
    /// and a tensor split the model cannot take falls back instead of aborting.
    var effectiveSplitMode: String {
        (splitMode == "tensor" && tensorSplitLimit.map { splitDeviceCount <= $0 } != false) ? "tensor" : "layer"
    }

    /// The group size to pass, or nil when it would be a no-op or an invalid split.
    var effectiveSplitGroupSize: Int? {
        let n = splitDeviceCount
        guard splitGroupSize > 1, splitGroupSize < n, n % splitGroupSize == 0 else { return nil }
        return splitGroupSize
    }

    /// GPUs the split will span, matching how the launch environment picks them.
    var splitDeviceCount: Int {
        if gpuList.count >= 2 { return gpuList.count }
        guard multiGPU else { return 1 }
        let gpus = ServerController.availableGPUs()
        let discrete = gpus.filter { !$0.isIntegrated }.count
        let limit = discrete > 0 ? discrete : gpus.count
        return max(2, multiGPUCount > 0 ? min(multiGPUCount, limit) : limit)
    }

    /// Layer counts per GPU that even out the bytes rather than the layer count.
    /// `--n-cpu-moe` empties the experts of the first N layers, and llama.cpp still hands
    /// out layers by index, so without this the last GPUs take every expert and overflow.
    var layerBalancedTensorSplit: [Int]? {
        guard isSplitting, effectiveSplitMode == "layer", ncmoe > 0 else { return nil }
        let devices = splitDeviceCount
        guard devices >= 2 else { return nil }
        let flags = GGUFMetadataCache.tensorFlags(at: modelPath)
        let expert = Double(flags.expertBytesPerLayer)
        let other = Double(flags.otherBytesPerLayer)
        guard expert > 0, other > 0,
              let blocks = Self.ggufUInt32("block_count", at: modelPath).map(Int.init),
              blocks >= devices else { return nil }

        let weights = (0..<blocks).map { $0 < ncmoe ? other : other + expert }
        let target = weights.reduce(0, +) / Double(devices)
        var counts = [Int](repeating: 0, count: devices)
        var dev = 0
        var acc = 0.0
        for (il, w) in weights.enumerated() {
            // leave at least one layer for each device still waiting
            let mustAdvance = blocks - il == devices - dev
            if dev < devices - 1 && (mustAdvance || (acc + w/2 > target && counts[dev] > 0)) {
                dev += 1
                acc = 0
            }
            counts[dev] += 1
            acc += w
        }
        return counts.allSatisfy { $0 > 0 } ? counts : nil
    }

    /// GPUs this model's experts can be divided among, nil when nothing limits it.
    var tensorSplitLimit: Int? { Self.tensorSplitLimit(forModel: modelPath) }

    /// The user asked for a tensor split the model cannot take; the run uses layers.
    var tensorSplitDowngraded: Bool {
        splitMode == "tensor" && isSplitting && effectiveSplitMode == "layer"
    }

    var isMultimodal: Bool { Self.mmprojPath(forModel: modelPath) != nil }
    /// Vision actually loaded (projector available AND the eye is on); slot
    /// persistence gates on this, not on mere availability.
    var visionLoaded: Bool { loadVision && isMultimodal }

    /// `--no-mmap` and `--mlock` both write the engine's load mode and the last one wins, so
    /// passing the pair let mlock decide whether mmap stayed on. Nil keeps the engine default.
    static func loadMode(noMmap: Bool, mlock: Bool) -> String? {
        switch (noMmap, mlock) {
        case (true, true):   return "mlock"
        case (true, false):  return "none"
        case (false, true):  return "mmap+mlock"
        case (false, false): return nil
        }
    }

    /// Set once by the check harness before any check runs (nil in
    /// production): the per-port slot KV folders then resolve inside the
    /// per-run store, so a check building engine argv — resolving a slot
    /// directory CREATES it, a bare mkdir under the live Application
    /// Support even when no slot file is ever written — cannot touch the
    /// operator's live tree. Same contract as routerDirectoryOverride;
    /// unsafe-by-contract because it is written only at startup.
    nonisolated(unsafe) static var slotsDirectoryOverride: URL?

    /// Directory where one server's per-conversation KV slot files live. Namespaced
    /// by port so independent servers don't overwrite each other's slot 0 / prefix
    /// files in a shared folder.
    static func slotCacheDir(port: Int) -> URL {
        let base = slotsDirectoryOverride
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Kestrel", isDirectory: true)
        let dir = base.appendingPathComponent("slots/\(port)/\(slotKVSignature(port: port))", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// A slot only restores into an identical KV layout; separate folders per type
    /// turn a quant change into a cold prefill instead of a failed restore.
    /// The port-aware form prefers the LAUNCH-truth signature below.
    static func slotKVSignature(port: Int) -> String {
        launchSlotKVSignature(port: port) ?? slotKVSignature()
    }

    private static func slotKVSignature() -> String {
        let d = UserDefaults.standard
        // a slot holding media only restores with a projector loaded, so vision state splits it too
        let vision = SettingsNumericCoercion.bool(SettingsKeys.loadVision, default: true, in: d)
        return slotKVSignature(k: sanitizedKV(d.string(forKey: SettingsKeys.cacheTypeK), default: "f16"),
                               v: sanitizedKV(d.string(forKey: SettingsKeys.cacheTypeV), default: "f16"),
                               vision: vision)
    }

    static func slotKVSignature(k: String, v: String, vision: Bool) -> String {
        "\(k)-\(v)" + (vision ? "-v" : "")
    }

    // MARK: Launch-truth slot signature (census W5-2)

    /// Slot save/restore must follow the values the ENGINE launched with
    /// (--slot-save-path, KV types, projector), not read-time defaults: a
    /// mid-run toggle otherwise points the read side at a directory the
    /// running engine never used. Published beside liveCtx at launch,
    /// cleared beside it at teardown.
    private static func launchKVKey(port: Int) -> String { "launchKVSignature.\(port)" }
    private static func launchPersistKey(port: Int) -> String { "launchPersistCache.\(port)" }

    static func publishLaunchSlotSignature(kv: String, persistCache: Bool, port: Int) {
        UserDefaults.standard.set(kv, forKey: launchKVKey(port: port))
        UserDefaults.standard.set(persistCache, forKey: launchPersistKey(port: port))
    }

    static func clearLaunchSlotSignature(port: Int) {
        UserDefaults.standard.removeObject(forKey: launchKVKey(port: port))
        UserDefaults.standard.removeObject(forKey: launchPersistKey(port: port))
    }

    static func launchSlotKVSignature(port: Int) -> String? {
        UserDefaults.standard.string(forKey: launchKVKey(port: port))
    }

    static func launchSlotPersistCache(port: Int) -> Bool? {
        let d = UserDefaults.standard
        guard d.object(forKey: launchPersistKey(port: port)) != nil else { return nil }
        return d.bool(forKey: launchPersistKey(port: port))
    }

    /// Slot directory of the primary server (the one the native chat talks to).
    static var primarySlotCacheDir: URL { slotCacheDir(port: fromDefaults().port) }

    /// Drops a KV type left over from the retired turbo engine.
    static func sanitizedKV(_ value: String?, default def: String) -> String {
        guard let v = value, kvCacheTypes.contains(v) else { return def }
        return v
    }

    static let defaultFaAmd = true

    /// Declared default context window — single-sourced because two readers
    /// must agree on it: fromDefaults (the engine's launch config) and the
    /// Hardware estimator's inline copy (W4-2; they diverged as literals
    /// before the registry conversion).
    static let defaultCtx = 16384
    static let dynamicMoeTensorOverride = #"\.ffn_(up|down|gate|gate_up)_(ch|)exps=MTL0"#
    static let kvCacheTypes = ["f16", "q8_0", "q5_1", "q5_0", "q4_1", "q4_0", "iq4_nl", "turbo4", "turbo3"]

    /// Gemma (and any model with attention logit softcapping, or non-AMD-FA / Apple Silicon
    /// paths) falls through to the generic Metal kernel, which requires K and V to share a type
    /// and does not support TurboQuant KV.
    static func kvTypesMustMatch(forModel path: String) -> Bool {
        if path.lowercased().contains("gemma") { return true }
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path),
              let meta = GGUFMetadataCache.metadata(at: path) else { return false }
        if let arch = meta.string(for: "general.architecture")?.lowercased(),
           arch == "gemma2" || arch == "gemma3" || arch == "gemma4" {
            return true
        }
        if let softcap = meta.float(forSuffix: "attention.final_logit_softcapping"), softcap > 0 {
            return true
        }
        if let softcap = meta.float(forSuffix: "attention.logit_softcap"), softcap > 0 {
            return true
        }
        return false
    }

    var usesTurboKV: Bool {
        cacheTypeK.hasPrefix("turbo") || cacheTypeV.hasPrefix("turbo")
    }

    var usesTurboValuesWithoutKeys: Bool {
        cacheTypeV.hasPrefix("turbo") && !cacheTypeK.hasPrefix("turbo")
    }

    var usesUnsupportedTurboQ4Mix: Bool {
        (cacheTypeK.hasPrefix("turbo") && cacheTypeV == "q4_0") ||
        (cacheTypeV.hasPrefix("turbo") && cacheTypeK == "q4_0")
    }

    private struct ResolvedCtxCacheKey: Hashable {
        let modelPath: String
        let ctx: Int
        let ncmoe: Int
        let effK: String
        let effV: String
        let vramReserveMB: Int
        let ubatch: Int
        let maxVRAMMB: Int
    }

    private struct ResolvedCtxCacheState {
        var entries: [ResolvedCtxCacheKey: (value: Int, timestamp: TimeInterval)] = [:]
        var order: [ResolvedCtxCacheKey] = []
    }

    private static let resolvedCtxCache = OSAllocatedUnfairLock<ResolvedCtxCacheState>(
        initialState: ResolvedCtxCacheState()
    )
    private static let resolvedCtxCacheTTL: TimeInterval = 5.0
    private static let resolvedCtxCacheMaxEntries = 64

    static func invalidateResolvedCtxCache() {
        resolvedCtxCache.withLock { state in
            state.entries.removeAll()
            state.order.removeAll()
        }
    }

    /// The context window actually launched with. `contextAutomatic` used to
    /// be display-only — "Auto" aliased 16384 while the Dashboard claimed
    /// the app had chosen it. It now computes the largest window whose
    /// weights + KV cache still fit VRAM, with the same halving solver
    /// router mode uses, killing the context-spill class (a window that
    /// pushes KV out of VRAM and drops generation ~20×) at launch.
    var resolvedCtx: Int {
        guard contextAutomatic else { return ctx }
        let kv = effectiveCacheTypes
        let launchedUbatch = effectiveUbatch ?? Self.engineDefaultUbatch
        let maxVRAMMB = ServerController.availableGPUs().map(\.vramMB).max() ?? 0
        let key = ResolvedCtxCacheKey(
            modelPath: modelPath,
            ctx: ctx,
            ncmoe: ncmoe,
            effK: kv.k,
            effV: kv.v,
            vramReserveMB: vramReserveMB,
            ubatch: launchedUbatch,
            maxVRAMMB: maxVRAMMB
        )
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = Self.resolvedCtxCache.withLock({ state -> Int? in
            guard let entry = state.entries[key], now - entry.timestamp < Self.resolvedCtxCacheTTL else {
                return nil
            }
            return entry.value
        }) {
            return cached
        }
        // Scale by the pair the launch actually runs with (post-gemma
        // equalization), so the solver budgets the KV bytes that will really
        // be allocated — not one type's scale of them.
        let computed = Self.routerCtx(forModel: modelPath, requested: ctx,
                                      ncmoe: ncmoe,
                                      kvScale: Self.kvScale(k: kv.k, v: kv.v),
                                      reserveMB: vramReserveMB,
                                      ubatch: launchedUbatch)
        Self.resolvedCtxCache.withLock { state in
            if state.entries[key] == nil {
                state.order.append(key)
                while state.order.count > Self.resolvedCtxCacheMaxEntries {
                    let evicted = state.order.removeFirst()
                    state.entries.removeValue(forKey: evicted)
                }
            }
            state.entries[key] = (computed, now)
        }
        return computed
    }

    // MARK: Live engine window

    /// The window of the engine actually running on a port. `resolvedCtx`
    /// reruns the VRAM solver on every read, so a turn that starts while free
    /// VRAM differs from launch time gets judged against a window the running
    /// engine does not have — the overflow wedge where a 64K engine refuses a
    /// request the app still believes fits a 128K window. In-flight chat
    /// decisions (turn guard, auto-compaction, response-token clamp) must use
    /// the published live value instead.
    private static func liveCtxKey(port: Int) -> String { "liveEngineCtx.\(port)" }

    static func publishLiveCtx(_ ctx: Int, port: Int) {
        UserDefaults.standard.set(ctx, forKey: liveCtxKey(port: port))
    }

    static func clearLiveCtx(port: Int) {
        UserDefaults.standard.removeObject(forKey: liveCtxKey(port: port))
    }

    static func liveCtx(port: Int) -> Int? {
        let value = UserDefaults.standard.integer(forKey: liveCtxKey(port: port))
        return value > 0 ? value : nil
    }

    /// Triage for in-flight window decisions (census W5-3): the engine's
    /// published truth when it has one; a clean "nothing is running" with
    /// the solver estimate for pre-start planning; and a distinct state for
    /// an engine that is up without a published window — a foreign or
    /// racing process whose real ctx is unknown, where the solver estimate
    /// is a guess, not a measurement, and is logged as such.
    enum LiveWindow: Equatable {
        case published(Int)
        case noEngine(Int)
        case engineWithoutPublishedCtx
    }

    static func windowState(port: Int) -> LiveWindow {
        if let live = liveCtx(port: port) { return .published(live) }
        return EngineLock.liveCountForTriage() > 0 ? .engineWithoutPublishedCtx : .noEngine(fromDefaults().resolvedCtx)
    }

    static func liveResolvedCtx(port: Int) -> Int {
        switch windowState(port: port) {
        case .published(let ctx):
            return ctx
        case .noEngine(let estimate):
            return estimate
        case .engineWithoutPublishedCtx:
            AppLog.app.warning("engine on port \(port) has no published context; decisions fall back to the solver estimate")
            return fromDefaults().resolvedCtx
        }
    }

    /// The window the meter and pickers show (census W5-1): the live
    /// engine's published ctx regardless of manual/automatic mode — the
    /// engine keeps the -c it launched with either way; configured values
    /// only stand in when nothing is running.
    static func displayCtx(port: Int, configured: Int, automaticResolved: Int, automatic: Bool) -> Int {
        if let live = liveCtx(port: port) { return live }
        return automatic ? automaticResolved : configured
    }

    /// The K/V pair actually launched with. Gemma's attention hits the
    /// same-type-requiring generic Metal kernel (see kvTypesMustMatch), so
    /// a mixed pair is equalized on the smaller type at launch; this is
    /// that post-equalization pair. Benchmark records, labels and shares
    /// read it so they describe what ran, not what was merely configured
    /// (the configured pair stays in `cacheTypeK`/`cacheTypeV`).
    private var selectedGPUIsIntegrated: Bool {
        guard !Self.isAppleSilicon else { return false }
        let gpus = ServerController.availableGPUs()
        let selected = selectedGPUIndices
        guard !selected.isEmpty else { return false }
        return selected.allSatisfy { idx in gpus.first { $0.index == idx }?.isIntegrated == true }
    }

    var effectiveCacheTypes: (k: String, v: String) {
        Self.effectiveCacheTypes(forModel: modelPath, k: cacheTypeK, v: cacheTypeV,
                                 faAmd: effectiveFaAmd && !selectedGPUIsIntegrated,
                                 isAppleSilicon: Self.isAppleSilicon)
    }

    /// `effectiveCacheTypes` keyed by an explicit model path, so callers that
    /// serve many models at once (the router preset) equalize each section
    /// against its own model — the instance property keys on `modelPath`,
    /// which is empty in router mode and would never equalize anything.
    static func effectiveCacheTypes(forModel path: String, k: String, v: String) -> (k: String, v: String) {
        effectiveCacheTypes(forModel: path, k: k, v: v, faAmd: true, isAppleSilicon: false)
    }

    /// Full hardware- and kernel-aware KV pair resolver: downgrades `turbo*`
    /// to `q8_0` when AMD FlashAttention is unavailable (Apple Silicon, `faAmd=false`,
    /// or unsupported head dims) and equalizes mixed pairs whenever generic Metal
    /// FA requires `K == V`.
    static func effectiveCacheTypes(forModel path: String, k: String, v: String,
                                    faAmd: Bool,
                                    isAppleSilicon: Bool = ServerSettings.isAppleSilicon) -> (k: String, v: String) {
        var ek = k
        var ev = v
        let fileExists = !path.isEmpty && FileManager.default.fileExists(atPath: path)
        let turboUnsupportedForFile = fileExists && !modelSupportsTurboKV(at: path)
        if isAppleSilicon || !faAmd || turboUnsupportedForFile {
            if ek.hasPrefix("turbo") { ek = "q8_0" }
            if ev.hasPrefix("turbo") { ev = "q8_0" }
        }
        guard ek != ev, (isAppleSilicon || !faAmd || kvTypesMustMatch(forModel: path)) else {
            return (ek, ev)
        }
        return Estimator.kvTypeScale(ev) < Estimator.kvTypeScale(ek) ? (ev, ev) : (ek, ek)
    }

    /// Average scale of a K/V pair. `ModelSpec.kvBytesPerToken` counts K and V
    /// bytes combined at f16, so a pair's true footprint scales by the mean of
    /// both types — the same formula Hardware.swift's estimator and the DFlash
    /// planner already use. Scaling by K alone mis-estimates every mixed pair
    /// (K=f16/V=q4 under-fits, K=q4/V=f16 over-fits and can spill).
    nonisolated static func kvScale(k: String, v: String) -> Double {
        (Estimator.kvTypeScale(k) + Estimator.kvTypeScale(v)) / 2
    }

    var arguments: [String] {
        if routerMode { return routerArguments }
        // Quantized KV requires FA, so it stays forced. Elsewhere the AMD kernel rides
        // on "auto": an explicit "1" would drop uncovered models to the CPU fallback.
        let faValue = kvNeedsFlashAttention ? "1" : (effectiveFaAmd ? "auto" : flashAttn)
        // Equalize K/V for models whose attention hits the same-type-requiring
        // generic Metal kernel (see kvTypesMustMatch); the smaller type keeps
        // VRAM at or below what the mixed pair already reserved.
        let effectiveKV = effectiveCacheTypes
        let effCacheTypeK = effectiveKV.k
        let effCacheTypeV = effectiveKV.v
        var args = [
            "-m", modelPath,
            "-ngl", String(effectiveNgl),
            "-c", String(resolvedCtx),
            "-t", String(threads),
            "-fa", faValue,
            "--host", localNetworkDiscovery ? "0.0.0.0" : "127.0.0.1",
            "--port", String(port),
        ]
        if !effectiveDynamicMoe && ncmoe > 0 { args += ["--n-cpu-moe", String(ncmoe)] }
        if let ub = effectiveUbatch {
            args += ["--ubatch-size", String(ub), "--batch-size", String(ub)]
        } else if let cap = Self.loopedUbatchCap(forModel: modelPath, gpuVRAMMB: dynamicMoeGPU?.vramMB) {
            args += ["--ubatch-size", String(cap), "--batch-size", "512"]
        }
        let mode = effectiveDynamicMoe ? "mlock" : Self.loadMode(noMmap: noMmap, mlock: mlock)
        if let mode { args += ["--load-mode", mode] }
        if effectiveDynamicMoe {
            args += ["-ot", Self.dynamicMoeTensorOverride]
        }
        // A sibling projector lets the model read images, and needs --jinja.
        let mmproj = loadVision ? Self.mmprojPath(forModel: modelPath) : nil
        if let mmproj {
            args += ["--mmproj", mmproj]
            if Self.projectorNeedsCPU(mmproj) { args.append("--no-mmproj-offload") }
            if imageMaxTokens > 0 { args += ["--image-max-tokens", String(imageMaxTokens)] }
        }
        // Chat tooling is mutually exclusive with --embeddings by construction:
        // an embeddings-dedicated context has no sampler chain or grammar
        // support, so any chat/tool request against it fails with HTTP 400
        // "Failed to initialize samplers, failed to parse grammar".
        // Primary port (8080) never passes --embeddings (line below), so only
        // secondary dedicated embeddings servers block chat tooling.
        let embeddingsActive = embeddings && port != Self.fromDefaults().port
        let chatToolingBlocked = embeddingsActive
        if (jinja || mmproj != nil) && !chatToolingBlocked { args.append("--jinja") }
        if effCacheTypeK != "f16" { args += ["-ctk", effCacheTypeK] }
        if effCacheTypeV != "f16" { args += ["-ctv", effCacheTypeV] }
        // localhost-only endpoint; feeds the speculative-decoding readout in Diagnostics
        args.append("--metrics")
        args += ["--cache-ram", String(cacheRAM)]
        if cacheReuse && mmproj == nil {
            args += ["--cache-reuse", String(cacheReuseWindowSize)]
        }
        if parallelSlots > 0 { args += ["--parallel", String(parallelSlots)] }
        // An explicit --parallel N splits the context pool across slots instead of
        // sharing it (only "auto" unifies), so ask for one pool ourselves: the chat
        // keeps its full window and API requests don't multiply KV memory.
        if parallelSlots > 1 { args.append("--kv-unified") }
        // Which devices to split across is decided by the env vars below.
        if isSplitting { args += ["--split-mode", effectiveSplitMode] }
        if let counts = layerBalancedTensorSplit {
            args += ["--tensor-split", counts.map(String.init).joined(separator: ",")]
        }
        // --embeddings dedicates the entire process to /v1/embeddings: chat
        // requests then fail with "context does not support logits
        // computation" (the 2026-10-14 all-night every-model-silent outage)
        // and the load-time warmup can abort the engine outright. It stays
        // available for a dedicated second RAG server — never on the primary
        // server the native chat talks to.
        if embeddingsActive {
            args.append("--embeddings")
        }
        if agentToolsEnabled && !chatToolingBlocked {
            if !args.contains("--jinja") { args.append("--jinja") }
            args += ["--tools", "all"]
            // The MCP proxy endpoint is REQUIRED for agent tools: without it
            // this engine build answers POST /tools with 404 "this feature is
            // disabled" (verified in the observed-in-use of 2026-10-01) — the tools
            // list, but calls fail. The flag is the engine's documented-risky
            // /cors-proxy relay, so it stays loopback-only unless the LAN
            // refusal above has been satisfied with an API key.
            if !toolsRuntime.isEmpty { args += ["--tools-runtime", toolsRuntime] }
            // Re-authored LFM2-family templates defeat the engine's static
            // tool-format detectors, and the generic fallback emits a grammar
            // the engine itself rejects ("expecting newline or end at ::=",
            // the 2026-10-14 Agent Tools outage). When the model's embedded
            // template speaks the LFM2 call syntax without a detectable
            // marker, hand the engine a copy carrying the inert marker
            // comment so its specialized LFM2 parser/grammar drives the
            // tools (see EngineToolTemplate for the full chain).
            if let derivedTemplate = EngineToolTemplate.derivedTemplateFile(forModel: modelPath) {
                args += ["--chat-template-file", derivedTemplate]
            }
        }
        if (uiMcpProxy || agentToolsEnabled) && !chatToolingBlocked { args.append("--ui-mcp-proxy") }
        if persistCache && effectiveFaAmd {
            args += ["--slot-save-path", Self.slotCacheDir(port: port).path]
        }
        if reasoningInline { args += ["--reasoning-format", "none"] }
        // H-1: the engine key is mandatory whenever the server launches.
        // Gating this on apiKeyEnabled left POST /tools — command execution —
        // reachable with no Bearer whenever the toggle was off; the gate is
        // "the server launches", not "the operator asked for a key".
        // KES-04: argv is world-readable via ps(1) for the server's whole
        // lifetime; this engine reads keys from a file just as well, and
        // the 0600 local secret store is where the key already lives.
        _ = Keychain.apiKey()  // materializes the file (legacy items migrate here)
        // Census W8 (T2-2): a present-but-unreadable key file used to
        // surface only as engine auth failures far from the cause. Log it
        // typed at launch — surfacing only; the launch itself is unchanged.
        if let reason = LocalSecretStore.unreadableReason("engine-api-key") {
            AppLog.server.error("\(reason)")
        }
        args += ["--api-key-file", LocalSecretStore.url("engine-api-key").path]
        // A compatible downloaded DFlash draft takes precedence over embedded MTP.
        // Speculation decodes several tokens at once and the expert cache only has slots
        // for one token's experts, so the two cannot run together.
        if !effectiveDynamicMoe {
            if let selection = dflashSelection(modelPath: modelPath, ncmoe: ncmoe) {
                // Quantize the draft's KV cache: it doubles KV pressure at high ctx, and
                // q8_0 halves that footprint at no measurable quality cost for a draft.
                args += ["-md", selection.draft, "--spec-type", "draft-dflash",
                         "-ngld", String(selection.ngld),
                         "-ctkd", "q8_0", "-ctvd", "q8_0"]
            } else if Self.mtpEnabled(forModel: modelPath), let draft = Self.mtpDraftPath(forModel: modelPath) {
                args += ["-md", draft, "--spec-type", "draft-mtp"]
                args += Self.mtpDraftWidthArgs(forModel: modelPath, gpuArchitecture: selectedGPUArchitecture)
            } else if Self.mtpEnabled(forModel: modelPath), Self.modelHasMTP(at: modelPath) {
                args += ["--spec-type", "draft-mtp"]
                args += Self.mtpDraftWidthArgs(forModel: modelPath, gpuArchitecture: selectedGPUArchitecture)
            }
        }
        if let ui = Self.chatUIPath { args += ["--path", ui] }
        // Loopback-only bind unless the operator enabled LAN with a key: a
        // `--host` token from extraArgs would otherwise override the app's
        // own bind (later duplicates win) and bypass the start() refusal.
        args += Self.loopbackGuardedCLI(extraArgTokens.cli,
                                        lanAllowed: localNetworkDiscovery && apiKeyEnabled)
        return args
    }

    /// Router writes one entry per model with the same context, but a multi-head model
    /// caches several times more per token than a GQA one and can overflow VRAM on
    /// load, which hangs the driver. Shrink the context for the models that don't fit.
    /// The micro-batch sizes the compute/UB buffer linearly, so its term rides the
    /// budget too (see ubatchComputeBufferGB): ignoring it made the solver promise a
    /// ctx Metal then had to realloc past (~2× blowout observed at ubatch 1024).
    nonisolated static func routerCtx(forModel path: String, requested: Int, ncmoe: Int,
                                      kvScale: Double, reserveMB: Int, ubatch: Int = 512) -> Int {
        let kvPerToken = ModelSpec.kvBytesPerToken(atPath: path) * kvScale
        let vramGB = Double(ServerController.availableGPUs().map(\.vramMB).max() ?? 0) / 1024
        let size = ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int64) ?? 0
        let weightsGB = Double(size) / 1_073_741_824 * (ncmoe > 0 ? 0.45 : 1.0)
        return solveCtx(requested: requested, vramGB: vramGB, weightsGB: weightsGB,
                        kvPerToken: kvPerToken, reserveGB: Double(reserveMB) / 1024,
                        ubatch: ubatch)
    }

    /// Compute/UB scratch the engine allocates for prompt processing, linear in
    /// the micro-batch size. Calibrated from observed Metal private-buffer sizes
    /// on this machine: 512 → ~1.1 GiB, 1024 → ~2.0 GiB; the linear term prices
    /// 1024 at ~2.2 GiB, slightly over the observation, which is the safe side.
    nonisolated static func ubatchComputeBufferGB(_ ubatch: Int) -> Double {
        Double(max(1, ubatch)) / 512 * 1.1
    }

    /// Whether weights + KV at `ctx` + compute (base scratch plus the
    /// ubatch-scaled buffer) fit the GPU budget. Pure so the pickers and the
    /// solver share one definition of "fits".
    nonisolated static func windowFitsVRAM(vramGB: Double, reserveGB: Double, weightsGB: Double,
                                           kvPerToken: Double, ctx: Int, ubatch: Int) -> Bool {
        weightsGB + 0.9 + ubatchComputeBufferGB(ubatch)
            + kvPerToken * Double(ctx) / 1_073_741_824 <= vramGB - reserveGB
    }

    /// Pure VRAM window solver behind `routerCtx` and `resolvedCtx`: halve the
    /// requested context until weights + KV + compute fit, never below the
    /// 2048 floor. Extracted from the GPU-reading wrapper so the budget math
    /// is checkable without a live machine.
    nonisolated static func solveCtx(requested: Int, vramGB: Double, weightsGB: Double,
                                     kvPerToken: Double, reserveGB: Double, ubatch: Int) -> Int {
        guard kvPerToken > 0, requested > 2048, vramGB > 0 else { return requested }
        var value = requested
        while value > 2048,
              !windowFitsVRAM(vramGB: vramGB, reserveGB: reserveGB, weightsGB: weightsGB,
                              kvPerToken: kvPerToken, ctx: value, ubatch: ubatch) {
            value /= 2
        }
        return value
    }

    /// Computes a VRAM-safe GPU layer count when full offload (`requestedNgl >= 99`)
    /// is requested on a dense model (or MoE with `ncmoe == 0`) whose weights +
    /// KV + compute + projector exceed available GPU VRAM (`strictPrivateVRAM`
    /// additionally reserves `reserveGB` before permitting full offload, matching
    /// eGPU / private-VRAM-buffer mode). Explicit partial values (`requestedNgl < 99`)
    /// and models that fit are preserved.
    nonisolated static func solveSafeNgl(requestedNgl: Int, totalLayers: Int,
                                         vramGB: Double, reserveGB: Double,
                                         weightsGB: Double, projectorGB: Double,
                                         kvPerToken: Double, ctx: Int, ubatch: Int,
                                         isMoE: Bool, ncmoe: Int,
                                         strictPrivateVRAM: Bool = false,
                                         isIntegratedGPU: Bool = false) -> Int {
        if isIntegratedGPU { return 0 }
        guard requestedNgl >= 99, totalLayers > 0, vramGB > 0, weightsGB > 0,
              !(isMoE && ncmoe > 0) else { return requestedNgl }
        let kvGB = kvPerToken > 0 ? (kvPerToken * Double(ctx) / 1_073_741_824) : 0
        let computeGB = 0.5 * Double(max(512, ubatch)) / 512.0
        let runtimeOverheadGB = computeGB + projectorGB + kvGB
        let fitBudgetGB = strictPrivateVRAM ? (vramGB - reserveGB) : vramGB
        guard weightsGB + runtimeOverheadGB > fitBudgetGB else { return requestedNgl }
        let availableForWeightsGB = max(0.0, vramGB - reserveGB - runtimeOverheadGB)
        let ratio = availableForWeightsGB / weightsGB
        return max(0, min(totalLayers, Int(floor(Double(totalLayers) * ratio))))
    }

    /// GPU layers passed to `llama-server` (`ngl` unless full offload would
    /// overcommit discrete GPU VRAM, in which case layers are bounded safely).
    var effectiveNgl: Int {
        // Intel integrated Metal drivers (e.g. UHD 630) corrupt activations on ggml-metal
        // even with FA off and f16 KV; force CPU offload so explicit iGPU pins stay coherent.
        if selectedGPUIsIntegrated && !routerMode { return 0 }
        guard ngl >= 99, !modelPath.isEmpty, !routerMode else { return ngl }
        let selectedIndices = selectedGPUIndices
        let gpus = ServerController.availableGPUs().filter { selectedIndices.contains($0.index) }
        let totalVRAMMB = gpus.reduce(0) { $0 + $1.vramMB }
        guard totalVRAMMB > 0 else { return ngl }
        let totalLayers = Int(Self.ggufUInt32("block_count", at: modelPath) ?? 0)
        guard totalLayers > 0, let weightsBytes = GGUFFile.totalSize(at: modelPath) else { return ngl }
        let weightsGB = Double(weightsBytes) / 1_073_741_824
        var projectorGB = 0.0
        if loadVision, let mmproj = Self.mmprojPath(forModel: modelPath), !Self.projectorNeedsCPU(mmproj),
           let projSize = (try? FileManager.default.attributesOfItem(atPath: mmproj)[.size] as? NSNumber)?.doubleValue {
            projectorGB = projSize / 1_073_741_824
        }
        let kv = effectiveCacheTypes
        let kvPerToken = ModelSpec.kvBytesPerToken(atPath: modelPath) * Self.kvScale(k: kv.k, v: kv.v)
        let reserveTotalGB = Double(vramReserveMB * max(1, gpus.count)) / 1024
        let strictPrivateVRAM = forcePrivateBuffers || gpus.contains(where: \.isExternal)
        return Self.solveSafeNgl(
            requestedNgl: ngl,
            totalLayers: totalLayers,
            vramGB: Double(totalVRAMMB) / 1024,
            reserveGB: reserveTotalGB,
            weightsGB: weightsGB,
            projectorGB: projectorGB,
            kvPerToken: kvPerToken,
            ctx: resolvedCtx,
            ubatch: effectiveUbatch ?? Self.engineDefaultUbatch,
            isMoE: Self.modelIsMoE(at: modelPath),
            ncmoe: ncmoe,
            strictPrivateVRAM: strictPrivateVRAM
        )
    }

    /// Whether this configuration's micro-batch would push weights + KV +
    /// compute past VRAM at the window the engine would actually launch —
    /// the manual context when set, or the solver's answer when automatic
    /// (where only the 2048 floor can still overflow). Drives the orange
    /// warning next to the ubatch pickers; false when it cannot be judged
    /// (no GPU inventory, unknown model).
    var ubatchOverflow: Bool {
        guard ubatch > 0, !modelPath.isEmpty else { return false }
        let vramGB = Double(ServerController.availableGPUs().map(\.vramMB).max() ?? 0) / 1024
        guard vramGB > 0 else { return false }
        let kv = effectiveCacheTypes
        let kvPerToken = ModelSpec.kvBytesPerToken(atPath: modelPath) * Self.kvScale(k: kv.k, v: kv.v)
        guard kvPerToken > 0 else { return false }
        let size = ((try? FileManager.default.attributesOfItem(atPath: modelPath))?[.size] as? Int64) ?? 0
        let weightsGB = Double(size) / 1_073_741_824 * (ncmoe > 0 ? 0.45 : 1.0)
        // Judge the micro-batch the engine would actually launch: the chosen
        // one when it applies, the engine's 512 default otherwise.
        let launched = effectiveUbatch ?? Self.engineDefaultUbatch
        let window = contextAutomatic
            ? Self.solveCtx(requested: ctx, vramGB: vramGB, weightsGB: weightsGB,
                            kvPerToken: kvPerToken, reserveGB: Double(vramReserveMB) / 1024,
                            ubatch: launched)
            : ctx
        return !Self.windowFitsVRAM(vramGB: vramGB, reserveGB: Double(vramReserveMB) / 1024,
                                    weightsGB: weightsGB, kvPerToken: kvPerToken,
                                    ctx: window, ubatch: launched)
    }

    /// Router-mode CLI args: no `-m`, the preset file lists every model. Per-model
    /// flags (mmproj, ncmoe, MTP...) live in that INI instead, see `routerPresetINI`.
    private var routerArguments: [String] {
        var args = [
            "--models-preset", Self.routerPresetPath(port: port).path,
            "--models-max", String(routerModelsMax),
            "--models-autoload",
            "--host", localNetworkDiscovery ? "0.0.0.0" : "127.0.0.1",
            "--port", String(port),
        ]
        args.append("--metrics")
        if agentToolsEnabled {
            args += ["--jinja", "--tools", "all"]
            // Same engine-404 guard as the main path above; the proxy flag is
            // what registers POST /tools, so it rides whenever tools do.
            if !toolsRuntime.isEmpty { args += ["--tools-runtime", toolsRuntime] }
        }
        if uiMcpProxy || agentToolsEnabled { args.append("--ui-mcp-proxy") }
        // H-1, router path: the same mandatory file-backed key as the main
        // launch path — the router serves POST /tools too, so it must never
        // come up keyless when the toggle is off (KES-04 keeps the key
        // material out of argv either way).
        _ = Keychain.apiKey()  // materializes the file (legacy items migrate here)
        if let reason = LocalSecretStore.unreadableReason("engine-api-key") {
            AppLog.server.error("\(reason)")
        }
        args += ["--api-key-file", LocalSecretStore.url("engine-api-key").path]
        if let ui = Self.chatUIPath { args += ["--path", ui] }
        // Loopback-only bind unless the operator enabled LAN with a key: a
        // `--host` token from extraArgs would otherwise override the app's
        // own bind (later duplicates win) and bypass the start() refusal.
        args += Self.loopbackGuardedCLI(extraArgTokens.cli,
                                        lanAllowed: localNetworkDiscovery && apiKeyEnabled)
        return args
    }

    /// Same folder `ModelStore` scans (`~/models` or the custom override),
    /// resolved independently since `ServerController` has no `ModelStore`.
    static var modelsDirectory: URL {
        let custom = UserDefaults.standard.string(forKey: SettingsKeys.modelsDir) ?? ""
        return custom.isEmpty ? ModelStore.defaultDirectory : URL(fileURLWithPath: custom, isDirectory: true)
    }

    /// Set once by the check harness before any check runs (nil in
    /// production): the router preset folder then resolves inside the
    /// per-run store, so a check building router argv — which resolves and
    /// creates that folder — cannot touch the operator's live Application
    /// Support. Same contract as ChatStore.storeDirectoryOverride;
    /// unsafe-by-contract because it is written only at startup.
    nonisolated(unsafe) static var routerDirectoryOverride: URL?

    static func routerPresetPath(port: Int) -> URL {
        let base = routerDirectoryOverride
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Kestrel", isDirectory: true)
        let dir = base.appendingPathComponent("router")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("preset-\(port).ini")
    }

    /// Stable, INI/URL-safe id derived from a model's filename: the router
    /// preset's section name and the value clients send as `"model"`.
    static func routerAlias(for modelPath: String) -> String {
        let base = URL(fileURLWithPath: modelPath).deletingPathExtension().lastPathComponent
        var slug = String(base.lowercased().map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "-" })
        while slug.contains("--") { slug = slug.replacingOccurrences(of: "--", with: "-") }
        slug = slug.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return slug.isEmpty ? "model" : slug
    }

    /// Builds the router's `--models-preset` INI: one `[alias]` section per model,
    /// shared engine config plus per-path ncmoe/mmproj/MTP. `extraArgs` (free-form
    /// CLI tokens) isn't representable generically here, so it's skipped.
    func routerPresetINI(modelPaths: [String], ncmoeByPath: [String: Int]) -> String {
        // Same FA policy as `arguments`: force only for quantized KV.
        let faValue = kvNeedsFlashAttention ? "on" : (effectiveFaAmd ? "auto" : flashAttn)
        var seenAliases = Set<String>()
        var sections: [String] = []
        for path in modelPaths.sorted() {
            var alias = Self.routerAlias(for: path)
            if seenAliases.contains(alias) { alias += "-\(abs(path.hashValue) % 1000)" }
            seenAliases.insert(alias)

            // Same gemma equalization as `arguments` and `benchmarkArguments`,
            // applied per path: the router serves many models and only its
            // gemma sections hit the same-type-requiring generic Metal kernel.
            // A mixed pair written raw here aborts that model's child engine
            // at load — the same GGML_ASSERT the launch path equalizes away.
            let kv = Self.effectiveCacheTypes(forModel: path, k: cacheTypeK, v: cacheTypeV,
                                              faAmd: effectiveFaAmd && !selectedGPUIsIntegrated,
                                              isAppleSilicon: Self.isAppleSilicon)
            let modelCtx = Self.routerCtx(forModel: path, requested: ctx, ncmoe: ncmoeByPath[path] ?? 0,
                                          kvScale: Self.kvScale(k: kv.k, v: kv.v),
                                          reserveMB: vramReserveMB,
                                          ubatch: effectiveUbatch ?? Self.engineDefaultUbatch)
            var lines = ["[\(alias)]", "model = \(path)", "n-gpu-layers = \(ngl)",
                         "ctx-size = \(modelCtx)", "threads = \(threads)", "flash-attn = \(faValue)"]
            if !effectiveDynamicMoe, let ncmoe = ncmoeByPath[path], ncmoe > 0 { lines.append("n-cpu-moe = \(ncmoe)") }
            if let mode = Self.loadMode(noMmap: noMmap, mlock: mlock) { lines.append("load-mode = \(mode)") }
            let mmproj = loadVision ? Self.mmprojPath(forModel: path) : nil
            if let mmproj {
                lines.append("mmproj = \(mmproj)")
                if Self.projectorNeedsCPU(mmproj) { lines.append("mmproj-offload = false") }
                if imageMaxTokens > 0 { lines.append("image-max-tokens = \(imageMaxTokens)") }
            }
            if jinja || mmproj != nil { lines.append("jinja = true") }
            if kv.k != "f16" { lines.append("cache-type-k = \(kv.k)") }
            if kv.v != "f16" { lines.append("cache-type-v = \(kv.v)") }
            lines.append("cache-ram = \(cacheRAM)")
            if cacheReuse && mmproj == nil { lines.append("cache-reuse = \(cacheReuseWindowSize)") }
            if parallelSlots > 0 { lines.append("parallel = \(parallelSlots)") }
            if parallelSlots > 1 { lines.append("kv-unified = true") }
            if isSplitting { lines.append("split-mode = \(effectiveSplitMode)") }
            if persistCache && effectiveFaAmd {
                // the engine rejects a slot path that isn't an existing directory
                let slotDir = Self.slotCacheDir(port: port).appendingPathComponent(alias)
                try? FileManager.default.createDirectory(at: slotDir, withIntermediateDirectories: true)
                lines.append("slot-save-path = \(slotDir.path)")
            }
            if reasoningInline { lines.append("reasoning-format = none") }
            if effectiveDynamicMoe {
                // see the speculation note in arguments(): it does not mix with the cache
            } else if let selection = dflashSelection(modelPath: path, ncmoe: ncmoeByPath[path] ?? 0) {
                lines.append("model-draft = \(selection.draft)")
                lines.append("spec-type = draft-dflash")
                lines.append("gpu-layers-draft = \(selection.ngld)")
                lines.append("cache-type-k-draft = q8_0")
                lines.append("cache-type-v-draft = q8_0")
            } else if Self.mtpEnabled(forModel: path), let draft = Self.mtpDraftPath(forModel: path) {
                lines.append("model-draft = \(draft)")
                lines.append("spec-type = draft-mtp")
                if let n = Self.mtpDraftWidth(forModel: path, gpuArchitecture: selectedGPUArchitecture) {
                    lines.append("spec-draft-n-max = \(n)")
                }
            } else if Self.mtpEnabled(forModel: path), Self.modelHasMTP(at: path) {
                lines.append("spec-type = draft-mtp")
                if let n = Self.mtpDraftWidth(forModel: path, gpuArchitecture: selectedGPUArchitecture) {
                    lines.append("spec-draft-n-max = \(n)")
                }
            }
            sections.append(lines.joined(separator: "\n"))
        }
        return sections.joined(separator: "\n\n") + "\n"
    }

    /// KES-01/KES-06 loopback guard: the engine binds loopback unless the
    /// operator turned LAN on AND enabled the API key (start() refuses every
    /// other non-loopback bind). But user extraArgs ride AFTER the app's own
    /// `--host` token, and getopt lets the LAST duplicate flag win — a typed
    /// or imported `--host 0.0.0.0` would re-bind the engine to the LAN
    /// behind that refusal's back. Non-loopback `--host` tokens are therefore
    /// dropped from the extra-arg stream unless the LAN policy authorized
    /// them; loopback values always pass (no behavior change for them).
    /// Pure and static so the guard is unit-testable.
    nonisolated static func loopbackGuardedCLI(_ tokens: [String], lanAllowed: Bool) -> [String] {
        guard !lanAllowed else { return tokens }
        let loopback: Set<String> = ["127.0.0.1", "localhost", "::1"]
        var out: [String] = []
        out.reserveCapacity(tokens.count)
        var i = 0
        while i < tokens.count {
            let token = tokens[i]
            if token == "--host" {
                // Two-token form: a trailing flag with no value stays (there
                // is no bind to widen), a pair stays only when loopback.
                if i + 1 < tokens.count {
                    if loopback.contains(tokens[i + 1]) { out += [token, tokens[i + 1]] }
                    i += 2
                    continue
                }
                out.append(token)
                i += 1
                continue
            }
            if token.hasPrefix("--host=") {
                if loopback.contains(String(token.dropFirst("--host=".count))) { out.append(token) }
                i += 1
                continue
            }
            out.append(token)
            i += 1
        }
        return out
    }

    /// Splits the Extra arguments field: `KEY=VALUE` with an UPPERCASE name becomes an
    /// env var, everything else a CLI argument. The uppercase rule is what keeps
    /// lowercase flag values containing `=` (`--override-kv key=str:foo`) out of the env.
    var extraArgTokens: (env: [String: String], cli: [String]) {
        func isEnvName(_ s: Substring) -> Bool {
            guard let first = s.first, first == "_" || (first.isLetter && first.isUppercase) else { return false }
            return s.allSatisfy { $0 == "_" || $0.isNumber || ($0.isLetter && $0.isUppercase) }
        }
        var env: [String: String] = [:]
        var cli: [String] = []
        // The model's own arguments come last so they win over the shared field.
        let combined = extraArgs + " " + Self.extraArgs(forModel: modelPath)
        for tok in ShellWords.split(combined) {
            if let eq = tok.firstIndex(of: "="), eq != tok.startIndex, isEnvName(tok[..<eq]) {
                env[String(tok[..<eq])] = String(tok[tok.index(after: eq)...])
            } else {
                cli.append(tok)
            }
        }
        return (env, cli)
    }

    /// Arguments for `llama-bench`: separate from the server's because server-only
    /// flags are invalid here, but every option affecting speed must carry over.
    var benchmarkArguments: [String] {
        // Same load mode as the server, or the numbers are not the ones the app
        // delivers: with experts on the CPU, locking the model is worth most of
        // the prompt speed.
        var args = ["-m", modelPath, "-ngl", String(ngl), "-r", "2",
                    "-p", String(benchPPClamped), "-n", String(benchTGClamped)]
        let mode = effectiveDynamicMoe ? "mlock" : Self.loadMode(noMmap: noMmap, mlock: mlock)
        if let mode { args += ["--load-mode", mode] }
        if benchDepthClamped > 0 { args += ["-d", String(benchDepthClamped)] }
        if !effectiveDynamicMoe && ncmoe > 0 { args += ["-ncmoe", String(ncmoe)] }
        // Threads must be pinned to the app's setting or the benchmark measures
        // llama-bench's own default instead of the configuration we deliver.
        args += ["-t", String(threads)]
        if let ub = effectiveUbatch { args += ["-ub", String(ub), "-b", String(ub)] }
        if effectiveDynamicMoe { args += ["-ot", Self.dynamicMoeTensorOverride] }
        // Same gemma equalization as the server launch (effectiveCacheTypes):
        // llama-bench hits the same same-type-requiring kernel, so a mixed
        // pair would abort at load instead of measuring anything.
        let benchKV = effectiveCacheTypes
        if benchKV.k != "f16" { args += ["-ctk", benchKV.k] }
        if benchKV.v != "f16" { args += ["-ctv", benchKV.v] }
        if kvNeedsFlashAttention || flashAttn == "on" {
            args += ["-fa", "1"]
        } else if effectiveFaAmd {
            args += ["-fa", "auto"]
        }
        if isSplitting { args += ["--split-mode", effectiveSplitMode] }
        if let counts = layerBalancedTensorSplit {
            args += ["--tensor-split", counts.map(String.init).joined(separator: ",")]
        }
        return args
    }

    /// Workload sizes kept within what llama-bench accepts and a Mac can finish.
    var benchPPClamped: Int { min(max(benchPP, 16), 32768) }
    var benchTGClamped: Int { min(max(benchTG, 16), 8192) }
    var benchDepthClamped: Int { min(max(benchDepth, 0), 32768) }

    /// Human-readable name of the GPU a run actually used, for the benchmark
    /// record. Resolves the macOS-picked default to its real device name.
    var gpuLabel: String {
        let gpus = ServerController.availableGPUs()
        // Only the non-default mode is named, so old records stay comparable.
        let mode = effectiveSplitMode == "tensor" ? " · tensor" : ""
        if gpuList.count >= 2 { return "Split · \(gpuList.count) GPUs\(mode)" }
        if multiGPU {
            let discrete = gpus.filter { !$0.isIntegrated }.count
            let limit = discrete > 0 ? discrete : gpus.count
            let n = multiGPUCount > 0 ? min(multiGPUCount, limit) : limit
            return "Split · \(max(2, n)) GPUs\(mode)"
        }
        if gpuIndex >= 0 { return gpus.first { $0.index == gpuIndex }?.name ?? "GPU \(gpuIndex)" }
        return MTLCreateSystemDefaultDevice()?.name ?? "default"
    }

    /// Web chat UI bundled with the app (served via llama-server --path). The
    /// llama.cpp UI wins; the basic console stays as fallback.
    static var chatUIPath: String? {
        guard let res = Bundle.main.resourceURL else { return nil }
        for name in ["web-ui", "test-ui"] {
            let dir = res.appendingPathComponent(name).path
            if FileManager.default.fileExists(atPath: dir + "/index.html") { return dir }
        }
        return nil
    }

    var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        // Finder-launched apps inherit a minimal PATH. Video input is decoded by
        // llama.cpp through ffmpeg/ffprobe, so expose their standard macOS locations.
        env["PATH"] = VideoRuntimeAvailability.augmentedPath(env["PATH"])
        // The engine logs this, so a log pasted from a bug report identifies the
        // app build even when the engine binary is older than the app.
        env["KESTREL_APP_VERSION"] = AppInfo.version
        env["GGML_METAL_VRAM_RESERVE_MB"] = String(vramReserveMB)
        // Physical GPU selection (consumed by the patched Metal backend, which maps
        // these to MTLCopyAllDevices() — the same order as the app's GPU picker).
        let gpus = ServerController.availableGPUs()
        if gpuList.count >= 2 {
            // Split across exactly these GPUs; slot i maps to the i-th listed index.
            env["GGML_METAL_DEVICE_LIST"] = gpuList.map(String.init).joined(separator: ",")
        } else if multiGPU {
            // Split across N GPUs. Fewer than all lets the user trade prompt speed
            // (more GPUs) for generation speed (fewer, less cross-card sync). 0 = all.
            // Integrated iGPUs don't count: the engine skips them when mapping slots.
            let discrete = gpus.filter { !$0.isIntegrated }.count
            let limit = discrete > 0 ? discrete : gpus.count
            let n = multiGPUCount > 0 ? min(multiGPUCount, limit) : limit
            env["GGML_METAL_DEVICES"] = String(max(2, n))
        } else if gpuIndex >= 0 {
            // Pin the engine to one physical GPU by index.
            env["GGML_METAL_DEVICE_INDEX"] = String(gpuIndex)
        }
        // The backend forces shared buffers for external GPUs, which streams weights
        // over Thunderbolt every op. Auto-override when a selected card is external;
        // the manual toggle covers the case where macOS picked the GPU.
        let splittingList = gpuList.count >= 2
        let selectedExternal = !multiGPU && !splittingList && gpuIndex >= 0
            && gpus.first { $0.index == gpuIndex }?.isExternal == true
        let anyExternalInSplit = (multiGPU && !splittingList && gpus.contains { $0.isExternal })
            || (splittingList && gpus.contains { gpuList.contains($0.index) && $0.isExternal })
        if forcePrivateBuffers || selectedExternal || anyExternalInSplit {
            env["GGML_METAL_SHARED_BUFFERS_DISABLE"] = "1"
        }
        if effectiveFaAmd { env["KESTREL_FA_AMD"] = "1" }
        // Only a tensor split reduces across cards, which is the copy the bridge speeds up.
        // A layer split has nothing for it to carry.
        if mgpuPeer && isSplitting && effectiveSplitMode == "tensor" { env["KESTREL_MGPU_PEER"] = "1" }
        if mgpuEvents && isSplitting { env["KESTREL_MGPU_EVENTS"] = "1" }
        // Groups only mean anything inside a tensor split, and only when they are
        // smaller than the split itself and divide it evenly.
        if effectiveSplitMode == "tensor", let g = effectiveSplitGroupSize {
            env["KESTREL_MGPU_TENSOR_GROUP"] = String(g)
        }
        // A DFlash draft runs its selector over the target's logits, so a head split by
        // vocabulary leaves no card holding a whole row and the engine aborts. Keep the head
        // on every card for that pairing; it costs its size per card and nothing otherwise.
        if isSplitting, effectiveSplitMode == "tensor", !effectiveDynamicMoe,
           dflashSelection(modelPath: modelPath, ncmoe: ncmoe) != nil {
            env["KESTREL_MIRROR_OUTPUT_HEAD"] = "1"
        }
        // Router mode has no single ncmoe (it's per-model, in the INI); the envs are
        // no-ops for dense models anyway.
        if effectiveDynamicMoe {
            env["KESTREL_MOE_MODE"] = "cache"
            if dynamicMoePolicy == "auto" { env["KESTREL_MOE_AUTO"] = "1" }
            env["KESTREL_MOE_SLOTS"] = String(effectiveDynamicMoeSlots)
            env["KESTREL_MOE_CPU_BANK"] = "1"
            env["GGML_SCHED_PREFETCH_EXPERTS"] = String(effectiveDynamicMoePrefetch)
            env["GGML_METAL_NCB"] = "8"
            if dynamicMoeExecutionRoute == .split {
                let profile = dynamicMoeOptimizationProfile
                env["KESTREL_MOE_SPLIT_BANK"] = "1"
                env["KESTREL_MOE_SLOTS"] = String(dynamicMoeSlotSplit.fixed)
                env["KESTREL_MOE_SPLIT_RING"] = String(dynamicMoeSlotSplit.ring)
                env["KESTREL_MOE_BOUNDED_STAGE"] = "1"
                env["KESTREL_MOE_BOUNDED_STAGE_FORCE"] = "1"
                env["KESTREL_MOE_DOUBLE_BUFFER"] = "1"
                if let mapPath = profile?.hotMapPath,
                   FileManager.default.fileExists(atPath: mapPath) {
                    env["KESTREL_MOE_HOT_MAP"] = mapPath
                    env["KESTREL_MOE_HOT_MAP_OUT"] = mapPath
                    if let experts = dynamicMoeModelInfo?.expertCount {
                        env["KESTREL_MOE_HOT_MAP_K"] = String(experts)
                    }
                }
            }
        } else if prefetchExperts && (ncmoe > 0 || routerMode) {
            // At/above the measured cliff the prefetch overlap collapses and stalls the
            // GPU, so stay below it. Router mode has no single ncmoe to compare.
            let cliff = Self.recalledPrefetchCliff(forModel: modelPath)
            if routerMode || cliff == nil || ncmoe < cliff! {
                env["GGML_SCHED_PREFETCH_EXPERTS"] = "1"
                env["GGML_CPU_NO_REPACK"] = "1"
            }
        }
        // KEY=VALUE tokens from Extra arguments become env vars (e.g. the GCN/Vega
        // wave64 safe-mode flag). Applied last so the user can override the above.
        for (k, v) in extraArgTokens.env { env[k] = v }
        // K is structural: a value larger than the GGUF's expert dimension makes
        // the backend skip cache creation. Keep the model-derived/clamped value even
        // when an old Extra arguments recipe still contains KESTREL_MOE_SLOTS.
        if effectiveDynamicMoe {
            env["KESTREL_MOE_SLOTS"] = String(dynamicMoeExecutionRoute == .split
                ? dynamicMoeSlotSplit.fixed : effectiveDynamicMoeSlots)
        }
        return env.compactMapValues { $0 }
    }

    /// Metal concurrency is stable and faster on Apple Silicon, but it corrupts
    /// output on discrete AMD GPUs (Intel Macs / Hackintosh), where it must stay off.
    static let isAppleSilicon: Bool = {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname("hw.optional.arm64", &value, &size, nil, 0)
        return value == 1
    }()



    /// Default engine: the one bundled with the app. There is deliberately no
    /// fallback to a source checkout — if the bundle ships without an engine
    /// (a CI packaging failure, an engineless local build), start() reports the
    /// missing binary instead of silently launching whatever it finds elsewhere.
    static var defaultBinary: String {
        if let resolved = cachedDefaultBinary.withLock({ $0 }) { return resolved }
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("bin/llama-server").path
            ?? "Contents/Resources/bin/llama-server"
        cachedDefaultBinary.withLock { $0 = bundled }
        return bundled
    }

    private nonisolated static let cachedDefaultBinary = OSAllocatedUnfairLock<String?>(initialState: nil)

    /// The engine to launch. "bundled" resolves against the running bundle, so two
    /// installs sharing this defaults domain each use their own binary.
    static var engineKind: String {
        let d = UserDefaults.standard
        if let kind = d.string(forKey: SettingsKeys.engineKind) { return kind }
        // Migration: the kind used to be implied by a stored absolute path. A path
        // into any bundle (including the retired turbo engine) becomes "bundled".
        let legacy = d.string(forKey: SettingsKeys.serverBinary) ?? ""
        let kind = legacy.isEmpty || legacy.contains("/Contents/Resources/bin") ? "bundled" : "custom"
        d.set(kind, forKey: SettingsKeys.engineKind)
        if kind == "bundled" { d.removeObject(forKey: SettingsKeys.serverBinary) }
        return kind
    }

    /// Path of the engine to launch, resolved from the kind at read time.
    static func resolvedBinary() -> String {
        if engineKind == "custom" {
            let custom = UserDefaults.standard.string(forKey: SettingsKeys.serverBinary) ?? ""
            if !custom.isEmpty { return custom }
        }
        return defaultBinary
    }

    /// gpuList is persisted as a comma-separated string so @AppStorage can bind it.
    static func gpuList(fromCSV csv: String?) -> [Int] {
        (csv ?? "").split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    }

    /// Reads persisted settings (same keys as the views' @AppStorage).
    static func fromDefaults() -> ServerSettings {
        let d = UserDefaults.standard
        func int(_ key: String, _ def: Int) -> Int { SettingsNumericCoercion.int(key, default: def, in: d) }
        func bool(_ key: String, _ def: Bool) -> Bool { SettingsNumericCoercion.bool(key, default: def, in: d) }
        return ServerSettings(
            serverBinary: resolvedBinary(),
            modelPath: d.string(forKey: SettingsKeys.modelPath) ?? "",
            port: int(SettingsKeys.port, 8080),
            ngl: int(SettingsKeys.ngl, 99),
            ncmoe: int(SettingsKeys.ncmoe, 0),
            ctx: int(SettingsKeys.ctx, defaultCtx),
            contextAutomatic: bool(SettingsKeys.contextAutomatic, false),
            threads: int(SettingsKeys.threads, 6),
            flashAttn: d.string(forKey: SettingsKeys.flashAttn) ?? "auto",
            noMmap: bool(SettingsKeys.noMmap, true),
            jinja: bool(SettingsKeys.jinja, true),
            vramReserveMB: int(SettingsKeys.vramReserve, 1024),
            gpuIndex: int(SettingsKeys.gpuIndex, -1),
            gpuList: gpuList(fromCSV: d.string(forKey: SettingsKeys.gpuList)),
            extraArgs: d.string(forKey: SettingsKeys.extraArgs) ?? "",
            embeddings: bool(SettingsKeys.embeddings, false),
            agentToolsEnabled: bool(SettingsKeys.agentToolsEnabled, false),
            uiMcpProxy: bool(SettingsKeys.uiMcpProxy, false),
            toolsRuntime: (d.string(forKey: SettingsKeys.toolsRuntime) ?? "")
                .trimmingCharacters(in: .whitespaces),
            cacheTypeK: Self.sanitizedKV(d.string(forKey: SettingsKeys.cacheTypeK), default: "f16"),
            cacheTypeV: Self.sanitizedKV(d.string(forKey: SettingsKeys.cacheTypeV), default: "f16"),
            mlock: bool(SettingsKeys.mlock, false),
            cacheRAM: int(SettingsKeys.cacheRAM, 2048),
            reasoningInline: bool(SettingsKeys.reasoningInline, false),
            parallelSlots: int(SettingsKeys.parallelSlots, 1),
            apiKeyEnabled: bool(SettingsKeys.apiKeyEnabled, false),
            localNetworkDiscovery: bool(SettingsKeys.localNetworkDiscovery, false),
            specMTP: bool(SettingsKeys.specMTP, false),
            faAmd: bool(SettingsKeys.faAmd, defaultFaAmd),
            prefetchExperts: bool(SettingsKeys.prefetchExperts, true),
            ubatch: int(SettingsKeys.ubatch, 0),
            dynamicMoe: bool(SettingsKeys.dynamicMoe, false),
            dynamicMoeSlots: int(SettingsKeys.dynamicMoeSlots, 8),
            dynamicMoePrefetch: int(SettingsKeys.dynamicMoePrefetch, 4),
            dynamicMoePolicy: d.string(forKey: SettingsKeys.dynamicMoePolicy) ?? "cache",
            routerMode: bool(SettingsKeys.routerMode, false),
            routerModelsMax: int(SettingsKeys.routerModelsMax, 1),
            persistCache: bool(SettingsKeys.persistCache, false),
            multiGPU: bool(SettingsKeys.multiGPU, false),
            multiGPUCount: int(SettingsKeys.multiGPUCount, 0),
            splitMode: d.string(forKey: SettingsKeys.splitMode) ?? "layer",
            splitGroupSize: int(SettingsKeys.splitGroupSize, 0),
            mgpuEvents: bool(SettingsKeys.mgpuEvents, true),
            mgpuPeer: bool(SettingsKeys.mgpuPeer, true),
            forcePrivateBuffers: bool(SettingsKeys.forcePrivateBuffers, false),
            cacheReuse: bool(SettingsKeys.cacheReuse, true),
            cacheReuseWindowSize: int(SettingsKeys.cacheReuseWindowSize,
                                      ServerSettings.defaultCacheReuseWindowSize),
            loadVision: bool(SettingsKeys.loadVision, true),
            imageMaxTokens: int(SettingsKeys.imageMaxTokens, 0),
            benchPP: int(SettingsKeys.benchPP, 512),
            benchTG: int(SettingsKeys.benchTG, 128),
            benchDepth: int(SettingsKeys.benchDepth, 0))
    }
}
