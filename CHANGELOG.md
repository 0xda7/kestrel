# Changelog

All notable changes to Kestrel are documented here.
Format based on [Keep a Changelog](https://keepachangelog.com/).

## [0.93.15] - 2026-12-07

Restored native Kestrel agent tools (`--jinja` / `--tools all`), eliminated MiniCPM5 `<think>` repetition loops, fixed Intel iGPU / Apple Silicon / Gemma mixed-KV crashes and Intel Metal corruption, and authenticated live `/props` polling.

### Fixed

- **Restored native agent tools and `--jinja` on the primary server (`ServerSettings`, `ChatStore+Streaming`)**:
  prevented a saved `embeddings` UserDefaults toggle from stripping `--jinja`, `--tools all`, and `--ui-mcp-proxy` on the primary chat port (`8080`), and made engine `/tools` discovery non-fatal so built-in Swift tools (`get_datetime`, `web_search`, `web_fetch`, JS sandbox, memory, MCP) never abort chat sends.
- **Stopped MiniCPM5 / reasoning-model `<think>` repetition loops (`ChatStore`, `ChatStore+Streaming`)**:
  applied a gentle DRY repetition floor (`dry_multiplier=0.8`, `dry_base=1.75`, `dry_allowed_length=3`, `dry_penalty_last_n=256`) on local thinking turns when user DRY is disabled (`0`), and clamped `thinking_budget_tokens` below `max_tokens` so visible answers always have budget to complete cleanly.
- **Fixed Intel iGPU, Apple Silicon, and Gemma mixed-KV crashes and Intel Metal corruption (`patches/llama/0108-metal-fa-threadgroup-and-mixed-kv.patch`, `ServerSettings`, `GGUFMetadata`)**:
  matched Intel integrated GPUs by `props.desc` instead of `props.name` in `ggml-metal` to prevent `GGML_ASSERT(K == V)` `SIGABRT` crashes, downgraded `turbo*` KV / equalized mixed KV pairs on Apple Silicon, non-AMD, integrated, and Gemma softcap models, and forced CPU offload (`-ngl 0`) when an Intel integrated GPU is pinned to avoid Intel Metal activation corruption.
- **Authenticated `/props` live context sync and retired legacy keys (`Server`, `KestrelApp`)**:
  passed the active Bearer key to engine `/props` polling (fixing startup `unauthorized: Invalid API Key` warnings and restoring live `n_ctx` reporting) and cleared legacy `chatAgentEngine` UserDefaults keys unconditionally on upgrade.

## [0.93.14] - 2026-12-06

Native Kestrel agent tool hardening, built-in `web_search` and `web_fetch` tools, thinking-only stream retention, and CI DMG smoke verification + CycloneDX SBOM (also shipping the `0.93.11`–`0.93.13` `lfm3vl`, `draft-mtp`, Merlin removal, and `minicpm5_moe` milestones in GitHub Releases).

### Added

- **Built-in `web_search` and `web_fetch` agent tools (`ChatWebTools`, `ChatToolsService`, `ChatStore+Tools`, `ToolCallPresentation`)**:
  zero-dependency native Swift web search and SSRF-hardened page fetcher with HTML-to-Markdown extraction, DNS + redirect IP validation blocking localhost/private/link-local networks, binary content-type rejection, and a 20-calls/minute session rate limit.
- **CI release pre-flight, DMG smoke test, and CycloneDX SBOM (`.github/workflows/build.yml`, `scripts/release.sh`)**:
  added pre-build `CHANGELOG.md` tag verification, post-package read-only DMG mount + `codesign` + `lipo` + `llama-server` smoke checks, CycloneDX 1.5 `sbom.cdx.json` generation, and atomic patch-series + unit-test gates in `scripts/release.sh`.

### Fixed

- **Shell tool process-group timeout and macOS `PATH` (`patches/llama/0107-tools-subproc-hardening.patch`, `VideoRuntimeAvailability`)**:
  spawned tool subprocesses in their own process group (`POSIX_SPAWN_SETPGROUP` / `setpgid`) and killed `-pid` on timeout so background grandchildren never keep stdout pipes open past deadline; prioritized `/opt/homebrew/bin` and `/usr/local/bin` ahead of `/usr/bin` on macOS.
- **Thinking-only stream retention and upgrade hygiene (`ChatStore+Streaming`, `ChatMessageViews`, `Support`)**:
  preserved `<think>...</think>` bubbles when a reasoning model finishes with empty visible `content` (auto-expanding the reasoning bubble once finished while keeping empty-body turns out of future prompt histories), and swept legacy `chatAgentEngine` UserDefaults keys on launch.

## [0.93.13] - 2026-12-06

Removed the parallel Merlin side-agent in favor of Kestrel's single native Chat Agent, and added MiniCPM5-MoE (`minicpm5_moe`) engine support.

### Added

- **MiniCPM5-MoE (`minicpm5_moe`) engine support (`patches/llama/0106-minicpm5-moe.patch`)**:
  added `LLM_ARCH_MINICPM5_MOE` (`src/models/minicpm5-moe.cpp`), leading dense blocks, grouped/shared experts, attention gating, and native XML tool-call template recognition (`EngineToolTemplate`).

### Removed

- **Merlin side-agent & eval harness (`Sources/Merlin*`, `MerlinChatService`)**:
  removed 15,073 lines of duplicate side-agent scaffolding so every improvement lands directly in Kestrel's single native Chat Agent.

## [0.93.12] - 2026-12-06

Speculative decoding stability fix (`draft-mtp`) and model-agnostic GGUF metadata handling.

### Fixed

- **`draft-mtp` cold-stash `SIGSEGV` (`patches/llama/0006-common-and-spec.patch`)**:
  fixed speculative decoding crash on cold stash initialization.

## [0.93.11] - 2026-12-06

LFM3-VL vision projector support in the vendored inference engine.

### Added

- **`lfm3vl` vision projector (`patches/llama/0105-lfm3vl.patch`)**:
  added multimodal vision projection support for `lfm3vl` (`Liquid-Fusion-VL`) models.

## [0.93.10] - 2026-12-04

Qwen4 (`qwen4exp`) engine + Merlin support, PLE-aware MoE VRAM planning, and 8 GB GPU stability guards.

### Added

- **Qwen4 (`qwen4exp`) engine support (`patches/llama/0104-qwen4.patch`)**:
  added `qwen4` pre-tokenizer (`ignore_merges = true`), fused GGUF tensor loading (`attn_qkv_gate`, `ssm_beta_alpha`, `hc_attn_down_inject`, `hc_ffn_down_inject`), BF16-safe `ple_conv1d` (`ggml_im2col` + `ggml_mul_mat`), 40-layer `LLM_TYPE_35B_A3B` sizing and dense FFN fallback, plus Qwen4 compact `<think></think>`, `<|im_start|>tool\n` delimiter, and `reasoning_effort == "off"` parser handling (`14 of 14` patches apply cleanly).
- **Qwen4 Merlin profile and sidecar filtering (`ProfileStore`, `GGUFFile`)**:
  registered the `qwen4` / `qwen-4` family with `.nativeTools` and `sparkReasoningFloor` (`768`), and added `GGUFFile.isSidecar` to exclude standalone `strata-ple` embedding tables from runnable model pickers.

### Fixed

- **QSA indexer KV cache with TurboQuant (`llama-memory-hybrid-idx.cpp`)**:
  pinned K-only QSA indexer caches to `Q8_0` when TurboQuant KV is active and passed the same type for K/V so `-ctk q8_0 -ctv turbo4` no longer trips MLA TurboQuant key-type errors.
- **PLE-aware MoE VRAM estimator and exact GGUF quant sizes (`GGUFMetadata`, `Hardware`, `ServerSettings+Capabilities`)**:
  completed exact `ggml` quant element sizes (`IQ*`, `TQ*`, `Q4_1`, `Q5_1`, `Q8_1`, `Q8_K`), tracked `lazyEmbeddingBytes` (`per_layer_token_embd.*`) and `totalExpertBytes`, read real `block_count`, and excluded lazy mmap tables from GPU/expert sizing (lifting Qwen4-35B-A3B on 8 GB GPUs from full-CPU `ncmoe=49` to `ncmoe=28`).
- **Looped-model 8 GB GPU watchdog guard (`ServerSettings`, `ServerSettings+Capabilities`)**:
  added `modelIsLooped` (`inkling2-loop`) and capped default batching (`--ubatch-size 256 --batch-size 512`) on ≤8 GB GPUs when `ubatch == 0` to prevent `kIOAccelCommandBufferCallbackErrorTimeout`.

## [0.93.8] - 2026-12-03

English-only UI, diagnostics, and agent runtime strings.

### Changed

- **English-only UI, diagnostics, and agent advisories (`ChatStore+Persistence`, `Server`, `Models`, `Updates`, `Audio`, `Benchmark`, `ImageGen`, `VideoGen`)**:
  replaced all remaining bilingual `"ES / EN"` strings (including the agent turn-budget pause notice) and Spanish defaults (`audioTargetLanguage`, OCR `recognitionLanguages`, relative dates) with English-only messages, while keeping legacy pause-card filtering and `SettingsKeys.clearStaleLanguage` upgrade hygiene.

### Removed

- **`Localizer` and dual-language scaffolding**:
  removed `Sources/App/Localization.swift`, `loc.t`, `loc.half`, `loc.isSpanish`, `detailES` fields, and Spanish/English tuple wrappers across `Sources/`, `Tests/`, and `scripts/`.

## [0.93.7] - 2026-12-03

LFM3 (`lfm3`) engine support and native tool-calling profile.

### Added

- **LFM3 engine support (`patches/llama/0103-lfm3.patch`)**:
  added `LLM_ARCH_LFM3` (`src/models/lfm3.cpp` plus arch/model registry hooks,
  hybrid-ISWA sliding-window + SWA RoPE base, shortconv partial rollback, per-layer
  attn gates, sandwich post-norms, and Metal norm-fusion residual order) onto
  Kestrel's vendored `llama.cpp` engine (`13 of 13` patches clean).
- **LFM3 Merlin profile (`ProfileStore`)**:
  added `lfm3` detection and `.nativeTools` + `sparkReasoningFloor` profile for
  `<think>` reasoning and Qwen3-Coder XML tool-calling templates.

## [0.93.6] - 2026-12-03

Inkling 2 (`inkling2` / `inkling2_loop`) engine support, tool-calling compatibility, and automatic capability cache invalidation.

### Added

- **Inkling 2 & Inkling 2 Mini engine support (`patches/llama/0102-inkling2-loop.patch`)**:
  backported `inkling2` and `inkling2_loop` architectures (including looped core layers,
  relative-position attention bias, SiTU MoE gating, and Inkling PEG chat/tool parser)
  onto Kestrel's vendored `llama.cpp`, plus `tojson(sort_keys=true)`, CPU row-strided
  `SCALE` support, looped shared-weight op-offload guards, and F32 accumulator precision
  (`GGML_PREC_F32`) for externally scaled Inkling MoE experts.
- **Inkling native tool template detection (`EngineToolTemplate`)**:
  recognized `<|message_user|>` + `<|content_image|>` templates in `speaksNativeToolCalls`
  so native tool calls bypass the fallback JSON envelope wrapper.

### Fixed

- **Engine binary architecture cache invalidation (`ServerSettings+Capabilities`)**:
  keyed `unsupportedArchModels` entries by the `llama-server` binary's size and
  modification timestamp so rebuilding or updating Kestrel clears stale unknown-architecture
  refusals automatically.

## [0.93.5] - 2026-12-02

Merlin activation/usability fixes, clear folder-gating UX in Chat Tools, and Qwopus3.5/local tool-call hardening.

### Fixed

- **Merlin composer controls & activation (`ChatTab`, `MerlinChatService`, `ChatNative`)**:
  hoisted a single shared `MerlinChatService` into the main chat environment so
  the composer bar, context menu, and workspace controls share live run state;
  replaced the titlebar-overlapping top-right pill with a dedicated composer bar
  where clicking **Run Merlin Task** (or pressing `⌘↩`) runs immediately, gives an
  explicit hint + focus when the composer or server isn't ready, auto-creates a
  conversation when none is active, resolves router-mode model selections, and
  exposes a **Workspace** Finder reveal shortcut (`lastWorkspacePath`).
- **Chat Tools folder-requirement UX (`ChatNative`)**:
  added a clear warning banner with a one-click **Pick folder…** button inside the
  Chat Tools popover and labeled `usesCwd` tools as **Needs folder** whenever no
  working directory is attached, preventing file/shell tools from appearing active
  while being stripped at send time.
- **Qwopus3.5 & Merlin engine parity (`ProfileStore`, `LlamaServerActor`)**:
  mapped `qwopus` to `qwen3.5` with `sparkReasoningFloor` (`768`) headroom, and
  set `parallel_tool_calls: false` on local `LlamaServerActor` `.nativeTools`
  requests.
- **Context overflow pre-check (`ChatStore+Streaming`)**:
  check `estimate + margin >= window` instead of `estimate + maxTokens + margin > window`
  so `clampedResponseTokens` shrinks `max_tokens` to fit instead of falsely
  rejecting short prompts (`842 checks, 0 failures`).

## [0.93.4] - 2026-12-02

Tool-calling stability and Nemotron coding-agent fixes for sustained multi-turn tool execution.

### Fixed

- **Tool-call streaming watchdog starvation (`ChatStore+Streaming`, `StreamBuffer`)**:
  streaming `delta["tool_calls"]` chunks now mark generation active (`hasToolCall`),
  update `tFirst`/token timing, and refresh `lastStreamActivity` so multi-step tool
  calls lasting past 30 s never trip the stall watchdog mid-JSON.
- **Runaway parallel tool bursts (`ChatStore+Streaming`)**:
  pass `parallel_tool_calls: false` on local tool-enabled `llama-server` requests
  so `qwen3-coder`/Nemotron, LFM, and Gemma 4 grammars enforce one tool call per turn.
- **Malformed/truncated `tool_calls` JSON replay (`ChatToolsService.wireSafeArgumentsJSON`, `LlamaServerActor`)**:
  canonicalize or wrap unparseable historical `function.arguments` before sending
  conversation history back to `llama-server`, preventing permanent HTTP 500
  `Failed to parse tool call arguments as JSON` failures, and surface clearer
  model-actionable JSON errors in `ChatStore+Tools` / `describeServerError`.
- **Nemotron Merlin profile (`MerlinProfileStore`)**:
  detect `nemotron` explicitly as `.nativeTools` with `sparkReasoningFloor` (`768`)
  reasoning headroom (`840 checks, 0 failures`).

## [0.93.3] - 2026-12-02

Security hardening patch eliminating OpenSSL CLI argument taint and passphrase exposure in the LAN TLS proxy.

### Security

- **Local TLS proxy certificate generation (`LocalTLSProxy`)**:
  replaced dynamic OpenSSL command-line arguments and `-passout pass:...` with
  a private `0700` working directory (`openssl.cnf` with strictly validated DNS
  SANs), compile-time static `/usr/bin/openssl` argument arrays, and `stdin` pipe
  passphrase delivery (`CWE-078` / `CWE-214`), resolving CodeQL alert `#2`;
  added SAN sanitization and metacharacter passphrase regression tests in
  `LocalTLSProxyTests` (`837 checks, 0 failures`).

## [0.93.2] - 2026-12-02

Updated application branding, README showcase imagery, security hardening for Unicode truncation, and CodeQL/CI stability fixes.

### Security & Reliability

- **UTF-8 / `String` length conflation fix (`ChatStore.utf8Prefix`, `ChatNative`)**:
  replaced UTF-8-byte-derived `String.prefix(_:)` truncation in `compactionPrompt`
  with grapheme-safe `ChatStore.utf8Prefix(_:maxBytes:)` so multi-scalar clusters
  (`👍🏿`, ZWJ sequences) never split or exceed token/byte budgets; updated composer
  caret placement to `NSRange(text.endIndex..<text.endIndex, in: text)` and added
  regression coverage in `CompactionWindowTests` (`835 checks, 0 failures`).
- **CodeQL & CI runner reliability (`codeql.yml`, `BoundedTeardownTests`)**:
  pinned CodeQL to `macos-26` with `swift build -j 2 --target KestrelCore` to
  prevent extractor memory contention hangs, and widened CI VM jitter tolerance
  in `BoundedTeardownTests.testSigtermImmuneChildIsSigkilledAtTheCap`.

### Changed

- **Kestrel AI Engine icon, Liquid Glass glyph, Web UI & installer branding**:
  updated `AppIcon.icns`, `AppIcon.icon/` (`icon.json` + `glyph.png`), tracked
  `Assets/kestrel-icon-1024.png`, `Assets/kestrel-icon.svg`, `Assets/kestrel-logo.svg`,
  and `Assets/kestrel-logo.png`, refreshed `README.md` hero & screenshots, removed
  stale `apple-splash-*.png` files from `Assets/web-ui/`, replaced upstream inline
  SVG/favicon assets via `scripts/rebrand-webui.sh`, and aligned DMG installer
  accents in `scripts/dmg-background.swift`.

## [0.93.1] - 2026-12-02

Automatic interrupted-download recovery and bounded transfer queue.

### Fixed

- **Interrupted download recovery & concurrency queue (`ModelStore`, `DownloadItem`,
  `ModelsTab`, `Components`)**: `ModelStore` now scans `~/models`, `~/models/imagen`,
  and `~/models/whisper` on launch for interrupted `.download` partial files,
  resolves their recorded HuggingFace / Whisper / VAD URLs newest-first, surfaces
  every partial in the Downloads section with `Resume all`, `Pause all`, and
  partial-cleanup `Cancel` controls, and caps concurrent active downloads at `2`
  so queued models complete cleanly instead of saturating bandwidth.

## [0.93.0] - 2026-12-02

Security hardening, CI supply-chain tightening, and architecture documentation release.

### Security

- **MCP subprocess environment isolation & frame bounds (`MCPStdioTransport`)**:
  replaced full host-environment inheritance with a minimal allowlist merged
  with per-server overrides, capped buffered stdout frames at `4 MiB` (`CWE-770`),
  and scrubbed logged stderr through `SecretRedactor`.
- **Release updater integrity & origin pinning (`UpdateChecker`)**:
  added strict exact-filename + 64-hex SHA-256 validation (`validatedSHA256Checksum`)
  and restricted GitHub asset/release URLs to `https://` on `github.com`,
  `api.github.com`, and `*.githubusercontent.com` (`CWE-345`).
- **LAN TLS proxy resource cap (`LocalTLSProxy`)**:
  bounded concurrent proxy sessions (`defaultMaxConcurrentConnections = 64`)
  via atomic admission gating (`CWE-400`).
- **CI token least privilege & 40-char engine pinning**:
  scoped `.github/workflows/build.yml` to `contents: read` with `write` only
  on `release`, and pinned full validated 40-character upstream SHAs in
  `.github/workflows/bump-engines.yml`.

### Changed & Added

- Enabled Swift 6 `StrictConcurrency` on the `Kestrel` executable target in
  `Package.swift` and eliminated remaining compiler warnings in `Support.swift`
  and `ChatToolsService.swift`.
- Added `SecurityHardeningModernizationTests` (6 regression checks), living
  `ROADMAP.md`, updated `SECURITY.md`, and Architecture Decision Records in
  `docs/adr/`.

## [0.92.1] - 2026-12-02

Prompt-prefill watchdog and GPU auto-fit calibration hotfix.

### Fixed

- **Prefill stall watchdog regression (`ChatStore+Streaming.noteStreamActivity`)**:
  `prompt_progress` SSE ticks emitted while waiting for the first generated
  token no longer flip `sawFirstToken` to `true`, keeping the full 180 s
  prefill budget instead of collapsing to the 30 s inter-token timeout and
  stopping `llama-server` mid-prompt.
- **GPU auto-fit calibration (`ServerSettings.solveSafeNgl`, `effectiveNgl`)**:
  uses actual runtime Metal compute overhead (`0.5 GiB` scaled by `ubatch`)
  and reserves `reserveGB` before permitting full offload only when
  `strictPrivateVRAM` is active (eGPU or "VRAM-resident weights"), preserving
  full `-ngl 99` GPU offload for models that fit cleanly in 8 GiB VRAM (such
  as Gemma 4 12B Q4_K_M) while continuing to guard oversized dense models.

## [0.92.0] - 2026-12-02

Durable reliability, memory-safety, sandboxing, and UX hardening release.

### Fixed

- **VRAM Safe-Fit GPU offload guardrail (`ServerSettings.solveSafeNgl`, `effectiveNgl`)**:
  automatically bounds `-ngl` when full offload (`ngl >= 99`) on a dense model
  (or un-offloaded MoE) plus KV cache, compute buffers, projector, and VRAM
  reserve would exceed discrete GPU memory, preventing GPU/WindowServer resets
  and surfacing `(auto-fit from ...)` in the server startup banner.
- **Mixed quote-state JSON repair (`ChatToolsService.relaxedParse`)**: tracked
  opening `"` vs `'` string delimiters separately so apostrophes inside
  double-quoted arguments (e.g., `"don't"`) pass through uncorrupted while
  single-quoted JSON objects still normalize safely.
- **Preemptive mid-flight cancellation & fail-closed sandboxing in Merlin
  (`MerlinShell`, `MerlinKernel`, `LlamaServerActor`, `MerlinChatService`)**:
  clicking Stop now cancels both the turn gate and the detached kernel `Task`,
  aborting active `URLSession` requests and terminating running shell process
  groups immediately (`SIGTERM` -> `SIGKILL`); `MerlinShell.Configuration` adds
  opt-in `requireOSConfinement` to refuse uncontained execution when macOS
  seatbelt is unavailable.
- **Settings completeness & dead-code cleanup (`SettingsKeys`, `ChatNative`,
  `ToolRegistry`, `README.md`)**: registered `chatAgentEngine` in
  `SettingsKeys` and `resettableOptionKeys`, removed the disabled `if false`
  UI block in `ChatNative`, updated stale `MerlinJS` comments, and aligned
  `README.md` with the shipped Merlin + LocalTLSProxy architecture.

## [0.91.2] - 2026-12-02

Comprehensive fix for Chat and Agentic tool-calling across Gemma 4, Gemma 3,
Qwen, Llama 3, Mistral, and Merlin.

### Fixed

- **Native tool-calling grammar collision (`EngineToolTemplate.speaksNativeToolCalls`)**:
  expanded native template recognition beyond LFM2 to Gemma 4 (`<|tool_call>call:`),
  Qwen3-Coder/3.5, Ministral/Mistral, GPT-OSS/Harmony, DeepSeek V3.2/V4, Kimi K2/K3,
  Ling 3.0, Cohere2, MiniMax-M3, MiniCPM5, Muse, Functionary, GigaChatV3, Llama 3
  (`<|python_tag|>`), and dedicated `tool_use` templates so `ToolTurnEnvelope` no
  longer overrides `llama.cpp`'s specialized parsers or forces ordinary chat turns
  into tool calls.
- **Non-tool template chat & tool discipline (`ChatToolsService`, `ChatStore+Streaming`)**:
  templates without native tool roles (e.g., Gemma 3) now default to unconstrained
  prose + `<tool_call>` rescue rather than silent JSON-envelope lock-in, inject
  explicit tool instructions only after tool filtering, strip raw `<tool_call>`
  markup from rescued chat bubbles, gate `usesCwd` filesystem tools off when no
  working folder is selected (eliminating accidental `/` root scans), and gate
  conversation memory tools cleanly.
- **Model-specific thinking switch & streaming cleanup (`EngineToolTemplate`, `ChatStore+Streaming`)**:
  only append Qwen3's `\n/no_think` switch to templates that recognize it (instead
  of polluting Gemma 3 / Gemma 4 prompts), only send thinking kwargs to templates
  with reasoning support, and split `<|channel>thought...<channel|>` during live
  streaming flushes.
- **Turn-budget continuation crash (`ChatStore+Persistence`, `ChatStore+Tools`)**:
  skip UI-only `"Misión en pausa..."` notices in `requestHistory` and append a
  user continuation cue when resuming so `common_sampler_init` never sees a bare
  trailing assistant prefill.
- **Merlin profiles, wire normalization, verifier, and UI (`ProfileStore`, `LlamaServerActor`, `MerlinVerifier`, `MerlinChatService`, `ChatNative`)**:
  added `gemma-4`, `gemma-3`, `qwen3`, `llama-3`, and `mistral` profiles; omitted
  `response_format` on `.rescue`; added wire normalization for non-native templates;
  disabled thinking in `LlamaVerifierClient` so reasoning models do not exhaust
  their 256-token verifier budget before emitting `YES`/`NO`; and synced live
  composer draft state to the Merlin pill (`Run Merlin Task`).

## [0.91.1] - 2026-11-30

Hotfix release resolving HTTP 400 Jinja template crashes on models without native
`tool_calls` / `"tool"` role support (such as Gemma 3) after executing a tool call
or sending consecutive same-role turns.

### Fixed

