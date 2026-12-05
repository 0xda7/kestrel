// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import os
import Metal

extension ServerSettings {

    /// True when the model's attention head dim exceeds 256 (Gemma 4's global layers
    /// use key_length 512).
    nonisolated static func modelHasBigHeadDim(at path: String) -> Bool {
        (GGUFMetadataCache.metadata(at: path)?.uint32(forSuffix: "attention.key_length") ?? 0) > 256
    }

    nonisolated static func modelSupportsTurboKV(at path: String) -> Bool {
        guard let metadata = GGUFMetadataCache.metadata(at: path) else { return false }
        let keyLength = metadata.uint32(forSuffix: "attention.key_length") ??
            metadata.uint32(forSuffix: "attention.key_length_mla") ?? {
            guard let embedding = metadata.uint32(forSuffix: "embedding_length"),
                  let heads = metadata.uint32(forSuffix: "attention.head_count"), heads > 0,
                  embedding % heads == 0 else { return nil }
            return embedding / heads
        }()
        let valueLength = metadata.uint32(forSuffix: "attention.value_length") ??
            metadata.uint32(forSuffix: "attention.value_length_mla") ?? keyLength

        guard let keyLength, let valueLength, keyLength > 0, valueLength > 0 else { return false }
        let sharedPadded = ((max(keyLength, valueLength) + 127) / 128) * 128
        return [128, 256, 384, 512, 640].contains(sharedPadded)
    }

    nonisolated static func modelUsesMLA(at path: String) -> Bool {
        guard let metadata = GGUFMetadataCache.metadata(at: path) else { return false }
        return metadata.uint32(forSuffix: "attention.key_length_mla") != nil ||
            metadata.uint32(forSuffix: "attention.value_length_mla") != nil
    }

    var kvNeedsFlashAttention: Bool {
        cacheTypeK != "f16" || cacheTypeV != "f16"
    }

    /// The user's AMD Flash-Attention choice. Quantized KV may still force
    /// normal Flash Attention when this is off.
    var effectiveFaAmd: Bool {
        faAmd
    }

    /// Router presets load models independently and cannot carry the per-tensor
    /// override required by this prototype, so keep the experiment fixed-model only.
    var dynamicMoeUIUnlocked: Bool { extraArgTokens.env["KESTREL_MOE_UI"] == "1" }
    var dynamicMoeGPU: GPUDevice? {
        let selected = ServerController.availableGPUs().filter { selectedGPUIndices.contains($0.index) }
        return selected.max { $0.vramMB < $1.vramMB }
    }
    var dynamicMoeOptimizationProfile: DynamicMoeOptimizationProfile? {
        DynamicMoeProfileStore.load(modelPath: modelPath, gpu: dynamicMoeGPU)
    }
    var dynamicMoeExecutionRoute: DynamicMoeExecutionRoute {
        if dynamicMoePolicy == "auto", let profile = dynamicMoeOptimizationProfile {
            return profile.route
        }
        guard let size = GGUFFile.totalSize(at: modelPath), let gpu = dynamicMoeGPU else {
            return .direct
        }
        return Self.dynamicMoeHostBankFitsDirectMetal(
            modelBytes: size, gpuVRAMMB: gpu.vramMB,
            physicalRAMBytes: ProcessInfo.processInfo.physicalMemory) ? .direct : .split
    }
    var dynamicMoeAutoRoute: DynamicMoeAutoRoute {
        guard !modelPath.isEmpty, let size = GGUFFile.totalSize(at: modelPath) else {
            return .normalMissingModel
        }
        let gpu = dynamicMoeGPU
        if dynamicMoeOptimizationProfile != nil, !isSplitting, !routerMode {
            return .cache
        }
        let base = Self.resolveDynamicMoeAuto(
            isMoE: Self.modelIsMoE(at: modelPath),
            modelBytes: size,
            gpuVRAMMB: gpu?.vramMB ?? 0,
            reserveMB: vramReserveMB,
            physicalRAMBytes: ProcessInfo.processInfo.physicalMemory,
            hasDiscreteGPU: gpu?.isIntegrated == false,
            splitOrRouter: isSplitting || routerMode)
        guard base == .cache else { return base }
        guard let info = dynamicMoeModelInfo else { return .normalMissingMetadata }
        guard info.activeExpertCount < info.expertCount else { return .normalNoCacheBenefit }
        guard dynamicMoeSlotPlan(prefetch: 4) != nil else { return .normalInsufficientVRAM }
        return .cache
    }
    /// The bundled engine's default physical batch when no --ubatch-size is
    /// passed (census W5-5): mirrored by the launch solver wherever
    /// effectiveUbatch is nil — resolvedCtx, ubatchOverflow, the router
    /// preset writer, dynamicMoeSlotPlan. Pinned against the binary's own
    /// --help by LiveWindowTruthTests
    /// .testEngineDefaultUbatchIsPinnedAgainstTheEngineBinary: if a bundled
    /// engine ever changes its default, that check goes RED and this
    /// constant must move with it.
    static let engineDefaultUbatch = 512

