// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

extension ServerManager {
    func displayName(for server: ServerController) -> String {
        guard let index = servers.firstIndex(where: { $0.id == server.id }) else {
            return server.name
        }
        if index == 0 {
            return "Primary server"
        }

        let stored = server.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^Server\s+(\d+)$"#
        if let expression = try? NSRegularExpression(pattern: pattern),
           let match = expression.firstMatch(in: stored, range: NSRange(stored.startIndex..., in: stored)),
           let range = Range(match.range(at: 1), in: stored) {
            return "Server \(stored[range])"
        }
        return stored.isEmpty ? "Server \(index + 1)" : stored
    }
}