- **Non-tool Jinja template crash on tool follow-up turns (`common/chat.cpp`, `EngineToolTemplate`, `ChatStore+Streaming`)**:
  added `patches/llama/0101-chat-template-non-tool-role-alternation.patch` and
  app-side GGUF template inspection (`EngineToolTemplate.activeModelSupportsToolRole`)
  so models without native `tool_calls` or `role == "tool"` template branches (e.g.,
  Gemma 3's strict alternating template) receive tool call requests as structured
  `<tool_call>` assistant text, tool outputs as labeled `user` turns, and
  guaranteed `user`/`assistant` alternation across both plain strings and
  multimodal `content` arrays (`testNonToolTemplateHistoryFoldsToolCallsAndEnforcesAlternation`,
  `testEngineToolTemplateDetectsGemma3AsNonToolRoleAndQwenAsToolRole`).
- **Expanded server error message excerpt**: `ChatStore.describeServerError` now
  surfaces up to 600 characters (up from 300) so template diagnostics are not
  truncated mid-word (`Error: Ji`).

## [0.91.0] - 2026-11-30

Architectural modernization, RDNA Metal correctness, security hardening, and
Merlin agentic runtime upgrades across the engine, macOS app, and headless CLI.

### Added

- **Encrypted LAN TLS 1.2+ proxy (`LocalTLSProxy`)**: when Local Network Discovery
  or LAN serving is armed, Kestrel fronts loopback `llama-server` with an
  `NWListener` TLS terminating reverse proxy backed by a persistent `0600`
  RSA-2048 PKCS#12 identity so Bearer credentials and prompts never traverse the
  LAN in cleartext (`KES-01`, `LocalTLSProxyTests`).
- **Built-in `get_datetime` chat tool**: provides zero-prompt access to local and
  requested IANA timezone timestamps, weekday, and UTC offset on both local and
  remote routes (`ChatToolsService.builtinDatetimeTool`,
  `ChatAndContextModernizationTests`).
- **Remote OpenAI & Anthropic support for Merlin (`RouteMerlinActor`)**:
  configured `InferenceRoute` profiles can now power both agent tool execution
  and M5 completion verification without requiring a local `llama-server`.
- **End-to-end live `merlin` CLI (`Sources/MerlinMain/main.swift`)**: adds
  `--port`, `--server-url`, `--model`, `--api-key`, `--api-key-file`,
  `--verify-cmd`, and `--json` flags alongside existing offline plumbing mode.
- **Visible Merlin Agent composer pill (`MerlinChatContextModifier`)**: surfaces
  a glass capsule control in chat when the Merlin agent engine is selected,
  allowing direct single-click `"Run Draft"` and `"Stop"` control alongside the
  context menu.
- **Merlin extensibility & governance (`MerlinToolRegistry`, `MerlinVerifier`)**:
  added `MerlinAutonomyLevel` (`l0AskMutating` / `l1WorkspaceAuto` /
  `l2FullAuto`) with operator `approvalHandler`, `registerExternalTool` and
  `registerChatTools` MCP bridging, `requireNonEmptyArtifacts`, and
  `verificationCommand` mechanical gating.
- **Apple Silicon `arm64` release pipeline & conditional signing**: extended
  `.github/workflows/build.yml`, `make-app.sh`, `scripts/make-dmg.sh`, and
  `AppUpdateFeed.matchesDMGAsset` to build/distribute `-arm64.dmg` assets
  alongside `x86_64` / `-noavx2`, with conditional Developer ID signing and
  notarization when signing secrets are configured.

### Changed

- **Monolith decomposition**: extracted `Sources/Servers/ServerSettings.swift` and
  `Sources/Servers/ServerSettings+Capabilities.swift` out of `Server.swift`
  (3,135 → 1,016 lines), and extracted `ChatModels.swift`, `ChatStreamState.swift`,
  `ChatStore.swift`, `ChatStore+Streaming.swift`, `ChatStore+Tools.swift`,
  `ChatStore+Persistence.swift`, and `PromptEditorSheet.swift` out of
  `ChatNative.swift` (5,998 → 3,130 lines) while preserving all source-scanned
  safety invariants.
- **Memoized `ServerSettings.resolvedCtx`**: added an `OSAllocatedUnfairLock`-backed
  5-second bounded cache (`max 64` entries) so SwiftUI renders do not repeatedly
  stat GGUF weights or re-run the VRAM context solver.
- **Adaptive token-per-character calibration**: `ChatStore` now refines an EMA
  chars-per-token ratio (`1.5...6.0`) from actual server `prompt_tokens`
  telemetry for pre-send overflow checks and auto-compaction sizing.
- **Event-driven `MerlinChatService`**: replaced the 100ms ledger disk-polling
  loop with an immediate `MerlinKernel.Configuration.onEvent` wakeup stream.

### Fixed

- **C7 — AMD RDNA `TIMESTEP_EMBEDDING` corruption**: eliminated `-O3` Metal
  signed-modulo miscompilation and fast-math trig drift in
  `kernel_timestep_embedding_f32` across both `llama.cpp`
  (`patches/llama/0099-metal-timestep-embedding-rdna.patch`) and
  `stable-diffusion.cpp` (`patches/image/0057-image-metal-timestep-embedding-rdna.patch`),
  restoring 1-ULP accuracy on AMD Radeon Pro 5500M (`test-backend-ops` 100%
  green).
- **C8 — `llama-bench` Flash Attention on AMD**: defaulted `KESTREL_FA_AMD=1` on
  Metal when not opted out (`patches/llama/0100-bench-amd-fa-default.patch`) so
  `llama-bench -fa 1` exercises Flash Attention instead of hanging/falling back.
- **C9 — Blank Web UI without query-string key**: allowed verified regular static
  asset `GET`/`HEAD` requests under `params.public_path` while enforcing
  canonical root containment and blocking API/tools/control routes without Bearer
  auth (`patches/llama/0098-server-public-webui-assets.patch`).
- **Missing Bearer auth in local Merlin runs**: plumbed localhost engine API
  keys into `LlamaServerActor`, `LlamaVerifierClient`, and `MerlinChatService`.
- **`ServerSettings.ubatchOverflow` mixed-KV math**: fixed VRAM overflow warning
  to compute mean `kvScale(k:v:)` over `effectiveCacheTypes` rather than `K`
  alone.
- **`ServerSupervisor.killPortListener` teardown**: escalated `SIGTERM` to
  `SIGKILL` after 5s and bumped `waitForPortFree` timeout to 30s.
- **Host plist leak & CI/build scripts**: switched `MerlinChecks4` to a fixed
  suite name (`com.kestrel.tests.merlin-checks4-engine`), disabled prebuilt
  SvelteKit 3 UI download in `scripts/build-engines.sh` (`-DLLAMA_USE_PREBUILT_UI=OFF`),
  fixed `.github/workflows/build.yml` `kernels/` cache check and `codeql.yml`
  targets, and resolved dead `Stop Merlin task` UI menu branch.

### Removed

- Removed uncompiled/orphaned `Sources/Surgical/` and `SurgicalChecks` remnants
  and stray tracked workspace/temp files.

### Security

- **Process-group `SIGKILL` isolation for `MerlinJS`**: replaced the
  non-preemptible in-process `Thread { JSContext() }` sandbox with an isolated
  `jsc` subprocess with scrubbed shell globals and immediate process-group
  termination on timeout (`testJSEvalInfiniteLoopPreemptedWithoutThreadLeak`).
- **Per-file `fs_write` cap**: enforced a 10 MiB UTF-8 write limit in
  `MerlinToolRegistry`.

## [0.90.1] - 2026-11-16 — product-takeover wave 1

Reliability and release-truth fixes from the 2026-11-16 takeover audit
(`product-takeover/`), validated on a Radeon Pro 5500M test box. All 865
checks green.

### Fixed

- **Tagged builds can no longer ship mislabeled** (the v0.90.0 regression):
  `AppInfo.version` now reads the bundle's `CFBundleShortVersionString`
  (stamped from VERSION at build time) instead of a hand-editable constant,
  and the release scripts hard-fail if the stamp ever misses.
- **CI version gate**: tag builds assert tag == bundle == source before
  publishing.
- **Distribution policy — unsigned ad-hoc builds, by operator decision**: the
  Developer-ID signing + notarization pipeline presumed an Apple Developer ID
  that has never existed and hard-failed every tag build. It is removed. Release
  integrity is the published SHA-256 checksums; the ad-hoc signature keeps the
  bundle loadable and lets the updater verify update-to-update consistency; the
  README documents the one-time "Open Anyway" first-open step. In-app self-updates
  carry no browser quarantine (KES-09) and install without warnings.
  `make-app.sh` still fails on engine-less CI/release bundles.
- **Agent turns survive a grammar the engine cannot compile**: the failure
  that killed a live turn ("Failed to initialize samplers") now retries once
  without the envelope grammar, falling through to the text-side tool-call
  rescue. Five regression checks added (`ToolGrammarRetryTests`).
- **No more engine crash-loops on unsupported models** (six LFM3 restarts in
  six minutes on the test box): a (model, engine) pair whose GGUF
  architecture the engine refused is remembered and declined up front with a
  bilingual message; switching or updating the engine clears the refusal.
- **The repo slug lives in one constant**: update feed, release notes, issue
  and sponsor URLs all derive from `AppInfo.repositorySlug`, so moving
  publishing to the org cannot orphan the updater.
- README's first-launch note now states the real signing status (including
  the v0.90.0 slip) instead of a claim the pipeline did not honor.
- Hygiene: CITATION.cff is release-stamped again (it rode ~30 releases
  stale); make-dmg.sh never ejects an unrelated user volume; test.sh warns
  fresh clones about engine-dependent checks; release artifacts cannot be
  committed.

## [0.90.0] — 2026-11-16 — Merlin agent kernel

Merlin replaces the legacy chat agent loop as Kestrel's agent runtime. It is built
for the models Kestrel actually runs — ≤9B local GGUFs — by making the runtime supply
what those models lack (memory, format discipline, verification, stopping judgment)
instead of asking the model to improvise them. Ships behind the new Agent engine
toggle, default Classic; the legacy loop is untouched. The formal eval gate
(14-task suite, machinery-on vs machinery-off) is running; the default flips only
when it passes.

### Added

- **Merlin, the replacement agent runtime for ≤9B local models** — nine systems
  (M0–M8) that make the runtime supply what small models lack: task spine,
  grammar-constrained actor, token-efficient ledger state, structured memory,
  guardian post-conditions, adversarial completion verifier, stop authority,
  per-tool-class retry budgets, and per-model-family profiles. Batched tool calls
  (up to 4 per model completion) keep wall-clock inside eval budgets; a run only
  ends as completed through the explicit `task_done` contract, and that claim is
  checked before it is trusted.
- **Per-family tool-call rungs, measured not guessed.** Spark-X2.5, LFM2.5,
  DeepSeek-R1, and Qwen3.5 ride native `tools[]`; GLM-4 rides the json_schema
  envelope (its native channel fails and hallucinated results are flagged);
  unprofiled models start on the rescue ladder and auto-promote after three clean
  parses. DeepSeek-R1 gets a 3000-token think floor; a configuration below any
  floor refuses loudly instead of starving a thinking model into inaction.
- **The workspace sandbox.** Every run gets its own directory — the app keeps
  them under Application Support/Kestrel/MerlinWorkspaces/, the CLI under
  ~/.kestrel/merlin/workspaces/ — with `..` traversal refused, canonicalized
  path re-checks that defeat symlink laundering, one-task locks, and ten tools
  (`fs_read/fs_write/fs_list/fs_grep/shell_run/js_eval/todo_write/todo_read/
  note_add/task_done`) that can only see inside it.
- **The `merlin` CLI** (`--task`, `--workspace`, `--max-turns`) runs the kernel
  headless; the live-model path currently runs through the eval harness.
- **The `merlin-eval` harness and the frozen 14-task suite** (merlin-eval-v1,
  5 axes, five mechanical assertion kinds, no LLM judge). Machinery-on and
  machinery-off baselines share weights, server, seeds, and scoring; a wall
  guard records harness timeouts as harness events, not model scores. The suite
  gate — 14/14 on at least two bench models — is still open.
- **Merlin in the app, behind the Agent engine toggle.** Chat Settings → Agents
  now selects Merlin or Classic (default stays Classic until the eval gate
  passes); right-click → "Run as Merlin task" runs the composer draft against
  the active engine, live progress folds into one fence block, and the outcome
  card states status, turns, and the completion summary.
- **The transcript feedback seam.** The kernel hands each executed batch's
  outcomes back to transcript-keeping actors before the next completion —
  without it, probes showed the model blind to its own history, re-issuing the
  identical failing call every turn.

### Known issues

- `js_eval` cannot preempt a running script; the watchdog is observational only,
  so a non-terminating script blocks the run.
- Stop/cancel takes effect at the next turn boundary — mid-flight completions
  and tool executions are not interrupted.
- The bundled llama-server wedged (accept-then-silence, zero tokens) under
  sustained multi-turn traffic during the smoke run, hitting both machinery
  modes equally; the suite needs a quiet-box re-run before any verdict.
- The reduced smoke gate on Spark-X2.5-1.7B proved the pipeline (T01 passed in
  both modes) but is not a machinery verdict; the 14×2 × 3-model matrix remains
  open, and media tools stay out of Merlin until after the core gate.

## [0.89.17] — 2026-10-23

Guardian wave 2 — nothing the operator owns is ever destroyed by a failed write:

- **A failed secret-store write never destroys the only surviving copy.**
- **Save-panel exports are atomic** — a failed write never destroys the
  operator's existing file.
- **MCP hardening:** fail-safe server-list persistence; env secrets leave
  plaintext defaults and are excluded from exports.
- **Updates:** the checksums matcher becomes a pinned pure seam — the KES-09
  guard leaves the confusable-closure limbo.
- **Chat:** the rejected-payload hot-spin is stopped, and the archive queue is
  put under owner-only custody.
- **Checks:** AppSupport joins the isolation seam — no check can prune the
  operator's live logs or lockfile.

## [0.89.16] — 2026-10-23

Guardian wave 1 — security and honesty fixes:

- **The engine key is mandatory on every launch — keyless `POST /tools` is
  closed** (H-1).
- **Remote MCP credential traffic requires https/wss**; loopback is exempt.
- **Failures stop silently losing data:** transcription and Markdown-export
  failures surface; secrets-dir chmod failures and dead log channels surface
  instead of staying silent.
- **The check suite is fully isolated:** derived tool templates join the
  isolation seam, and no check reads, rewrites, or deletes the operator's
  live Application Support.
- An import can no longer silently repoint the memory-archive hook (M-1).
- **The tool channel is real again** for native tool-call templates — the C1
  envelope stands down — and `toolGrammarMode` (Auto / On / Off) becomes a
  per-model operator choice.

## [0.89.13] — 2026-10-23

The store-isolation release; the surgical-mvp merge (native tool path, audit
hardening) and the Laya/latch removals reach the operator's Mac.

### Removed

- **Laya integration removed per operator decision.** The `laya_decide` agent
  tool, the Decisions UI (decision cards, question sets, run store), the
  seeded "Laya Decisions" server card, the `layaDecideEnabled` toggle, and
  the Laya architecture docs are gone from the app. The bundled engine still
  serves llama-server's `/v1/systemone` endpoint for any decision-model GGUF,
  but the app no longer surfaces it anywhere.
- **Latch removed end-to-end per operator decision.** LatchDelegateService,
  LatchBridge, MetaPromptService, latch chat mode, the delegate tool, the
  sidecar/sandbox-home machinery, and their settings keys and toggles.
  Conversations decode without `assistantMode`, so history stays readable and
  native assistant answers.

### Fixed

- **The check suite never touches the operator's live chat store** — the
  "importado" pollution closes.
- **Silent catches surfaced across the app:** chat store layers, imports,
  summarize, tool-path and stream handling, the sidecar store, engine-adjacent
  server paths, secret reads and file hashes, audio transcription, subtitles,
  video, benchmarks, images, model shard scans, and surgical dictation parse
  failures. A failure now says what failed instead of reading as "nothing
  happened".
- **Launch truth everywhere:** window display, slot decisions, and triage (C5);
  quit-path teardown is bounded doctrine (C6/W2-4); the secret masker fails
  closed (C4); the DMG app-swap never leaves the machine with no app (C3);
  update app-swap restore and relaunch failures are surfaced instead of
  quitting silently.

### Changed

- **Settings became a real registry:** a full key-to-Kind registry for every
  numeric/Bool reader; the A2 completeness law (every key resettable or
  documented-excluded); legacy declarations retire behind green migrations;
  and constants the engine ran on secretly — compaction trigger, keep-tail,
  response margin, cache-reuse window, per-engine tool caps, ubatch 512 —
  become visible settings.
- **Grammar-constrained tool calls** ship via a per-request json_schema
  envelope.
- Engine: launch sweeps persist, and the sleep family becomes bounded
  poll-with-cap (T4-3 H4+H5).

## [0.89.12] — 2026-10-14

- Fix: pass the operator-stored gateway key to the embedded agent again —
  the harness refuses to boot without it (0.89.10 over-scrubbed it, killing
  every agent turn: no tools, no answers, empty context bar). Isolation and
  hidden-login removal unchanged; 415/415 checks.

## [0.89.11] — 2026-10-14

> **Removed in 0.89.13** per operator decision — the `laya_decide` tool,
> the Decisions UI, and the "Laya Decisions" card no longer exist in the app.
> The engine's `/v1/systemone` endpoint described below still serves any
> decision-model GGUF. History preserved as shipped.

- **Laya is a native agent capability.** The chat agent gets a built-in
  `laya_decide` tool: hand it any document (path or inline text) and it
  returns a Laya decision card — typed choices with per-option confidence
  bars, yes/no with probability, anchored scores — at ~33 ms per question.
  Question sets: the seeded "Medical Triage" set, your own sets stored in
  the app's laya-questions folder, or ad-hoc questions JSON. Every failure
  states exactly what to do (e.g. the engine card must be started by hand).
- The engine integration uses llama-server's /v1/systemone endpoint on the
  "Laya Decisions" card; nothing starts in the background, ever.

## [0.89.10] — 2026-10-14

- **Fix: the embeddings toggle can no longer silence the chat server.**
  `--embeddings` dedicates the whole engine process to embeddings — every
  chat request then fails with "context does not support logits
  computation" (the 2026-10-14 all-night outage where no model answered)
  and the load warmup can abort the engine. The flag is now ignored on the
  primary chat server and only applies to a dedicated second server.
- **Fix: gemma models no longer abort the engine at load.** Gemma attention
  falls through to the generic Metal flash-attention kernel, which requires
  K and V to share a cache type; a mixed pair (observed: q8_0/q4_0) hit the
  GGML_ASSERT twice on 2026-10-14. Mixed K/V for gemma is now equalized on
  the smaller type at launch.
- **English only.** Spanish UI support removed by operator directive: the
  language picker is gone and every label resolves to English.
- **The embedded chat agent runs in its own home.** Its sessions and
  history lived under the user's real ZCode data — chat history showed up
  inside the ZCode app and the agent read that app's settings. It now runs
  with an isolated home under Kestrel's Application Support.
- **No hidden provider login.** The embedded z.ai/gateway bootstrap
  (builtin provider config + baked-in key) is removed. Providers are
  exclusively what you configure in Settings → Providers, each carrying its
  own key; the local engine stays the default.

## [0.89.9] — 2026-10-14

- **Fix: a failed turn can no longer poison the conversation.** Strict chat
  templates (medical finetunes and many small models ship the "roles must
  alternate" Jinja) rejected any history with consecutive user messages —
  exactly what a failed/empty assistant turn leaves behind, so one error
  made every later message fail with 400. The request seam now merges
  consecutive user turns; the contract check pins the merged form.

## [0.89.8] — 2026-10-14

> **Removed in 0.89.13** per operator decision — the seeded "Laya Decisions"
> server card no longer exists in the app. History preserved as shipped.

- **Laya served from Kestrel, not from hidden processes.** A one-time
  "Laya Decisions" server card is seeded on the Servers tab (port 8098,
  ctx 2048, never auto-started, deletable — deletion sticks). Start and
  stop it yourself; the app spawns nothing in the background.
- Companion  CLI no longer self-spawns an engine: it points at the
  app-managed server and says exactly what to start if it is down.

## [0.89.7] — 2026-10-14

- **Fix: the latch agent now boots from Kestrel chat.** The harness needs
  two facts the Latch desktop app provides and a GUI child never saw: the
  bundled provider config path and the gateway key. Kestrel now passes both
  (with a stored-key override via the local secret store). Root-caused by
  instrumented reproduction — the harness answered AGENT-OK with the facts
  supplied, and 409/409 checks stay green.

## [0.89.6] — 2026-10-14

- **Engine upgraded to current llama.cpp** under Kestrel's full patch series (re-based 7/7 clean, byte-identical round-trip verified). Brings the ModernBERT decision architecture: **Laya loads and answers typed questions** (`/v1/systemone`), plus three weeks of upstream fixes. Old engine remains beside the new one as a backup file.
- **Pi removed entirely; Latch is the sole agent.** Chat turns stream through latch live; "Agent (latch + tools)" is a one-click toggle with working directory and budget shown. No pi code, settings, or sidecar writes remain; the app never touches `~/.pi`.
- Empty latch turns surface as failures with diagnostics — never a blank reply.

## [0.89.5] - 2026-10-13

### Changed

- **The repository no longer references the pre-rename product identity.** The internal rebrand mission records (which documented the port from the legacy product) are removed; historical changelog entries name engine flags by their current `KESTREL_` names; mission journals, the due-diligence doc and the reference instrumentation patch use neutral wording. Verified: zero occurrences anywhere in the tree; the 92-patch series is byte-untouched; all 350 checks pass. The engine version banner is stamped from the VERSION file at engine-build time, so this release's bundled engines self-report 0.89.5.

## [0.89.4] - 2026-10-12

### Changed

- **Engine: the llama.cpp pin advances `cdc06426e` → `ed319febb`, through the graph-capture wall** (five commits upstream, build b11174). Four Metal patches are re-authored (`0002`, `0039`, `0063`, `0085`) — each wall was context drift around upstream's `n_nodes` early-return and the `capture_compute == 0` argument change, not semantic conflict. Full gate: all 92 patches apply with the build's own plain `git apply`; `llama-server` builds 100%; the round trip (fresh worktree at the pin + series) diffs byte-identical against the built tree; a temp-0 smoke answers coherently through the new binary; and the bench gate ran as a thermally-clean interleaved A/B — pin 55.9 vs frontier 55.7 t/s tg128 on the Radeon Pro 5500M (parity; the first, alarming readings were taken on a heat-soaked machine immediately after full builds and are excluded as measurement artifacts — "never bench right after a build on this machine" is now recorded in `patches/README.md`). Advisory triage for the range: no published llama.cpp advisories exist since the previous pin's coverage (all 13 predate both commits). The next wall — `5a75f14c0`'s FA per-dtype library split breaking patch `0001` — is the `kernels/` layout port proper, mapped in the mission's `engines-frontier/EVIDENCE.md`.
- Xcode 26.5 support: local Metal metallib assembly works on this machine for the first time (relevant to the kernels/ port).

## [0.89.3] - 2026-10-12

### Added

- **`kestrel-checks`: the test suite now runs on bare Command Line Tools.** A zero-dependency check harness (350 checks, 26 suites) replaces the XCTest target as an executable target — `swift run kestrel-checks` — so the suite runs locally without a 15 GB Xcode install and in CI with one command. It caught a real bug on its first CI run.

### Changed

- **Security wave B — tool consent, import gates, updater fail-closed, and the remaining secret moves (KES-05..10).** "Always allow" for agent tools is session-scoped now — restarting the app clears every grant, `exec_shell_command` is never eligible (the permission card shows per-call confirmation only), and the permanent grants persisted by older versions are swept on first use. Importing settings that would change what gets spawned (engine/latch/pi binaries, MCP server commands, extra engine arguments) shows exactly what will run and requires explicit approval before applying. Imported transcripts no longer adopt a stored tool working directory (KES-07). The updater fails closed: a release that publishes no checksums, or a checksum entry that can't be verified, aborts the install; the mounted app must carry a valid code signature matching the running app's team; and the quarantine attribute is no longer stripped from the installed copy. The memory-archive receiver token moved from plaintext UserDefaults into the local secret store (0700/0600), migrating once and deleting the legacy copy; the `secrets/` directory is created with explicit 0700 permissions. Advisory triage at each vendor bump is recorded in `patches/README.md`.

- **The test suite runs anywhere, and the package is fully Swift 6.** The 26-suite XCTest target is now `kestrel-checks`, a zero-dependency check harness (`Tests/Checks`): XCTest names and signatures preserved at every call site, typed registrations so a missing check is a compile error, a per-check 120 s watchdog, skips with reasons, exit codes CI understands — and `swift run kestrel-checks` needs no Xcode at all. First local run on this machine: **350 checks, 0 failures** (two fixture-gated integration tests skip with instructions). To make the module importable, the app compiles as the `KestrelCore` library behind a two-line `Kestrel` launcher (packaging unchanged: the executable keeps its name and path), CI and `scripts/test.sh` run the harness, and release builds select `--product Kestrel` so shipping artifacts carry no testing instrumentation. With Xcode 26.5 installed, the long-staged Swift 6 v6 language-mode flip was arbitrated and landed: the IRGen SmallVector crash that blocked it on 6.3.3.1/26.0 is gone — the whole package builds in v6 mode, the suite is green under it, and the release product builds clean.

- **Kestrel owns latch's provider configuration** (`~/.latch/v2/provider_config.json`), closing the last multi-owner config surface the way 0.89.2 did for pi. The file is generated from Settings → Providers at launch, on every route or key change, and alongside every engine start: the local engine is always present as `kestrel-local` and is the default — delegation stays on this machine unless an active remote route says otherwise, where before the tool description had to warn that "Kestrel does not route or constrain" where latch runs. A hand-authored config is imported once into real settings (loopback endpoints are recognized as the engine and never become duplicate routes; keys land in the local secret store), then the marker file records ownership. The delegate's tool description now states the actual routing truth, including the one residual case: a hand-replaced file applies as-is.

- Agent tool registration is schema-gated with a dynamic tool budget and a delegate view.

### Fixed

- **Security wave A — the 2026-10-10 assessment's two Highs and the key-exposure mediums are closed (KES-01..04).** A server bound to the local network now refuses to start without an API key — any non-loopback bind, not just the previous agent-tools case — because plaintext HTTP leaves the key as the only gate between the LAN and this machine's engine. "Export diagnostics" no longer leaks `--api-key` into the shareable report: the builder is extracted and reuses the startup banner's redaction, with regression tests asserting the key never appears. The engine key left child-process argv (`ps`-visible for the server's whole lifetime): the bundled engine reads it from the 0600 local secret store through `--api-key-file`. Bonjour no longer broadcasts `auth: none` to the LAN. The Settings copy now states the plaintext-HTTP risk, the key requirement (warning upgraded from "recommended" to "required"), and where the key actually lives. Diagnosis and plan for the full upgrade: `UPGRADE_REPORT.md` and `.agents/missions/2026-10-12-enterprise-upgrade/`.

- **The context trap is extinct: "Auto" context is real, and a request that cannot fit is refused before it is sent.** `contextAutomatic` was display-only — selecting "Auto" silently aliased 16384 while the Dashboard read "selected by the app" (the documented root cause of the "models not working" reports: a 128k window on an 8 GB card spills the KV cache out of VRAM and drops generation ~20×). Auto now computes the largest window whose weights + KV cache still fit, with the same halving solver router mode uses, keeps the configured value as its ceiling instead of rewriting it, and shows the computed number in the Dashboard, the startup banner (`ctx=… (auto)`) and the memory estimate. The chat meter, the auto-compaction threshold and the "may slow generation" heuristic all read the window the engine actually launched with. And the engine's `send_error` class (a request bigger than the window answered with nothing — reproduced live at 70,871 tokens against a 65,536 window) dies before the wire: the assembled request is estimated with the same per-message token estimator compaction trusts, and an over-window send stops with a bilingual notice naming the ways out (summarize, archive, new chat, raise the window) instead of a blank bubble.

- **Markdown: `NSNotFound` capture-group ranges crashed `Range` conversion.** The new check harness flushed it out on its first CI run; group ranges are now guarded before conversion.

- **Agent tools retry only on transient errors.** A malformed or empty tool step no longer triggers blind rapid retries (the empty-answer storms), and the conversation rolls up per-turn token usage.

