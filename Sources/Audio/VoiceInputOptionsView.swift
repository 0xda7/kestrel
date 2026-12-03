// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct VoiceInputOptionsView: View {
    @EnvironmentObject private var models: ModelStore
    @Binding var methodRaw: String
    @Binding var loadPolicyRaw: String
    @Binding var whisperModelID: String
    let dismiss: () -> Void

    private var selectedModel: WhisperModel { WhisperModel.model(id: whisperModelID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Voice input")
                .font(.headline)

            Button {
                methodRaw = SpeechInputMethod.apple.rawValue
            } label: {
                methodLabel(
                    title: "Apple Dictation",
                    detail: "Live · no VRAM reserved",
                    systemImage: "apple.logo",
                    selected: methodRaw == SpeechInputMethod.apple.rawValue)
            }
            .buttonStyle(.plain)
            .help("Uses macOS built-in dictation without loading a model on the GPU.")

            Button {
                methodRaw = SpeechInputMethod.whisper.rawValue
            } label: {
                methodLabel(
                    title: "Whisper.cpp · GPU",
                    detail: "Private · multilingual · Radeon",
                    systemImage: "waveform.badge.mic",
                    selected: methodRaw == SpeechInputMethod.whisper.rawValue)
            }
            .buttonStyle(.plain)
            .help("Transcribes locally with Whisper.cpp on the AMD GPU.")

            if methodRaw == SpeechInputMethod.whisper.rawValue {
                Divider()
                Picker("Model", selection: $whisperModelID) {
                    ForEach(WhisperModel.catalog) { model in
                        Text("\(model.name) · \(model.sizeMB) MB").tag(model.id)
                    }
                }
                .help("Choose the balance between speed, memory, and accuracy.")
                Picker("Loading", selection: $loadPolicyRaw) {
                    Text("On demand").tag(WhisperLoadPolicy.onDemand.rawValue)
                    Text("Always loaded").tag(WhisperLoadPolicy.alwaysLoaded.rawValue)
                }
                .help("On demand releases VRAM; Always loaded starts dictation faster.")

                if models.whisperModelInstalled(selectedModel) {
                    Label("Model installed", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else if let download = models.whisperDownload(selectedModel) {
                    DownloadRow(item: download)
                } else {
                    Button {
                        models.downloadWhisperModel(selectedModel)
                    } label: {
                        Label("Download \(selectedModel.name)",
                              systemImage: "arrow.down.circle")
                    }
                    .help("Downloads this Whisper model to the Mac.")
                }
            }

            HStack {
                Spacer()
                Button("Done", action: dismiss)
                    .keyboardShortcut(.defaultAction)
                    .disabled(methodRaw.isEmpty)
                    .help("Saves the selected voice input method.")
            }
        }
        .padding(16)
        .frame(width: 330)
    }

    private func methodLabel(title: String, detail: String,
                             systemImage: String, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(selected ? Color.accentColor : .secondary)
                .accessibilityHidden(true)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