    /// MoE only: measured up to twice the prefill with experts on CPU (one expert
    /// upload per batch instead of per 512 tokens) and ~10% with the model whole on
    /// the card. A dense model measures slower with it, so it stays gated.
    /// Dynamic MoE gains the most: on a 35B A3B its prefill went 317 to 1088 t/s from
    /// 512 to 2048, against 455 to 862 for the same model on plain expert offload.
    var effectiveUbatch: Int? {
        guard ubatch > 0 else { return nil }
        guard routerMode || Self.modelIsMoE(at: modelPath) else { return nil }
        return ubatch
    }
    var effectiveDynamicMoe: Bool {
        guard dynamicMoe && dynamicMoeUIUnlocked,
              Self.modelIsMoE(at: modelPath), dynamicMoeModelInfo != nil else { return false }
        if dynamicMoePolicy == "auto" { return dynamicMoeAutoRoute == .cache }
        return !routerMode && !isSplitting
    }
    var effectiveDynamicMoeSlots: Int {
        if dynamicMoePolicy == "auto" {
            if let profile = dynamicMoeOptimizationProfile { return profile.slots }
            return dynamicMoeSlotPlan(prefetch: 4)?.automaticSlots ?? 0
        }
        if let info = dynamicMoeModelInfo {
            let minimum = min(max(info.activeExpertCount, 1), info.expertCount)
            return min(max(dynamicMoeSlots, minimum), info.expertCount)
        }
        return min(max(dynamicMoeSlots, 1), 256)
    }
    /// Splits the affordable slot budget between the permanently resident experts and the
    /// LRU ring. This is a trade, not a free win: measured on a 35B-A3B at the same VRAM,
    /// moving the budget into the ring is worth about +64% of generation and costs close to
    /// half the prefill, so it suits chat rather than long prompts. It flattens out once only
    /// the active experts stay fixed.
    var dynamicMoeSlotSplit: (fixed: Int, ring: Int) {
        let budget = effectiveDynamicMoeSlots
        guard let info = dynamicMoeModelInfo, budget > 0 else { return (budget, 0) }
        if let ring = dynamicMoeOptimizationProfile?.ringSlots {
            return (max(1, budget - ring), ring)
        }
        // The experts left out of the slots are wrapped as one host resource and read by the
        // fetch kernel, so they have to stay under what the card can keep resident: past it the
        // reservation is refused outright, and just below it generation collapses.
        var floor = 1
        if let size = GGUFFile.totalSize(at: modelPath), let gpu = dynamicMoeGPU {
            let mib = UInt64(1024 * 1024)
            let shared = min(size, UInt64(Double(UInt64(1024) * mib) * 1.3))
            let expertBytes = size > shared ? size - shared : 0
            let ceiling = UInt64(max(0, gpu.vramMB)) * mib * 3 / 4
            if expertBytes > ceiling {
                floor = Int((Double(info.expertCount) *
                    (1.0 - Double(ceiling)/Double(expertBytes))).rounded(.up))
            }
        }
        var fixed = min(max(max(info.activeExpertCount, floor), 1), budget)
        // A batch is served on the device only when its routing fits the ring; past it the whole
        // logical bank is reassembled layer by layer. The unit is ids, not experts, so a decode
        // step of a few tokens already needs several times the active count. Measured on a 35B
        // A3B: a ring of 8 dropped generation to 17.6 t/s against 49.7, at the same prefill.
        // The cold bank ceiling still wins, since `floor` is what makes the model start at all.
        let ringWanted = info.activeExpertCount * 8
        if budget - fixed < ringWanted {
            fixed = max(min(fixed, budget - ringWanted), max(floor, 1))
        }
        return (fixed, max(0, budget - fixed))
    }

    var effectiveDynamicMoePrefetch: Int {
        if dynamicMoePolicy == "auto", let profile = dynamicMoeOptimizationProfile {
            return profile.prefetch
        }
        return dynamicMoePolicy == "auto" ? 4 : min(max(dynamicMoePrefetch, 0), 16)
    }

    var dynamicMoeModelInfo: DynamicMoeModelInfo? {
        let layers = Int(Self.ggufUInt32("block_count", at: modelPath) ?? 0)
        let experts = Int(Self.ggufUInt32("expert_count", at: modelPath) ?? 0)
        let active = Int(Self.ggufUInt32("expert_used_count", at: modelPath) ?? 0)
        guard layers > 0, experts > 0, active > 0, active <= experts else { return nil }
        return DynamicMoeModelInfo(layerCount: layers, expertCount: experts,
                                   activeExpertCount: active)
    }

    func dynamicMoeSlotPlan(prefetch: Int? = nil) -> DynamicMoeSlotPlan? {
        guard let info = dynamicMoeModelInfo,
              let size = GGUFFile.totalSize(at: modelPath) else {
            return nil
        }
        let selected = ServerController.availableGPUs().filter { selectedGPUIndices.contains($0.index) }
        guard let gpu = selected.max(by: { $0.vramMB < $1.vramMB }), !gpu.isIntegrated else { return nil }
        let lazyBytes = GGUFMetadataCache.tensorFlags(at: modelPath).lazyEmbeddingBytes
        let residentBytes = size > lazyBytes ? size - lazyBytes : size
        return Self.resolveDynamicMoeSlots(
            modelBytes: residentBytes, model: info, gpuVRAMMB: gpu.vramMB,
            reserveMB: vramReserveMB, prefetch: prefetch ?? effectiveDynamicMoePrefetch,
            ubatch: effectiveUbatch ?? Self.engineDefaultUbatch)
    }

    static func resolveDynamicMoeSlots(
        modelBytes: UInt64,
        model: DynamicMoeModelInfo,
        gpuVRAMMB: Int,
        reserveMB: Int,
        prefetch: Int,
        ubatch: Int = 512
    ) -> DynamicMoeSlotPlan? {
        guard modelBytes > 0, model.layerCount > 0, model.expertCount > 0,
              model.activeExpertCount > 0, model.activeExpertCount <= model.expertCount,
              gpuVRAMMB > reserveMB else { return nil }

        let mib = UInt64(1024 * 1024)
        let gib = UInt64(1024) * mib
        // The 1.3 GiB shared/non-MoE estimate is the same conservative split used by
        // Kestrel's ncmoe planner. The remainder is the quantized expert pool.
        let sharedBytes = min(modelBytes, UInt64(Double(gib) * 1.3))
        let expertBytes = modelBytes - sharedBytes
        guard expertBytes > 0 else { return nil }
        let bytesPerSlot = max(UInt64(1),
            UInt64(ceil(Double(expertBytes) / Double(model.expertCount))))

        // One full widest bank is staging; each prefetch slot can hold another. A
        // gate_up bank is approximately 2/3 of one layer's three expert matrices.
        let widestBankBytes = UInt64(ceil(
            Double(expertBytes) / Double(model.layerCount) * (2.0 / 3.0)))
        let transferBuffers = widestBankBytes * UInt64(max(0, min(prefetch, 16)) + 1)
        // A wider prefill micro-batch buys a lot of prompt speed but its compute buffers
        // come out of the same VRAM as the slots: measured about 640 MiB per extra 512
        // tokens on a 35B A3B.
        let extraUbatch = max(0, ubatch - 512)/512
        let runtimeBytes = UInt64(512) * mib + UInt64(extraUbatch) * UInt64(640) * mib
        let fixedBytes = sharedBytes + runtimeBytes + transferBuffers
        let availableBytes = UInt64(max(0, gpuVRAMMB - reserveMB)) * mib
        let budgetSlots = availableBytes > fixedBytes
            ? Int((availableBytes - fixedBytes) / bytesPerSlot) : 0
        let recommendedMaximum = min(model.expertCount, max(0, budgetSlots))
        guard recommendedMaximum >= model.activeExpertCount else { return nil }

        return DynamicMoeSlotPlan(
            model: model,
            minimumSlots: model.activeExpertCount,
            maximumSlots: model.expertCount,
            recommendedMaximumSlots: recommendedMaximum,
            automaticSlots: model.activeExpertCount,
            estimatedBytesPerSlot: bytesPerSlot,
            estimatedFixedVRAMBytes: fixedBytes)
    }