### Security (independent audit waves, KES-01…11)

- LAN mode now **requires** the API key (was: plaintext HTTP, optional key); diagnostics export no longer includes the engine argv (which carried `--api-key`); the web UI advertises its auth state; agent-tool "always allow" consent is bounded per-tool with a revoke surface; archive-hook and update paths fail closed; imports are gated.

## [0.89.2] - 2026-10-12

### Fixed

- **The chat's assistant selection works again, and Kestrel owns pi's provider configuration.** The sidecar's provider file (`~/.pi/agent/models.json`) was hand-authored outside the app — a z.ai hardcode with an embedded key and one model — while Kestrel's own pi setting held a stale model name (`Glm-5.2`). pi resolved the mismatch by falling back to its built-in default provider, whose dead key answered with an empty reply, exit status 0 and nothing in stderr: the empty bubble with no diagnostic. Kestrel now generates the sidecar config from its own Settings → Providers (plus `kestrel-local` from the engine defaults) at launch and on every route or key change; the hand-authored file is imported once into real settings and then owned, and a send whose provider/model pair is missing from the generated config stops with an actionable bilingual message instead of silence.
- **Provider keys left the system Keychain.** Every ad-hoc rebuild changes the app's signing identity, so macOS re-evaluated each keychain item's ACL and raised the Mac-password prompt after practically every update — a design the operator never asked for. Keys now live in Kestrel's local secret store (0600 files in a 0700 folder; the same trade the engine's own key already made); legacy Keychain items migrate on first read and are then deleted, so no future read can prompt.
- **The pi settings applied while hidden.** The pi model/provider/timeout rows only rendered when "pi as primary" was on, yet per-conversation pi (picked from the header chip) still read them — invisible config is how the assistant selection drifted. The rows are always visible now, model/provider is a picker over pairs the generated config actually contains (a model that cannot run is not selectable), and the sidecar's provider list is re-checked when the pane opens.

### Changed

- **The per-turn transcript budget for pi is operator-tunable** (Chat → Agents → "pi context"): default 12,000 characters, oldest messages drop first, the newest user message always rides whole. It was a fixed 24,000-character resend on every turn — the token-weight complaint.
- **`scripts/release.sh` stamps the About page version from `VERSION`** — v0.89.1 shipped with the About page reading 0.89.0 because the constant was a hand edit.

## [0.89.1] - 2026-10-11

### Fixed

- **The pi sidecar knows what it is, and reasoning stays out of transcripts.** Asking the pi sidecar "model, one word" produced five turns of premise-lecturing, "Ready," "I honestly don't know," and a capabilities list: its system prompt never stated the serving identity, and the transcript fed reasoning blocks back as assistant text. The identity now rides the system prompt (answered by the configured provider/model through Kestrel), reasoning is stripped in both transcript builders, and the regression test answers "GLM" in one word.
- **Strict-concurrency warning tail cleared: 63 → 2.** All 12 captured-var mutations in concurrent closures, 8 non-Sendable captures in Sendable closures, 4 main-actor mutations from nonisolated context and the sending risks are fixed with lock boxes, immutable snapshots and documented confinement; the 2 remaining warnings are macOS deprecation notices. All 16 `try!` sites are replaced with real error handling or proven-invariant traps, and the GitHub Actions pins are raised (checkout v7, setup-python v7, cache v6, download-artifact v8).

### Changed

- **v6 language mode stays staged — the toolchain crash reproduced in CI.** macos-26 / Xcode 26 hit the same IRGen SmallVector overflow under v6 mode (run 38093069969, IRGen for DashboardTab.swift), confirming the local Command Line Tools reproduction; both are recorded in `Package.swift` and the mission journal. The flip remains two documented lines for a fixed toolchain.
- Security assessment of the audit wave (independent OWASP review): no findings introduced; one Low pre-existing note (CI actions pinned to major tags rather than commit SHAs).

## [0.89.0] - 2026-10-10

### Verified

- **Remote inference routes work end-to-end** (field report, 2026-10-04): the active route (Z.ai Coding Plan / GLM-5.3-Flash) answers both streaming SSE and non-streaming requests with HTTP 200 using the credential in the legacy shared keychain item (`remote-api-key`) that unscoped routes still inherit. Note: reasoning models (GLM-5.3-Flash among them) can return an empty `content` with all tokens spent on `reasoning_content` when `max_tokens` is small — the reply is not missing, the budget was consumed by thinking. The local engine, image (`sd-cli`), and whisper binaries were all verified present and cold-startable; `swift build` is green with Command Line Tools.

### Changed

- **Swift 6: the strict-concurrency debt full v6 checking surfaced is paid; the language mode is staged.** `swift-tools-version` is 6.0 and every error full v6 checking surfaced is fixed: `Equatable` conformances on views are `nonisolated`, every lock-guarded static cache is now an `OSAllocatedUnfairLock` (or a documented `@unchecked Sendable` where Metal/NSLock types demand it), the three pipe-pump accumulators are locked state classes (one of which fixes a real unfenced cross-thread read in the latch chat path), MCP JSON payloads cross actor/task boundaries as Sendable wrappers, the URLSession disposition callback no longer sends its non-Sendable completion handler across isolation, and the two largest view builders (`SettingsTab.settingsForm`, `DashboardTab.serverCard`) are composed of per-section views. Residual strict-concurrency warnings remain under the v5 build and still need triage. The targets currently build in Swift 5 mode with StrictConcurrency enabled because Command Line Tools Swift 6.3.3.1 crashes in IRGen (a module-cumulative `SmallVector` overflow, bisected and documented in `.agents/missions/2026-10-10-engine-upgrade/`); flipping `Package.swift` to `.swiftLanguageMode(.v6)` is a two-line change once a fixed toolchain builds the package.

- **Fixed: pi ignored the configured provider and silently routed to a dead default.** The confined argv passed `--provider` and `--model` separately, but pi resolves custom (models.json) providers only through the combined `--model "provider/model"` form — a bare `--provider` is ignored and the run falls back to pi's built-in OpenRouter default, where a stale environment key answered `401 User not found` and the meta-prompt returned empty. The argv now emits the combined form; verified end-to-end: the meta-prompt run authors a complete system prompt through `z-ai/Glm-5.3-Flash` (artifact in the mission folder).

