// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct SpeechModelsSettingsSection: View {
    @EnvironmentObject private var models: ModelStore
    @AppStorage(SettingsKeys.whisperModel) private var selectedID = WhisperModel.recommendedID
    @AppStorage(SettingsKeys.speechInputMethod) private var methodRaw = ""
    @AppStorage(SettingsKeys.whisperLoadPolicy) private var loadPolicyRaw = WhisperLoadPolicy.onDemand.rawValue

    private var selected: WhisperModel { WhisperModel.model(id: selectedID) }

    var body: some View {
        // The panel header above already names this category.
        Section {
            Picker("Microphone method", selection: $methodRaw) {
                Text("Choose…").tag("")
                Text("Apple Dictation").tag(SpeechInputMethod.apple.rawValue)
                Text("Whisper.cpp · GPU").tag(SpeechInputMethod.whisper.rawValue)
            }
            .help("Choose macOS dictation or GPU-accelerated Whisper.cpp.")

            if methodRaw == SpeechInputMethod.apple.rawValue {
                Text("Live dictation with macOS's built-in service. It reserves no VRAM.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if methodRaw != SpeechInputMethod.apple.rawValue {
                Picker("Whisper loading", selection: $loadPolicyRaw) {
                    Text("On demand").tag(WhisperLoadPolicy.onDemand.rawValue)
                    Text("Always loaded").tag(WhisperLoadPolicy.alwaysLoaded.rawValue)
                }
                .help("On demand releases VRAM; Always loaded reduces the wait for the next dictation.")

                Text(loadPolicyRaw == WhisperLoadPolicy.alwaysLoaded.rawValue
                     ? "Keeps the model in VRAM so the next dictation starts sooner."
                     : "Releases the model and its VRAM after each transcription.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

            Picker("Whisper model", selection: $selectedID) {
                ForEach(WhisperModel.catalog) { model in
                    Text(label(for: model)).tag(model.id)
                }
            }
            .help("Choose the balance between speed, VRAM use, and accuracy.")

            LabeledContent("Profile") {
                Text(selected.detail)
                    .foregroundStyle(.secondary)
            }

            if models.whisperModelInstalled(selected) {
                Label("Installed and ready for microphone, audio, and video",
                      systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
            } else if let download = models.whisperDownload(selected) {
                DownloadRow(item: download)
            } else {
                Button {
                    models.downloadWhisperModel(selected)
                } label: {
                    Label("Download \(selected.name) (\(selected.sizeMB) MB)",
                          systemImage: "arrow.down.circle")
                }
                .help("Downloads the selected model for microphone, audio, and video.")
            }

            Text("The model downloads on demand. Audio and video are transcribed locally on the GPU and passed to chat as text.")
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func label(for model: WhisperModel) -> String {
        let badge: String
        switch model.tier {
        case .fast: badge = "Fast"
        case .recommended: badge = "Recommended"
        case .maximum: badge = "Maximum accuracy"
        case .advanced: badge = "Advanced"
        }
        return "\(model.name) · \(model.sizeMB) MB · \(badge)"
    }
}