    static func resolveDynamicMoeAuto(
        isMoE: Bool,
        modelBytes: UInt64,
        gpuVRAMMB: Int,
        reserveMB: Int,
        physicalRAMBytes: UInt64,
        hasDiscreteGPU: Bool,
        splitOrRouter: Bool
    ) -> DynamicMoeAutoRoute {
        guard !splitOrRouter else { return .normalSplitOrRouter }
        guard isMoE else { return .normalDense }
        guard modelBytes > 0 else { return .normalMissingModel }
        guard hasDiscreteGPU, gpuVRAMMB > 0 else { return .normalUnsupportedGPU }

        // Besides the user's reserve, leave 512 MiB for compute/KV allocations. A GGUF
        // that fits below this line gains nothing from duplicating its expert bank in RAM.
        let mib = UInt64(1024 * 1024)
        let usableVRAM = UInt64(max(0, gpuVRAMMB - reserveMB - 512)) * mib
        guard modelBytes > usableVRAM else { return .normalFitsVRAM }

        // Dynamic MoE pins the quantized expert bank. Keep the model plus 25% and 4 GiB
        // for the OS/app/KV; if total RAM cannot provide that, normal ncmoe is safer.
        let ramHeadroom = max(modelBytes / 4, UInt64(4) * 1024 * 1024 * 1024)
        guard physicalRAMBytes >= modelBytes + ramHeadroom else { return .normalInsufficientRAM }
        return .cache
    }

    /// The current decode kernel directly binds the complete host expert pool to Metal. On a
    /// discrete GPU, measured banks larger than the device working set can stall the driver even
    /// when system RAM and swap are healthy. Auto stays on the validated side of that boundary;
    /// private Manual mode remains available for developing a bounded staging implementation.
    /// Direct mode wraps the whole expert bank as host memory, and Metal wires those pages, so
    /// what bounds it is system RAM rather than the card: the slots the graph reads are what
    /// lives in VRAM. Measured on a 32 GiB machine, a 9.6 GiB bank runs fine while 12.7 and
    /// 16.9 GiB starve the compositor, because wired pages cannot be evicted and swap is
    /// capped. A third of physical RAM is the line those three points draw.
    static func dynamicMoeHostBankFitsDirectMetal(modelBytes: UInt64, gpuVRAMMB: Int,
                                                  physicalRAMBytes: UInt64) -> Bool {
        guard modelBytes > 0, gpuVRAMMB > 0, physicalRAMBytes > 0 else { return false }
        let mib = UInt64(1024 * 1024)
        let sharedBytes = min(modelBytes, UInt64(Double(UInt64(1024) * mib) * 1.3))
        let estimatedExpertBytes = modelBytes - sharedBytes
        return estimatedExpertBytes <= physicalRAMBytes / 3
    }

    /// Resolves DFlash against the same physical GPU selection and memory reserve
    /// that will be passed to the engine. A nil plan means metadata or hardware is
    /// unavailable; a plan with nil layers means DFlash cannot fit safely.
    var selectedGPUIndices: Set<Int> {
        let gpus = ServerController.availableGPUs()
        if gpuList.count >= 2 { return Set(gpuList) }
        if multiGPU {
            let eligible = gpus.filter { !$0.isIntegrated }
            let pool = eligible.isEmpty ? gpus : eligible
            let count = multiGPUCount > 0 ? min(multiGPUCount, pool.count) : pool.count
            return Set(pool.prefix(count).map(\.index))
        }
        if gpuIndex >= 0 { return [gpuIndex] }
        if let gpu = gpus.filter({ !$0.isIntegrated }).max(by: { $0.vramMB < $1.vramMB })
            ?? gpus.max(by: { $0.vramMB < $1.vramMB }) {
            return [gpu.index]
        }
        return []
    }

    func dflashMemoryPlan(modelPath: String, draftPath: String, ncmoe: Int,
                          honorReserve: Bool = true) -> DflashMemoryPlan? {
        let gpus = ServerController.availableGPUs()
        let indices = selectedGPUIndices
        let selected = gpus.filter { indices.contains($0.index) }
        guard !selected.isEmpty else { return nil }

        let baseBytes = (try? FileManager.default.attributesOfItem(atPath: modelPath)[.size] as? NSNumber)?.doubleValue
        let draftBytes = (try? FileManager.default.attributesOfItem(atPath: draftPath)[.size] as? NSNumber)?.doubleValue
        guard let baseBytes, let draftBytes else {
            // Census W8 (T2-2 chunk C): an unreadable size used to disable
            // the layer split silently. The feature stays off (launch-path
            // behavior unchanged); the failure now surfaces.
            AppLog.server.warning("speculative decode: cannot read the size of \(modelPath) or \(draftPath) — the layer split stays off")
            return nil
        }
        let baseLayers = Int(Self.ggufUInt32("block_count", at: modelPath) ?? 0)
        let repeatingDraftLayers = Int(Self.ggufUInt32("block_count", at: draftPath) ?? 0)
        guard baseLayers > 0, repeatingDraftLayers > 0 else { return nil }

        let headsKV = Double(Self.ggufUInt32("attention.head_count_kv", at: draftPath) ?? 0)
        let keyLength = Double(Self.ggufUInt32("attention.key_length", at: draftPath) ?? 0)
        let valueLength = Double(Self.ggufUInt32("attention.value_length", at: draftPath) ?? 0)
        guard headsKV > 0, keyLength > 0, valueLength > 0 else { return nil }
        // q8_0 stores 32 values plus a 16-bit scale in each 34-byte block.
        let q8BytesPerElement = 34.0 / 32.0
        let draftKVBytesPerToken = Double(repeatingDraftLayers) * headsKV
            * (keyLength + valueLength) * q8BytesPerElement
        let mainKVScale = (Estimator.kvTypeScale(cacheTypeK) + Estimator.kvTypeScale(cacheTypeV)) / 2
        let vramGB = Double(selected.reduce(0) { $0 + $1.vramMB }) / 1024
        let reserveGB = honorReserve ? Double(vramReserveMB * max(1, selected.count)) / 1024 : 0
        return DflashMemoryPlanner.plan(
            vramGB: vramGB, reserveGB: reserveGB,
            baseFileGB: baseBytes / 1_073_741_824, baseLayers: baseLayers, ncmoe: ncmoe,
            ctx: ctx, mainKVScale: mainKVScale,
            draftFileGB: draftBytes / 1_073_741_824, draftLayers: repeatingDraftLayers + 1,
            draftKVBytesPerToken: draftKVBytesPerToken)
    }

