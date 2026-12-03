// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct ChatAdvancedSettingsSection: View {
    let destination: ChatSettingsDestination

    @AppStorage(SettingsKeys.chatAutoCompact) private var autoCompact = true
    @AppStorage(SettingsKeys.smoothTyping) private var smoothTyping = true
    @AppStorage(SettingsKeys.agentToolsEnabled) private var agentToolsEnabled = false
    @AppStorage(SettingsKeys.toolsRuntime) private var toolsRuntime = ""
    @AppStorage(SettingsKeys.toolGrammarMode) private var toolGrammarMode = "auto"
    @AppStorage(SettingsKeys.jsSandboxEnabled) private var jsSandboxEnabled = false
    @AppStorage(SettingsKeys.memoryToolsEnabled) private var memoryToolsEnabled = true
    /// Mission Merlin slice 5: the agent-engine toggle. Raw-value pattern of
    /// chatSortOrder above; default classic (AMENDMENT 3). Reset deliberately
    /// spares it — like chatSortOrder, it is an engine choice, not a tunable,
    /// and reset() below lists the same keys it listed before this slice.
    @AppStorage(MerlinChatKeys.chatAgentEngine) private var agentEngineRaw = MerlinAgentEngine.appStorageDefault
    @State private var blockedToolModels: [String] = ToolSupport.blockedModels
    @AppStorage(SettingsKeys.memoryArchiveHookURL) private var archiveHookURL = ""
    /// KES-08: the receiver token lives in the local secret store, not UserDefaults.
    @AppStorage(SettingsKeys.chatSystem) private var systemPrompt = ""
    @AppStorage(SettingsKeys.chatTopP) private var topP = 0.95
    @AppStorage(SettingsKeys.chatMinP) private var minP = 0.05
    @AppStorage(SettingsKeys.chatTopK) private var topK = 40
    @AppStorage(SettingsKeys.chatRepeatPenalty) private var repeatPenalty = 1.0
    @AppStorage(SettingsKeys.chatRepeatLastN) private var repeatLastN = 64
    @AppStorage(SettingsKeys.chatSeed) private var seed = -1
    @AppStorage(SettingsKeys.chatDynatempRange) private var dynatempRange = 0.0
    @AppStorage(SettingsKeys.chatDynatempExponent) private var dynatempExponent = 1.0
    @AppStorage(SettingsKeys.chatXTCProbability) private var xtcProbability = 0.0
    @AppStorage(SettingsKeys.chatXTCThreshold) private var xtcThreshold = 0.1
    @AppStorage(SettingsKeys.chatTypicalP) private var typicalP = 1.0
    @AppStorage(SettingsKeys.chatPresencePenalty) private var presencePenalty = 0.0
    @AppStorage(SettingsKeys.chatFrequencyPenalty) private var frequencyPenalty = 0.0
    @AppStorage(SettingsKeys.chatDryMultiplier) private var dryMultiplier = 0.0
    @AppStorage(SettingsKeys.chatDryBase) private var dryBase = 1.75
    @AppStorage(SettingsKeys.chatDryAllowedLength) private var dryAllowedLength = 2
    @AppStorage(SettingsKeys.chatDryPenaltyLastN) private var dryPenaltyLastN = 0
    @AppStorage(SettingsKeys.chatSamplers) private var samplers = ""
    @AppStorage(SettingsKeys.chatStopSequences) private var stopSequences = ""
    @AppStorage(SettingsKeys.chatBackendSampling) private var backendSampling = false
    @AppStorage(SettingsKeys.chatCustomJSON) private var customJSON = ""
    @AppStorage(SettingsKeys.chatAgenticMaxTurns) private var agenticMaxTurns = ChatDefaults.agenticMaxTurns
    @AppStorage(SettingsKeys.chatCompactionTrigger) private var compactionTrigger = ChatDefaults.compactionTrigger
    @AppStorage(SettingsKeys.chatCompactionKeepTailFraction) private var compactionKeepTailFraction = ChatDefaults.compactionKeepTailFraction
    @AppStorage(SettingsKeys.chatResponseMarginTokens) private var responseMarginTokens = ChatDefaults.responseMarginTokens
    @AppStorage(SettingsKeys.chatCompactionSummaryMaxTokens) private var compactionSummaryMaxTokens = ChatDefaults.compactionSummaryMaxTokens
    @AppStorage(SettingsKeys.chatCompactionSummarizeTemp) private var compactionSummarizeTemp = ChatDefaults.compactionSummarizeTemp
    @AppStorage(SettingsKeys.chatCompactionMinTailMessages) private var compactionMinTailMessages = ChatDefaults.compactionMinTailMessages
    @AppStorage(SettingsKeys.chatRecallMaxResults) private var recallMaxResults = ChatDefaults.recallMaxResults
    @AppStorage(SettingsKeys.chatRecallMaxCharacters) private var recallMaxCharacters = ChatDefaults.recallMaxCharacters
    @AppStorage(SettingsKeys.chatToolResultMaxTokens) private var toolResultMaxTokens = ChatDefaults.toolResultMaxTokens
    @AppStorage(SettingsKeys.chatToolResultMinTokens) private var toolResultMinTokens = ChatDefaults.toolResultMinTokens
    @AppStorage(SettingsKeys.jsSandboxDefaultTimeoutMS) private var jsSandboxDefaultTimeoutMS = JavaScriptSandboxService.defaultTimeoutMS
    @AppStorage(SettingsKeys.jsSandboxMaxTimeoutMS) private var jsSandboxMaxTimeoutMS = JavaScriptSandboxService.maximumTimeoutMS
    @AppStorage(SettingsKeys.jsSandboxMaxOutputCharacters) private var jsSandboxMaxOutputCharacters = JavaScriptSandboxService.maximumOutputCharacters
    @AppStorage(SettingsKeys.memoryArchiveHookQueueLimit) private var archiveHookQueueLimit = MemoryArchiveHook.declaredQueueLimit
    @AppStorage(SettingsKeys.memoryArchiveHookTimeout) private var archiveHookTimeout = MemoryArchiveHook.declaredAttemptTimeout
    @AppStorage(SettingsKeys.chatPasteLongTextLength) private var pasteLongTextLength = 2500
    @AppStorage(SettingsKeys.chatMaxImageMegapixels) private var maxImageMegapixels = 1.0
    @AppStorage(SettingsKeys.chatPDFAsImages) private var pdfAsImages = false
    @AppStorage(SettingsKeys.chatFontScale) private var chatFontScale = 1.0
    @State private var confirmDeleteAll = false
    @State private var promptExpanded = true
    @State private var samplingExpanded = true
    @State private var penaltiesExpanded = false
    @State private var dynamicExpanded = false
    @State private var dryExpanded = false
    @State private var agentsExpanded = false
    @State private var customExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if destination == .general {
            SettingsRowGroup {
                SettingsRow(icon: "arrow.down.right.and.arrow.up.left",
                            title: "Auto-compact long conversations",
                            help: "When the conversation nears the context limit, older messages are summarized automatically so it can keep answering without losing the thread.") {
                    SettingsToggle(isOn: $autoCompact)
                }
                parameterSlider("Compaction trigger", value: $compactionTrigger, range: 0.1...0.95,
                                help: "Auto-compact once this fraction of the context window is in use. Lower compacts earlier; raise it to summarize less often.")
                parameterSlider("Compaction keep-tail", value: $compactionKeepTailFraction, range: 0.05...0.5,
                                help: "Fraction of the window auto-compaction must leave un-summarized, so recent turns stay verbatim; the rest becomes the running summary.")
                integerStepper("Response margin (tokens)", value: $responseMarginTokens, range: 0...4096, step: 64,
                               help: "Headroom kept between the prompt and the context window when capping a response. A larger margin leaves room for engine overhead and long tool turns.")
                integerStepper("Summary budget (tokens)", value: $compactionSummaryMaxTokens, range: 128...8192, step: 128,
                               help: "Response budget of the summarize call that condenses old turns; the compaction prompt reserves the same room, so the two always agree.")
                parameterSlider("Summarize temperature", value: $compactionSummarizeTemp, range: 0...1,
                                help: "Sampling temperature of the summarizer that condenses old turns. Low keeps summaries factual and close to the transcript.")
                integerStepper("Keep last N messages", value: $compactionMinTailMessages, range: 1...50,
                               help: "Auto-compaction never summarizes away this many newest messages, so the recent exchange always stays verbatim.")
                SettingsRow(icon: "text.cursor",
                            title: "Smooth typing animation",
                            help: "Animates the text appearing token by token. Turn it off if you prefer text to appear at once or notice flicker.") {
                    SettingsToggle(isOn: $smoothTyping)
                }
                SettingsRow(icon: "textformat.size",
                            title: "Chat text size",
                            help: "Size of the messages and the input field, leaving the rest of the interface alone. Also ⌘+ and ⌘− from the chat, and ⌘0 to go back to 100%.") {
                    HStack(spacing: 12) {
                        Slider(value: $chatFontScale, in: ChatFont.range, step: ChatFont.step)
                            .frame(width: 180)
                        Text("\(Int((chatFontScale * 100).rounded()))%")
                            .font(.system(.body, design: .monospaced))
                            .frame(width: 56, alignment: .trailing)
                    }
                    .frame(width: Self.controlColumn, alignment: .trailing)
                }
                SettingsRow(icon: "clock.arrow.circlepath",
                            title: "History",
                            help: "This cannot be undone. Export first from the menu next to the chat search box if you want a copy.") {
                    Button(role: .destructive) { confirmDeleteAll = true } label: {
                        Label("Delete all…", systemImage: "trash")
                    }
                    .glassButton()
                    .tint(.red)
                }
            }
            }

            if destination == .general {
                ChatSettingsGroup(title: "Global system prompt") {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Permanent instructions for the model…",
                              text: $systemPrompt, axis: .vertical)
                        .font(.system(.body, design: .monospaced))
                        .lineLimit(5...10)
                        .textFieldStyle(.plain)
                        .padding(8)
                        .workspaceFieldSurface()
                    Text("Used when neither the conversation nor its project has its own prompt.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            }

            if destination == .sampling {
                ChatSettingsGroup(title: "Sampling") {
                VStack(alignment: .leading, spacing: 12) {
                    parameterSlider("Top P", value: $topP, range: 0...1,
                                    help: "Nucleus sampling: only the most likely tokens whose probabilities sum to P are considered. 1.0 disables it; lower trims the unlikely tail.")
                    parameterSlider("Min P", value: $minP, range: 0...1,
                                    help: "Drops tokens whose probability is below this fraction of the top token's. A steadier alternative to Top P.")
                    parameterSlider("Typical P", value: $typicalP, range: 0...1,
                                    help: "Typical sampling: keeps tokens with information near the average, trimming the too-predictable and too-rare. 1.0 disables it.")
                    integerStepper("Top K", value: $topK, range: 0...200,
                                   help: "Limits the choice to the K most likely tokens at each step. 0 disables it.")
                    numberField("Seed", value: $seed,
                                help: "Random seed. -1 picks a new one each time; set a number for reproducible answers with the same parameters.")
                    SettingsRow(icon: "list.number",
                                title: "Sampler order",
                                help: "Order the samplers are applied in, separated by ';'. Leave empty for the engine's default order.") {
                        DeferredSettingsTextField("", text: $samplers,
                                                  prompt: "top_k;typ_p;top_p;min_p;temperature",
                                                  width: Self.controlColumn)
                    }
                    SettingsRow(icon: "octagon.stop",
                                title: "Stop sequences",
                                help: "Texts that end the reply when they appear, comma- or newline-separated. Empty = none. Sent as 'stop' (OpenAI/engine) and 'stop_sequences' (Anthropic).") {
                        DeferredSettingsTextField("", text: $stopSequences,
                                                  prompt: "\"###\", \"User:\", \"END\"",
                                                  width: Self.controlColumn)
                    }
                    SettingsRow(icon: "cpu",
                                title: "Backend sampling",
                                help: "Runs sampling on the GPU instead of the CPU. Can be faster, but not every sampler (XTC, DRY) is supported on the backend.") {
                        SettingsToggle(isOn: $backendSampling)
                    }
                }
            }
            }

            if destination == .sampling {
                ChatSettingsGroup(title: "Penalties") {
                VStack(alignment: .leading, spacing: 12) {
                    parameterSlider("Repeat", value: $repeatPenalty, range: 0.5...2,
                                    help: "Penalizes repeating tokens already used. 1.0 disables it; above that reduces repetition, too high hurts coherence.")
                    parameterSlider("Presence", value: $presencePenalty, range: -2...2,
                                    help: "Penalizes a token for having appeared at all, regardless of count. Positive encourages new topics; negative repeats them.")
                    parameterSlider("Frequency", value: $frequencyPenalty, range: -2...2,
                                    help: "Penalizes a token in proportion to how many times it already appeared. Positive reduces filler; negative favors it.")
                    integerStepper("Repeat window",
                                   value: $repeatLastN, range: 0...4096, step: 16,
                                   help: "How many recent tokens the repetition penalties look at. 0 disables it.")
                }
            }
            }

            if destination == .sampling {
                ChatSettingsGroup(title: "Dynamic temperature and XTC") {
                VStack(alignment: .leading, spacing: 12) {
                    parameterSlider("Dynamic range", value: $dynatempRange, range: 0...2,
                                    help: "Dynamic temperature: varies temperature per token by the model's certainty. 0 keeps it fixed.")
                    parameterSlider("Dynamic exponent", value: $dynatempExponent, range: 0.1...4,
                                    help: "Dynamic temperature curve: higher values focus the change on the most uncertain steps.")
                    parameterSlider("XTC probability", value: $xtcProbability, range: 0...1,
                                    help: "Chance of applying XTC at each step, which removes high-probability tokens for more creative output. 0 disables it.")
                    parameterSlider("XTC threshold", value: $xtcThreshold, range: 0...1,
                                    help: "Minimum probability threshold for XTC to consider removing a token. Only active when XTC probability > 0.")
                }
            }
            }

            if destination == .sampling {
                ChatSettingsGroup(title: "DRY") {
                VStack(alignment: .leading, spacing: 12) {
                    parameterSlider("Multiplier", value: $dryMultiplier, range: 0...2,
                                    help: "Strength of the DRY penalty, which breaks repetition of whole sequences. 0 disables it.")
                    parameterSlider("Base", value: $dryBase, range: 1...3,
                                    help: "Base of the DRY penalty's exponential growth with the length of the repeated sequence.")
                    integerStepper("Allowed length",
                                   value: $dryAllowedLength, range: 0...32,
                                   help: "Length of repeated sequence tolerated before DRY starts penalizing.")
                    integerStepper("Window", value: $dryPenaltyLastN,
                                   range: 0...32768, step: 64,
                                   help: "How many recent tokens DRY scans. 0 disables it.")
                }
            }
            }

            if destination == .agents {
                // Mission Merlin slice 5 (AMENDMENT 3): the engine toggle,
                // first row of the Agents tab so it frames the tool rows
                // below it. Default classic — flipping the default is an
                // operator-approved moment after the eval gate passes.
                ChatSettingsGroup(title: "Agent engine") {
                    SettingsRow(icon: "wand.and.stars",
                                title: "Agent engine",
                                help: "Merlin is the new small-model agent kernel; Classic is the legacy loop. With Merlin, use \"Run as Merlin task\" from the chat's context menu to launch a task with the composer text.") {
                        Picker("", selection: $agentEngineRaw) {
                            Text("Merlin").tag(MerlinAgentEngine.merlin.rawValue)
                            Text("Classic").tag(MerlinAgentEngine.classic.rawValue)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: Self.controlColumn)
                        .labelsHidden()
                    }
                    Text("Merlin is the new small-model agent kernel; Classic is the legacy loop.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                }
            }

            if destination == .agents {
                ChatSettingsGroup(title: "Tools") {
                VStack(alignment: .leading, spacing: 12) {
                    SettingsRow(icon: "hammer",
                                title: "Local agent tools",
                                help: "Lets the model read or edit files and run commands via tools. Every sensitive operation asks for permission.") {
                        SettingsToggle(isOn: $agentToolsEnabled)
                    }
                    if agentToolsEnabled {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Tools can modify files or run commands; every sensitive operation requests permission.",
                                  systemImage: "exclamationmark.shield.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Revoke persistent permissions",
                                   systemImage: "lock.rotation", action: ChatToolsService.revokeAllPermissions)
                                .glassButton()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        SettingsRow(icon: "shippingbox",
                                    title: "Isolate tools in",
                                    help: "Runs the tools off your Mac, in a container or over SSH, so they cannot touch your files. Formats: docker:image, podman:image, docker-container:id, ssh:target. Empty runs them right here.") {
                            DeferredSettingsTextField("", text: $toolsRuntime,
                                                      prompt: "docker:alpine", width: 220)
                        }
                        if !toolsRuntime.isEmpty {
                            if let problem = ToolSupport.toolsRuntimeProblem(toolsRuntime) {
                                Label(problem,
                                      systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                    .fixedSize(horizontal: false, vertical: true)
                            } else {
                                Label("Isolation program found.",
                                      systemImage: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            }
                        }
                    }
                        SettingsRow(icon: "arrow.triangle.branch",
                                    title: "Tool-call grammar",
                                    help: "Auto: the model's template decides — the grammar envelope binds only for models without native tool-call syntax. On: force the envelope for models that need the discipline. Off: trust the model's native channel.") {
                            Picker("", selection: $toolGrammarMode) {
                                Text("Auto").tag("auto")
                                Text("On").tag("on")
                                Text("Off").tag("off")
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 200)
                        }
                    integerStepper("Tool result ceiling (characters)", value: $toolResultMaxTokens, range: 2_000...100_000, step: 1_000,
                                   help: "Most of a tool result that may re-enter the model's context. Giant outputs are truncated to this with a marker telling the model more existed.")
                    integerStepper("Tool result floor (characters)", value: $toolResultMinTokens, range: 0...20_000, step: 500,
                                   help: "Minimum room a tool result keeps even when the context window is nearly full, so the model still sees what its tool call returned.")
                    SettingsRow(icon: "curlybraces",
                                title: "JavaScript sandbox for agents",
                                help: "Adds a tool that runs JavaScript in a sandbox for calculations or data transforms.") {
                        SettingsToggle(isOn: $jsSandboxEnabled)
                    }
                    if jsSandboxEnabled {
                        integerStepper("Sandbox default timeout (ms)", value: $jsSandboxDefaultTimeoutMS, range: 1_000...60_000, step: 1_000,
                                       help: "Timeout used when the model does not pass one to the JavaScript sandbox tool.")
                        integerStepper("Sandbox max timeout (ms)", value: $jsSandboxMaxTimeoutMS, range: 5_000...300_000, step: 5_000,
                                       help: "Largest timeout the JavaScript sandbox accepts; larger requests are clamped to this.")
                        integerStepper("Sandbox output cap (characters)", value: $jsSandboxMaxOutputCharacters, range: 1_000...100_000, step: 1_000,
                                       help: "Console output captured from the sandbox is truncated to this length.")
                    }
                    integerStepper("Maximum agent turns",
                                   value: $agenticMaxTurns, range: 1...100,
                                   help: "Maximum tool→response rounds the agent chains in one turn before stopping.")
                    if !blockedToolModels.isEmpty {
                        SettingsRow(icon: "hammer.slash",
                                    title: "Models without tools",
                                    help: "Models that wrote a call in the wrong shape, so the engine stopped the answer and they stopped receiving tools. Remove one to offer them again.") {
                            EmptyView()
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(blockedToolModels, id: \.self) { model in
                                HStack(spacing: 8) {
                                    Text((model as NSString).lastPathComponent)
                                        .font(.callout)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .help(model)
                                    Spacer(minLength: 8)
                                    Button {
                                        ToolSupport.unblock(model)
                                        blockedToolModels = ToolSupport.blockedModels
                                    } label: {
                                        Image(systemName: "arrow.uturn.backward")
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Offer tools to it again")
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .onAppear {
                    blockedToolModels = ToolSupport.blockedModels
                }
            }

            if destination == .agents {
                ChatSettingsGroup(title: "Memory") {
                    SettingsRow(icon: "brain.head.profile",
                                title: "Conversation memory",
                                help: "Gives the model three tools to manage its own context: list the conversation, archive what is finished and recall it when it matters again. Turn it off if you use an external memory server and the model confuses the two.") {
                        SettingsToggle(isOn: $memoryToolsEnabled)
                    }
                    if memoryToolsEnabled {
                        SettingsRow(icon: "paperplane",
                                    title: "Send archived turns to",
                                    help: "Every time the model archives turns they are posted to this address as JSON, so an external index can keep them. Empty turns it off. Deliveries are stored on disk and retried, so a receiver that is down loses nothing and does not hold up the chat.") {
                            DeferredSettingsTextField("", text: $archiveHookURL,
                                                      prompt: "https://127.0.0.1:8000/hook", width: 220)
                                .autocorrectionDisabled()
                        }
                        SettingsRow(icon: "key",
                                    title: "Receiver token (optional)",
                                    help: "Sent as Authorization: Bearer with each delivery, for receivers that ask for one.") {
                            DeferredSettingsTextField("", text: Binding(
                                get: { MemoryArchiveHook.receiverToken() ?? "" },
                                set: { MemoryArchiveHook.setReceiverToken($0) }), width: 220)
                                .autocorrectionDisabled()
                        }
                        integerStepper("Recall max results", value: $recallMaxResults, range: 1...50,
                                       help: "Most archived turns one memory_recall call returns when the model asks for more.")
                        integerStepper("Recall max characters", value: $recallMaxCharacters, range: 500...50_000, step: 500,
                                       help: "Character budget of one memory_recall reply; past this, the oldest hits are left out.")
                        integerStepper("Archive queue limit", value: $archiveHookQueueLimit, range: 10...10_000, step: 10,
                                       help: "Pending deliveries kept on disk for the archive hook; past this, the oldest are dropped so a down receiver cannot fill the disk.")
                        parameterSlider("Archive delivery timeout (s)", value: $archiveHookTimeout, range: 1...60,
                                        help: "Seconds one delivery attempt to the archive receiver may take before it counts as failed and is retried.")
                    }
                }
            }

            if destination == .general {
                ChatSettingsGroup(title: "Attachments") {
                    integerStepper("Paste text to file",
                                   value: $pasteLongTextLength, range: 0...100_000, step: 500,
                                   zeroLabel: "Off",
                                   help: "If you paste text longer than this (in characters), it becomes an attachment instead of filling the input box. 0 disables it.")
                    LabeledContent("Maximum image size (MP)") {
                        HStack(spacing: 8) {
                            DeferredNumberField("1", value: $maxImageMegapixels, width: 90)
                                .onChange(of: maxImageMegapixels) { _, value in
                                    let clamped = min(4, max(0.25, value))
                                    if clamped != value { maxImageMegapixels = clamped }
                                }
                            InfoTip(text: "Downsizes attached images to this megapixel maximum before sending, to save vision tokens (0.25–4).")
                        }
                    }
                    SettingsRow(icon: "doc.richtext",
                                title: "PDF as images for vision models",
                                help: "Sends each PDF page as an image to the vision model instead of extracting its text. Useful for scanned or diagram-heavy PDFs.") {
                        SettingsToggle(isOn: $pdfAsImages)
                    }
                }
            }
            }

            if destination == .advanced {
                ChatSettingsGroup(title: "Custom request") {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("JSON object that overrides parameters…",
                              text: $customJSON, axis: .vertical)
                        .font(.system(.body, design: .monospaced))
                        .lineLimit(5...10)
                        .textFieldStyle(.plain)
                        .padding(8)
                        .workspaceFieldSurface()
                    if customJSONInvalid {
                        Label("Invalid JSON: it must be an object {…}. Turns are not sent until it is fixed.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    } else {
                        Text("Valid JSON overrides the parameters above for each request.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            }

            if destination == .advanced {
                Button("Reset advanced chat settings",
                       systemImage: "arrow.counterclockwise", action: reset)
                    .buttonStyle(GlassPillButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .confirmationDialog(
            "Delete all conversations?",
            isPresented: $confirmDeleteAll, titleVisibility: .visible
        ) {
            Button("Delete all", role: .destructive) {
                // the chat window owns the store and can be closed while this one stays open
                if let store = ChatStore.live { store.deleteAll() } else { ChatStore.eraseStoredConversations() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This cannot be undone. Your projects and their prompts are kept.")
        }
    }

    private var customJSONInvalid: Bool {
        // The same strict rule the engine-bound merge enforces
        // (ChatStore.mergedCustomSampling) — one rule, two enforcement points.
        ChatSamplingSettings.customJSONIssue(customJSON) != nil
    }


    /// Every row ends its control in the same column, so sliders, steppers and
    /// fields do not each stop at a different place.
    private static let controlColumn: CGFloat = 250

    private func parameterSlider(_ title: String, icon: String = "dial.medium",
                                 value: Binding<Double>,
                                 range: ClosedRange<Double>, help: String) -> some View {
        SettingsRow(icon: icon, title: title, help: help) {
            HStack(spacing: 12) {
                Slider(value: value, in: range).frame(width: 180)
                Text(value.wrappedValue, format: .number.precision(.fractionLength(2)))
                    .font(.system(.body, design: .monospaced))
                    .frame(width: 56, alignment: .trailing)
            }
            .frame(width: Self.controlColumn, alignment: .trailing)
        }
    }

    private func integerStepper(_ title: String, icon: String = "number",
                                value: Binding<Int>, range: ClosedRange<Int>,
                                step: Int = 1, zeroLabel: String? = nil, help: String) -> some View {
        SettingsRow(icon: icon, title: title, help: help) {
            HStack(spacing: 10) {
                Text(value.wrappedValue == 0 ? (zeroLabel ?? "0") : value.wrappedValue.formatted())
                    .font(.system(.body, design: .monospaced))
                    .frame(width: 56, alignment: .trailing)
                Stepper(title, value: value, in: range, step: step)
                    .labelsHidden()
                    .controlSize(.regular)   // rows shrink their controls; steppers need the room
                    .fixedSize()
            }
            .frame(width: Self.controlColumn, alignment: .trailing)
        }
    }

    private func numberField(_ title: String, icon: String = "number",
                             value: Binding<Int>, help: String) -> some View {
        SettingsRow(icon: icon, title: title, help: help) {
            DeferredNumberField(title, value: value, width: 100)
                .frame(width: Self.controlColumn, alignment: .trailing)
        }
    }

    private func reset() {
        topP = 0.95; minP = 0.05; topK = 40; repeatPenalty = 1; repeatLastN = 64; seed = -1
        dynatempRange = 0; dynatempExponent = 1; xtcProbability = 0; xtcThreshold = 0.1
        typicalP = 1; presencePenalty = 0; frequencyPenalty = 0; dryMultiplier = 0
        dryBase = 1.75; dryAllowedLength = 2; dryPenaltyLastN = 0; samplers = ""
        stopSequences = ""
        backendSampling = false; customJSON = ""; agenticMaxTurns = ChatDefaults.agenticMaxTurns; pasteLongTextLength = 2500
        compactionTrigger = ChatDefaults.compactionTrigger
        compactionKeepTailFraction = ChatDefaults.compactionKeepTailFraction
        responseMarginTokens = ChatDefaults.responseMarginTokens
        compactionSummaryMaxTokens = ChatDefaults.compactionSummaryMaxTokens
        compactionSummarizeTemp = ChatDefaults.compactionSummarizeTemp
        compactionMinTailMessages = ChatDefaults.compactionMinTailMessages
        recallMaxResults = ChatDefaults.recallMaxResults
        recallMaxCharacters = ChatDefaults.recallMaxCharacters
        toolResultMaxTokens = ChatDefaults.toolResultMaxTokens
        toolResultMinTokens = ChatDefaults.toolResultMinTokens
        jsSandboxDefaultTimeoutMS = JavaScriptSandboxService.defaultTimeoutMS
        jsSandboxMaxTimeoutMS = JavaScriptSandboxService.maximumTimeoutMS
        jsSandboxMaxOutputCharacters = JavaScriptSandboxService.maximumOutputCharacters
        archiveHookQueueLimit = MemoryArchiveHook.declaredQueueLimit
        archiveHookTimeout = MemoryArchiveHook.declaredAttemptTimeout
        maxImageMegapixels = 1; pdfAsImages = false
        autoCompact = true; smoothTyping = true; agentToolsEnabled = false; jsSandboxEnabled = false
        toolGrammarMode = "auto"
        memoryToolsEnabled = true; toolsRuntime = ""
        archiveHookURL = ""; MemoryArchiveHook.setReceiverToken("")
    }
}
