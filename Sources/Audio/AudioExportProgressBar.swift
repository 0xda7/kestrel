// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct AudioExportProgressBar: View {
    @ObservedObject var exporter: SubtitleVideoExporter

    var body: some View {
        HStack(spacing: 10) {
            Label("Creating captioned video…",
                  systemImage: "film.stack")
                .font(.caption)
            ProgressView(value: exporter.progress)
            Text(exporter.progress, format: .percent.precision(.fractionLength(0)))
                .font(.caption.monospacedDigit())
                .frame(minWidth: 38, alignment: .trailing)
            Button("Cancel export",
                   systemImage: "xmark", action: exporter.cancel)
                .labelStyle(.iconOnly)
                .help("Cancels captioned video creation.")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }
}