    func dflashSelection(modelPath: String, ncmoe: Int) -> (draft: String, ngld: Int)? {
        guard let draft = Self.dflashDraftPath(forModel: modelPath) else { return nil }
        switch Self.dflashMode(forModel: modelPath) {
        case .off:
            return nil
        case .auto:
            guard DflashPolicy.autoEligible(isMoE: Self.modelIsMoE(at: modelPath), ncmoe: ncmoe),
                  let layers = dflashMemoryPlan(modelPath: modelPath, draftPath: draft,
                                                ncmoe: ncmoe)?.gpuLayers else { return nil }
            return (draft, layers)
        case .forced:
            let layers = dflashMemoryPlan(modelPath: modelPath, draftPath: draft,
                                          ncmoe: ncmoe, honorReserve: false)?.gpuLayers ?? 0
            return (draft, layers)
        }
    }

    var dflashPlanSummary: String {
        guard let draft = Self.dflashDraftPath(forModel: modelPath) else { return "not installed" }
        let mode = Self.dflashMode(forModel: modelPath)
        guard mode != .off else { return "off by user" }
        guard let plan = dflashMemoryPlan(modelPath: modelPath, draftPath: draft, ncmoe: ncmoe,
                                          honorReserve: mode == .auto) else {
            return "off (metadata or GPU capacity unavailable)"
        }
        let need = (plan.estimatedVRAMGB * 100).rounded() / 100
        let budget = (plan.budgetGB * 100).rounded() / 100
        guard let layers = plan.gpuLayers else {
            return "off by memory planner (need \(need) GiB, budget \(budget) GiB)"
        }
        return "\(mode.rawValue), ngld=\(layers) (estimated \(need) / \(budget) GiB budget)"
    }

    var benchmarkFlashAttentionRoute: String {
        if effectiveFaAmd { return "amd-gpu" }
        if flashAttn == "on" || kvNeedsFlashAttention { return "standard-cpu" }
        if flashAttn == "auto" { return "standard-auto" }
        return "off"
    }

    var benchmarkFlashAttentionLabel: String {
        switch benchmarkFlashAttentionRoute {
        case "amd-gpu": return "AMD Flash Attention (GPU)"
        case "standard-cpu": return "standard Flash Attention (CPU)"
        case "standard-auto": return "standard Flash Attention (auto)"
        default: return "off"
        }
    }

    /// Whether a GGUF ships the MTP (multi-token prediction) head. Quantizers often
    /// strip it but leave the key at 0, and the server aborts on the missing tensors,
    /// so trust the value and fall back to the tensor names.
    nonisolated static func modelHasMTP(at path: String) -> Bool {
        if let layers = ggufUInt32("nextn_predict_layers", at: path) {
            return layers >= 1
        }
        return GGUFMetadataCache.hasNextNTensor(at: path)
    }

