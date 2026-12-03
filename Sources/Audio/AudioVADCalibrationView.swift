// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct AudioVADCalibrationView: View {

    @AppStorage(SettingsKeys.audioVADMode) private var modeRaw = AudioVADMode.defaultMode.rawValue
    @AppStorage(SettingsKeys.audioVADProfile) private var profileRaw = AudioVADProfile.defaultProfile.rawValue
    // Declared defaults single-sourced from the balanced profile — the same
    // fallback AudioVADPreferences reads (W4-4: two literal copies could drift).
    @AppStorage(SettingsKeys.audioVADThreshold) private var threshold = AudioVADProfile.balanced.calibration.threshold
    @AppStorage(SettingsKeys.audioVADMinSpeechMS) private var minSpeechMS = Double(AudioVADProfile.balanced.calibration.minSpeechDurationMS)
    @AppStorage(SettingsKeys.audioVADMinSilenceMS) private var minSilenceMS = Double(AudioVADProfile.balanced.calibration.minSilenceDurationMS)
    @AppStorage(SettingsKeys.audioVADMaxSpeechSeconds) private var maxSpeechSeconds = AudioVADProfile.balanced.calibration.maxSpeechDurationSeconds
    @AppStorage(SettingsKeys.audioVADSpeechPadMS) private var speechPadMS = Double(AudioVADProfile.balanced.calibration.speechPadMS)

    private var profile: AudioVADProfile {
        AudioVADProfile(rawValue: profileRaw) ?? .defaultProfile
    }

    private var mode: AudioVADMode {
        AudioVADMode(rawValue: modeRaw) ?? .defaultMode
    }

    private var calibration: AudioVADCalibration {
        if profile == .custom {
            .custom(threshold: threshold, minSpeechDurationMS: minSpeechMS,
                    minSilenceDurationMS: minSilenceMS,
                    maxSpeechDurationSeconds: maxSpeechSeconds,
                    speechPadMS: speechPadMS)
        } else {
            profile.calibration
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Voice detection", selection: $modeRaw) {
                ForEach(AudioVADMode.allCases) { item in
                    Text(modeName(item)).tag(item.rawValue)
                }
            }
            .help("Disables VAD, uses Whisper.cpp native values, or applies a Kestrel calibration.")

            Text(modeDescription)
                .font(.caption)
                .foregroundStyle(.secondary)

            if mode == .calibrated {
                Picker("Calibration", selection: $profileRaw) {
                    ForEach(AudioVADProfile.allCases) { item in
                        Text(profileName(item)).tag(item.rawValue)
                    }
                }
                .help("Changes how strongly a signal must resemble speech before it is sent to Whisper.")

                Text(profileDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if profile == .custom {
                    AudioVADCustomControls(
                        threshold: $threshold, minSpeechMS: $minSpeechMS,
                        minSilenceMS: $minSilenceMS,
                        maxSpeechSeconds: $maxSpeechSeconds, speechPadMS: $speechPadMS
                    )
                }

                LabeledContent("Threshold") {
                    Text(calibration.threshold,
                         format: .number.precision(.fractionLength(2)))
                        .monospacedDigit()
                }
                .font(.caption)

                Label("VAD reduces weak voices, but cannot isolate a main voice when background speech is also clearly audible.",
                      systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("Separating overlapping voices would require a different source-separation process.")
            }
        }
    }

    private var modeDescription: String {
        switch mode {
        case .disabled:
            "Whisper processes the complete audio, including silence."
        case .standard:
            "Silero VAD uses Whisper.cpp defaults with no added calibration."
        case .calibrated:
            "Kestrel adjusts speech sensitivity and segmentation with the selected profile."
        }
    }

    private func modeName(_ mode: AudioVADMode) -> String {
        switch mode {
        case .disabled: "Disabled"
        case .standard: "Whisper default"
        case .calibrated: "Calibrated"
        }
    }

    private var profileDescription: String {
        switch profile {
        case .sensitive:
            "Keeps quiet voices and brief fragments; may accept more background speech."
        case .balanced:
            "Suitable for meetings and clean recordings."
        case .strict:
            "Requires clearer, sustained speech; it does not separate background voices that remain intelligible."
        case .custom:
            "Manual control over speech detection and segmentation."
        }
    }

    private func profileName(_ profile: AudioVADProfile) -> String {
        switch profile {
        case .sensitive: "Sensitive"
        case .balanced: "Balanced"
        case .strict: "Strict"
        case .custom: "Custom"
        }
    }

}
