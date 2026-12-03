import SwiftUI

/// Per-model CLI arguments. They are appended after the shared field in Settings, so a model
/// can override a flag that one also sets.
struct ModelExtraArgsControl: View {
    let modelPath: String

    @State private var text = ""

    var body: some View {
        TextField("Arguments",
                  text: $text,
                  prompt: Text(verbatim: "-md /path/head.gguf --spec-type draft-mtp"))
            .workspaceTextField()
            .font(.system(.body, design: .monospaced))
            .autocorrectionDisabled()
            .accessibilityLabel("Extra arguments for this model")
            .help("Added after the extra arguments in Settings, and win over them. They apply to this model only.")
            .task(id: modelPath) { text = ServerSettings.extraArgs(forModel: modelPath) }
            .onChange(of: text) { _, new in
                ServerSettings.setExtraArgs(new, forModel: modelPath)
            }
    }
}