    /// Strips what only names a build of the same model: quant, precision, shard and the
    /// markers that say "this file is the MTP head". What is left identifies the model.
    nonisolated static func mtpStem(_ fileName: String) -> String {
        var s = fileName.lowercased()
        if s.hasSuffix(".gguf") { s = String(s.dropLast(5)) }
        s = s.replacingOccurrences(of: ".mtp.", with: "-mtp-")
        if s.hasSuffix(".mtp") { s = String(s.dropLast(4)) + "-mtp" }

        var parts = s.split(separator: "-").map(String.init)
        let marker = { (t: String) -> Bool in
            if ["ud", "mtp", "nextn", "shared", "draft", "of", "f16", "f32", "bf16", "mxfp4",
                "xl", "xs", "s", "m", "l", "k"].contains(t) { return true }
            return t.range(of: #"^((i?q\d+(_[a-z0-9]+)*)|(\d{5}))$"#, options: .regularExpression) != nil
        }
        while let first = parts.first, marker(first) { parts.removeFirst() }
        while let last = parts.last, marker(last) { parts.removeLast() }
        return parts.joined(separator: "-")
    }

    /// A head must describe the same model, or the server aborts once it starts drafting.
    nonisolated static func mtpHeadMatches(head: String, model: String) -> Bool {
        // An unreadable header proves nothing: the name already tied the two files together,
        // so only a header that disagrees rejects the candidate.
        if let headArch = ggufString("general.architecture", at: head),
           let baseArch = ggufString("general.architecture", at: model),
           headArch != baseArch, headArch != baseArch + "_assistant" {
            return false
        }
        if let headEmbd = ggufUInt32("embedding_length", at: head),
           let baseEmbd = ggufUInt32("embedding_length", at: model), headEmbd != baseEmbd {
            return false
        }
        if let headVocab = ggufUInt32("vocab_size", at: head),
           let baseVocab = ggufUInt32("vocab_size", at: model), headVocab != baseVocab {
            return false
        }
        if let layers = ggufUInt32("nextn_predict_layers", at: head) {
            return layers >= 1
        }
        return true
    }

    /// Finds the MTP head of a model: beside it, or in the `MTP/` folder the upstream
    /// repackagers ship. Names vary (`mtp-<model>.gguf`, `<model>.mtp.gguf`, `<model>-MTP-Q8_0`),
    /// so the file name only proposes a candidate and the header decides.
    nonisolated static func mtpDraftPath(forModel modelPath: String) -> String? {
        guard !modelPath.isEmpty, !GGUFFile.isDraft(modelPath) else { return nil }
        let modelURL = URL(fileURLWithPath: modelPath)
        let dir = modelURL.deletingLastPathComponent()
        let modelStem = mtpStem(modelURL.lastPathComponent)

        let fm = FileManager.default
        var files: [URL] = []
        do {
            files = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        } catch {
            // Census W8 (T2-2 chunk C): a failed scan used to pair no draft,
            // silently. Pairing behavior is unchanged; the failure is logged.
            AppLog.server.warning("MTP: cannot scan \(dir.path) (\(error.localizedDescription)) — draft heads may be missed")
        }
        for sub in ["MTP", "mtp"] {
            let subDir = dir.appendingPathComponent(sub)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: subDir.path, isDirectory: &isDir), isDir.boolValue {
                do {
                    files += try fm.contentsOfDirectory(at: subDir, includingPropertiesForKeys: nil)
                } catch {
                    AppLog.server.warning("MTP: cannot scan \(subDir.path) (\(error.localizedDescription)) — draft heads may be missed")
                }
            }
        }

        let candidates = files.filter { file in
            guard file.pathExtension.lowercased() == "gguf", file.path != modelPath else { return false }
            let name = file.lastPathComponent.lowercased()
            let looksLikeHead = name.hasPrefix("mtp-") || name.contains(".mtp.")
                || name.contains("-mtp-") || name.hasSuffix("-mtp.gguf") || name.contains("nextn")
            guard looksLikeHead else { return false }
            let stem = mtpStem(file.lastPathComponent)
            guard stem == modelStem || modelStem.hasPrefix(stem) || stem.hasPrefix(modelStem) else { return false }
            return mtpHeadMatches(head: file.path, model: modelPath)
        }

        let exact = candidates.filter { mtpStem($0.lastPathComponent) == modelStem }
        let pool = exact.isEmpty ? candidates : exact
        guard pool.count <= 1 else {
            // several heads describe this model and nothing says which build to draft with:
            // picking one silently would ship a head the user did not choose
            AppLog.server.error("MTP: \(pool.count) heads match \(modelURL.lastPathComponent), none selected")
            return nil
        }
        return pool.first?.path
    }

    /// Draft width for this model on this card. Flash-Next verifies three tokens faster than
    /// four, so it keeps a width of its own. On AMD the verify pass grows faster than the
    /// accepted tokens past two drafts on 32-lane cards and past one on 64-lane cards; other
    /// GPUs keep the engine default. A user width in the extra arguments wins, because those
    /// are appended after these.
    nonisolated static func mtpDraftWidth(forModel path: String, gpuArchitecture: String?) -> Int? {
        if ggufString("general.architecture", at: path) == "qwen4exp" { return 2 }
        guard let arch = gpuArchitecture else { return nil }
        if arch == "GCN / Vega" { return 1 }
        if arch.hasPrefix("RDNA") { return 2 }
        return nil
    }

    nonisolated static func mtpDraftWidthArgs(forModel path: String, gpuArchitecture: String? = nil) -> [String] {
        mtpDraftWidth(forModel: path, gpuArchitecture: gpuArchitecture).map { ["--spec-draft-n-max", String($0)] } ?? []
    }

    /// Architecture shared by every card the server runs on, or nil when they differ.
    var selectedGPUArchitecture: String? {
        let indices = selectedGPUIndices
        let archs = Set(ServerController.availableGPUs().filter { indices.contains($0.index) }
            .map { GPUArchitectureClassifier.architecture(for: $0.name) ?? "" })
        guard archs.count == 1, let arch = archs.first, !arch.isEmpty else { return nil }
        return arch
    }

    nonisolated static func modelUsesMTP(at path: String) -> Bool {
        modelHasMTP(at: path) || mtpDraftPath(forModel: path) != nil
    }

    nonisolated static func mtpEnabled(forModel path: String) -> Bool {
        !SettingsNumericCoercion.stringArray(SettingsKeys.mtpDisabledModels).contains(path)
    }

    nonisolated static func setMTPEnabled(_ enabled: Bool, forModel path: String) {
        var disabled = Set(SettingsNumericCoercion.stringArray(SettingsKeys.mtpDisabledModels))
        if enabled { disabled.remove(path) } else { disabled.insert(path) }
        UserDefaults.standard.set(Array(disabled), forKey: SettingsKeys.mtpDisabledModels)
    }

    /// True when the model's weights use a TurboQuant type (ggml_type 45/46). Read from
    /// the tensor types: these GGUFs carry no usable `general.file_type`. False on an
    /// unreadable header, so a model we can't parse is never blocked.
    nonisolated static func modelIsTurboQuantWeights(at path: String) -> Bool {
        GGUFMetadataCache.tensorFlags(at: path).hasTurboQuantTensor
    }

    /// First uint32 value for an exact GGUF metadata key or architecture suffix.
    nonisolated static func ggufUInt32(_ keySuffix: String, at path: String) -> UInt32? {
        GGUFMetadataCache.metadata(at: path)?.uint32(forSuffix: keySuffix)
    }

    /// String value for an exact GGUF metadata key.
    nonisolated static func ggufString(_ key: String, at path: String) -> String? {
        GGUFMetadataCache.metadata(at: path)?.string(for: key)
    }

    /// GPUs a tensor split can divide this model's experts among. Experts whose scales
    /// sit in their own tensor span two buffers, which the meta backend cannot divide.
    nonisolated static func tensorSplitLimit(forModel path: String) -> Int? {
        guard !path.isEmpty else { return nil }
        return GGUFMetadataCache.tensorFlags(at: path).hasExpertScaleTensor ? 1 : nil
    }