- **Fixed: provider routing could strand the chat on the local engine with no sign anything changed.** Deleting and re-creating a route in Settings → Providers gives it a new id; the save-path then dropped the dangling active-route selection silently, and every chat send fell back to the local engine while the providers kept showing as configured and green (a per-route "Test" proves that route's URL and key, not that the chat uses it). The active selection is now re-bound by name when a route is re-created, and Settings shows an explicit warning while no route is active.

- **Engines: pins advanced to the newest upstream each patch series still applies on.** llama.cpp `9575389609` → `cdc06426e` (31 commits, ends at the sparse-FA Metal optimization of 2026-09-24), stable-diffusion.cpp `6dcb5bb` → `241518b` (7 commits, ends before the conditioning-cache refactor breaks `image/0049`); whisper stays at v1.9.3. Each frontier was found by strict dry-runs that mirror `build-engines.sh`'s plain `git apply` (the lenient three-way mode of `check-patch-series.sh` is for judging, not building) and each full patch sequence was verified to land before the pin moved. The series does **not** reach current llama.cpp master: `84e76d8a2` (graph capture) already breaks `0002`, and past that the FA per-dtype library split (`5a75f14c0`), the `llama_batch_ext` migration and upstream's own MoE-cache-over-multi-GPU work need real re-authoring — 121 rejected hunks across 49 of the 92 patches at `aa94f2086`, not context repair. whisper v1.9.5 and sd.cpp master cross the same `kernels/` Metal-layout split that `shared-metal/` predates, so those pins hold until the shared backend is ported once, which also collapses the duplicate series into the llama one. Frontier notes live in `patches/README.md`; bisect evidence in `.agents/missions/2026-10-10-engine-upgrade/`.

### Improved

- **Performance: sidecar streams are linear and calm.** The latch delegate re-decoded its entire accumulated output on every stdout chunk (quadratic: a 512 KB reply with line-sized chunks re-decoded ~1.3 GB of UTF-8); it now decodes incrementally on UTF-8 sequence boundaries — split multi-byte characters are completed on the next chunk and never replaced (driver-verified with bytes split across writes). The pi and latch live-view pumps switch from a fixed 40 ms tick to the engine path's length-adaptive cadence (80–600 ms), so a long reply no longer re-lays-out its full text 25× per second.
- **Security/correctness: a failed keychain write no longer pretends to succeed.** `Keychain.set` cached values even when the item was not stored; the cache now updates only on a successful write (get/exists read the cache first, so a failed write previously surfaced as a credential that did not exist on disk).
- **Performance: the local engine key is cached in-process** instead of re-reading its 0600 file on every chat send and every server start.

### Added

- **Chat: a context-consumption meter.** The composer now shows how much of the configured context window the conversation actually occupies (the engine's per-turn usage accounting, not an estimate): a linear meter with the token counts and percentage, amber past 70% and red past 90% with a hint to archive or open a new chat. It appears once the first usage report arrives. Prompt-processing progress was verified end-to-end against the engine (it streams sparse `prompt_progress` events during long prefills).

### Fixed

- **Images/Video: the bundled engines were missing from the package and the fallback lied.** The image and video engines are built and bundled again (the packager skips them silently when the build is absent — the previous bundle shipped without `bin-image/sd-cli`), and the engine resolver no longer falls back to a dev-machine path that never existed on user machines: without the engine, Image and Video now say so plainly instead of failing with a confusing spawn error.
- **Chat: latch_delegate gets realistic budgets — and honest routing disclosure.** The model can no longer ask for a 30-second delegation that can only die mid-work (observed in live use): model-requested timeouts are floored at 60 s and clamped at 900 s, and the tool description states real expectations. Correction to an earlier entry: the delegate does NOT necessarily run on the local engine — a live probe with the local engine stopped still completed, and the harness's own run log shows requests to cloud endpoints (api.z.ai, integrate.api.nvidia.com) under its account-based providers. The model and provider latch uses come from latch's own configuration, which Kestrel does not route or constrain; the tool description now says so explicitly so delegation of machine-private work is an informed choice.

### Fixed

- **Settings/Chat: no more repeated keychain password prompts.** The app is ad-hoc signed locally, so every rebuild produces a new signing identity and macOS re-evaluates the access list of each keychain item on every secret read — which the Inference section did per route on every appearance and a chat send did on every message. Provider credentials are now cached in-process after the first successful read (at most one prompt per item per launch; "Always Allow" in the dialog pins it for the installed build), the "does a key exist?" checks use metadata-only probes that never decrypt and therefore never prompt, and the locally-generated engine API key moved out of the keychain entirely into a 0600 file in Application Support (migrated on first use; nothing the user owns is stored outside the keychain).

### Security

- **Servers: the local network needs a key when agent tools are on.** Starting a server bound to the local network with agent tools enabled but no API key is now refused with a bilingual message instead of serving exec/write tools unauthenticated to every LAN host.
- **Servers: the MCP proxy flag is honest.** The experimental `/cors-proxy` relay was enabled by an inverted condition whenever agent tools were on, regardless of the toggle; the flag is now emitted exactly when the MCP proxy setting or agent tools require it (the proxy endpoint is what registers `POST /tools` on this engine build).
- **Servers: the health check requires the real answer.** A foreign service on the same port whose body merely contained "ok" could flip the server state to running; the check now requires HTTP 200 with `{"status":"ok"}` and re-checks cancellation before applying it.
- **Chat: the meta-prompt harness runs pi confined** — `--no-tools`, `--thinking off`, a pinned 600 s budget, and no session-resume flag ever.

### Added

- **Prompt Space: pi as the prompt creator (LLM Space meta-prompt harness).** The ported meta-prompt system prompt (llm-space, deer-flow/llm-space, MIT — attributed in AUTHORS.md) turns a task description into a full authored system prompt: Prompt Space gains "Create with pi…", which runs pi confined and saves the result as a template.
- **Prompt Space: typed variables and A/B variants (llm-space workspace schema).** Templates can declare `currentDate`, `workingDirectory` and `skills` variables that resolve automatically at apply time (skills are discovered Claude-format from `~/.pi/agent/skills`, `~/.claude/skills`, `~/.codex/skills`, `~/.agents/skills` and Kestrel's own folder), and carry named variant bodies with one active — all backward-decodable with existing prompt-library.json files.
- **Chat: the Anthropic dialect now maps the tool loop.** Assistant `tool_calls` become `tool_use` blocks and `role:"tool"` results become `tool_result` blocks paired by id — previously the Messages API rejected the turn outright. Verified by the behavioral driver; not yet live-fired against a real Anthropic endpoint.

### Fixed

- **Chat: a stalled remote stream no longer eats the next reply.** The remote-stall watchdog abandoned its stream task without cancelling it; the stale task later finished with empty text, deleting the next turn's just-appended reply slot. It now cancels like the local stall path.
- **Chat: importing a JSONL archive with duplicate message ids no longer crashes** (precondition failure → first record wins).
- **Chat: latch output is bounded during the run** — accumulation stops at the reply cap instead of growing without bound and re-decoding on every chunk.
- **Chat: sidecar stop() can no longer miss the launch window.** The process handle reaches stop() synchronously via a lock-guarded box; previously a stop during the MainActor hop left a runaway sidecar running to its full budget.
- **Chat: pi finalization cannot lose a late message_end** — records that reappear between the buffer drain and the handler teardown are applied.
- **Prompt Library: a transient read failure no longer overwrites the library with seeds** — only an existing-but-undecodable file reseeds; an unreadable file is kept and the seeds are served in memory.
- **MCP: hung servers are actually stopped.** Disconnect escalates to SIGKILL and reaps the child; a request timeout can no longer leak a parked continuation (an early response mailbox closes the write→park race).
- **Servers: orphan reaping matches bundles by path components** — a foreign "MyKestrel.app" is no longer a kill target; SIGKILL fallbacks stay ordered after SIGTERM.
- **Servers: the relaunch-after-update spawns `/usr/bin/open` directly** instead of interpolating the bundle path into a shell command.
- **Naming: the last stale-product-name strings are gone.** The engine-side env-var prefix is `KESTREL_` across Swift, scripts, CI, translation help strings and the patch series — the llama.cpp, whisper.cpp and stable-diffusion.cpp engines were rebuilt from the renamed patches and verified: no legacy-prefix strings in any binary, `KESTREL_FA_AMD` present, live completion served. The stale personal defaults domain of the pre-rename app was exported and deleted.

### Added

- **Chat: pi (llm-space) as a selectable assistant.** The per-conversation assistant chip gains a "pi (llm-space)" option, and Chat's advanced settings gain a global "pi as primary assistant" toggle with the binary path, an optional model/provider passthrough, and a timeout. pi runs as its own process (like latch): it streams the reply as it is generated, a stop terminates it while keeping the partial text, and a crash or timeout finishes an explicit bilingual error — never a silent fallback to another engine. Its traces land under `pi-sessions` in the app data folder. When no model is set, pi uses its own configuration; Kestrel never hardcodes a model and never passes credentials to it. Attribution for Pi and llm-space lives in AUTHORS.md.

- **Chat: stop sequences.** Chat sampling gains stop sequences (comma/newline separated), sent as `stop` to the engine and OpenAI-compatible providers and remapped to `stop_sequences` for Anthropic. Settings → Chat → Sampling.

- **Settings: one credential per remote provider.** Each remote route stores its API key in its own Keychain item (device-only accessibility) instead of one shared key; routes without their own key still fall back to the inherited shared key until migrated, and the shared item is removed once every configured route owns its key.

- **Settings: pi thinking level.** When pi's thinking is on, a configurable level (off, minimal, low, medium, high, xhigh, max — verified against pi 1.0.0) rides `--thinking`; empty keeps pi's own configured level.

### Fixed

- **Chat: pi chat turns are confined.** pi's default bash/read/edit/write tools were active in chat turns, and a "self-improve" turn wrote invalid Swift files into the repository. Chat turns now pass `--no-tools`; an explicit per-conversation agent opt-in (with a warning banner and a dedicated 1800 s budget) restores pi's native tools. Every turn keeps writing a JSONL trace under `pi-sessions` (`--no-session`, which suppressed the file entirely, is gone), the system prompt is enforced via `--system-prompt` instead of prompt preamble, and a clean exit with no visible text surfaces a failure notice instead of a blank bubble.

- **Chat: remote replies now carry the model that actually answered.** With a remote provider route active, the persisted message `model` field was the local engine's router alias; it now records the route's model id, so attribution in history and exports is truthful.

- **Chat: pi replies keep their reasoning.** Reasoning captured during a pi turn was dropped on success; it is now composed into the reply with the same `<think>` convention the local engine path uses, so it renders in the reasoning panel, persists, and rides history instead of disappearing.

- **Chat: pi reasoning streams instead of freezing.** Reasoning deltas updated internal state without notifying the UI, so a thinking-only stretch rendered as frozen; the stream pump now receives snapshots on every delta.

- **Chat: latch replies no longer vanish on clean-but-empty runs.** A latch run that exited 0 with empty stdout silently deleted the reply slot; as with pi, a bilingual failure notice now surfaces instead of a blank bubble.

- **Chat: latch abnormal exits carry diagnostics.** The harness's stderr was drained and discarded, so provider failures surfaced zero context; a bounded stderr tail now rides failure and abnormal-exit messages (same contract as the pi sidecar). A clean latch run also keeps partial output on a timeout.

- **Chat: stopped sidecars stay stopped.** A pi or latch process that ignored SIGTERM could outlive its budget; a SIGKILL escalation now runs after a 5 s grace without delaying the timeout verdict (a delayed escalation could misclassify a fast-dying child as a clean exit).

- **Chat: stream accumulation is race-free and bounded.** pi's reply/reasoning buffers were mutated outside their lock (a data race against finalization) and grew without bound on long runs; both sidecars now mutate under the lock, deliver snapshots outside it, and cap accumulated text, and finalization deterministically drains both pipes so stderr written just before exit is never lost.

### Improved

- **Security: conversation store is user-only.** `conversations.json` and `projects.json` are now written with 0600 permissions (the enclosing folder was already 0700), keeping chat history unreadable to other local accounts even if folder permissions drift.

- **Security: no force-unwraps on the request path.** Local wire URLs build through `URLComponents`, and invalid provider URLs degrade to a failed request instead of a crash.

## [0.88.0] - 2026-10-01

### Added

- **Chat: the agent keeps going when the model writes its tool call as text.** Some answers put the tool call inside the message instead of using the function-call channel, and the tool never ran. Kestrel now reads those calls out of the finished answer (up to three per turn) and runs them like any other, so a "nothing happened" turn becomes work. Calls the model only contemplated, cancelled turns, and failed requests never fire anything.

- **Chat: delegation to the latch agent as a tool.** With "Delegate to latch" on in Chat's advanced settings, the model can hand one self-contained task to the latch harness and put its final report to use. The latch binary path and the timeout are settings, and the tool asks for permission like every other tool that writes data.

- **Chat: the turn-limit card says what the agent did.** It now reports how many turns were used and how many tool calls finished, instead of only asking whether to continue.

- **Chat: agent guidance the model can follow.** When tools are mounted, the system prompt gains a short discipline block: use the function-call channel, one tool at a time, adjust after an error, verify before stating, and stop when the job is done.

- **Servers: a Measure speed button on the server overview.** It runs the same short benchmark as the Benchmarks tab for the selected model and records the result, so the best ncmoe and thread count are recalled automatically the next time that model starts. It is disabled while the server is running or starting, and the running benchmark can be stopped from the same spot.

- **Settings: the isolation setting says when it cannot work.** If tools are set to run in Docker, Podman, or over SSH and that program is not installed, Chat's advanced settings now say so instead of failing quietly the first time a tool runs.

### Improved

- **Chat: tool results no longer flood the model's context.** A tool output longer than 12,000 characters is cut with an explicit truncation marker before it goes back to the model.

- **Chat: model-written tool calls parse even when the JSON is messy.** Byte-order marks, code fences, trailing commas, single quotes, and empty argument blocks are tolerated when reading a call.

## [0.87.9] - 2026-09-24

### Added

- **LLMs: multi-token prediction (MTP) can be switched off per model, like DFlash.** The switch is in the model's settings, on the dashboard and in the server details. MTP stays on by default; with text the model predicts poorly it can generate slower than without it, and off it generates one token per step.

- **LLMs: the engine moves to a newer upstream.** It brings the fixes and the model support added there since the last one, among them router mode no longer hanging when several requests ask for the same model, DFM Mimir 1B, and the Ling 3.0 and DeepSeek V3.2 and V4 chat formats. Speed is unchanged apart from the improvements below.

### Improved

- **LLMs: mixture of experts models generate faster on Radeon Pro Vega and Radeon VII.** On a Radeon Pro Vega II gpt-oss-20B generates 92.7 tokens a second instead of 90.8 and Qwen3.6-35B-A3B 70.0 instead of 68.3.

- **LLMs: batches of two tokens run faster on Radeon Pro Vega and Radeon VII.** On a Radeon Pro Vega II Qwen3.8-27B Q4_0 reads them 18 percent faster and Qwen3.6-35B-A3B 12 percent.

- **LLMs: multi-token prediction (MTP) costs less on Q4_0 models on Radeon Pro Vega and Radeon VII.** On a Radeon Pro Vega II Qwen3.8-27B Q4_0 generates 21.4 tokens a second with it instead of 18.7 on a technical answer where it accepts about half of its guesses. That is still below the 25.7 it reaches without MTP, so on text like this the new switch is worth turning off.

### Known issues

- **LLMs: Qwen3.8 Flash Next can still answer with a run of zeros after a long prompt on Radeon Pro Vega and Radeon VII.** Prompts of a few thousand tokens work; past roughly 20,000 tokens they may not. It is not solved in this version.

- **LLMs: Qwen3.8 Flash Next split by tensors can still stop in the middle of a long answer on Radeon PRO W6800X Duo cards.** Generation stalls with a GPU timeout.

## [0.87.8] - 2026-09-22

### Added

- **Images: Qwen-Image 2.1.** A 7B model that writes legible text inside the image and edits from up to sixteen reference images. On a Radeon RX 6700 XT a 1024x1024 image takes 4 min 52 s at the published 25 steps. A card that also draws the desktop goes up to 1920 pixels; one without a display, like a Radeon Pro Vega II, to 2048. Four sizes cover cards from 8 GB up.

- **Images: fast mode.** Reuses sampling steps instead of computing them again, in three levels: 1.13x, 1.45x and 1.69x faster on Qwen-Image 2.1, at the cost of fine detail. Off by default.

### Improved

- **LLMs: multi-token prediction (MTP) now speeds up generation on Radeon Pro Vega, Radeon VII and AMD RDNA2 (tested on the Radeon RX 6700 XT).** On a Radeon RX 6700 XT Qwen3.8-9B Q4_K_M generates 59.4 tokens a second with it instead of 54.6 without, where it used to lose. On a Radeon Pro Vega II Qwen3.8-27B Q4_K_S generates 21.2 with it against 20.8 without, where it lost 17 percent before. Each card now drafts the number of tokens that pays on it, and one rejected draft no longer switches prediction off.

- **LLMs: mixture of experts models read prompts and generate faster on Radeon Pro Vega, Radeon VII and AMD RDNA2 (tested on the Radeon RX 6700 XT).** Prompt lengths that left part of the card idle are gone: on a Radeon RX 6700 XT gpt-oss-20B reads them 28 to 34 percent faster and OLMoE-1B-7B 17 to 26 percent, and on a Radeon Pro Vega II an 8 expert model reads a 128 token batch in 1.33 ms instead of 4.47. The router now runs as one kernel: Qwen3.6-35B-A3B generates 68.3 tokens a second instead of 65.5 on a Radeon Pro Vega II, and gpt-oss-20B 101.1 instead of 99.9 on a Radeon RX 6700 XT. Same output.

- **LLMs: short batches of two to eight tokens run faster, on Radeon Pro Vega, Radeon VII and AMD RDNA2 (tested on the Radeon RX 6700 XT).** They speed up multi-token prediction and several requests at once. On a Radeon RX 6700 XT two-token batches take 32 percent less on Q4_K, 29 percent on Q5_K and 21 to 28 percent on IQ3; on a Radeon Pro Vega II 23 percent less on Q4_K and 16 to 41 percent on IQ4_NL, MXFP4, Q2_K, Q3_K and Q4_0, and Qwen3.8-27B IQ4_XS reads four token batches 16 percent faster. Single token generation is unchanged. Same output.

- **LLMs: an 8-bit KV cache and several requests at once on 8-bit models are faster on Radeon Pro Vega and Radeon VII.** Qwen3-4B with a q8_0 KV cache at a 4,400 token context generates 51.7 tokens a second instead of 39.0, and a Q8_0 model serving two to eight requests together produces 20 to 25 percent more. Same output.

- **LLMs: follow-up messages in a chat start answering sooner with Qwen3.5, Qwen3.6, Qwen3.8 and Gemma models.** A follow-up to Qwen3.5-4B starts in 149 ms instead of 161 on a Radeon RX 6700 XT. Same output.

- **Images: SD 1.5, SDXL Turbo, Flux.2 klein 4B and Qwen-Image 2.1 generate faster on AMD RDNA2 (tested on the Radeon RX 6700 XT).** SDXL Turbo takes 8.97 s instead of 10.36 s at 1024x1024, and Qwen-Image 2.1 13 percent less per step, with the same image.

### Fixed

- **Chat: Stop now stops the model on the card too, and an answer whose connection drops picks up where it left off.** Before, the answer stopped on screen while the engine kept generating and holding the GPU, and a dropped reply was lost.

- **LLMs: stopping the server frees the card's memory in router mode.** An engine that went down could leave its loaded models running and holding VRAM with no server on.

- **Images and Video: large sizes no longer fail saying there is no memory.** The AMD driver over-reports what is in use, so a large image, a 16:9 frame, an edit from a reference image or the video decoder was refused although it fit.

- **Images: Qwen-Image 2.1 no longer warns about repeated compositions below 2048 pixels.** The warning used the older Qwen-Image limit.

### Known issues

- **LLMs: Qwen3.8 Flash Next can answer with a run of zeros after a long prompt on Radeon Pro Vega and Radeon VII.** Prompts of a few thousand tokens work; around 26,000 tokens they do not. It is under investigation.

- **LLMs: Qwen3.8 Flash Next split by tensors can stop in the middle of a long answer on Radeon PRO W6800X Duo cards.** Generation stalls with a GPU timeout; it is under investigation.

## [0.87.7] - 2026-09-19

### Added

- **LLMs: Prism ML's Ternary Bonsai 2 27B runs in both of its packings, PQ2_0 and PTQ1_0, with its vision projector.** On a Radeon RX 6700 XT the PQ2_0 file reads prompts at 258 tokens a second and generates at 33.4, against 59 and 24.8 with Prism's own build, with the same output; the 1.2 GB smaller PTQ1_0 file gets 236 and 33.1. On a Radeon Pro Vega II Duo PQ2_0 runs at 204 and 36.9, where Prism's build does not run.

### Improved

- **LLMs: Qwen3.5, Qwen3.6 and Qwen3.8 models read prompts and generate faster, most of all on Radeon Vega, Radeon VII and Radeon Pro Vega.** On a Radeon Pro Vega II Duo Qwen3.8-27B Q4_0 goes from 161 to 191 prompt tokens a second and from 23.8 to 25.9 generated; on a Radeon RX 6700 XT Qwen3.5-9B goes from 52.8 to 55.8 generated tokens a second. Across the four dies of two Radeon Pro Vega II Duo cards, Qwen3.8 Flash Next goes from 276 to 305 prompt tokens a second, and the same 27B split across two dies from 281 to 321 and from 27.7 to 29.2 generated.

- **LLMs: Q4_K and Q5_K models read prompts slightly faster on AMD RDNA2 (tested on the Radeon RX 6700 XT).** Prompt processing is 0.14 to 0.15 percent faster with Q4_K and 0.20 to 0.25 percent faster with Q5_K, with the same output.

### Changed

- **The sponsor button in the app and the README now opens the new support page.** The previous card payment page is no longer used.

### Fixed

- **LLMs: Qwen3.8 Flash Next split by tensors no longer quits when the batch size is raised above 512.** At 1024 it now reads a 13K-token prompt across the four dies of two Radeon Pro Vega II Duo cards at 294 tokens a second instead of 236, with the same generation speed and output.

### Known issues

- **LLMs: Qwen3.8 Flash Next split by tensors can still stop in the middle of a long answer.** Rarely, generation stalls with a GPU timeout or turns into a run of zeros; it is under investigation. Until then, keep its batch size at 1024 or below.

## [0.87.6] - 2026-09-17

### Improved

- **LLMs: a model split by tensors across the four dies of two Radeon Pro Vega II Duo cards reads prompts faster.** An 8B goes from 845 to 1196 prompt tokens a second and a 27B from 281 to 359, with generation and output unchanged. Thanks to [Chris Hafey](https://github.com/chafey) for the hardware.

### Fixed

- **LLMs: the engine no longer quits on the first request on the FirePro D500 and D700 of a Mac Pro 6,1.** Reading a prompt now falls back to the generic attention kernels when the driver refuses the AMD ones, the way generating already did. Reported in [#12](https://github.com/0xda7/kestrel/issues/12).

- **LLMs: a collective on a split model no longer folds in what the previous round left in its buffers.** Generation across the four dies of two Radeon Pro W6800X Duo cards goes from 32.7 to 43.2 tokens a second, and reading a prompt and generation stay where they were on Radeon Pro Vega II Duo. Contributed in [#104](https://github.com/0xda7/kestrel/pull/104).

- **Typing into a settings field and leaving for another tab no longer discards what you typed.** The field wrote its value only when it lost focus, and changing tabs takes it away before that happens.

## [0.87.5] - 2026-09-16

### Improved

- **LLMs: long conversations on a model split by tensors across the dies of a Radeon Pro Vega II Duo generate faster.** At 8K of context an 8B goes from 52 to 59 tokens a second, a 14B from 38 to 41 and a 1B from 150 to 160, with the same output and memory.

- **LLMs: Qwen3.8 Flash Next reads prompts and generates faster with TensorMesh.** Against the published 0.87.4 binary, the 177B model goes from 181 to 277 prompt tokens a second and from 23.5 to 25.0 generated tokens a second. The complete A/B, including the 8B and 27B models, is in [Radeon Pro Vega II Duo](docs/performance/0.87.4-radeon-pro-vega-ii-duo.md#0874-against-0875).

### Fixed

- **LLMs: Qwen3.8 Flash Next keeps answering correctly across repeated requests.** Its separate prediction head could work on the first request and then produce repeated zeroes. The engine now refuses that unstable path and continues with the main model instead.

- **LLMs: tensor-parallel work keeps its synchronization objects and collective buffers alive until every GPU has finished with them.** This closes three lifetime and fallback gaps in the fused two-die path without changing its output.

## [0.87.4] - 2026-09-16

### Improved

- **LLMs: generating on a model split by tensors across the dies of a Radeon Pro Vega II Duo.** A 27B goes from 19.1 to 24.1 tokens a second on the two dies of one card, from 13.9 to 21.7 across the four dies of two cards, and from 18.9 to 23.8 with TensorMesh, with identical output. Tables per arrangement in [Radeon Pro Vega II Duo](docs/performance/0.87.4-radeon-pro-vega-ii-duo.md).

- **LLMs: a model split by tensors across two Radeon Pro Vega II Duo cards reads long prompts faster.** A 177B mixture-of-experts goes from 197 to 309 tokens a second with TensorMesh, and generates 25.3 instead of 20.3.

### Fixed

- **LLMs: GPT-OSS-20B downloads from the catalog again.** The catalog asked Hugging Face for a filename that differs in capitalisation from the one it hosts, so the transfer failed the moment it started. Contributed in [#100](https://github.com/0xda7/kestrel/pull/100).

- **LLMs: applying a profile brings back the GPU split it was saved with.** The snapshot left out how a model splits across cards, and vision and local-network discovery with it, so two profiles differing only in the split applied the same configuration. Contributed in [#101](https://github.com/0xda7/kestrel/pull/101).

## [0.87.3] - 2026-09-12

### Fixed

- **LLMs: a model split across cards answers with text instead of nothing.** About a quarter of the requests came back empty, splitting by tensors and with TensorMesh alike: 9 of 48 runs over three models and four arrangements before, none after, and reading a prompt and generation stay where they were.

- **LLMs: sparse attention returns the right answer on Radeon Vega, Radeon VII and Radeon Pro Vega.** The engine's attention suite goes from 1806 to 1812 of 1812 cases, with every other card unchanged.

- **Chat: typing with a Chinese, Japanese or Korean input method no longer loses the syllable being composed.** Reported in [#99](https://github.com/0xda7/kestrel/issues/99).

## [0.87.2] - 2026-09-11

### Fixed

- **Chat: local MCP servers connect straight away instead of staying on Connecting.** Reported in [#98](https://github.com/0xda7/kestrel/issues/98).

- **Benchmarks no longer closes the app in a narrow window.** The results table scrolls sideways when it does not fit. Reported in [#97](https://github.com/0xda7/kestrel/issues/97).

- **Benchmarks no longer keeps a processor core busy at some window widths.**

## [0.87.1] - 2026-09-11

### Added

- **Chat: MCP servers that run on your own machine.** Until now a server had to be reachable at a URL, which left out nearly every local one, since they are started by a command and talked to over their pipes. Settings also takes the `mcpServers` block other MCP clients use, so a configuration can be pasted in rather than retyped.

### Improved

- **The interface has been redesigned across every screen, with the same controls as before.** Idle memory use drops from about 600 MB to about 120 MB.

- **Models in subfolders are found.** One recursive inventory now serves language, image and video models alike, so a library sorted into folders no longer looks half empty.

- **The estimated speed matches your card.** It was calculated from a single card's bandwidth, and how much of that decode reaches turns out to differ by a factor of nearly three between families: measured 58.8 tokens per second on a Radeon Pro Vega II Duo against 61 on an RX 6700 XT with the same 8B model, despite 2.7 times the bandwidth. On a Radeon RX 570 the figure was out by four times.

- **Text and number fields respond immediately.** A keystroke no longer rebuilds the whole screen, and numeric fields reject anything that is not a number.

- **LLMs: GCN cards verify speculation up to a third faster.** With a 27B model and its DFlash2 draft, generation goes from 15.5 to 20.9 tokens per second; how much it gains depends on the prompt. Reading a prompt and plain generation are unchanged. Contributed by [malzzz](https://github.com/malzzz) in [#94](https://github.com/0xda7/kestrel/pull/94).

### Fixed

- **A DFlash/DFlash2 draft works with a model split across cards by tensors instead of taking the engine down.** The output head is now kept whole on each card for that pairing, which costs its size per card and nothing in any other configuration. On four cards it turns out to be the fastest arrangement of the three: a 27B generates 20.5 tokens per second against 14.6 splitting by layers, accepting the same drafts on a Radeon Pro Vega II Duo.

- **Attention no longer crashes on 384- and 640-wide heads.** Outside TurboQuant they had no kernel, and the engine reached for it anyway. They now fall back to the processor. Contributed by [malzzz](https://github.com/malzzz) in [#96](https://github.com/0xda7/kestrel/pull/96).

- **The engine builds again with its expert cache compiled out.** Contributed by [malzzz](https://github.com/malzzz) in [#95](https://github.com/0xda7/kestrel/pull/95).

- **LLMs: Radeon RX 400/500, Radeon Pro 400/500 and Radeon Pro WX write text again instead of nonsense.** Since 0.87.0 the engine read the weights from addresses those cards need aligned, so half of them came back as neighbouring data. Every other card keeps the code and the speed it had. Reported by [FreQRiDeR](https://www.reddit.com/user/FreQRiDeR/).

- **Chat: a model that writes its tool calls in the wrong shape no longer kills the turn.** The engine answered with an error and the message was lost, on every tool and every attempt. Such a model stops being offered tools and says so once; Settings lists them under Tools and gives each one back with a click.

- **Images: LoRAs apply to f16 models instead of ending the render with an error.** Adding one to a checkpoint whose weights are f16, an SDXL safetensors file among them, stopped generation on cards without unified memory. Reported in #93.

## [0.87.0] - 2026-09-07

### Improved

- **LLMs: GCN cards generate and read prompts faster.** They now have kernels written for them instead of running code laid out for RDNA. Generation gains about 18% on average across twenty quantization types and reading a prompt about 4%. Perplexity and generated text are identical. Per-type tables in [GCN/VEGA](docs/performance/radeon-pro-vega.md).

- **LLMs: RDNA reads Q5_0 and Q5_1 prompts up to 17% faster.** Both were being handed a wide tile that costs them at every prompt length. Reading a prompt gains about 9% on those two and Q5_K generates 3% faster; the other types are unchanged. Perplexity and generated text are identical. Per-type tables in [RDNA](docs/performance/radeon-rx.md).

- **LLMs: the engine moves to a newer upstream.** It brings the fixes and the model architectures added there since the last one. Speed and generated text are unchanged.

### Added

- **Simplified Chinese.** The interface now ships in Spanish, English, Italian, Japanese and Simplified Chinese. Requested in #86.

- **The turns the model archives can be sent to an address of your choosing.** When the model sets a range of turns aside to free context, they can now be posted as JSON to a URL in Settings, so an external index keeps what leaves the conversation. Nothing is lost if the receiver is down or the app quits mid-flight: deliveries wait on disk and resume, and they carry an id so a retry is not stored twice. Empty means off, and a bearer token can be set. Requested in #90.

- **LoRA files apply to image generation.** Put them in an `imagen/lora` folder and a menu next to the prompt inserts the tag for one, with the weight editable in the tag itself. Works with every model in the catalogue. Requested in #93.

- **Extra arguments can be set per model and per server, not only once for everything.** The field in Settings still applies to every server, and now a model's settings popover and every server card carry one of their own, under Advanced options. What a model sets is added after the shared field; what a server sets replaces it, an empty value included. Requested in #89.

### Fixed

- **Downloads work when the models folder is on an exFAT volume.** The free-space check used a figure macOS only reports for APFS, and read it as zero anywhere else, so a download stopped before it started saying no space was left. It now falls back to the plain figure, and lets the download through when neither can be read rather than assuming the worst. Reported in #92.

## [0.86.6] - 2026-09-02

### Fixed

- **LLMs: Qwen3.8 Flash Next keeps its state across a conversation.** Restoring its cache, copying a sequence and keying block positions were wrong for this architecture, so a saved or branched conversation could come back in a different state than it left in. Taken from upstream.

- **LLMs: splitting Qwen3.8 Flash Next across cards by tensor gives corrupted output.** Not a regression: it has done so on every version that could load the model, and upstream now refuses the combination outright. Split it by layer, or set `KESTREL_MGPU_TENSOR_GROUP=2` to keep tensor splitting within pairs of cards, which measures correct. Reported in #87.

- **Video: LTX-2.3 no longer offers sizes that come back broken.** Past roughly 9.7 million pixel-frames the clip returns with its opening frames corrupted, and every size the model was offered sat above that: the shortest clip at the smallest of them lost its first eight frames. The four sizes are now 704x384, 640x352, 512x288 and 384x704, all of which measured clean. The fault is in the engine and not in this app's Metal path - it reproduces with the decode on the CPU - so the sizes come back once it is fixed upstream. Reported in #83.

- **Video: LTX-2.3 uses the timestep shift meant for it.** It was being given 3.0, the generic value for a different family; the engine's own default for this model is 2.37. Output is unchanged in the sizes measured.

- **Video: the video engine log can be read from the Logs tab.** It has been written to disk since the video studio shipped, but nothing in the app pointed at it, so a failed clip could not be diagnosed without knowing where to look. The tab now has a **Video** view next to Server and Images, with the same search, filtering and reveal-in-Finder. Reported in #83.

## [0.86.5] - 2026-09-01

### Improved

- **LLMs: splitting a model across cards by tensor generates 8% to 18% faster.** Every exchange between two cards used to be sent as one command buffer per copy, and each card in a step takes part in two of them. They now go as a single command buffer per card, carrying both copies and the sum that follows, which is a third fewer command buffers per token. Measured on four Radeon Pro W6800X dies, tokens per second on `tg128`:

  | Model | Split | Before | Now |
  |---|---|---|---|
  | Qwen3.8-Flash-Next, 72 GiB (MoE) | four cards, by tensor | 16.3 | **17.6** |
  | | TensorMesh, rows of two | 24.3 | **27.0** |
  | Qwen3.6-35B-A3B (MoE) | four cards, by tensor | 23.4 | **25.6** |
  | | TensorMesh, rows of two | 42.1 | **49.9** |
  | Qwen3.8-27B (dense) | four cards, by tensor | 14.3 | **16.6** |
  | | two cards, by tensor | 21.5 | **24.6** |
  | | TensorMesh, rows of two | 21.4 | **24.3** |

  The faster a split already was, the more this shows: a mesh row is two cards doing more work each, so the fixed cost per exchange weighs heavier there, and that is where the largest gain lands. Reading a prompt is unchanged: large batches hand tensors over a different way, which this does not touch. A single card and splitting by layer are untouched too, and measure identical.

- **LLMs: the cards prepare their work at the same time instead of one after another.** Each card's share of a split is independent until they exchange results, but the work of describing it to the driver was done for one card, then the next. Worth 7% to 9% of generation on four cards splitting by tensor; a single card is unaffected.

### Added

- **Installation: the app is signed and notarized by Apple.** It opens on first launch, without approving it in System Settings.
- **Chat: the conversation memory tools can be turned off.** A switch in Settings under **Agents and attachments** hides all three at once, for setups where an external memory server already does the job.

### Fixed

- **Chat: the conversation memory tools now appear in the tool list.** `memory_list`, `memory_archive` and `memory_recall` were sent to the model but missing from the tools popover, so they could not be turned off one by one. Reported in #82.

## [0.86.4] - 2026-08-31

### Improved

- **LLMs: Q6_K, Q3_K and Q2_K models generate faster.** Around 3% on Q6_K and 1% on the other two, with identical output.
- **LLMs: mixture-of-experts models that store their experts in MXFP4, such as gpt-oss, generate about 3% faster.**

### Fixed

- **LLMs: Qwen3.5 models from other catalogues now load.** Files that declare three rope sections instead of four were rejected on open. Reported in #84.
- **Interface: the window no longer stutters every three seconds.** The VRAM reading rebuilt both windows and the menu bar on every sample, whether or not the figure had changed.

## [0.86.3] - 2026-08-30

### Added

- **LLMs: TensorMesh, the GPUs arranged as a mesh: split by tensor along one axis and by layer along the other.** Splitting every tensor across four cards reads a prompt fast but generates at a quarter of the speed, because each card waits for the others twice per layer. A mesh keeps most of both: a card only waits for the others in its own row. Pick the row width in Settings under **How to split it → TensorMesh**.

  Measured on four Radeon Pro W6800X dies against the engine in 0.86.2, `pp512` / `tg64` in tokens per second:

  | Model | Split | 0.86.2 | now |
  |---|---|---|---|
  | Qwen3.8-27B (dense) | by layers | 264 / 22.8 | 280 / 23.6 |
  | | by tensors | 612 / 14.5 | 632 / 14.5 |
  | | **mesh, rows of two** | n/a | **480 / 24.3** |
  | Qwen3.6-35B-A3B (MoE) | by layers | 1186 / 62.8 | 1245 / 67.1 |
  | | by tensors | 1497 / 23.7 | 1531 / 22.6 |
  | | **mesh, rows of two** | n/a | **1623 / 48.9** |
  | Qwen3.8-Flash-Next | by layers | 469 / 26.3 | 494 / 31.3 |
  | | by tensors | 695 / 14.1 | 676 / 13.8 |
  | | **mesh, rows of two** | n/a | **624 / 25.1** |

  On the MoE the mesh wins outright: they read faster than any other split and generate twice what splitting every tensor does. On the two dense models they sit in between, buying prompt speed with generation. Splitting by layers still generates fastest, and now does so 3% to 19% faster than before.

  **What the mesh buys is four cards at the speed of two, not more speed than two.** A row of two behaves exactly like a tensor split on a two-card machine. On an 8B, rows of two across four cards read 1624 and generate 57, against 1667 and 58 on two cards, so the gain is recovering the generation four cards lose (30 with all four together) while keeping their VRAM. On a two-GPU machine there is no mesh to build: a tensor split there already is this shape, which is why the setting only appears once a row width that divides the split exists. Output is identical across all of them, checked against a single GPU by perplexity and by generating the same text word for word.

- **LLMs: a single GPU also generates faster now.** Measured on a Radeon Pro W6800X: 3.4% on a 4B, 2.0% on an 8B and 2.4% on a 35B MoE, with prompts 2.1% faster on the MoE.
- **LLMs: a manual split across cards is now honoured with TensorMesh.** Each row takes its own part of the list instead of the same leading numbers.
- **LLMs: handing a tensor between mesh rows no longer goes through system memory.** Reading a prompt improved 2.2% on an 8B and 1.2% on a 35B MoE.
- **LLMs: mesh rows now overlap while a prompt is read.** Reading improved 2.8% on an 8B and on a 35B MoE.
- **LLMs: a bigger prompt micro-batch for MoE models, in Settings.** Reading 2048 tokens on a Radeon RX 6700 XT improved from 475 to 886 tokens per second on a 35B with experts on the CPU, and around 10% with the model whole on the card, at about 0.5 GB of VRAM per 512 tokens.
- **Chat: the model can manage its own context.** It can list the conversation, set a range aside so it stops being sent with every request, and search it back verbatim when it matters again. Nothing is deleted, and an external client through the API sees these as ordinary tools. Requested in #82.

### Fixed

- **Chat: a summary could silence every message written after it.** Regenerating or dropping the last exchange right after summarizing left new messages out of the request.
- **Chat: summarizing now frees context instead of turns.** It kept the last four messages whatever they weighed; it now keeps a tail worth about a quarter of the context.
- **LLMs: a long prompt no longer fails when the model is split by tensors.** Models that share one set of keys across several queries refused to start above a certain prompt size; reading is also 13% faster on four cards, with the same output.
- **LLMs: with more than one mesh row, all the weights ended up on one of them.** Half the work ran where the weights were not: wrong output, and in some models none at all.
- **LLMs: cards now overlap instead of taking turns when the model is split.** Measured on four Radeon Pro W6800X dies: generation improved 9.3% on an 8B and 13.1% on a 4B, with the same output.

## [0.86.2] - 2026-08-29

### Added

- **Images: a custom model can now be a diffusion model, not just a full checkpoint.** Point the app at the diffusion file, its VAE and its text encoder, and models published that way (Z-Image, Flux 2, Qwen-Image) run like the catalogue ones.
- **Audio: a translation model can be picked, and downloaded, from the Audio panel.** With no language model installed the panel now offers the catalogue instead of an engine button that could never start.

### Fixed

- **Images: models carrying bf16 weights now load on older cards.** Flux 2 aborted on a Radeon RX 500 or Vega with "cannot run the operation"; those weights are converted as they load, at the same size and with the picture unchanged. Reported by Slice.

## [0.86.1] - 2026-08-29

### Added

- **Images: retouch one area of a photo instead of the whole frame.** Paint over the init image and only what you paint is regenerated: measured on a Radeon RX 6700 XT, the rest of the picture moves 5.3 against the 5.2 floor of the encode and decode round trip.
- **Images: a negative prompt.** It only takes effect above CFG 1, and the app says so on the models that ignore it.
- **Video: a negative prompt**, prefilled with the model's recommended one, which can be replaced or emptied.
- **Audio: the subtitles burned into a transcribed video can be styled and previewed.** Typeface, size, colour, box or outline, position and margins, shown over a real frame of your own clip with its longest caption.

### Improved

- **LLMs: model menus group by family.** Every Qwen together, every Llama together, each ordered by size, with makers the app does not recognise under Others.

### Fixed

- **LLMs: leaving "Copy weights to VRAM" off no longer collapses speed on a discrete card.** It wrote 1.6 tokens/s where the same model now writes 58, on a Radeon Pro Vega II with Qwen3-8B. Thanks to [Mallory M.](https://github.com/malzzz).
- **LLMs: answers split across three or more cards can no longer come back silently wrong.** An exchange that failed midway through the sum was counted twice, and a card could be told the work was done while another was still reading its memory. Thanks to [Mallory M.](https://github.com/malzzz).
- **LLMs: speculative drafts named DSpark stay out of the model list.** They are drafts, not models to run.
- **Audio: long subtitles are no longer cut off in the exported video.** The caption box was a fixed height, so anything needing more lines than fitted was clipped. It now grows to the text, and shrinks the text only when it would not fit on screen.
- **Audio: the subtitle size setting works across its whole range.** Below the middle of the slider every value rendered the same, because an internal floor was measured in points against a preview still rather than the video.
- **Audio: a captioned video keeps the codec and the colour of the original.** An HEVC clip was re-encoded as H.264, and a wide-gamut or HDR one came back flattened.
- **Audio: the transcript keeps the view you chose once a translation finishes.** It dropped to translation-only even with bilingual selected, and switching away and back was the only way to get it back.
- **Tooltips carrying a number or a name now translate.** Any text with a value in it stayed English in Japanese and Italian, whatever the language setting said. Reported by [playexit](https://github.com/playexit).

## [0.86] - 2026-08-28

### Added

- **Qwen3.8-Flash-Next now runs.** The 176B mixture-of-experts model writes at 20.3 tokens/s splitting by layers, or reads at 265 splitting by tensors, still reading at 221 and writing at 15.5 at an 8k context. Measured on the UD-Q2_K_XL build across two Radeon Pro Vega II with every expert on the cards. Thanks to [Chris Hafey](https://github.com/chafey) for the hardware.
- **Newer DFlash drafts are supported.** The second-generation drafts the previous engine could not load now work.
- **Very large models can now be split by tensors.** A card whose share of the weights outgrew one Metal buffer stopped the engine; Qwen3.8-Flash-Next reads 2.4 times faster this way.

### Improved

- **Transcription is faster.** Whisper's encoder gains 10% on a Radeon RX 6700 XT and 5% on a Radeon Pro Vega II.
- **Fixes and improvements to speculative decoding.** How much a draft gains depends on how predictable the text is: up to 12% on repetitive content, and it steps aside on content it cannot predict.
- **The GPU panel now says whether the Infinity Fabric bridge is being used**, not just whether it exists, and the tooltip explains why when it is idle. macOS reports a bridge as connected without saying which cards it joins.
- **Splitting by tensors now warns what it costs.** Above two GPUs it reads prompts far faster but writes slower, and the note carries the measured figures.

### Fixed

- **Models that ship in several files are read whole.** Only the first file was inspected, and it carries no tensors, so the app saw an empty model: multi-GPU splits went unbalanced and speculative heads went unnoticed. Every large mixture-of-experts model ships this way.
- **Speculative drafts no longer appear as models to run.** They were filtered by file name, so drafts named like a normal model reached the picker.
- **The Infinity Fabric switch now matches what it does.** It read as off while the switch showed on, and it is applied only where it helps.
- **Z-Image and Flux now run on cards without bfloat.** Their shared autoencoder was the bf16 copy, which such a card cannot compute on at all, so generation stopped on its first tensor. Reported by [Slice](https://www.insanelymac.com/forum/profile/112217-slice/).

## [0.85.10] - 2026-08-28

### Improved

- **Infinity Fabric Link is now on by default.** Splitting by tensors reads prompts 16% faster at no cost to generation, measured on four Radeon Pro Vega II. Thanks to [Chris Hafey](https://github.com/chafey) for the hardware.

### Fixed

- **A very large mixture-of-experts model no longer fails to load across several cards.** The host-resident experts each card maps were uncapped, so the card stopped granting allocations. A 153 GB model now runs on two Radeon Pro Vega II. Thanks to [Chris Hafey](https://github.com/chafey) for the hardware.

- **Cards in a mixture-of-experts split no longer fill unevenly.** Layers were dealt out by count, so the ones keeping their experts overflowed a card while the rest sat idle. On four Radeon Pro Vega II: 1.4 / 5.2 / 41.5 / 41.5 GB before, 24.3 / 21.2 / 21.2 / 18.2 GB now. Thanks to [Chris Hafey](https://github.com/chafey) for the hardware.

- **Splitting a mixture-of-experts model by tensors no longer stops the engine.** A card left an empty slice aborted the graph; it now contributes nothing instead. Perplexity unchanged: 6.2307 across four cards against 6.2336 across two. Thanks to [Chris Hafey](https://github.com/chafey) for the hardware.

- **A speculative draft the engine cannot load is no longer offered or used.** Newer DFlash drafts carry stages with no loader here; the server exited on the tensor count.

- **The fused QKV path now runs during generation.** Its matcher expected the projections in a different order, so the faster path was never selected; Gemma 3 4B with Turbo KV gains 1.7% on a Radeon RX 6700 XT. Thanks to [malzzz](https://github.com/0xda7/kestrel/pull/71) for the fix.

## [0.85.9] - 2026-08-26

### Added

- **Audio is now a full workspace beside Chat, Images and Video.** Whisper.cpp transcribes microphone, audio and video on the Radeon; projects preserve editable original and translated tracks, synchronized playback, calibrated Silero VAD, recovery, subtitle exports and captioned MOV copies. Feature requested by [playexit](https://github.com/0xda7/kestrel/issues/73).
- **Audio can translate with Whisper or the loaded chat model.** Chat translation resumes without rerunning Whisper and uses an explicit model, neighboring context, prior terminology and a glossary to keep segments consistent.

### Improved

- **The Italian localization now covers the complete interface.** All current UI strings are translated instead of falling back to English.

### Fixed

- **The server log says what Dynamic MoE actually ran with.** It printed the MoE-on-CPU value you had saved while the cache was running with a different one; it now reports the cache and its slots, and stops passing a CPU-expert count the cache does not use.

## [0.85.8] - 2026-08-24

### Added
- **Dynamic MoE, a private experiment that runs a MoE model on far less video memory** by keeping every expert in system RAM and a small cache of slots on the card. It is off by default and hidden for internal testing; a 35B in Q2_K_XL ran on 2.78 GiB against the 6 GiB its usual setting needs, and generated faster. Read the [what it is and when it pays](https://github.com/0xda7/kestrel#dynamic-moe-bounded-vram-expert-cache-private-experiment) section first, especially the RAM it asks for in exchange.

### Improved
- **Models in BF16 read prompts about 30% faster.** 722 → 949 tokens per second on a 4B and 5211 → 6807 on a 0.6B, with generation speed and answers unchanged. Measured on a Radeon RX 6700 XT.

### Fixed
- **A model or projector in BF16 no longer stops the engine on cards that lack BF16.** The load aborted before ever reaching the chat; those weights now run on the card like any other format. Reported by [Slice](https://www.insanelymac.com/forum/profile/112217-slice/).

- **Conversations exported to Markdown are labelled in the language you picked.** The two headings the file writes were always in Spanish. Reported by [guylough](https://github.com/0xda7/kestrel/issues/70).

- **Two Duo cards no longer read as four cards.** A Duo puts two GPUs behind one name, so the machine card counted devices and doubled them; it now says two cards and four GPUs. Reported by [chafey](https://github.com/0xda7/kestrel/issues/67).

- **The Infinity Fabric Link switch is only offered when there is a link.** It could be turned on with nothing bridged, which read as if the app had found a bridge. Reported by [chafey](https://github.com/0xda7/kestrel/issues/67).

- **TurboQuant cache types no longer stop the server when the model is split by tensors.** The split path did not know how to divide the rotation TurboQuant applies to attention, and the engine aborted while loading. Reported by [chafey](https://github.com/0xda7/kestrel/issues/69).

## [0.85.7] - 2026-08-22

### Improved
- **Models quantized to about one bit write answers faster.** Their lookup table was read from constant memory four times per row instead of being staged once per group of threads: an 8B in IQ1_S gains 50% more tokens per second and a 9B in IQ1_M 14%, with the output unchanged. Measured on a Radeon RX 6700 XT.

### Added
- **Cache keys at q4_0 can be paired with TurboQuant values.** The combination had no kernel of its own, so it was rejected and attention ran on the processor; it now runs on the card like every other pair.

- **Mistral Small 4 runs its attention on the card.** Its 320-wide keys had no kernel, so every layer's attention fell back to the processor.

- **The reasoning effort list has a "Model default" entry** that leaves the choice to the model instead of sending a level.

- **The machine card counts every GPU and says whether an Infinity Fabric link joins them**, with the memory behind each link and a button for the full breakdown. macOS shows that nowhere.

- **The GPU list marks the linked cards** with a coloured bar, a badge and their device index. The server log names each card's link too.

### Fixed
- **Video memory was rounded down by a whole gigabyte.** A 12 GB card read as 11 GB and a 32 GB one as 31 GB.

- **The reasoning effort list only offers what the model accepts.** Choosing a level its chat template rejects returned an HTTP 500 in the middle of the answer.

- **The TurboQuant warning says which of its reasons applies.** It listed the model, the backend and the type combination in one sentence, and explained only the last.

## [0.85.6] - 2026-08-21

### Added
- **Settings suggests the KV cache types that measure best.** Keys at `q8_0` with Turbo4 values matched f16 quality on 4B, 8B and 35B models while taking a quarter less cache than `q8_0` on both; one click applies it.
- **Each server can bridge MCP for the engine's web interface.** A switch under the server card's advanced options passes `--ui-mcp-proxy`, so the web interface can reach MCP servers on another origin; it is per server, experimental, and meant for trusted networks only.

### Fixed
- **Extra arguments reach router mode too.** Flags typed there were applied to a normal server but dropped when the router served the models.

## [0.85.5] - 2026-08-21

### Fixed
- **Radeon RX 400/500, Radeon Pro 400/500 and Radeon Pro WX no longer write nonsense.** Since 0.84.4 the engine read Q6_K weights four bytes at a time, from addresses those cards need aligned, so half of them came back as neighbouring data. Almost every model keeps part of its layers in that format, the output head among them, which is why whole models turned to gibberish. Reported by [FreQRiDeR](https://github.com/0xda7/kestrel/issues/1) and [Slice](https://www.insanelymac.com/forum/profile/112217-slice/).

### Improved
- **Image and video models load about five times quicker.** The loader asked the drive for 4 KiB at a time, so 2.46 GB of weights took 7.8 seconds where the disk does it in 0.7. A cold start of Flux.2 klein 4B drops from 12.9 to 2.5 seconds, with the image unchanged.

## [0.85.4] - 2026-08-21

### Added
- **The Logs tab can now check the engine on your own card.** It runs the engine's operator tests, tells apart the one failure that comes from upstream and is not a problem, and saves the result together with the diagnostics as a single text file you can send. It takes a few minutes and asks for the server to be stopped, since it uses the whole card.

## [0.85.3] - 2026-08-20

### Fixed
- **Separate MTP heads now attach to their base model** ([#60](https://github.com/0xda7/kestrel/issues/60)). They stay out of the model menu and work in normal and router modes.
- **Paused model downloads resume reliably after links expire** ([#61](https://github.com/0xda7/kestrel/issues/61)). Servers that ignore the requested range restart the transfer instead of corrupting the partial file.
- **Models with 40- or 80-wide attention heads no longer write nonsense.** All 108 affected engine operator tests now pass.
- **The image token cap also limits memory while a vision model loads.** At 512 tokens, a 2B vision model's largest warm-up block drops from 4372 to 228 MiB. Reported by [Slice](https://www.insanelymac.com/forum/profile/112217-slice/).
- **The server log includes environment variables entered in Extra arguments.** Shared diagnostics now show the settings that were actually applied.
- **Video models only offer their supported sizes and frame rates.** Wan 2.1 uses 832×480 at 16 fps; Wan 2.2 uses 1280×704 at 24 fps.
- **Native-size video generation no longer brings down the graphics session.** Wan 2.2 releases 8.5 GB before decoding and keeps long VAE work responsive.
- **Video memory warnings follow the real generation stages.** Wan 2.2 at 1280×704 measured 10.68 GB for 33 frames and 10.97 GB for 49; 49 frames recommend a 16 GB card.
- **Wan 2.1 and Wan 2.2 use their official inference values.** Defaults now follow each checkpoint's steps, CFG, shift, size and frame rate.
- **HunyuanVideo 1.5 downloads its complete conditioning stack.** It now includes the 439 MB ByT5 encoder and uses 50 steps, CFG 6 and shift 7.
- **Negative prompts stay with the matching model family.** Wan, LTX and Hunyuan no longer inherit one another's instructions.
- **Rejected memory blocks now produce the right guidance.** Graph allocations suggest reducing context or image tokens; weight allocations can suggest the buffer cap.
- **Metal shaders precompile reliably from Xcode's downloaded toolchain.** Both bundled engines retain runtime compilation as a fallback.

## [0.85.2] - 2026-08-19

### Fixed
- **Video no longer comes back as a flat colour.** Its attention was built in full instead of going through the card's kernels, and past a certain clip length it stopped fitting in a single allocation. A 33-frame clip at 704x400 is the case that showed it; 832x464 with 33 frames now renders too.
- **Video no longer flickers.** The decode brightened one frame in every four, the rhythm the decoder compresses time at. Decoding in tiles removes it; a setting brings the old decode back.
- **Video no longer ends in colour bands or noise.** Long clips ran past the time macOS allows a single piece of GPU work. The work is now split, and the tiled decode keeps each piece small.
- **Wan 2.2 5B works, and on far less video memory than its listing claimed.** It was being sampled on a schedule that turns its output into coloured mush, worse the more steps it took; on the one it wants it returns a clean picture. It now asks for 12 GB instead of 24, up to 704 pixels, where its decoder still fits.
- **SD 1.5 is no longer offered a frame it cannot render.** That model was trained on square frames only, and any other shape comes back with colour blotches in the background however many steps it takes, so the studio now offers it the square alone and says why. The newer models saw many aspect ratios and keep every framing.
- **Video no longer comes out as a still image.** The studio opened at 480x272, well under what these models were trained at, and there they stop moving: a clip at that size measures 0.5 of change between frames against 20.6 at 704x400. It now opens at the model's own size, and warns if you go below it.

### Improved
- **Images take much less video memory and are made 12 to 14% quicker.** Z-Image at 1600x900 drops from 8.2 GB to 966 MB, and at 1024x1024 from 2.4 GB to 690 MB, with the image unchanged. 2048x2048 and 2560x1440 now render on a 12 GB card.
- **SD 1.5 needs nine times less video memory and is twice as quick**: 281 MB and 73 seconds at 768x768, against 2690 MB and 149. Its head sizes now fit the card's attention kernels, and 1024x1024 works for the first time. This is the model for 4 to 6 GB cards.
- **Video is generated about 32% quicker.** Sampling a 33-frame clip at 704x400 goes from 209 to 142 seconds.
- **The size list follows what the card can really do.** The memory estimate was written when the attention was built in full, and hid sizes that now fit.
- **Models no longer ask for twice the card they need.** The stated minimums were set when the attention was built in full: Z-Image and SDXL Turbo drop from 8 to 6 GB, Flux.2 klein 4B from 12 to 6, klein 9B from 16 to 10, Flux.1 schnell from 16 to 8, Qwen-Image from 24 to 16, and the large video models from 32 to 24. Measured where the model is here, derived from the same figures elsewhere.
- **Each studio says what its model was trained for**, so a repeated composition or a drifting clip reads as the model's limit and not as the app's.
- **Updated image engine**, with the fixes released upstream since the last version.

Measured on a Radeon RX 6700 XT with Wan 2.1 1.3B, Z-Image Turbo, SDXL Turbo and SD 1.5.

## [0.85.1] - 2026-08-19

### Added
- **A working directory per conversation and per project.** With agent tools on, the model's file tools stay inside the folder you pick, shown next to the conversation's title.
- **A cap on how many tokens an image may take.** The model's limit is kept by default; lowering it in Settings is what lets a vision model load on an 8 GB card. Reported by [Slice](https://www.insanelymac.com/forum/profile/112217-slice/).
- **Time to first token** in each answer's metrics.

### Fixed
- **File tools are no longer offered when the chat has no working directory**, so the model stops trying to edit files that do not exist.
- **Router mode no longer fills video memory with models that use older attention.** Llama 2 and similar asked for 8 GB of key-value cache at 16k context, enough to freeze the machine; each model now gets a context that fits.
- **Stopping the server no longer leaves a model in memory** in router mode.

### Improved
- **Updated inference engine**, with the fixes and new model support released upstream since the last version.
- **New web chat in the browser**: the llama.cpp interface, rebranded for Kestrel, with a model picker that works in router mode. Requested by [urfin78](https://github.com/0xda7/kestrel/issues/59).
- **Memory estimates read each model's real attention layout.** On a 7B with older attention at 16k context the old guess was 0.8 GB against a real 8 GB.
- **The speculative decoding readout follows the answer as it is written.**

## [0.85.0] - 2026-08-17

### Fixed
- **Gemma 4 no longer stops the engine when part of it runs on the processor.** When the model did not fit entirely in video memory and the key-value cache was quantised, any prompt past about forty tokens ended in a fatal error. Reported by [Slice](https://www.insanelymac.com/forum/profile/112217-slice/).

### Improved
- **Serving two or three conversations at once is 25 to 34% faster.** On a 9B at Q5_K_M, two go from 56.4 to 70.8 tokens/s and three from 60.5 to 81.0. A single conversation and four or more are unchanged.
- **Follow-up questions in a conversation already in cache are read faster.** The gain is over the nine or ten tokens a short question adds to a conversation, on models at Q4_K, Q3_K and Q2_K. Other formats and longer prompts are unchanged.
- **Smaller quantisations are considerably faster.** A 1.5B at IQ2_M writes answers 49% faster, from 92.1 to 140.8 tokens/s; a 7B at IQ3_XXS reads prompts 7% faster; and models with q5_0 or q5_1 weights about 15% faster. Perplexity is unchanged throughout.
- **DeepSeek and GLM models read long prompts up to 31% faster.** A 23B GLM goes from 203.8 to 257.5 tokens/s with 4096 tokens already in context, and from 121.5 to 159.2 with 8192.
- **The experimental turbo key-value cache is no longer the slowest option.** At 4096 tokens of context turbo3 goes from 55.8 to 59.8 tokens/s and turbo4 from 56.8 to 60.5, against 58.1 for q8_0. Perplexity is unchanged.

#### Radeon Vega, Radeon VII, RX 400/500 and Radeon Pro Vega/WX

These cards were tuned with settings measured on the newer Radeons, and most of them wanted different ones.

- **Models write answers 4 to 24% faster.** A 9B at Q5_K_M goes from 31.2 to 38.8 tokens/s, an 8B at Q6_K from 35.5 to 41.4, a 4B at Q2_K from 49.9 to 58.0 and a 7B at IQ3_XXS from 42.2 to 44.4. Mixture-of-experts models gain too: a 7B with 64 experts goes from 136.0 to 155.3. Perplexity is identical.
- **Serving several conversations at once is 9 to 12% faster, and multi-token prediction gains 8%.** On a Radeon RX Vega 64, a 4B goes from 108.3 to 121.1 tokens/s with four conversations and from 119.5 to 133.6 with eight; a 9B at Q5_K_M from 47.4 to 51.6 with four.
- **Prompts are read faster at every length.** A short follow-up question gains up to 39%, prompts of 130 to 160 tokens 2 to 4%, and long prompts 3 to 5%: llama-2-7B goes from 509 to 528 tokens/s at 512 tokens and a 1B at IQ4_XS from 2811 to 2941. Perplexity is identical.
- **Mixture-of-experts models can now use the faster path the newer Radeons already had**, which had been locked to those cards without ever being measured on these. On gpt-oss-20b it reads prompts up to 23% faster at twelve of fifteen lengths, but loses about 17% around 470 tokens, so it is not on by default: enable it with `KESTREL_MMID_WIDE_W64_ENABLE=1`.

Measured on a Radeon RX 6700 XT, and on a Radeon RX Vega 64 for the section above.

## [0.84.4] - 2026-08-15

### Fixed
- **A model that does not fit no longer crashes the engine.** When the card refused a memory block the engine read the failed allocation anyway and died with a segmentation fault instead of reporting the problem, so the app could only say the engine had stopped. The failure is now reported, and the message tells you what to do about it. Diagnosed by [Slice](https://www.insanelymac.com/forum/profile/112217-slice/) on an RX 570, who also traced it to the exact line.
- **A card that refuses one large block can now split it.** Some drivers advertise room for a 4 GiB block and then turn it down; starting with `KESTREL_METAL_MAX_BUFFER_MB=1024` splits the weights into smaller blocks instead, at the same speed. Also suggested by Slice.

### Improved
- **Mixture-of-experts models read prompts up to 18% faster.** The wider matrix tile that dense models already used now also serves the expert matmul, and an expert that receives few tokens skips the columns it would only pad. gpt-oss-20b goes from 1093 to 1292 tokens/s on a 512-token prompt, and a 14B A3B from 1235 to 1315.
- **Qwen3.5 and Qwen3.6 models write answers 7 to 14% faster.** Most of their layers copy a running state once per token, and that copy went through a kernel that rebuilds a four dimensional index for every single number it moves. A copy whose two sides are already laid out in order now skips all of that: 62.2 to 70.8 tokens/s on a 14B A3B and 43.0 to 46.2 on a dense 9B.
- **Speculative decoding carries the gain too.** On a Qwen3.5 4B writing code, MTP goes from 70.0 to 81.6 tokens/s and DFlash from 68.9 to 82.6; on mixed unpredictable text, MTP from 63.7 to 73.8 and DFlash from 60.7 to 68.3. The draft acceptance rate is identical down to the last counter in every pair, so the speedup is the kernels and not a different acceptance pattern.
- **Q4_K models are faster at both ends.** The scales of a block took five separate small reads; the sixteen bytes they live in are one aligned read, and the block layout already guaranteed it. Reading a prompt gains 1.8 to 2.6% and writing an answer 1.1 to 1.5%, measured on a dense 8B and on Gemma 4 E2B.
- **Q6_K tensors are read a word at a time.** That quantisation was the only one still read a byte at a time, because its block size left the compiler unable to assume anything about alignment. Its matrix-vector step drops about 20%.

Measured on a Radeon RX 6700 XT against 0.84.3. Models without any of these traits, such as Llama 2, are unchanged.

## [0.84.3] - 2026-08-14

### Improved
- **Prompts are read 5 to 7% faster.** The prefill matrix kernel stalled on shared memory more often than it needed to; widening one of its two reads cuts those stalls by two thirds, and the faster kernel now also pays off on shorter prompts, so it starts being used from 112 tokens instead of 192. Measured on llama-2-7B: 799 to 859 tokens/s at 128, 868 to 933 at 190, 944 to 990 at 512.
- **Mixture-of-experts models read prompts about 2.7% faster.** Their matrix kernel converted its running totals four times more often than the one dense models use; it now does it once, like the other.
- **Mixture-of-experts models kept in video memory also answer about 1.5% faster.** The engine reordered their graph while writing, which disturbs the expert lookup for no gain on AMD; it no longer does.
- **Models quantised as Q5_K answer a little faster.** Their fifth-bit path took six narrow memory loads per step and now takes three wide ones, reaching the throughput the other quantisations already had.

## [0.84.2] - 2026-08-14

### Fixed
- **A conversation with code blocks no longer freezes while you scroll it** ([#58](https://github.com/0xda7/kestrel/issues/58))... every code block, and every panel of a tool call, carried a scroll view of its own, and each one re-tiled on every geometry change while scrolling. On macOS 15 that could leave the app unresponsive for half a minute. Long lines now wrap to the bubble and the expand button still opens the full-width view.
- **Quitting the app always stops the engine.** With the prompt cache enabled the engine was told to stop only after the app had finished saving its cached prefix, and that save could not finish once the app was on its way out, so the engine stayed running and holding video memory until you noticed it. The prefix is still saved on the way out, now with a time limit that the shutdown never waits past.

### Improved
- **The window no longer stalls for a few seconds on launch.** The model menu was reading the header of every model in the folder while it drew, which on a folder of large models meant a spinning cursor before the app was usable. The headers are now read in the background and the menu fills in as they arrive.
- **Scrolling away from an answer while it is being written no longer rebuilds it.** The typewriter and the plain view were two separate branches, so stepping away threw the formatted text away and built it again from scratch.

## [0.84.1] - 2026-08-14

### Fixed
- **An upscaled image is saved next to the original**, instead of landing in the models folder. Upscaling a photo from anywhere on the disk left the result among the model weights, and upscaling a generated image produced a file the "delete images on app close" option then wiped. The name also states the size you asked for, ×2 or ×4, rather than always ×4, and an existing file is never overwritten.
- **Scrolling the chat no longer gets stuck on an answer about code** ([#58](https://github.com/0xda7/kestrel/issues/58))... a paragraph mentioning two shell variables, or two prices, was read as a formula and handed to the formula renderer, which turned the text into unreadable maths and swallowed the mouse wheel. Only what really looks like a formula is treated as one now, and a formula or diagram in the middle of a conversation passes the wheel through to the chat.
- **Engine errors are shown in your language.** Every diagnostic the engine produces was being printed with the Spanish and the English text one after the other, separated by a slash, in the same line. There are thirty of these messages and all of them read that way.
- **A failed engine no longer spills its whole explanation across the toolbar.** The state now shows a warning triangle and the word Error, with the full diagnosis when you hover it.
- **The menu bar icon tells a crashed engine from a stopped one.** They looked identical, which mattered because a crash is the one thing worth noticing while you are working in another app. Starting has its own icon too, and the icon now announces its state to VoiceOver.
- **The video studio says it is preparing the frames** instead of looking as if nothing had been generated during the moment between the run finishing and the frames being ready.

### Improved
- **Scrolling back through long code answers is smoother.** The syntax colouring of a code block was recomputed every time the block came back into view; it is now kept.
- **Video generation needs 6.7 GB less video memory, and image generation 1.6 GB less.** The text encoder was staying on the card for the whole run after finishing its work in the first seconds; it now waits in system memory. On a 12 GB card this is the difference between 480p and larger formats.
- **Images and video are generated 2 to 3% quicker**, using a matmul shape better suited to them than the one tuned for reading prompts. The result is identical.
- **The upscaler asks before it starts.** Choosing files now queues them, with a separate button to run, and every finished image of a batch stays one click away under the comparison.
- **Buttons that show only an icon tell a screen reader what they do**, and the upscale comparison can be moved with the keyboard rather than only by dragging.
- **The chat text size is in the View menu**, so the shortcuts are visible and work everywhere in the app instead of only inside the chat.
- **The memory estimate accounts for splitting by tensors**, which reserves a working buffer per card and per reduction step.

## [0.84.0] - 2026-08-13

### Added
- **Video generation, and it is experimental.** Treat this as a first cut, not a finished feature: a third mode next to Chat and Images turns a description into a short clip, with Wan 2.1, Wan 2.2, LTX-2 and HunyuanVideo in the model list and the download sizes stated before you commit to one. The result arrives as individual frames you can scrub through, and exports to mp4. What to expect before you try it: a few seconds of video take minutes, a clip of 49 frames at 480p already fills a 12 GB card, and only the smallest model (Wan 2.1 1.3B) fits one at all. The rest ask for 24 GB or more. Longer clips and higher resolutions fail rather than degrade, and the frame count has to be one of the values offered. Expect the settings and the defaults to move in the next releases.
- **An image upscaler that also takes your own photos.** Images now has Create and Upscale tabs; Upscale enlarges anything you pick, several files at a time, and shows the before and after under a slider you drag to compare. Three models: one trained on real photographic damage, one for generated art, and your own file if you have a favourite.
- **The image being generated is now visible while it is generated**, refreshed every few steps, instead of a progress bar and a wait.
- **The benchmark history records whether Infinity Fabric Link was on**, so a shared result can be told apart from one measured with the bridge off.

### Fixed
- **Video no longer comes out as noise on AMD cards.** The 3D convolution the video decoder needs had no Metal implementation, so it fell back to a version slow enough that the card gave up mid-frame and returned whatever was in memory. Decoding a clip went from about three minutes to nineteen seconds in the process.
- **Infinity Fabric Link says when it will do nothing.** Turning it on while splitting by layers has no effect, because the transfer it accelerates only happens when splitting by tensors; the setting now says so instead of looking active.
- **The memory estimate accounts for splitting by tensors**, which reserves a working buffer per card and per reduction step that was not being counted.

### Improved
- **The chat redraws less while an answer streams in**, and file edits in tool results no longer re-split their text on every token.

## [0.83.23] - 2026-08-13

### Fixed
- **The engine starts again on macOS 15 and earlier**... the released binaries are built on the newest macOS and were tied to it, so once the engine update in 0.83.22 began calling a routine that only exists there, the engine quit at launch on every older system. It is now built for the same macOS the app itself asks for, and packaging refuses a binary that is not.

## [0.83.22] - 2026-08-13

### Added
- **More model families run**... the engine update brings MiniMax-M3, GLM-5.2 with vision, Granite-Switch, Nanbeige and Muse Glimmer, and multi-token prediction now works on Nemotron, Qwen3-Next, GLM-4.7-Flash and DeepSeek V3.2.
- **Models built around a Hadamard transform run on GCN and Vega cards too**... the transform assumes lanes come in groups of 32, and those cards group them in 64.
- **Every conversation can be deleted at once**, from the chat settings or the menu next to the chat search box. Projects and their prompts are kept.
- **The installer window is a designed one.** Opening the DMG now shows the app and the Applications folder on subtle glass landing zones over an obsidian hardware composition in the app's colours, with an arrow between them, and the disk carries the app's icon. The layout ships as a saved window arrangement, so the release built by CI looks the same as one built by hand.
- **The chat text has its own size**, with ⌘+ and ⌘− while chatting, ⌘0 to go back, and a slider in the chat settings. It grows the messages and the input field from 80% to 200%, and leaves the rest of the interface where it is.
- **The interface answers to the accessibility settings of the system.** Buttons that show only an icon now tell a screen reader what they do, and the translucent surfaces turn solid when "Reduce transparency" or "Increase contrast" is on.

### Fixed
- **Mixture-of-experts models no longer crash when split between card and processor**... a step handing more than thirty inputs to the next one overflowed a fixed-size list, which is reachable on Gemma 4, Qwen and DeepSeek.
- **Memory is given back when a model is unloaded**... serving several models from one process kept the previous model's memory reserved if that model had never run anything on the card.
- **Some layer widths no longer normalise to the wrong value**... a row whose length left a partial group of lanes dropped part of its sum, so the average and variance for that row came out wrong.
- **The benchmark loads the model the way the server does**... it ignored the memory options and always loaded unlocked, so it was not measuring the configuration it reported, and the shared result recorded a fixed value instead of the real one.
- **Locking the model in RAM no longer switches off memory mapping behind your back**... the updated engine folds both options into a single setting where the last one given wins, so on the Macs that keep mapping on, turning the lock on silently disabled it.
- **Answers no longer stall in clients that reuse a conversation**... reading a prompt very similar to the previous one could count the reused tokens wrong when a draft model was in play.

### Improved
- **Predictable answers arrive 3 to 5% faster**... the draft head gave up whenever acceptance fell below a bar that sat above what real content reaches, on every card and not only the older ones.
- **Prompts are read 3 to 5% faster on GCN and Vega cards**... the wide matmul tile was measured on RDNA 2 and loses on the older ones from 256 tokens up, so they keep the narrow one.
- **Serving several models chooses better which one to unload**... it now drops the least recently used instead of an arbitrary one, and never a model that is answering.
- **Both engines move to current upstream**... the language engine had drifted 329 commits behind and the image engine four releases of its shared core, which also carries the security updates of the bundled web stack. Prompt and generation speed measure identical on dense and mixture-of-experts models.

## [0.83.21] - 2026-08-12

### Improved
- **Prompts are read 2 to 3% faster on dense models.** The matmul cleared its 32 running totals before every pass over the weights; the first product of each pass now writes into the total instead, leaving nothing to clear. llama-2-7B Q4_0 goes from 919 to 949 tokens per second and Qwen3-8B Q4_K_M from 785 to 803, with identical output. Mixture-of-experts models gain about half a percent.

## [0.83.20] - 2026-08-12

### Fixed
- **Logs now say which card each GPU slot is, and which architecture the engine was built for.** macOS renumbers the GPUs on every reboot, so a slot number on its own did not identify the card a log came from, and on a machine with several cards there was no way to tell afterwards which ones a run had used. Each startup line now carries the device name and its peer group. The version line also reported the architecture of the machine that built the engine rather than the one it runs on, so a release built on Apple Silicon described its Intel binary as arm64.

### Improved
- **Short prompts whose length does not divide evenly are read up to 18% faster.** The matmul reads tokens 64 at a time, so a prompt ending 32 or fewer past a multiple of 64 paid for a half-empty group: 96 tokens took as long as 128. Those sizes now use the 32-token tile, which covers them exactly. At 96 tokens the gain is 10% on Q4_K, 12% on Q6_K and Q8_0 and 18% on Q4_0, and a 67-token chat request reads its prompt 13% faster. Ten weight formats were measured and all of them gain, except the 1 and 2-bit IQ formats past 128 tokens, where the narrower tile costs more in repeated dequantization than the padding it saves, so those keep the old one there. Sizes that already divided evenly, and prompts of 512 tokens or more, are untouched and measure identical.

## [0.83.19] - 2026-08-12

### Faster
- **Prompt processing is faster on eight more weight formats.** The wide matmul tile only ran on nine of them, so common quants like Q4_0 and the IQ family fell back to the narrow one. llama-2-7B Q4_0 goes from 878 to 915 t/s (+4.2%) and Qwen3-8B Q6_K from 742 to 764 (+2.9%), with identical perplexity. Narrow matrices keep the old tile, which measured faster for them.

### Fixed
- **Stopping an answer no longer breaks the rest of the conversation in external clients**... interrupting a reply mid-stream left the client holding a turn the server then refused, so every later message in that conversation came back as an error until the history was deleted by hand. A finished turn carries a marker that an interrupted one never gets, and the server was treating that marker as required even though it is optional.

## [0.83.18] - 2026-08-10

### Improved
- **Reading a short prompt is up to 9% faster**... the wide matmul tile splits a work group into half as many pieces, so it only pays off once there are enough tokens to keep the GPU busy, and it was being used at every size: prompts of 64 tokens lost 9% to it on 8-bit and 5-bit models. It now waits for 192 tokens, and 4-bit K-quant models, the most common kind, join it above that size for 2% more on long prompts. Perplexity is unchanged.

## [0.83.17] - 2026-08-10

### Added
- **Multi-GPU can now split each layer between the cards instead of handing them out whole**... splitting by tensors puts both GPUs on the same token, so prompts are read far faster and, on a model of tens of GB, generation is faster too: a 27B on a dual card went from 281 to 377 prompt tokens per second and from 8.1 to 11.6 generated. Pick it in Settings, next to the fast hand-off it needs, which is on by default whenever a model is split. Splitting by layers stays the default and is still the faster of the two on models that fit comfortably.

### Improved
- **Splitting by tensors generates 26% faster, and now covers more than two GPUs**... each hand-off between cards opened one command buffer to carry the data and a second one to add it in, and creating them cost as much as the copy itself, so the addition now goes into the buffer the copy already opened. Three or more cards were also falling back to a generic reduction that submits a whole graph per addition, and now use the same fast path as two: 24% more generation on three devices and 12% on four. Output is identical token for token.
- **Each transfer between cards is picked for what it is doing**... the Infinity Fabric copy is ahead when reading a prompt and the event hand-off when generating, and they were tried in a fixed order that gave up a fifth of the generation speed. The engine now chooses per batch.

## [0.83.16] - 2026-08-06

### Improved
- **Scrolling up during a long answer now holds the text still**... the chat followed the stream to the last word written, so reading a long reply while it was being written meant chasing moving text. Scrolling far enough that the answer's last lines leave the view now freezes it where you left it and generation carries on off screen; nearer than that it keeps following, so a small scroll never looks like a stall. The floating button, tinted while there is more waiting, takes you back to the end and resumes following, and so does scrolling there yourself; coming back lands on the text as it stands, instead of typing out everything that piled up at several times the real speed. Only a scroll of your own changes any of this, so a turn finishing never moves the view.
- **Scrolling back through a long conversation no longer stutters**... every message that left the view was formatted again from scratch on the way back, and formatting a single paragraph costs about 0.13 ms: four messages arriving in the same frame spent 7 ms of the 16 a frame has, which is where the catching came from. Formatted paragraphs are now kept around, and those same four cost 0.012 ms.

### Fixed
- **The button that jumps to the end of a conversation no longer misses clicks**... only the arrow itself took the press, so anything landing on the rest of the circle did nothing.

## [0.83.15] - 2026-08-06

### Added
- **Downloaded models say when their repo has re-published the file**... the app already remembered where each model came from, and now compares it against the checksum Hugging Face publishes for that file: My models flags the difference and offers to download it again, replacing the local file only once the new one verifies.
- **Model cards and model menus show what each GGUF brings**... experts, vision projector, multi-token prediction head and DFlash draft are now visible where you pick a model, instead of only where each one is configured.

### Improved
- **Models and Logs look and behave the same everywhere**... one button and segmented-control identity, tinted with the accent picked in Settings, uniform model cards, and proper empty states.
- **Better filters**... My models filters by vision, MTP, DFlash or experts, and the Hugging Face browser sorts by trending, downloads, likes or last updated.
- **Browsing and the model grid are quicker**... badges and download checks no longer hit the disk on every redraw, and long file lists render as you scroll.

## [0.83.14] - 2026-08-06

### Improved
- **Speculative decoding stops running a whole draft block whose output nobody reads**... after each accepted token the draft head was re-run end to end to keep its cache in step, including the attention, feed-forward and output stages, when only the cached keys and values are ever used again: that pass now ends once they are written, going from 50 graph nodes to 20, with byte-identical output. A 4B model gained 0.6% on the content where speculation struggles, which is where those catch-up passes are most frequent, and 0.4% where it already works well. Mixture-of-experts models measured unchanged, the saving diluted by a token that costs twice as much.
- **Two-GPU tensor split now picks the faster transfer for each kind of hand-off**... the event-based transfer and the Infinity Fabric peer copy were tried in a fixed order, so enabling both meant the peer copy always won even where it is slower. Tensor split now prefers events, measured 24% faster in generation on a dual Vega II, while the per-layer hand-off keeps preferring the peer copy, which is the one ahead on prompt processing.

## [0.83.13] - 2026-08-05

### Improved
- **Speculative decoding costs much less on the content where it does not help**... while acceptance stays low the engine disengages, but it kept the draft cache in step one decode per token and only disengaged below 50% acceptance, under the 54% break-even measured on this hardware: those catch-ups are now replayed in a single batch before the next attempt, and a 4B model on technical prose went from 58.5 to 60.5 t/s against 64.6 without speculation. Predictable content, where it does help, is unchanged at 91.4 t/s against the same 64.6.
- **Speculative decoding no longer writes rollback state a model cannot use**... models with recurrent layers save one state checkpoint per token the draft may need to undo, and saved the full set on every pass, including the single-token ones where nothing can be undone: those passes now write 48 state copies instead of 96 and generation gained 1.3%, with identical output and identical acceptance.

### Fixed
- **The automatic parameter fit no longer reports `abort` with `--split-mode tensor`**... it is not implemented for that mode, so the model always loaded normally with the parameters as given, but the wording read like a fatal error.
- **The GCN/Vega startup line no longer under-reports which formats decode on the GPU**... it named six quantization types while the engine covers twenty, Q4_0 among them, which made benchmark reports look like they had fallen back to the CPU.

## [0.83.12] - 2026-08-05

### Fixed
- **Tensor-split peer transfers no longer allow the sending GPU to overwrite data still being read**... the receiving queue now signals completion back to the sender before that source can be reused. The two-queue regression that produced corrupted text in three out of three runs now matches the generic transfer path byte for byte.

### Improved
- **Tensor split now uses Metal's native two-GPU all-reduce when the tensors are compatible**... eligible reductions copy into reusable private scratch buffers and encode the addition directly instead of submitting a one-node graph per GPU. It handled all 9,360 reductions in a 128-token validation run, while unsupported shapes keep the existing fallback.

## [0.83.11] - 2026-08-04

### Improved
- **Models load four times faster with `--split-mode tensor`**... each split tensor was uploaded one row at a time, and every row paid for its own command buffer and its own wait: Qwen3 8B went from 12.6 to 3.0 seconds, which is what the same model takes on a single GPU.
- **Generation is faster with `--split-mode tensor`**... the ~150 graphs submitted per token each created, dispatched and committed extra command buffers that had nothing left to encode: Qwen3 4B went from 33.7 to 39.0 t/s, with identical perplexity.

## [0.83.10] - 2026-08-03

### Fixed
- **Models with very large activations no longer produce garbage on AMD GPUs when Flash Attention is off**... the tiled matrix multiplication accumulated attention products in half precision, which overflowed to infinity and left the softmax as NaN: Qwen2.5 1.5B answered `@@@@@` and now answers normally.

### Improved
- **Long prompts are much faster on GCN/Vega**... attention during prompt processing was decomposed into separate matrix multiplications there, because the blocked Flash Attention kernel had only been validated on 32-lane GPUs: on a Radeon RX Vega 64, Qwen3 4B went from 295 to 457 t/s at 8k of context, and Llama 3.2 1B from 917 to 1553 t/s, with identical perplexity.
- **More operations run on the GPU on GCN/Vega**... sums, argmax, count-equal and the SSM scan were gated on a 32-lane reduction and fell back to the CPU: they now size their reductions and shared memory by the detected 64-lane width. Argmax matters for speculative decoding, and the SSM scan for Mamba-style models.
- **Ternary Q1_0 and Q2_0 models generate on the GPU there too** ([#41](https://github.com/0xda7/kestrel/issues/41))... they loaded and processed prompts on the GPU but decoded on the CPU, because their matrix-vector kernels split work across a fixed 32 lanes.
- **Fused Q/K/V decode covers Q2_K on GCN/Vega**... the specialization was held back to 32-lane GPUs while its matrix-vector kernel was ported, which finished in 0.83.9.
- **Qwen3-VL, Qwen3.5 and Qwen3.6 models now reuse the prompt cache and can shift context** ([#52](https://github.com/0xda7/kestrel/issues/52))... the engine refused every cache shift on these models, so editing the beginning of a prompt reprocessed all of it: an 821-token prompt whose opening note was deleted is now reused whole instead of processed again.
- **BF16 models and vision towers are faster on AMD GPUs**... their matrix multiplications now accumulate in float instead of emulated bfloat: prompt processing measured 77% faster on Qwen3 0.6B BF16, and a BF16 vision encoder went from 8.6 to 7.6 seconds per image on a Radeon RX Vega 64.

## [0.83.9] - 2026-08-02

### Improved
- **Q2_K, Q3_K and IQ models now generate on the GPU on GCN/Vega**... their matrix-vector kernels read the detected 64-lane SIMD width instead of a hard-coded 32, so generation no longer falls back to the CPU: Qwen3 4B Q3_K_M went from 3.96 to 44.04 t/s on a Radeon RX Vega 64 (8 GB).
- **MXFP4 models, including gpt-oss, decode on the GPU there too**... the same width fix plus a value table sized by the real width, measured 18.2 t/s generation and 191 t/s prompt processing on gpt-oss 20B with the experts of 16 layers kept on the CPU, also on a Radeon RX Vega 64 (8 GB).

## [0.83.8] - 2026-08-01

### Added
- **TurboQuant KV cache is back in the bundled engine**... Turbo3 and Turbo4 now work without the retired experimental binary, including cooperative GPU writes, cache reuse and context shifts. The AMD attention path covers regular and padded head sizes from 128 through 640 on both wave32 and wave64 GPUs. Turbo4 is recommended from 4B models upward; Turbo3 trades more quality for memory and is intended for larger models and very long contexts.

### Improved
- **Batched generation is substantially faster on GCN/Vega GPUs**... the small-batch matrix-vector kernels now use the detected 64-lane SIMD width instead of being limited to wave32. Across the validated model set this raised generation by about 60% and prompt processing by about 35%, with output matching the previous path.
- **Decode projections are fused on GCN/Vega too**... compatible Q, K and V matrix-vector operations now share one Wave64 dispatch. Llama 2 7B Q4_0 generation improved from 55.57 to 57.37 t/s (+3.2%) with identical output; Q4_K/Q6_K models also pass deterministic A/B validation.
- **Long-context generation uses all available Wave64 workgroups**... attention for 256-, 512- and MLA 576/512-wide heads can split a long KV cache into 32 parts and merge them safely on a 64-lane GPU. GLM-4.7-Flash at 4096 context improved from 7.85 to 10.69 t/s (+36.2%).
- **Long prompt attention is optimized for GCN/Vega**... the parallel-prefill kernel now runs on Wave64 where its logical 16-lane groups are valid. Qwen3.5-4B at pp2048 improved from 542.44 to 567.76 t/s (+4.7%).
- **Dense prompt matrix multiplication overlaps tile loading with computation**... KestrelGEMM now double-buffers dense tiles, measured +2.5% on an 8B model and +6.5% on Llama 2 7B, while keeping the existing path for MoE workloads where this scheduling regressed.

### Fixed
- **Wave64 vision attention no longer corrupts 72-wide heads**... the kernel now pins the same safe 16-lane logical subgroup used by the validated wave32 path instead of deriving an invalid reduction shape from the physical width.
- **Large-batch perplexity remains finite on Vega**... the previous context-4096 reproduction that produced NaN now completes six WikiText-2 chunks at `PPL 4.3980 +/- 0.08084`, with the model offloaded to Metal.
- **Image-to-image generation runs correctly on Vega**... SDXL Turbo now completes VAE encode, diffusion and tiled VAE decode on the GPU at 512x512. The validated run kept all 6.6 GB of model parameters in VRAM and loaded its matrix kernels at the native 64-lane width instead of moving the workload to CPU.

## [0.83.7] - 2026-07-30

### Improved
- **DFlash keeps draft logits on the GPU for greedy decoding**... Metal now computes one argmax per draft row and copies only the token ids instead of several full 248K-vocabulary rows, measured 68.39 → 70.72 t/s (+3.4%) on Qwen3.5-4B Q4_K_M with byte-identical output; DFlash now beats the 62.35 t/s autoregressive base by 13.4% and can activate automatically on dense/full-GPU models when its memory plan fits.
- **MTP now activates on dense and full-GPU models too**... the embedded head no longer requires `ncmoe > 0`; measured 79.51 vs 62.46 t/s autoregressive (+27%) on dense Qwen3.5-4B MTP Q4_K_M with 86.25% draft acceptance.
- **Speculative decoding no longer regresses on unpredictable content**... MTP and DFlash stop drafting when recent acceptance drops and re-probe periodically, so a low-overlap turn falls back toward autoregressive speed instead of paying the full draft cost, keeping the gains on predictable content.
- **Faster batched generation on Q4_K models**... the kernel keeps the quants raw and applies the scale once per chunk instead of expanding every value to a float first, measured 18% faster with four concurrent requests.
- **The same kernel reads each block's scales once instead of twice**... they were fetched again for every chunk of the block, measured a further 10% with four concurrent requests and 12% with eight.
- **And it unpacks each weight once instead of once per column**... the quant was masked and converted for every column that reuses it, measured a further 3%.

## [0.83.6] - 2026-07-28

### Improved
- **Faster generation when the engine serves several requests at once**... the batched matrix-vector kernel loads each activation chunk once for two rows instead of once per row, measured 12% faster with four concurrent requests on a dense Q4_K model.

### Fixed
- **Benchmark output now names the Kestrel version that produced it**... the footer only carried the upstream build id, which stays the same across releases that change our engine, so a pasted result could not be attributed to a version.
- **The Infinity Fabric confirmation line no longer repeats**... it printed once per model load, filling a benchmark log with one copy per row.

## [0.83.5] - 2026-07-27

### Changed
- **Benchmark runs now identify the Kestrel version that produced them**... the version is saved with each new result and shown in both the recent comparison and full history, so performance from different engine releases is not mistaken for the same build.
- **Much faster prompt processing on short prompts**... batches of 32 tokens or fewer now use a token tile they can actually fill, instead of computing padding: measured 34% and 32% faster at 16 and 32 tokens on a dense Q4_K model, and 27% and 24% on a dense Q5_K one. It applies to every quantization. Long prompts are unaffected, they already fill the tile. This is the path a chat turn takes once the cache is warm, where only the new tokens are processed.
- **Faster prompt processing on every quantized model**... the tiled matmul and its MoE variant write the dequantized tile in vector stores instead of one value at a time: measured 3.5% faster on a dense Q4_K model, 4.4 to 6% on MoE models that fit in VRAM, and 11.8% on a 35B MoE with experts offloaded to CPU.
- **Faster generation on K-quant models**... the q4_K and q5_K matrix-vector kernels read their quants in wide loads instead of one access at a time, measured about 1.5% faster generation on a dense Q4_K model.

## [0.83.4] - 2026-07-23

### Changed
- **The Infinity Fabric peer transfer now prints a confirmation line in the log**... the "peer transfer enabled" line shows at the normal log level so you can verify the path engaged, and the experimental first-copy probe from 0.83.3 (never validated on bridged hardware) is removed so it cannot disable the copy on a transient fault.

## [0.83.3] - 2026-07-23

### Added
- **Infinity Fabric Link for multi-GPU splits (experimental, opt-in)**... a new setting copies layer activations directly between GPUs that share a Metal peer group (a W6800X or Vega II Duo) instead of through system RAM; it can speed up prompt processing on some bridged multi-GPU configurations and does not change generation speed.

## [0.83.2] - 2026-07-23

### Fixed
- **The context-usage bar is now per chat**... it follows the open conversation and persists with the saved cache, instead of one shared value that only cleared when the app was reopened.
- **Multi-GPU env flags now appear in the startup log**... `KESTREL_MGPU_PEER`, `KESTREL_MGPU_EVENTS` and the device list show in the engine's env line, so an opt-in transport is verifiable from a pasted log.

## [0.83.1] - 2026-07-23

### Improved
- **Multi-GPU layer splits can use Infinity Fabric Link (experimental, opt-in)**... with `KESTREL_MGPU_PEER=1` and two AMD GPUs in the same Metal peer group, layer activations move directly between their private VRAM buffers instead of round-tripping through system RAM. Off by default while it is validated on bridged hardware.

### Fixed
- **Generated SVG cannot inject active markup into the chat**... SVG blocks now load as isolated image resources instead of relying on regex-based HTML filtering.

## [0.83.0] - 2026-07-22

### Added
- **The native chat was rebuilt to match the llama.cpp chat experience**... agent tools that read, edit and run files and commands with per-step permission, a sandboxed JavaScript tool, richer Markdown rendering, advanced chat settings, per-message metrics, conversation forking, and audio, video attachments.
- **Model Context Protocol (MCP) support**... connect external MCP tool servers over HTTP/SSE or WebSocket (for example a web-search server) and the model can use their tools in chat, each call gated by permission.
- **Voice dictation in chat**... the microphone button transcribes your speech straight into the message box on-device (Apple's Speech framework, nothing leaves the Mac), and now offers to dictate or record audio for the model depending on what the model supports.
- **MoE experts adjust from the server panel**... raise or lower the CPU experts without opening Settings, on the main server and each added one; the control only appears for MoE models.

### Improved
- **The chat shows the model's real capabilities** (text, vision, audio, video) in the parameters panel, not only in router mode.
- **Every advanced chat setting now carries bilingual help**, and the image-size field is clamped to a valid range.
- **Videos warn about their token cost before sending**... a clip fills the context fast (~1,000 tokens per second at 1080p), and the estimate now accounts for its length and resolution.

### Fixed
- **A tools request that overflows the context no longer reports a bogus video error**... it now names the real cause and points at the context size.

## [0.82.8] - 2026-07-22

### Improved
- **Generation is faster deep into a conversation on AMD**... attention splits each 128-wide head's cache row across half as many lanes, +1.1% at 8k of context.
- **The same speedup reaches 64-wide attention heads**... models like Llama-3.2 split those cache rows too, +3.5% at 8k of context.
- **Small models generate faster**... the matmul now picks a wider row tile when the matrices are small, +1.5% on Llama-3.2-1B.

### Fixed
- **Generation no longer garbles on GCN/Vega GPUs with 128- or 512-wide attention heads**... the wave64 flash-attention kernel was built for a different simdgroup count than the host dispatched, corrupting the merge on models like Qwen3 and Gemma 4.
- **Vision decode no longer garbles on the 72-wide attention path**... the SigLIP/Qwen3-VL tower's head size fell on a reduction that assumed a power-of-two width; it now runs correctly (latent, only the encode path was ever reached in practice).

## [0.82.7] - 2026-07-21

### Improved
- **Generation is much faster deep into a conversation on AMD**... attention was giving each query head a single threadgroup and walking the whole cache from it, which left most of the GPU idle on models with few heads; at 8k of context Gemma 4 E2B goes 36 → 95 t/s, Gemma 3 4B 56 → 78, Qwen3.5-9B 37 → 45 and Qwen3-8B 40 → 46.
- **Narrow attention heads no longer waste half of each simdgroup**... models with 64-wide heads (Llama 3.2, gpt-oss) were computing at the cost of a 128-wide one, and now run two cache rows at once for the same work.

## [0.82.6] - 2026-07-21

### Improved
- **Long prompts are much faster on AMD**... attention now streams the KV cache through a blocked Metal kernel instead of writing the whole score matrix out to VRAM and reading it back three times; at 8k of context Qwen3-8B Q4_K_M goes 395 → 470 t/s of prefill, Qwen3.5-9B 484 → 550 and Gemma 3 4B 1068 → 1246, and the deeper the conversation the more it helps.
- **Images are described faster**... the vision tower runs its attention on that same kernel, cutting the encode of a 512x512 image from 228 to 129 ms on an RX 6700 XT.
- **Generation is faster on Q5_K and Q4_0 models**... both were splitting work across simdgroups the way other quants want it, which cost Q5_K 11.5% of its generation speed on an RX 6700 XT.
- **Prompt processing is faster on the lighter quants**... Q4_0, Q5_0, Q8_0 and the rest of the cheap-to-dequantize types now get their own matmul kernels with a wider tile per lane, up to 16% faster depending on the type.

## [0.82.5] - 2026-07-20

### Improved
- **Prompt processing is much faster on AMD**... the Metal matmul now covers a 64x64 output tile per threadgroup instead of 64x32, cutting how many times each weight is re-read; Qwen3-8B Q4_K_M goes 480 → 692 t/s of prefill on an RX 6700 XT, with generation unchanged.
- **K-quant models dequantize with far fewer loads**... Q4_K and Q5_K now read each 16-byte window with a single 128-bit load instead of eight 16-bit ones; a 9B Q5_K_M gains a further +13% prefill.

### Changed
- **The AMD stability switch is gone from Settings**... the engine now turns the Metal concurrency off by itself on discrete GPUs, so there is no toggle left to get wrong (`GGML_METAL_CONCURRENCY_ENABLE=1` forces it back on for testing).

## [0.82.4] - 2026-07-18

### Added
- **Ternary Q2_0 models now load** ([#41](https://github.com/0xda7/kestrel/issues/41))... mainline's Q2_0 type runs Prism ML's Ternary Bonsai GGUFs on Metal instead of failing with "invalid ggml type 42".
- **Manual vision projector selection** ([#35](https://github.com/0xda7/kestrel/issues/35))... pick a specific `mmproj`, keep auto-pairing, or turn vision off, from each model card.
- **DFlash speculative decoding (experimental)**... a downloaded per-model draft with Off/Auto/Forced modes; Auto only engages on MoE with CPU-offloaded experts, up to +21% generation on an RX 6700 XT.
- **DFlash sizes itself to the GPU**... Auto budgets the weights, both KV caches and the VRAM reserve before launch, then offloads draft layers or stays off, and warns if VRAM stays above 95%.

### Changed
- **The vision projector no longer downloads with the model**... a separate button fetches the `mmproj` on demand, so text-only users skip the file.
- **On AMD the KV cache picker offers only the fast types** (f16/q8_0/q4_0)... the rest have no AMD Flash Attention kernel and ran ~3.7x slower.
- **The DFlash control shows when it is actually running**... the bolt lights up with the live draft-acceptance rate only when the engine truly engaged the draft, not just when Auto is picked.
- **Sharing a benchmark uses the benchmark's own config**... the share panel publishes the settings shown in Run benchmark, not the global ones.
- **Downloaded models remember their source repo**... for on-demand sibling downloads (projector, DFlash draft).

### Fixed
- **An unsupported quantization gives a clear reason**... a model the engine can't read now says the quant isn't supported instead of "model file damaged or incomplete".
- **Persisted KV caches survive a KV-type change**... slot files are kept per KV type, so switching f16↔q8_0 cold-prefills cleanly instead of logging a failed restore.

## [0.82.3] - 2026-07-17

### Added
- **Share your benchmarks to [northlatchlabs.com/kestrel](https://northlatchlabs.com/kestrel) from the app**... Benchmarks → Share with the community runs the standard workload and, after you review the exact data, submits it signed per-install (no account needed); opt-in, nothing leaves your machine until you confirm.

### Fixed
- **Image generation no longer aborts on AMD GCN/Vega (wave64) GPUs** ([#39](https://github.com/0xda7/kestrel/issues/39))... an op the wave64 backend has no kernel for (e.g. the VAE encode's small matmul in img2img) now falls to CPU instead of crashing the whole run.
- **Added servers now follow the global Settings** ([#40](https://github.com/0xda7/kestrel/issues/40))... they used to freeze a snapshot at creation, so changing e.g. Context never reached them; now they inherit everything except the fields you change on their own card (a pin-slash button restores full inheritance), and the card gained a Context row.

## [0.82.2] - 2026-07-17

### Improved
- **MoE generation with offloaded experts is faster again**... staged expert uploads now ride the compute queue instead of waiting on each one; +2% to +14% depending on how many layers are on the CPU (35B at ncmoe 24: 23.8 → 27.0 t/s), output byte-identical, validated across five MoE models.

### Added
- **Experimental multi-GPU hand-off over shared events** (`KESTREL_MGPU_EVENTS=1` in Extra arguments)... the layer hand-off between cards stops draining both GPUs and round-tripping the CPU on every token; off by default, for multi-GPU testers.

### Fixed
- **The real-generation benchmark's prompt speed is meaningful again**... its prompt was too short to be a real prefill, so it read far below the true number; it now uses a ~512-token prompt.

## [0.82.1] - 2026-07-16

### Added
- **Real-generation benchmark**... measures against a real llama-server the way the chat runs, MTP included (the raw benchmark under-reports MoE MTP models by 25-47%): one discarded warm-up, three repetitions, median.
- **Context depth in Benchmarks (-d)**... measures speed deep into a conversation instead of only at an empty context; the workload fields (-p/-n/-d) now sit behind an "Advanced" check.
- **MTP acceptance in the chat**... each response shows the fraction of drafted tokens that were right, next to its speed.
- **The Server card names the current bottleneck**... VRAM bandwidth (full-GPU) or RAM bandwidth (MoE experts on CPU), so it's clear what upgrade would actually help.
- **`KESTREL_MOE_PROFILE=1` in Extra arguments**... logs the engine's host↔GPU traffic every 5 s in the server log, for diagnostics.

### Improved
- **MoE generation with offloaded experts is 3-5% faster**... the engine batches each CPU layer's reads from the GPU into one round-trip; output is byte-identical, validated across six MoE models.

### Fixed
- **"Remember conversations" is no longer blocked by vision-capable models**... it engages whenever possible and only skips (silently) while the projector is actually loaded; turning the vision eye off re-enables it.

## [0.82.0] - 2026-07-15

### Removed
- **The experimental TurboQuant engine is gone**... the bundled engine matches it on a dense Qwen3-8B (474 vs 475 t/s prompt).
- **The `turbo2/3/4` KV cache types go with it**... a saved one falls back to a standard type.

### Improved
- **Conversation persistence now works on the bundled engine**, where it was limited to the experimental one... reopening an 8.6k-token prompt after an engine restart takes 0.9 s instead of 24.8 s.
- **Vision models keep Flash Attention on the GPU**... describing an image costs 248-358 MB of VRAM instead of 3.4-4.7 GB.
- **Browse reads each candidate's GGUF header** ([#36](https://github.com/0xda7/kestrel/issues/36))... a Mixture-of-Experts model whose filename hides it is no longer sized against full VRAM.
- **The engine stamps the Kestrel version in its startup log**... llama.cpp's own build number only identifies the upstream commit.

### Fixed
- **Gemma 4 vision no longer crashes the server**... forcing Flash Attention on used to split the projector graph and bind a null buffer.
- **The engine picker no longer switches itself to "External"**... it stored a path, which differs between two installs that share one settings domain.
- **Model detection reads the GGUF header instead of the filename**... a renamed MoE keeps its VRAM estimate, and a split GGUF counts as one model.
- **The Models tab reflects your per-model expert offload**... the fit estimate follows the saved ncmoe and shows it as a chip.

## [0.81.67] - 2026-07-14

### Improved
- **MoE prompt processing on GCN/Vega now uses the tiled matmul** ([#29](https://github.com/0xda7/kestrel/issues/29))... expert layers were still going through the mat-vec kernels during prefill; `KESTREL_W64_MMID_PREFILL_DISABLE=1` in Extra arguments reverts to the old route.
- **Model names and speed estimates are clearer**... local GGUFs show readable titles, capabilities and quantization, while estimates now account for quant size and active MoE parameters.

### Fixed
- **Chat projects are easier to open and reorganize**... the whole project row responds to clicks, and conversations use a dedicated drag handle so moving them no longer conflicts with opening them.

## [0.81.66] - 2026-07-14

### Changed
- **The fast prefill route is now on by default for GCN/Vega cards** (#26, #29, #31; opt-in via `KESTREL_W64_PREFILL=1` in 0.81.65)... validated on Vega II with identical perplexity and up to 2.8x at pp16384; `KESTREL_W64_PREFILL_DISABLE=1` in Extra arguments turns it back off.

### Added
- **Projects in the chat sidebar**... folders that group conversations, pinnable like chats, with drag and drop and a shared system prompt.
- **System prompts per conversation and per project**... the conversation's wins, then the project's, then the global one; the parameters popover shows which applies.
- **Hourly update check**... the app silently re-checks while it stays open and lights the update badge; toggle in Settings.
- **Release notes in-app**... the Notes button now shows what changed from your version up to the latest in a popup; when up to date, the current version's notes (also from About, next to the version).

### Improved
- **The app icon is native on macOS 26**... rebuilt as a layered Liquid Glass icon (gradient background + chip glyph) with a rendered fallback for older systems.
- **The chat adopts the macOS 26 design language**... capsule and glass controls (new-chat, search, composer, project chips) using Liquid Glass on macOS 26 and translucent materials on 14-15.
- **The Benchmarks history stays smooth with long lists**... rows render lazily and skip redraws during runs.
- **Conversation titles**... smarter auto-titles and in-place renaming from the new header bar over the transcript.

### Fixed
- **Multi-GPU hand-off hardening** (candidate fix for #31)... the layer hand-off now drains the destination GPU before writing its input, and the fallback copy no longer issues an invalid cross-device blit.
- **Image generation no longer times out on eGPUs** ([#33](https://github.com/0xda7/kestrel/issues/33))... the image engine now gets the same private-VRAM buffer fix the LLM engine got in 0.81.30.
- **Chat text no longer cuts off with "…" on indented lines** at certain window widths ([#32](https://github.com/0xda7/kestrel/issues/32)).

## [0.81.65] - 2026-07-13

### Added
- **`llama-perplexity` ships with the bundled engine**... numeric validation A/Bs no longer require building from source.
- **GCN/Vega cards can try the fast prefill route** with `KESTREL_W64_PREFILL=1` in Extra arguments; it stays off there by default until testers validate it.

### Changed
- **The fast long-prompt prefill now covers every KV cache combination by default** (opt-in and keys-only in 0.81.64)... all f16/q8_0/q4_0 pairs take the route, worth up to +37% at pp4096 with fully quantized caches and growing with context (+90% or more at 16k); validated across head sizes 64-512 with no regression, and `KESTREL_QK_PREFILL_DISABLE=1` in Extra arguments turns just this route off.

## [0.81.64] - 2026-07-13

### Added
- **Experimental: faster long prompts with quantized-key KV caches on AMD RDNA** (up to +54% at pp4096, generation and quality unchanged)... q8_0/f16 and q4_0/f16 caches take the decomposed-prefill route of 0.81.63 when `KESTREL_FA_AMD_QKV_PREFILL_DECOMPOSED=1` is set in Extra arguments.

### Fixed
- **Row-sum and mean kernels no longer overflow their scratch memory on AMD GCN/Vega**, a silent-corruption risk for rows longer than 32 elements; the buffer now follows the hardware's real SIMD width. No change on other GPUs.
- **`GGML_METAL_WAVE64_SAFEMODE=1` now works as the app documents it**... the engine only read an internal name; it accepts both.

## [0.81.63] - 2026-07-12

### Improved
- **MoE auto-sweep leaves VRAM headroom**... it measures pp512/tg128, shows live samples and saves only the final recommendation, three `ncmoe` steps above the tight edge when safe.
- **MTP is automatic**... it activates only for GGUFs with an MTP head and offloaded MoE experts, avoiding measured regressions on full-GPU models.
- **Qwen3.5/3.6 decode uses one less Metal dispatch per GDN layer** by fusing SSM_CONV with its following SiLU activation.
- **Long-prompt prefill is faster on AMD RDNA** for head sizes 64/128/256/512 (up to 54% at pp4096), with no measured decode regression; quantized KV and wave64 keep Flash Attention.

### Fixed
- **MoE auto-sweep no longer hangs on verbose output** and now parses Metal VRAM sizes correctly.
- **BF16 decode is covered by the AMD wave64 GPU path** instead of falling back to CPU.

## [0.81.62] - 2026-07-11

### Improved
- **Mixed key/value quantized caches now run on the GPU on AMD**... a cache like q8_0 keys with f16 values (the recommended trade-off) was quietly falling back to CPU attention, because a same-type check rejected it before the AMD Flash Attention kernel could take it. That kernel handles keys and values independently, so mixed pairs now reach it. Measured on an RX 6700 XT, q8_0/f16 goes from CPU-fallback speed to 56 tokens/s, matching f16/f16. Works on both RDNA (wave32) and GCN/Vega (wave64) cards. Verified against the CPU reference across the key/value type matrix.

### Changed
- **The MTP toggle's help text now says where it helps**... multi-token prediction speeds up generation on MoE models with experts offloaded to the CPU, and can be neutral or a little slower on dense or full-GPU models. The tooltip reflects that, and the toggle still lets you enable it anywhere.

## [0.81.61] - 2026-07-11

### Improved
- **Qwen3.5/3.6 generation speed on AMD GCN/Vega cards (continued)**... the short convolution that runs in front of every Gated Delta Net layer was still executing on the CPU on wave64 cards, so each generated token crossed to the CPU and back for every one of those layers. That kernel needs no cross-thread reduction, so it now runs on the GPU with the rest of the layer. This is the piece 0.81.60 missed... the fused delta-net kernel moved to the GPU there, but the convolution beside it did not, which is why generation had not sped up on those cards. Verified numerically against the CPU reference; speed reports from GCN/Vega owners are welcome.

## [0.81.60] - 2026-07-11

### Improved
- **Qwen3.5/3.6 speed on AMD GCN/Vega cards**... the Gated Delta Net layers of these models now run their fused GPU kernel on wave64 cards (RX 500 series, Vega, Radeon VII) instead of the step-by-step fallback, which padded every generated token to a 64-token block. Since 0.81.58 these models were correct but slow on those cards; generation should now be several times faster. Verified numerically against the CPU reference; speed reports from GCN/Vega owners are welcome.

### Fixed
- **The MTP toggle no longer breaks models with a stripped MTP head**... many community quantizations remove the multi-token-prediction tensors but keep the metadata entry, and the app could read that as MTP support, making the server abort at startup with the toggle on. Detection now reads the metadata's real value, falling back to the tensor names, so only models that actually ship the head use speculative decoding.

## [0.81.59] - 2026-07-11

### Added
- **GPU Flash Attention for Llama 3.x and gpt-oss on AMD**... the AMD Flash Attention kernel now covers head size 64 and attention sinks, the two things these families needed, so their attention runs on the GPU instead of falling back to the CPU. Measured on an RX 6700 XT: gpt-oss-20b goes from 33.5 to 93.2 tokens/s with Flash Attention on (and now beats Flash Attention off, 90.3), Llama-3.2-1B from 72 to 250. Quantized KV caches ride the same kernel: gpt-oss with q4_0 keys and values holds 87 tokens/s. Verified against the CPU reference on 512 attention shapes.

### Fixed
- **Flash Attention no longer collapses to the CPU on uncovered models**... the AMD Flash Attention toggle used to force FA unconditionally, and any model the kernel didn't cover ran its attention on the CPU at ~3× the cost, silently. The toggle now lets the engine decide per model: GPU Flash Attention where the kernel covers it, cleanly disabled where it doesn't, the CPU path never. A quantized KV cache still forces FA on (the engine requires it), and setting Flash Attention to "on" manually keeps the explicit behavior.

### Deprecated
- **The experimental TurboQuant engine will be retired**... new improvements land in the official engine only, and the turbo2/3/4 KV quantization will be studied for integration there. The engine picker marks it, and selecting it shows a notice. It still works in this version.

## [0.81.58] - 2026-07-10

### Fixed
- **Qwen3.5/3.6 models no longer output garbage on AMD GCN/Vega cards**... on wave64 GPUs (RX 500 series, Vega, Radeon VII) the Gated Delta Net family produced endless repeated characters instead of text (#1, #25, #21). Two Metal kernels in that op chain assumed 32-lane SIMD groups: the cumulative-sum kernel read its group total from the wrong lane and wrote past its scratch memory, and the triangular solver left half the columns unsolved. Both now follow the hardware's real SIMD width, so these models run fully on the GPU on these cards. Other GPUs are untouched: on RDNA the fixed engine benchmarks identical to the previous release, output verified coherent across the whole model suite.
- **The integrated GPU is never picked automatically**... on Macs with an Intel iGPU next to discrete cards, macOS could hand the ~1 GB integrated GPU to the engine as the system default (typically when the display is on the internal port), which crashes with any real model. The engine now switches to the largest discrete card and says so in the log, multi-GPU splits count and use discrete cards only, and the VRAM estimator and the image tab's automatic GPU pick skip integrated GPUs. Selecting the iGPU explicitly still works, and iGPU-only Macs are unaffected.

## [0.81.57] - 2026-07-10

### Added
- **Encoder and VAE on a second GPU**... on multi-GPU Macs, each image instance can send the text encoder and the VAE to another card, leaving the main one entirely to the diffusion model, so bigger models or larger frames fit. The fit checks, the queue scheduling and the GPU warnings all account for the second card.
- **Queued prompts can target an instance**... a "Target" picker in the queue composer pins a prompt to one instance (its model, GPU and settings). A targeted prompt waits for its instance without blocking the rest of the queue, and the feed badges every entry with the instance that renders it.
- **Per-prompt reference image in the queue**... an optional "Image" chooser attaches an img2img source to the prompts you add with it, overriding the rendering instance's own reference for that run only. Pending entries show a small thumbnail of it.
- **List or grid results**... both the queue feed and the multi-instance canvas can switch between the full-width list and a grid whose columns adapt to the window width. Each view remembers its choice.
- **Save all from the queue feed**... one button copies every result of the session's gallery into a folder you pick, like the instances canvas already offered.

### Fixed
- **The queue's prompt box handles long prompts**... long text used to run off the right edge (or get cut off with no way to scroll) and didn't re-wrap when the window was resized. The box now wraps at its width, grows up to 8 lines and scrolls beyond that; Cmd+Return adds the prompt to the queue.
- **Chat and images on different GPUs no longer warn**... the "chat shares a GPU" notice only appears when the chat server could actually land on a card an image instance uses, so chat on one GPU and image instances on the others run together without noise.

### Improved
- **Results show their prompt and full details**... every instance tile and the single-instance canvas now display the prompt that made the image (hover for the full text) plus its real output size, format, seed and timing, and the queue composer keeps the target, seed and image options in one tidy row.

## [0.81.56] - 2026-07-09

### Fixed
- **The no-AVX2 build now really is AVX2-free**... the 0.81.54/55 "noavx2" downloads were still compiled with AVX2/FMA/BMI2 (the engine build system silently re-enables them unless each one is turned off explicitly), so on pre-AVX2 Xeons they crashed with the same illegal-instruction error (code 4) they were meant to fix. The legacy variant now pins an SSE4.2 baseline for all three engines (official, turbo and image).

### Improved
- **The server log identifies the running build**... the startup banner now says "no-AVX2 build" on the legacy variant, and an engine killed by an illegal instruction is diagnosed as a CPU-instruction mismatch pointing to the right download, instead of a bare "exited with code 4".

## [0.81.55] - 2026-07-09

### Added
- **GPU Flash Attention on AMD GCN/Vega cards**... the AMD flash-attention kernel now has wave64 variants, so on these cards (RX 500 series, Vega, Radeon VII) the attention itself... the last big piece that still ran on the CPU... moves to the GPU, including quantized KV caches. It engages automatically with Flash Attention on. First build with this on real GCN hardware, so reports are very welcome: if anything looks off, turning Flash Attention off returns to the previous behavior.

### Fixed
- **Legacy-quant models could output garbage on GCN/Vega**... on wave64 cards, dense models in the older quantization formats (Q4_0, Q4_1, Q5_0, Q5_1) were dispatched 64 lanes wide while their pipeline was still built 32 wide, corrupting the output in 0.81.54. K-quant models were not affected.

## [0.81.54] - 2026-07-08

### Added
- **Dedicated build for pre-AVX2 Macs**... older Mac Pros and Hackinlegacyes whose Xeons lack AVX2 (which made the normal app crash on launch with an "illegal instruction") now have their own download. It stays on its own update channel, so it never pulls a build that won't run on that CPU.
- **More of the model runs on the GPU on AMD GCN/Vega cards**... on wave64 cards (RX 500 series, Vega, Radeon VII) the GPU now also handles the legacy quantizations (Q4_0/Q4_1/Q5_0/Q5_1), the group/L2 normalization steps, and the Mixture-of-Experts expert math... all of which previously fell back to the CPU. Together with the existing K-quant path, most of a model's decode now runs on the GPU on these cards. It turns on automatically when a wave64 card is detected (set `GGML_METAL_WAVE64_DECODE_DISABLE=1` in Extra arguments to turn it off).

### Fixed
- **Image generation no longer runs out of memory at high resolutions**... the resolution limits now account for the fact that SD1.5/SDXL attention memory grows with the square of the image size, not linearly. Very large frames that the old estimate wrongly allowed (and that could crash the GPU) are now capped per model, so the offered sizes stay within what the card can actually render.

### Improved
- **Larger image queue previews and a multi-line queue prompt**... results in the Queue feed now show a large preview instead of a small thumbnail, and the queue's prompt box grows to several lines so longer prompts are easier to read and edit.

## [0.81.53] - 2026-07-08

### Added
- **Image studio: a prompt queue with a live feed**... a new "Queue" tab lets you line up prompts, each with its own seed, and the next free instance renders them one after another (one generation per GPU on AMD). A feed shows everything as it happens... queued, in progress, and finished results with their prompt, seed, size and time... so nothing is lost when an instance moves on to the next prompt.
- **Flux.2 klein 4B**... the lightest Flux 2 yet (step-distilled, 4 steps, Apache): a fast option that leaves more VRAM for larger frames. Available from 12 GB; Z-Image Turbo stays the recommended pick.
- **Custom and cinematic aspect ratios**... pick "Custom" and type a free W:H ratio (e.g. 21:9), or use the new 2.39:1 cinemascope preset. The long edge still respects the base size and the GPU's VRAM.
- **VRAM usage in the chat window**... the GPU-memory indicator now also rides in the chat window's toolbar, not only the configuration window and the menu bar.
- **Per-image "Save as…" and "Save all…"**... every result in a multi-instance run has its own save button again, plus a "Save all…" that copies every image into a folder you pick.
- **Delete images on app close**... an optional toggle clears generated images from the output folder when you quit, so the timestamped files don't pile up.

### Fixed
- **Multiple image instances no longer overwrite each other**... a batch generated in the same second shared one filename, so all instances pointed at a single image. Each output now gets a unique name.
- **The server card's "Advanced options" is responsive again**... the VRAM monitor's periodic refresh was rebuilding the whole Home view and stuttering the expand/collapse; it now updates only the GPU card.
- **Router chat always names a model**... the first message in router mode could go out with no model named and be rejected by the server; it now falls back to the first available model.

### Improved
- **Roomier multi-instance image layout**... several instances now stack vertically with a large preview and their timing and actions beside each image, instead of shrinking to thumbnails.
- **img2img ratio hint**... a note appears when the reference image's proportion differs from the chosen frame, which can crop the subject (e.g. cut-off heads in portraits).

## [0.81.52] - 2026-07-07

### Added
- **Router mode: one server, every model, no restart**... turn on "Router (multi-model)" on the server card (Home) and a single server auto-loads whichever model an OpenAI-compatible request names in its `model` field, unloading the previous one if needed. External clients (VS Code, Cursor, and generally anything speaking the OpenAI or Anthropic API format) and the built-in chat can switch models on the fly this way. A "Models loaded at once" setting controls how many stay resident. Both engines.
- **Pin and sort conversations**... pin any conversation to keep it at the top regardless of order, and sort the list by recent use, creation date, or title from a new menu next to the search field.

### Fixed
- **Image models now match their real VRAM tier**... a 16 GB GPU couldn't use models tagged for 16 GB, because macOS reports a bit less usable VRAM than the card's physical amount and the check required an exact match. The comparison now tolerates that gap.

### Improved
- Some other improvements and fixes.

## [0.81.51] - 2026-07-07

### Added
- **MoE prompt processing up to 4.4× faster**... for MoE models with experts in RAM (ncmoe > 0), expert weights are now streamed to the GPU through a second Metal queue that overlaps each upload with the compute of the previous chunk, and CPU-held experts keep their canonical layout so their matmuls can run on the GPU at all. Measured on the RX 6700 XT (prompt t/s): Qwen3.6-14B goes from 298 to 814, Qwen3.6-35B from 197 to 470, gemma-4-26B from 116 to 515, gpt-oss-20b from 57 to 184. Generation speed is unchanged at any context depth (gpt-oss even gains ~23%), vision prompts speed up too (+63% measured), and output is identical. The first prompt after loading a model pays a one-time buffer warm-up. New "MoE expert prefetch (prompt)" toggle in Settings, on by default; both engines. Builds on thecodacus' llama.cpp prefetch work, adapted to Metal. Full-GPU setups (ncmoe 0, e.g. multi-GPU splits with everything in VRAM) are not affected: their experts never leave VRAM.

## [0.81.50] - 2026-07-07

### Fixed
- **Qwen-Image no longer crashes at the end of generation**... its 3D VAE uses an operation (`IM2COL_3D`) that Metal doesn't implement, so the run aborted right at the decode step after minutes of sampling ([#19](https://github.com/0xda7/kestrel/issues/19)). The VAE now runs on the CPU for this model automatically: decoding takes a few extra seconds and the image comes out. A Metal kernel to put it back on the GPU is planned.

### Changed
- **Clearer offload label**... the image studio's "VAE on CPU" toggle is now "Offload to CPU", which is what it always did (keep weights in RAM and stream them to VRAM per stage, to save VRAM). The Qwen-Image VAE fix above is independent and automatic.

## [0.81.49] - 2026-07-06

### Fixed
- **MoE models no longer slow down and freeze on long generations**... on AMD GPUs, MoE models with experts on the CPU (and multi-GPU splits) gradually lost speed during a long reasoning or vision answer and could end up freezing the engine, or the whole machine on some setups. Every per-token CPU↔GPU copy was creating a fresh kernel graphics resource and the AMD driver drowned in them. Those copies now reuse one persistent staging buffer, so sustained generations hold a flat speed indefinitely.

### Improved
- **MoE generation is much faster**... removing that per-copy overhead also raises steady-state MoE-offload speed: measured on the RX 6700 XT, Qwen3.6-35B goes from ~14 to ~21 t/s and the 14B from ~18 to ~22 t/s, with identical output. Multi-GPU splits use the same path and should see a similar gain.

## [0.81.48] - 2026-07-06

### Added
- **Parallel image instances**... the image studio can now run several generations at once. Each instance is a collapsible accordion with its own full configuration (model, prompt, size, GPU, steps, seed, format, img2img), so a multi-GPU Mac renders up to one variation per card from a single Generate. New instances inherit instance 1's prompt until you type their own, and the canvas becomes a grid with per-instance progress and results. Two instances on the same GPU show a warning (that can hang the card on AMD Macs).
- **Benchmark workload sizes**... two new fields choose how many prompt tokens (-p) and generated tokens (-n) the benchmark measures, while keeping every Kestrel optimization active ([#22](https://github.com/0xda7/kestrel/issues/22)). Defaults stay at the comparable pp512/tg128; each result records its sizes and the history labels non-standard runs.
- **Flux 2 image models**... the catalog adds Flux.2 klein 9B (Apache license, 4 steps, for 16 GB GPUs) and Flux.2 dev (the 32B quality reference, for 24 GB+ GPUs, non-commercial license). Both download from non-gated mirrors and sample with euler as upstream recommends; dev offloads idle models to CPU to fit. Fresh additions, feedback welcome.

### Fixed
- **Model switch updates the install panel**... picking a not-yet-downloaded image model now immediately shows its components and the download action, inline in the instance's form. Before, the panel could keep showing the previous model's state.

## [0.81.47] - 2026-07-06

### Added
- **Embeddings server**... a new option starts the server with `--embeddings`, so local RAG clients (e.g. Obsidian Copilot) get /v1/embeddings instead of a 501 error. Available in Settings and on each server card under the new Advanced options disclosure; pair it with a dedicated embedding model on a second server to keep chatting on the main one. Verified on AMD: GPU embeddings match the CPU reference exactly, including with the AMD Flash Attention kernel.
- **Pick exactly which GPUs share a model**... the GPU pickers on the server cards and in Benchmarks are now multi-select: check one GPU to pin it, check several to split the model's layers across exactly those cards, even non-adjacent ones (say, 0 and 6). Settings gains a 'Split GPUs' row when the multi-GPU split is on, and the main server card now shows the GPU selector on multi-GPU machines.
- **Paste images in the chat**... Cmd+V with a screenshot or a copied image attaches it to the message when the model has vision (all common formats); copied files attach like a drag-and-drop. Plain text pasting is unchanged.

### Fixed
- **Image generation GPU choice**... picking the first GPU in the list was silently ignored and generation ran on the system-default card instead. The selection now always pins the chosen GPU on multi-GPU machines.
- **Generated images keep their history**... each image now saves under a date-and-time name instead of overwriting the previous output file.

## [0.81.46] - 2026-07-04

### Added
- **Restart from Use**... pressing Use on a model while the main server is running now offers to restart it right away with the new model, after a confirmation popup. With the server stopped, Use keeps selecting the model without starting anything.

### Fixed
- **MoE offload follows the selected model**... picking a model from the server card or the benchmark now sets 'MoE experts on CPU' automatically: the value you last used for that model, or the hardware recommendation, and 0 for dense models. Before, the value from a previous MoE model stuck around (dense models kept showing MoE info) and selecting a MoE model didn't recover the value you had set.
- **Per-model MoE memory**... the app remembers the 'experts on CPU' you settle on for each model (adjusted in Settings, used in a benchmark run, or applied from the optimizer sweep) and restores it whenever that model is selected again, anywhere.

## [0.81.45] - 2026-07-04

### Fixed
- **MoE models no longer break on long prompts**... on AMD GPUs, mixture-of-experts models (Qwen3.6 35B/14B and family) could return garbage like `000000...` on a long prompt or from the second message on, and were silently losing prompt quality even when the output looked fine. The expert-routing matrix kernel read the wrong memory for every token past the first 128 of a batch (a Metal compiler quirk with 16-bit index math on AMD). Prompts now read correctly at any length, with a measured quality jump on long MoE prompts on top of the crash fix.

## [0.81.44] - 2026-07-03

### Improved
- **Faster prompt processing**... the AMD tiled matmul now does its math in packed half precision, which AMD cards run at twice the speed. Prompt processing jumps about 50% on both engines (Qwen3-8B: ~310 to ~470 t/s) with output quality verified identical. Generation speed is unaffected (that one is memory-bound).
- **Much faster prompts in long conversations**... a new attention kernel processes prompt tokens in groups of 16 that share the stored conversation instead of each token re-reading all of it. Prompt processing at 4K of context goes about 3x faster (103 to 289 t/s on an 8B), and the deeper the chat, the bigger the win... long conversations stop feeling slower to respond over time.

## [0.81.43] - 2026-07-02

### Added
- **Image generation studio**... a new experimental Images tab in the main window generates images locally on the GPU with stable-diffusion.cpp, which shares the same Metal stack as the language engines. Supports text-to-image and image-to-image (pick a starting image and set how strongly it steers the result), and runs on the AMD GPU with the same tiled matmul the language engines use.
- **Image model catalog**... a set of models spanning GPU sizes, each with its own VRAM budget so the app only offers the ones that fit, from small models on 4 GB cards up to larger ones on 24 GB+ cards. Resolution options scale to the selected model and the detected VRAM.
- **Custom image models**... point the studio at your own checkpoint, VAE and text-encoder files to run models beyond the built-in catalog.
- **Pick how many GPUs to use**... on a multi-GPU machine a setting chooses how many GPUs to split a model across instead of always using every detected GPU.
- **Image engine logs**... the Logs tab now switches between the server log and the image generation log.

### Changed
- **Newer bundled engine**... updated the bundled llama.cpp to a recent master build.

## [0.81.42] - 2026-06-27

### Changed
- **AMD Flash Attention defaults to GPU**... the AMD kernel is now on by default for bundled engines and is restored when switching back to bundled or TurboQuant, so supported AMD runs prefer the custom GPU path instead of the standard CPU Flash Attention path.
- **Clear Flash Attention labels**... settings and benchmarks now distinguish the standard `Flash Attention (CPU)` path from the `AMD Flash Attention (GPU)` kernel without burying the distinction in tooltips.

### Fixed
- **Quantized KV benchmarks**... any quantized KV cache now forces `-fa 1` for server and benchmark runs, as llama.cpp requires, while leaving `KESTREL_FA_AMD` under the AMD kernel toggle. Turning the AMD kernel off still allows the standard CPU Flash Attention fallback for compatibility and comparison.
- **Benchmark history**... each benchmark now records and displays whether it used `FA CPU`, `FA AMD GPU`, `FA auto` or no Flash Attention, and the full text log includes the effective FA route for shareable results.

## [0.81.41] - 2026-06-27

### Fixed
- **AMD Flash Attention toggle**... the app no longer turns on Flash Attention implicitly when switching engines or using quantized KV values. Standard Flash Attention and the AMD GPU kernel now follow their own controls: `-fa` stays off when Flash Attention is off, and `KESTREL_FA_AMD` is only set when the AMD kernel toggle is enabled.

## [0.81.40] - 2026-06-27

### Added
- **AMD Flash Attention on the bundled engine**... the custom AMD attention kernel, until now only on the experimental engine, runs on the default bundled engine too, keeping attention on the AMD GPU instead of the CPU. A toggle sits right next to the standard Flash Attention setting, with a clear distinction: standard Flash Attention runs on the CPU on AMD GPUs, the AMD kernel runs on the GPU. On an 8B this lifts generation from ~12 to ~58 t/s. Covers standard KV (f16/q8_0/q4_0) and head dims 128/256/512.

### Fixed
- **Vision detection**... a text model no longer shows as vision-capable just because an unrelated projector with a matching size happens to sit in the same models folder. A projector is paired only when its name matches the model (the `<model>.mmproj.gguf` or `mmproj-<model>.gguf` convention), so models like Qwen3-8B stop borrowing another model's `mmproj`.

### Changed
- **Vision-capable models**... confirmed image input working with the AMD Flash Attention kernel across the Qwen3-VL family (Qwen3-VL-2B, Qwen3.5-9B, Qwen3.6-14B/35B) and Gemma 3, with Gemma 4 on the bundled engine. The Qwen3-VL-2B recommendation now notes it can be unpredictable on long replies.

## [0.81.39] - 2026-06-24

### Fixed
- **Image input on the experimental engine**... picking the experimental engine now turns on the AMD Flash Attention kernel by default, which fixes garbage output (`0000…`) on large MoE / K-quant vision models. Gemma 4 vision still needs the bundled engine.
- **Update cleanup**... the downloaded `.dmg` is removed after a successful install instead of piling up in Downloads; it's kept if the update fails.
- **Recommended models**... replaced the Moondream2 vision pick (its chat template can't carry an image through llama-server, so every image returned HTTP 400) with Qwen3-VL-2B, a tiny vision model that works on both engines.

## [0.81.38] - 2026-06-23

### Improved
- **Disable thinking actually sticks**... turning reasoning off (or typing `/no_think`) now forces the model to stop thinking even on templates that ignore the flag, instead of spending the whole budget reasoning.
- **Multi-GPU recommendations**... model suggestions count combined VRAM when the split is on, so large models show as full-GPU instead of suggesting CPU offload.

## [0.81.37] - 2026-06-23

### Added
- **Per-GPU VRAM on the Dashboard**... a new GPUs card shows a usage bar for each detected
  GPU, so multi-GPU machines see what each card is holding instead of a single guessed total.
- **VRAM in the menu bar**... a new setting shows VRAM usage next to the menu bar icon
  (aggregate percentage) or as per-GPU bars inside the panel.
- **Consolidated menu bar panel**... it now lists every server, the main one first, each with
  its own start/stop, a chat link while running, and its own "discoverable on network" toggle.

### Changed
- **Networking toggle applies live**... turning "discoverable on local network" on or off now
  restarts the running server automatically to apply it, instead of staying disabled until you
  restart by hand.
- **Add-server button**... it now gives press feedback and scrolls to the new card, so a click
  always produces something visible.

### Fixed
- **Per-GPU VRAM reading**... the monitor read only the first accelerator, so a second GPU's
  usage was missing; each GPU is now paired to its accelerator by registry ID.
- **Independent KV slot caches**... each server's on-disk KV slots now live in a per-port
  folder, so servers with cache persistence no longer overwrite each other's slot files.

## [0.81.36] - 2026-06-22

### Added
- **Multiple servers at once**... run several independent engine instances from the
  Dashboard, each with its own model, GPU, port, profile and vision/network toggles. Add
  one with the floating button, remove it with the x. Handy for serving different models
  side by side or pinning one model per GPU. The chat keeps using the main server.
- **Per-server logs**... the Logs tab gets a picker to switch between each running server's
  live log.
- **Model picker on the main server card**, alongside the one the added servers already had.

### Fixed
- **Cleaner shutdown of multiple engines**... the engine tracker now records every running
  instance, so each one is reaped on quit instead of only the last.

## [0.81.35] - 2026-06-22

### Added
- **Text-only toggle for vision models** — vision-capable models now show an eye control on
  the Dashboard. Turn it off to run the model as text-only and free the VRAM its image
  encoder would otherwise use.

### Fixed
- **Multi-GPU split activation hand-off** — the cross-device copy in a layer split used
  an invalid Metal blit (a blit can't reach another device's buffer); it now stages
  through host memory. This targets the corrupted generation reported on dual-GPU setups.
  Applies to both engines. (Advanced: `GGML_METAL_CROSS_STAGING_DISABLE=1` uses the
  generic fallback copy.)

## [0.81.34] - 2026-06-22

### Improved
- **Reproducible benchmarks** — each run records the GPU it used and a full
  configuration snapshot, and any run (not just the last) can be saved as a profile.
- **Benchmark profile picker** — seed a benchmark from a saved profile, apply a result
  to the global default, or save it as a new profile; the history highlights your best
  run and lets you save, apply or delete any row.
- **Profiles on the Dashboard** — the server card shows the active profile in a picker at
  its top-right, with a "Default (no profile)" entry that restores the configuration you
  had before applying any profile.
- **Benchmark history on disk** — runs are written to a shared `benchmarks.txt` with a
  full header (model, GPU, engine, args) for sharing or debugging, kept for 3 days.

### Fixed
- **"Logs in Finder" opens the logs folder** instead of a generic user folder.
- **Crash-safe logs** — log and benchmark writes are flushed to disk immediately, so a
  machine freeze no longer loses the recent history.
- **Models list populates at launch** — no need to re-select the models folder to see them.
- **"Reset to defaults" reverts the engine** from Turbo back to Bundled.

## [0.81.33] - 2026-06-21

### Improved
- **KestrelGEMM now accelerates MoE prefill** — the per-expert matmul uses the tiled
  kernel too, so Mixture-of-Experts models speed up on their GPU-resident experts,
  not just dense layers (about +22% on top of the dense gain when experts sit in VRAM).
- **Benchmark: MoE expert-offload control** — adjust "MoE experts on CPU" directly in
  the Benchmark for MoE models, alongside Find-optimum.

### Fixed
- **An incompatible projector no longer blocks a model** — if a paired mmproj fails to
  load, the model now starts text-only instead of refusing to launch, and that pairing
  is remembered so it isn't retried (a different projector for the model still works).
- **MoE expert control hidden on dense models** — the "MoE experts on CPU" setting is
  disabled for non-MoE models, where the engine ignores it anyway.

### Changed
- **TurboQuant weight models (tq3_1s/tq4_1s) are blocked for now** — they decode to
  incorrect output on this engine, so the app refuses to load them with a clear message
  instead of producing garbage. Standard quants are unaffected.

## [0.81.32] - 2026-06-21

### Improved
- **Faster prompt processing on AMD (KestrelGEMM)** — a new tiled matmul kernel replaces
  the slow fallback path, ~2.4–3× faster prefill / time-to-first-token on AMD GPUs.
  Output and generation speed are unchanged; auto-enabled on AMD RDNA.

### Fixed
- **Multimodal projector (mmproj) pairing** — each model now pairs only with a
  compatible projector, so vision models no longer fail to load by grabbing the wrong one.
- Minor fixes to profile saving.

## [0.81.31] - 2026-06-20

### Improved
- **Chat UI improvements and better chat performance**: smoother streaming, a
  rewritten transcript scroll with reliable auto-follow and scroll-to-bottom, a
  live prefill status, and assorted polish.

### Added
- Optional **smooth typing** animation (Settings).

### Fixed
- Chat no longer blanks out when switching or reopening conversations.
- A reply being generated no longer appears in other conversations.
- Concurrent requests share one KV pool, so extra slots don't shrink the chat's
  context window.

## [0.81.30] - 2026-06-20

### Added
- **GCN/Vega (wave64) safe mode**, opt-in on the official engine: type
  `GGML_METAL_WAVE64_SAFEMODE=1` in Extra arguments (any `KEY=VALUE` there is now passed
  as an engine env var). Validated coherent on an RX 580; off by default, no-op on
  Apple/RDNA. Extra arguments now route uppercase `KEY=VALUE` tokens to the environment.
- **Per-session server logs** with date-and-time filenames (survive a crash) that
  auto-delete after 3 days, plus a self-contained log header (version, engine, model,
  GPUs, args/env). Start/stop the server and pick a model from the Logs tab.
- **System info on the dashboard**: Mac model and macOS version.
- **Reset options to defaults** button (keeps models and the models folder).

### Fixed
- **eGPU full speed**: forces VRAM-resident buffers on external GPUs (was streaming over
  Thunderbolt at ~0.8 t/s), automatically when an eGPU is selected, with a manual toggle.
- CPU-threads selector capped to the machine's actual thread count.
- Port no longer shows a thousands separator (8080, not 8.080).

### Changed
- UI polish: dashboard cards aligned to equal height, server quick-settings (port,
  discoverability) without layout jumps, cleaner model estimate rows.

## [0.81.29] - 2026-06-19

### Fixed
- **External GPUs (eGPU) run at full speed.** The Metal backend forces shared
  (system-memory) buffers for external GPUs, so weights stream over Thunderbolt every
  op (~0.8 t/s). Kestrel now forces private, VRAM-resident buffers
  (`GGML_METAL_SHARED_BUFFERS_DISABLE`) automatically when an external GPU is selected,
  with a manual "VRAM-resident weights" toggle (shown only when an eGPU is present) for
  the default case where macOS picks the eGPU. Likely also clears the
  `failed to decode prompt batch (res = -3)` benchmark error on eGPUs.

### Added
- **Self-contained server log header.** Each server start now logs the app version,
  engine, model, detected GPUs (flagging external/eGPU), the GPU selection, the resolved
  settings and the exact args/env (API key redacted) — so a single pasted log is enough
  to debug a remote setup.

## [0.81.28] - 2026-06-19

### Added
- **Real GPU selection and multi-GPU split on Metal.** The bundled Metal backend always
  used the macOS system-default GPU and ignored the picker; both engines are now patched
  so the GPU picker pins the engine to the exact physical card and "Split across all GPUs"
  registers every physical GPU so a model's layers can actually span separate cards. The
  default path (no selection, no split) is unchanged. Cross-GPU split on AMD/Metal is still
  experimental and unvalidated — keep an eye on coherence and stability.
- **Verified vision catalog picks** from the ggml-org multimodal collection: Moondream2
  (tiny/fast) and Pixtral-12B (strong OCR), alongside a small Gemma-3-4B vision pair.

### Fixed
- **Failed downloads can be retried.** A retry button now appears inline on a failed
  download (catalog and search results), instead of leaving the card stuck on "Error" with
  no way back to the download action.
- **Multimodal projector (mmproj) detection is reliable.** Projectors are saved under a
  model-specific name (`<model>.mmproj.gguf`) instead of the generic, collision-prone repo
  name (e.g. `mmproj-F16.gguf`), so pairing is unambiguous even with several models in one
  folder, and deleting a vision model removes its projector too. The auto-fetch now prefers
  q8/f16 projectors over bf16/f32 on AMD/Metal.

### Changed
- **Unverified vision is clearly flagged.** Vision models outside the curated catalog show
  a visible "Unverified" badge and an inline warning (no hover required) that the
  auto-selected projector's compatibility isn't guaranteed.

## [0.81.27] - 2026-06-19

### Added
- **Optional local-network API discovery.** A new toggle in Settings and the menu-bar
  panel binds the server to the LAN and advertises `Kestrel API` through Bonjour. It is
  off by default, requires a server restart, and warns when API-key protection is off.
- **LAN and multimodal API guidance** in the built-in bilingual documentation, including
  local-network URLs, `/v1/models`, OpenAI `image_url` input and vision-cache limitations.

### Fixed
- **Multi-GPU benchmarks now use every selected GPU on both engines.** Benchmark runs
  inherit the server's GPU, KV-cache, Flash Attention and MoE options, including
  `--split-mode layer`, instead of silently using an independently-built argument list.
- **Vision models no longer trigger unsupported slot operations.** Kestrel skips disk
  slot persistence, prewarming and cache-reuse when an `mmproj` is loaded, preventing
  `This feature is not supported by multimodal` errors from `llama.cpp`.

## [0.81.26] - 2026-06-18

### Added
- **Vision / Coder / MoE badges and filters in the catalog.** Models are tagged and
  the Models tab can filter by All / Vision / Coder / MoE. Hugging Face search results
  show a "Vision" badge when expanded (if the repo ships a multimodal projector).
- **Automatic vision-projector download.** Downloading a vision model also fetches its
  `mmproj` automatically. If a vision model is already downloaded but its projector is
  missing, a "Download vision file" button on its card gets it.
- **Retry button** for failed model downloads.

### Changed
- **Chat parameter tooltips match Settings** — Reasoning, Creativity, Response tokens
  and the system prompt now use the same pinnable ⓘ info popovers as Settings.

## [0.81.25] - 2026-06-18

### Added
- **Attach PDFs, scanned PDFs and more file types in chat.** PDF text is extracted
  automatically; scanned PDFs (no text layer) are read on-device with OCR. Text files
  in more encodings are accepted, and other binaries contribute their readable strings.
- **Image input for vision models (experimental).** If the loaded model has a paired
  multimodal projector (an `mmproj-*.gguf` next to it), you can attach images and ask
  about them; the projector is detected and loaded automatically on both engines. The
  vision encoder runs partly on the CPU on AMD GPUs (some Metal ops unsupported), so it
  works but isn't fully GPU-accelerated.
- **Configurable models folder.** Choose where models are downloaded and scanned
  (Settings → Application), instead of the fixed `~/models`.

### Changed
- **Higher chat response cap.** The response-token options now go up to the full
  configured context (e.g. 16k at the default, 32k+ when you raise the context).
- **Clearer "context full" handling.** Large attachments now warn before sending (with
  an estimate vs the context size), and the message explains it counts files + history.

### Fixed
- Multi-file attachment errors are now reported per file instead of a single generic line.

## [0.81.24] - 2026-06-17

### Fixed
- **Crash with prompt cache reuse + quantized KV.** A KV-cache shift on a standard
  quantized cache (q8_0/q4_0) dereferenced a null tensor in the rope-shift path and
  crashed the engine. Fixed in both engines (patches 0001 and 0002).

### Added
- **Prompt cache reuse** toggle (Settings) — reuses the cache across mid-prompt edits
  (coding assistants) and trimmed reasoning instead of reprocessing. Fast but
  approximate; turn it off for exact, reproducible results.
- **Styled, pinnable tooltips** — the ⓘ next to each setting opens a formatted
  explanation on a short hover, and a click keeps it open.

### Changed
- **Settings are now self-consistent** — incompatible options disable or hide each
  other (turbo KV types hide while cache reuse is on; Flash Attention follows the AMD
  kernel; disk cache requires the AMD kernel).
- **AMD Flash Attention kernel now covers all standard KV combinations** (experimental
  engine): f16/q8_0/q4_0 in any keys/values mix run on the GPU — so you can compress the
  keys while keeping values at full precision (q8_0/f16) without falling back to the CPU.
  Tooltips and docs updated; kernel head-dim coverage noted as 128/256/512 (Gemma 4).

## [0.81.23] - 2026-06-17

### Added
- **Remember conversations (disk cache)** — optional, on the experimental engine
  (Settings). Persists each chat's KV cache, so reopening it or restarting the app
  skips re-processing the prompt. Reload is byte-exact and verified faithful (same
  output, even with sampling); on a long chat it reloads in well under a second
  instead of re-prefilling.
- **Faster cold start for external clients** (VS Code / Cline): the engine now
  pre-warms its cache across restarts, so the first request skips the multi-minute
  prefill of the big fixed prompt (experimental engine, non-MTP models).
- **Split model across all GPUs** (experimental) — splits the model's layers over
  every detected GPU instead of one, for machines with multiple cards. Shows a
  visible warning: it's unvalidated on AMD/Metal and needs testing.

### Changed
- Unit tests now run locally via `./scripts/test.sh` (points at Xcode for XCTest).

## [0.81.22] - 2026-06-17

### Changed
- **Default language is now English.** A fresh install starts in English; your
  choice in Settings is remembered and always wins.

## [0.81.21] - 2026-06-16

### Fixed
- **Gemma 4 no longer runs its attention on the CPU.** Its global-attention
  layers use head dim 512, which the AMD Flash-Attention kernel didn't cover, so
  they fell back to the CPU during prompt processing. The kernel now handles head
  dim 512 (NSG=8) and auto-enables for these models on the experimental engine.
  - With quantized KV (q8_0) the global layers go ~8 → ~36 tokens/s (≈4× over the
    CPU fallback); output verified coherent.
  - No regression on existing models (4B/8B head 128, 9B coder head 256 unchanged).

## [0.81.20] - 2026-06-16

### Added
- **Context up to 256k tokens** in Settings (for testing), with a warning when
  it's very large; chat response-token options raised to match.

### Changed
- **Download progress is visible on the card** — a live bar with %, MB and
  pause/cancel, right where you press Download.

### Fixed
- **"Reasoning off" now also sends `/no_think`**, so more models actually stop
  thinking (some reasoning-only models still can't be turned off).
- Build error in the test suite (it used the renamed recommendation API).

## [0.81.19] - 2026-06-16

### Added
- **Logs tab** — full-height server log with search, severity filter
  (all/warnings/errors), follow toggle, copy and diagnostics export.
- **More recommended models** — picks per use case: fastest, everyday (8–9B),
  top quality and coding.
- **Live "Trending on Hugging Face"** list in the Models tab.

### Changed
- **Models tab redesigned** — cards instead of a dense list, split into
  Recommended / Browse / My models.
- **Recommendations are hardware-aware** — chosen from the AMD VRAM tiers real
  Intel Macs and Hackinlegacyes use.
- **Catalog refreshed** — added Llama-3.1-8B, GLM-4-9B and Gemma-4 (12B and the
  26B-A4B MoE).

### Fixed
- **Long answers no longer slow down or stall generation.** The chat reader was
  decoupled from rendering, so a slow frame can't backpressure the engine; the
  streamed text is now drawn incrementally instead of fully re-parsed each token.

## [0.81.18] - 2026-06-16

### Fixed
- **Chat could drop the connection ("cancelled after ~30s") while waiting for
  the first token on a long prompt.** The streaming request ran on
  `URLSession.shared`, whose ~60-second idle timeout effectively overrode the
  per-request value, so the connection was cut when the first token took longer
  than that (e.g. a long prompt re-processing). Streaming now uses a dedicated
  session with a 10-minute idle timeout, so a slow first token no longer drops
  the chat. Confirmed the server was never the cause — it held a 168-second
  request to completion in testing.

## [0.81.17] - 2026-06-16

### Fixed
- **The experimental engine took ~45 s to load a model and often "started only
  after several tries."** The bundled engines compiled their Metal shaders from
  source on every launch; with the larger AMD Flash Attention kernel set that
  runtime compile ballooned to tens of seconds, so the app looked stuck and
  needed retries. The engines now ship a precompiled Metal library and load it
  directly — model load drops to ~2 s. The shader source stays embedded as a
  fallback: GPUs whose feature set doesn't match the precompiled library (M5-class
  tensor GPUs, or any case where it can't load — e.g. an older macOS) transparently
  compile from source, so nothing breaks and there's nothing extra to install.

## [0.81.16] - 2026-06-16

### Changed
- **AMD Flash Attention kernel is much faster at depth.** Each threadgroup now
  splits the KV stream across more simdgroups (32 for head dim 128, 16 for head
  dim 256), turning the long serial decode loop into shorter parallel ones. On
  the reference RX 6700 XT with a turbo KV cache: generation at 4096 tokens of
  context goes from 19 → 33 t/s on an 8B (+75%) and 26 → 31 t/s on a 9B coder
  model (+17%); at 2048 tokens, +42% and +11%. Output is bit-for-bit unchanged
  (validated on both head dims); prompt processing is within ~3%. The kernel also
  skips fully-masked positions before the score computation, trimming wasted work
  in long-prompt prefill.

### Fixed
- **Chat generation no longer stalls on long conversations.** While streaming, the
  whole Markdown transcript was re-laid-out on every token; on a discrete AMD GPU
  (shared between the UI and Metal inference) those layout passes starved the
  inference and froze generation for several seconds at a time. Completed Markdown
  blocks are now frozen (only the block being written re-renders), and the
  auto-follow scroll is throttled so it no longer measures the entire transcript on
  every token. Generation stays smooth on long chats.

## [0.81.15] - 2026-06-15

### Added
- **AMD Flash Attention kernel now runs prompt processing on the GPU too**, not
  just generation. For quantized/turbo KV (which forces Flash Attention) the CPU
  fallback collapses with depth — e.g. turbo prefill at 2k tokens ~6 t/s — while
  the GPU kernel stays flat at ~100 t/s (q8 2.5×, turbo 16× faster at 2k).
  Validated with needle-in-haystack retrieval over long contexts. This removes
  the multi-minute prompt-processing stalls on long conversations.

### Fixed
- **Crash with the AMD kernel + quantized KV cache.** `--cache-reuse` shifts KV
  chunks when a prompt diverges mid-way (e.g. on auto-compact); the kernel reads
  the quantized cache directly and did not account for that shift, segfaulting on
  the next attention op. Cache reuse is now disabled while the AMD kernel is active.
- **Chat could time out on long prompts.** The streaming idle timeout was raised
  to 3 minutes as a safety net (largely moot now that prompt processing runs on GPU).
- **Slow/laggy chat rendering on long answers.** The Markdown re-render now flushes
  adaptively (less often as the answer grows) so it keeps pace with generation.

## [0.81.14] - 2026-06-15

### Added
- **AMD Flash Attention decode kernel** (experimental). A from-scratch Metal kernel
  that runs generation-time attention on discrete AMD GPUs, exposed as a toggle on
  the experimental engine (Settings → Inference engine → Experimental → "AMD Flash
  Attention kernel"). Supports head dims 128 and 256 and KV types f16, q8_0, q4_0
  and turbo2/3/4 (including the asymmetric pairs the TurboQuant engine allows).
  Quantized and `turbo*` KV caches require Flash Attention, which otherwise falls
  back to the CPU on AMD; the kernel keeps it on the GPU (measured ~14 → ~31 t/s
  for turbo KV at 1k context). Prompt processing still runs on the CPU. Off by
  default; the standard engine is unchanged. See the README research note.

### Fixed
- **MTP crash on AMD.** Speculative decoding (`draft-mtp`) could abort mid-generation
  with `GGML_ASSERT(buf_dst)` in the Metal backend: the draft path reads hidden-state
  embeddings back from the GPU through an asynchronous transfer that the AMD staging
  patch did not yet cover. The staging fallback now also wraps that async read path.

## [0.81.1] - 2026-06-12 (pre-release)

First public pre-release. Core functionality is complete and validated on the
reference hardware (Intel Mac + RX 6700 XT 12 GB); broader testing is ongoing
before 1.0.

### Highlights
- Native SwiftUI app for running LLMs locally on Intel Macs with AMD GPUs (Metal).
- Bundled, AMD-patched llama.cpp engines (static, self-contained) — fixes
  corrupted output and PCIe-bound performance on AMD dGPUs (~8× faster than stock).
- Native chat: persistent multi-conversations, full Markdown with code copy,
  regenerate, system prompt, per-message tokens/sec.
- Model manager: curated catalog with per-model VRAM/RAM estimates for the
  detected hardware, Hugging Face search, downloads, one-click delete.
- MoE-aware: automatic `--n-cpu-moe` calculation for 35B-class models on 12 GB GPUs.
- MTP speculative decoding support (+34% generation, lossless).
- Dual engines: official + experimental TurboQuant (KV cache to ~16%,
  100k+ token contexts).
- Benchmarks with history, configuration chips and comparison charts.
- KV cache quantization, `--mlock`, Flash Attention and per-GPU selection.
- Profiles (full config snapshots, engine included), menu bar mode, auto-start.
- Bilingual UI (English/Spanish) with tooltips on every setting and built-in docs.
- OpenAI-compatible API + minimal web chat.
- Donations: Binance Pay and USDT (TRC-20).
- GPL-3.0 license, CI releases, CodeQL analysis, unit tests, update checker,
  weekly automated engine bumps with smoke tests.
