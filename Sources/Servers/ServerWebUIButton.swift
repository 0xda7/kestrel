// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

struct ServerWebUIButton: View {
    enum Presentation {
        case labeled
        case icon
    }

    @ObservedObject var server: ServerController
    var presentation: Presentation = .labeled

    var body: some View {
        Button {
            NSWorkspace.shared.open(server.webChatURL)
        } label: {
            if presentation == .icon {
                Image(systemName: "safari")
            } else {
                Label("WebUI", systemImage: "safari")
            }
        }
        .disabled(server.state != .running)
        .opacity(server.state == .running ? 1 : 0.48)
        .help(server.state == .running
              ? "Open this server's WebUI"
              : "Start this server to open its WebUI")
        .accessibilityLabel("Open WebUI")
    }
}