    /// True when the model uses looped layers (`inkling2-loop`), whose Metal compute
    /// buffer scales with micro-batch size and can hit GPU timeout on <=8 GB cards.
    nonisolated static func modelIsLooped(at path: String) -> Bool {
        ggufString("general.architecture", at: path) == "inkling2-loop"
    }

    nonisolated static func loopedUbatchCap(forModel path: String, gpuVRAMMB: Int?) -> Int? {
        guard modelIsLooped(at: path), let gpuVRAMMB, gpuVRAMMB > 0, gpuVRAMMB <= 8192 else { return nil }
        return 256
    }

    /// True when the model is a Mixture-of-Experts (GGUF `<arch>.expert_count` > 0).
    /// Gates the `--n-cpu-moe` control, which a dense model ignores.
    nonisolated static func modelIsMoE(at path: String) -> Bool {
        GGUFMetadataCache.metadata(at: path)?.isMoE ?? false
    }

    /// Micro-batch sizes offered in the UI. 0 leaves the engine's own 512.
    nonisolated static let ubatchOptions = [0, 1024, 2048, 4096]

    nonisolated static func ubatchLabel(_ value: Int) -> String {
        value == 0 ? "512 (default)" : String(value)
    }

    /// Remembers the ncmoe the user settled on for a MoE model, so selecting
    /// that model again restores it instead of re-deriving the recommendation.
    nonisolated static func rememberNcmoe(_ value: Int, forModel path: String) {
        guard !path.isEmpty, modelIsMoE(at: path) else { return }
        var map = SettingsNumericCoercion.dictionary(SettingsKeys.ncmoeByModel) as? [String: Int] ?? [:]
        map[path] = value
        UserDefaults.standard.set(map, forKey: SettingsKeys.ncmoeByModel)
    }

    nonisolated static func recalledNcmoe(forModel path: String) -> Int? {
        (SettingsNumericCoercion.dictionary(SettingsKeys.ncmoeByModel) as? [String: Int])?[path]
    }

    /// One completed benchmark for a model: the configuration it ran with and the
    /// speed it delivered. Persisted as JSON in UserDefaults, keyed by model path.
    struct MeasuredBench: Codable {
        var ncmoe: Int
        var threads: Int
        var tg: Double
        var pp: Double
        var date: Date
    }

    /// Remembers a completed benchmark's measured-best configuration for a model
    /// so the next selection pre-fills it. Stores regardless of architecture: a
    /// dense model's measurement is equally real, it just has no ncmoe dimension.
    nonisolated static func rememberMeasuredBench(_ value: MeasuredBench, forModel path: String) {
        guard !path.isEmpty else { return }
        var map = Self.measuredBenchMap()
        map[path] = value
        do {
            let data = try JSONEncoder().encode(map)
            UserDefaults.standard.set(String(decoding: data, as: UTF8.self), forKey: SettingsKeys.measuredBenchByModel)
        } catch {
            // Census W8 (T2-2 chunk C): a failed encode used to drop the
            // measurement silently. Persistence is skipped as before, loudly.
            AppLog.app.error("could not encode the measured-bench map: \(error.localizedDescription) — this measurement will not persist")
        }
    }

    nonisolated static func recalledMeasuredBench(forModel path: String) -> MeasuredBench? {
        guard !path.isEmpty, let data = UserDefaults.standard.string(forKey: SettingsKeys.measuredBenchByModel)?.data(using: .utf8) else { return nil }
        do {
            return try JSONDecoder().decode([String: MeasuredBench].self, from: data)[path]
        } catch {
            // Census W8 (T2-2 chunk C): a corrupt store used to read as "no
            // measurement" silently. Fresh start unchanged; surfaced now.
            AppLog.app.warning("stored measurements unreadable (\(error.localizedDescription)); starting fresh")
            return nil
        }
    }

    nonisolated private static func measuredBenchMap() -> [String: MeasuredBench] {
        guard let data = UserDefaults.standard.string(forKey: SettingsKeys.measuredBenchByModel)?.data(using: .utf8) else { return [:] }
        do {
            return try JSONDecoder().decode([String: MeasuredBench].self, from: data)
        } catch {
            AppLog.app.warning("stored measurements unreadable (\(error.localizedDescription)); starting fresh")
            return [:]
        }
    }

    /// Remembers the ncmoe at which the expert-prefetch overlap stalls the GPU; prefetch
    /// only runs below it. nil clears it, so a re-measuring sweep starts prefetch on.
    nonisolated static func rememberPrefetchCliff(_ value: Int?, forModel path: String) {
        guard !path.isEmpty else { return }
        var map = SettingsNumericCoercion.dictionary(SettingsKeys.prefetchCliffByModel) as? [String: Int] ?? [:]
        if let value { map[path] = value } else { map.removeValue(forKey: path) }
        UserDefaults.standard.set(map, forKey: SettingsKeys.prefetchCliffByModel)
    }

    nonisolated static func recalledPrefetchCliff(forModel path: String) -> Int? {
        (SettingsNumericCoercion.dictionary(SettingsKeys.prefetchCliffByModel) as? [String: Int])?[path]
    }

    /// Finds the multimodal projector (mmproj) paired with a model, if any.
    private static func mmprojPairKey(_ model: String, _ projector: String) -> String {
        model + "\u{1}" + projector
    }

    /// Records that `projector` failed to load with `model` (e.g. an unknown CLIP
    /// projector type), so `mmprojPath` won't auto-attach it again. Persistent.
    nonisolated static func recordIncompatibleMmproj(model: String, projector: String) {
        var list = SettingsNumericCoercion.stringArray(SettingsKeys.incompatibleMmproj)
        let key = mmprojPairKey(model, projector)
        if !list.contains(key) {
            list.append(key)
            UserDefaults.standard.set(list, forKey: SettingsKeys.incompatibleMmproj)
        }
    }

    nonisolated static func isIncompatibleMmproj(model: String, projector: String) -> Bool {
        SettingsNumericCoercion.stringArray(SettingsKeys.incompatibleMmproj)
            .contains(mmprojPairKey(model, projector))
    }

