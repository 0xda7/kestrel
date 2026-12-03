// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Copy for the panel beside each settings category.
extension SettingsDestination {
    func guideContent() -> SettingsGuideContent {
        let copy = guideCopy()
        return SettingsGuideContent(icon: copy.icon, title: copy.title,
                                    detail: copy.detail, note: copy.note,
                                    items: guideItems())
    }

    func guideItems() -> [SettingsGuideItem] {
        switch self {
        case .general:
            return [
                .init(icon: "desktopcomputer", title: "Interface", detail: "Language, color, and menu bar."),
                .init(icon: "gearshape", title: "Startup", detail: "Launch, updates, and behavior."),
                .init(icon: "shield", title: "Security", detail: "Keep your API and data safe."),
                .init(icon: "shippingbox", title: "Library", detail: "Choose where your models live.")
            ]
        case .models:
            return [
                .init(icon: "doc.text", title: "Profiles", detail: "Save configurations for reuse."),
                .init(icon: "memorychip", title: "GPU", detail: "Choose a card or split the model."),
                .init(icon: "externaldrive", title: "Memory", detail: "Control VRAM, RAM, and caches."),
                .init(icon: "point.3.connected.trianglepath.dotted", title: "Multi-GPU", detail: "Configure layers, tensors, and links.")
            ]
        case .inference:
            return [
                .init(icon: "text.document", title: "Context", detail: "Set the token limit."),
                .init(icon: "square.stack.3d.up", title: "KV cache", detail: "Balance precision and memory."),
                .init(icon: "bolt", title: "Flash Attention", detail: "Use the right kernel for your GPU."),
                .init(icon: "arrow.triangle.branch", title: "Concurrency", detail: "Control requests and chat templates.")
            ]
        case .speech:
            return [
                .init(icon: "mic", title: "Input", detail: "Choose Apple Dictation or Whisper."),
                .init(icon: "waveform", title: "Whisper.cpp", detail: "GPU-accelerated transcription."),
                .init(icon: "arrow.down.circle", title: "Loading", detail: "On demand or always available."),
                .init(icon: "lock.shield", title: "Privacy", detail: "Audio and text stay on your Mac.")
            ]
        case .advanced:
            return [
                .init(icon: "server.rack", title: "Engine", detail: "Use the bundled or an external engine."),
                .init(icon: "network", title: "API & network", detail: "Configure port and local access."),
                .init(icon: "point.3.connected.trianglepath.dotted", title: "Embeddings", detail: "Expose services for RAG clients."),
                .init(icon: "terminal", title: "Diagnostics", detail: "Additional arguments and logs.")
            ]
        }
    }

    func guideCopy() -> (icon: String, title: String, detail: String, note: String) {
        switch self {
        case .general:
            return ("paintbrush",
                    "Personalize your experience",
                    "Adjust the interface, startup, security, and where your local library lives.",
                    "These settings affect the application and its startup behavior.")
        case .models:
            return ("memorychip",
                    "Models, GPU, and memory",
                    "Save configurations and decide how weights, experts, and models load across your GPUs.",
                    "Engine changes take effect after restarting the server.")
        case .inference:
            return ("square.stack.3d.up",
                    "Inference and context",
                    "Configure context, KV cache, Flash Attention, concurrency, and chat behavior.",
                    "Longer context and higher-precision caches require more RAM or VRAM.")
        case .speech:
            return ("waveform",
                    "Local voice, full control",
                    "Configure audio input, Whisper loading, and the transcription profile.",
                    "Audio and text stay on this Mac.")
        case .advanced:
            return ("wrench.and.screwdriver",
                    "Services and engine",
                    "Control the port, external engine, embeddings, persistent cache, and extra arguments.",
                    "Use extra arguments only when you know which llama.cpp option you need.")
        }
    }
}
