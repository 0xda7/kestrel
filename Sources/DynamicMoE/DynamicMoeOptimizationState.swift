// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

enum DynamicMoeOptimizationState: Equatable {
    case idle
    case cannotOptimize
    case measuringBaseline
    case baselineFailed
    case testingDirect(slots: Int)
    case optimizedDirect(slots: Int)
    case saveFailed(message: String)
    case mapCreationFailed
    case learningExperts
    case invalidMap
    case testingSplit(slots: Int)
    case noSweepResults
    case tuningPrefetch(Int)
    case optimizedSplit(slots: Int, ringSlots: Int)
    case cancelled

    func localized() -> String {
        switch self {
        case .idle:
            return ""
        case .cannotOptimize:
            return "This model cannot be optimized"
        case .measuringBaseline:
            return "Measuring normal baseline…"
        case .baselineFailed:
            return "Baseline measurement failed"
        case .testingDirect(let slots):
            return "Testing direct dMoE K\(slots)…"
        case .optimizedDirect(let slots):
            return "Optimized: direct route K\(slots)"
        case .saveFailed(let message):
            return "Could not save: \(message)"
        case .mapCreationFailed:
            return "Could not create the expert map"
        case .learningExperts:
            return "Learning experts by layer…"
        case .invalidMap:
            return "Could not generate a valid map"
        case .testingSplit(let slots):
            return "Testing split dMoE K\(slots)…"
        case .noSweepResults:
            return "The dMoE sweep produced no results"
        case .tuningPrefetch(let prefetch):
            return "Tuning prompt processing · prefetch\(prefetch)…"
        case .optimizedSplit(let slots, let ringSlots):
            return "Optimized: split route K\(slots) + ring\(ringSlots)"
        case .cancelled:
            return "Optimization cancelled"
        }
    }
}