    /// Records that this engine could not even parse `model`'s GGUF
    /// architecture ("unknown model architecture"). Start then refuses the
    /// model up front instead of spawning an engine that is guaranteed to
    /// exit again (the six-restart LFM3 loop, 2026-11-16). Keyed to the
    /// engine binary as well, so switching or updating the engine clears
    /// the refusal automatically — the new engine speaks for itself.
    nonisolated static func recordUnsupportedArchitecture(model: String, engine: String) {
        var list = SettingsNumericCoercion.stringArray(SettingsKeys.unsupportedArchModels)
        let key = unsupportedArchPairKey(model: model, engine: engine)
        if !list.contains(key) {
            list.append(key)
            UserDefaults.standard.set(list, forKey: SettingsKeys.unsupportedArchModels)
        }
    }

    nonisolated static func isUnsupportedArchitecture(model: String, engine: String) -> Bool {
        SettingsNumericCoercion.stringArray(SettingsKeys.unsupportedArchModels)
            .contains(unsupportedArchPairKey(model: model, engine: engine))
    }

    private static func unsupportedArchPairKey(model: String, engine: String) -> String {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: engine),
              let size = attrs[.size] as? NSNumber,
              let mtime = attrs[.modificationDate] as? Date else {
            return model + "\u{1}" + engine
        }
        let mtimeUs = Int64((mtime.timeIntervalSince1970 * 1_000_000).rounded())
        return "\(model)\u{1}\(engine)\u{1}\(size.uint64Value)\u{1}\(mtimeUs)"
    }

    nonisolated static func extraArgs(forModel path: String) -> String {
        (SettingsNumericCoercion.dictionary(SettingsKeys.extraArgsByModel) as? [String: String])?[path] ?? ""
    }

    nonisolated static func setExtraArgs(_ args: String, forModel path: String) {
        var map = SettingsNumericCoercion.dictionary(SettingsKeys.extraArgsByModel) as? [String: String] ?? [:]
        let trimmed = args.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { map.removeValue(forKey: path) } else { map[path] = trimmed }
        UserDefaults.standard.set(map, forKey: SettingsKeys.extraArgsByModel)
    }

    nonisolated static func mmprojOverride(forModel path: String) -> String? {
        (SettingsNumericCoercion.dictionary(SettingsKeys.mmprojOverride) as? [String: String])?[path]
    }

    nonisolated static func setMmprojOverride(_ projector: String?, forModel path: String) {
        var map = SettingsNumericCoercion.dictionary(SettingsKeys.mmprojOverride) as? [String: String] ?? [:]
        if let projector { map[path] = projector } else { map.removeValue(forKey: path) }
        UserDefaults.standard.set(map, forKey: SettingsKeys.mmprojOverride)
    }

    /// True only when both dims are readable and differ; unknown pairs pass.
    nonisolated static func mmprojIncompatible(model: String, projector: String) -> Bool {
        guard let embd = ggufUInt32("embedding_length", at: model),
              let proj = ggufUInt32("projection_dim", at: projector) else { return false }
        return proj != embd
    }

    /// Whether to offer the projector control for a model: it has a paired or
    /// pinned projector, an explicit choice (incl. off), or is a catalog vision model.
    nonisolated static func mightSupportVision(modelPath: String) -> Bool {
        if mmprojOverride(forModel: modelPath) != nil { return true }
        if mmprojPath(forModel: modelPath) != nil { return true }
        let name = URL(fileURLWithPath: modelPath).lastPathComponent
        return Catalog.models.contains { $0.fileName == name && $0.isVision }
    }

    /// The DFlash draft downloaded for a model, saved as `<model>.dflash.gguf`.
    nonisolated static func dflashDraftPath(forModel modelPath: String) -> String? {
        guard !modelPath.isEmpty else { return nil }
        let url = URL(fileURLWithPath: modelPath)
        let stem = url.deletingPathExtension().lastPathComponent
        let path = url.deletingLastPathComponent().appendingPathComponent("\(stem).dflash.gguf").path
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        return path
    }

    /// Per-model DFlash policy. The legacy `dflashDisabled` fallback read
    /// retired behind its one-shot migration (census W6-6, T4-2): the map
    /// carries the entry, and an absent model means auto.
    nonisolated static func dflashMode(forModel modelPath: String) -> DflashMode {
        let defaults = UserDefaults.standard
        if let raw = (SettingsNumericCoercion.dictionary(SettingsKeys.dflashModes, in: defaults) as? [String: String])?[modelPath],
           let mode = DflashMode(rawValue: raw) {
            return mode
        }
        return .auto
    }

    nonisolated static func setDflashMode(_ mode: DflashMode, forModel modelPath: String) {
        var modes = SettingsNumericCoercion.dictionary(SettingsKeys.dflashModes) as? [String: String] ?? [:]
        modes[modelPath] = mode.rawValue
        UserDefaults.standard.set(modes, forKey: SettingsKeys.dflashModes)
    }

    nonisolated static func dflashEnabled(forModel modelPath: String) -> Bool {
        dflashMode(forModel: modelPath) != .off
    }

    nonisolated static func setDflashEnabled(_ on: Bool, forModel modelPath: String) {
        setDflashMode(on ? .auto : .off, forModel: modelPath)
    }

    /// The active DFlash draft: present on disk and not switched off for this model.
    nonisolated static func activeDflashDraft(forModel modelPath: String) -> String? {
        guard dflashEnabled(forModel: modelPath) else { return nil }
        return dflashDraftPath(forModel: modelPath)
    }

    /// A bf16 projector aborts the engine on a card without the Metal 3 family: the loader
    /// puts the weight in device memory and the scheduler then refuses to run it there.
    /// Keeping the tower on the CPU costs image-encode time and keeps vision working.
    nonisolated static func projectorNeedsCPU(_ mmproj: String) -> Bool {
        guard GGUFMetadataCache.tensorFlags(at: mmproj).hasBF16Tensor else { return false }
        return ServerController.availableGPUs().contains { !$0.isIntegrated && !$0.supportsBF16 }
    }

    nonisolated static func mmprojPath(forModel modelPath: String) -> String? {
        guard !modelPath.isEmpty else { return nil }
        let url = URL(fileURLWithPath: modelPath)
        let name = url.deletingPathExtension().lastPathComponent
        if name.lowercased().contains("mmproj") { return nil }  // the model itself is not a projector

        // A manual override wins: a path pins that projector, "" disables vision;
        // a stale path (file moved) falls through to auto-pairing.
        if let override = mmprojOverride(forModel: modelPath) {
            if override.isEmpty { return nil }
            if FileManager.default.fileExists(atPath: override) { return override }
        }

        let dir = url.deletingLastPathComponent()
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        } catch {
            // Census W8 (T2-2 chunk C): an unreadable model dir used to end
            // vision auto-pairing silently. Pairing behavior is unchanged;
            // the failure surfaces.
            AppLog.server.warning("mmproj: cannot scan \(dir.path) (\(error.localizedDescription)) — vision auto-pairing stays off for this model")
            return nil
        }
        var projectors = files.filter {
            $0.pathExtension.lowercased() == "gguf" && $0.lastPathComponent.lowercased().contains("mmproj")
        }
        guard !projectors.isEmpty else { return nil }

        // Keep only projectors whose projection_dim matches the model's
        // embedding_length; unreadable ones are kept rather than punished.
        if let modelEmbd = ggufUInt32("embedding_length", at: modelPath) {
            let compatible = projectors.filter { p in
                guard let proj = ggufUInt32("projection_dim", at: p.path) else { return true }
                return proj == modelEmbd
            }
            if compatible.isEmpty { return nil }
            projectors = compatible
        }

        // Skip projectors recorded as incompatible with this model; a different
        // one for the same model still gets picked up.
        projectors = projectors.filter { !isIncompatibleMmproj(model: modelPath, projector: $0.path) }
        guard !projectors.isEmpty else { return nil }

        // Managed downloads use an exact model-specific stem: highest confidence,
        // so try it before the legacy names below.
        func core(_ s: String) -> String {
            String(s.lowercased().replacingOccurrences(of: "mmproj", with: "").filter { $0.isLetter || $0.isNumber })
        }
        let mn = core(name)
        guard !mn.isEmpty else { return nil }
        if let exact = projectors.first(where: {
            core($0.deletingPathExtension().lastPathComponent) == mn
        }) {
            return exact.path
        }

        // Legacy/manual names often omit the quant or model size. Fall back only
        // when the GGUF dimensions match and exactly one same-family projector
        // remains; ambiguity deliberately returns nil instead of guessing.
        guard let modelEmbd = ggufUInt32("embedding_length", at: modelPath) else { return nil }
        func family(_ value: String) -> String {
            ModelName(value).title.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        func sameFamily(_ lhs: String, _ rhs: String) -> Bool {
            guard lhs.count >= 5, rhs.count >= 5 else { return false }
            return lhs == rhs || lhs.hasPrefix(rhs) || rhs.hasPrefix(lhs)
        }
        let modelFamily = family(name)
        let matches = projectors.filter { projector in
            guard ggufUInt32("projection_dim", at: projector.path) == modelEmbd else { return false }
            return sameFamily(modelFamily, family(projector.lastPathComponent))
        }
        return matches.count == 1 ? matches[0].path : nil
    }

    /// The KES-01 API-key gate's decision, registry-typed. Absent means the
    /// declared default (off), but a value the reader cannot interpret as Bool
    /// is drift that FAILS SAFE — the operator armed protection, and
    /// corruption or a foreign writer must not silently un-arm it for LAN
    /// binds (W4-7: Foundation's bool(forKey:) recognizes only true/yes/1, so
    /// a stored "on" used to read as false).
    static func apiKeyGateArmed(defaults: UserDefaults = .standard) -> Bool {
        SettingsNumericCoercion.bool(SettingsKeys.apiKeyEnabled, default: false, in: defaults)
    }

    /// The API key every in-app engine client sends. H-1: both argv builders
    /// launch the engine with --api-key-file unconditionally, so the engine
    /// rejects Bearer-less requests in every configuration — a client-side
    /// gate would 401 the app's own chat and tools exactly when the key
    /// matters. Never nil: Keychain.apiKey() generates on first use.
    static func activeAPIKey() -> String? {
        Keychain.apiKey()
    }

    /// The model alias the native chat should send as `"model"`, or nil when
    /// the primary server isn't in router mode (single-model requests omit it).
    static func activeRouterModel() -> String? {
        let d = UserDefaults.standard
        guard SettingsNumericCoercion.bool(SettingsKeys.routerMode, default: false, in: d) else { return nil }
        let alias = d.string(forKey: SettingsKeys.chatSelectedModel) ?? ""
        if !alias.isEmpty { return alias }
        // Default to the first model when the chat hasn't picked one yet (its
        // picker's default-selection task lives in a lazily-built popover).
        return LocalModel.scan(in: modelsDirectory).first.map { routerAlias(for: $0.url.path) }
    }
}

/// One-shot migration (census W6-6/W7-3, T4-2): the legacy per-model
/// DFlash "disabled" list becomes "off" entries in the live `dflashModes`
/// map — only for models the map does not already carry (the live map
/// wins) — and the legacy key is then removed: a retirement window, never
/// a bare deletion. Without it, a legacy "off" choice would silently
/// become "auto" once the fallback read retires.
enum DflashLegacyMigration {
    /// The legacy key as a raw string: its typed declaration retired behind
    /// this green migration (T4-2 chunk B), and the window outlives it — the
    /// InferenceRoutes.legacyKeychainAccount shape. The per-migration check
    /// seeds this exact string.
    static let legacyKey = "dflashDisabled"

    @discardableResult
    static func run(in defaults: UserDefaults) -> Bool {
        guard defaults.object(forKey: legacyKey) != nil else { return false }
        var modes = SettingsNumericCoercion.dictionary(SettingsKeys.dflashModes, in: defaults) as? [String: String] ?? [:]
        var touched = false
        for path in SettingsNumericCoercion.stringArray(legacyKey, in: defaults)
        where modes[path] == nil {
            modes[path] = DflashMode.off.rawValue
            touched = true
        }
        if touched {
            defaults.set(modes, forKey: SettingsKeys.dflashModes)
        }
        defaults.removeObject(forKey: legacyKey)
        return true
    }
}
