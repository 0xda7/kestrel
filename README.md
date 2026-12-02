<div align="center">

<img src="Assets/kestrel-logo.png" alt="Kestrel AI Engine" width="460">

# Kestrel

**High-speed local AI for macOS — built for Intel Macs with AMD GPUs and Apple Silicon.**

Run LLMs, sandboxed coding agents, vision, Whisper transcription, image generation, and video synthesis locally on your Mac. Zero accounts. Zero telemetry. Zero per-token fees.

[![Build & Release](https://github.com/0xda7/kestrel/actions/workflows/build.yml/badge.svg)](https://github.com/0xda7/kestrel/actions/workflows/build.yml)
[![Release v0.93.1](https://img.shields.io/badge/release-v0.93.1-success)](https://github.com/0xda7/kestrel/releases/tag/v0.93.1)
[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B%20(Apple%20Silicon%20%7C%20Intel%20%2B%20AMD%20GPU)-lightgrey)](#download--requirements)
[![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-blue)](LICENSE)
[![Status: Beta](https://img.shields.io/badge/status-beta-orange)](https://github.com/0xda7/kestrel/issues)
[![DOI](https://zenodo.org/badge/DOI/10.5281/zenodo.21908524.svg)](https://doi.org/10.5281/zenodo.21908524)

### [Download v0.93.1](https://github.com/0xda7/kestrel/releases/tag/v0.93.1) · [Changelog](CHANGELOG.md) · [Security Policy](SECURITY.md) · [Architecture ADRs](docs/adr/README.md) · [Roadmap](ROADMAP.md)

<img src="Assets/home.jpg" alt="Kestrel home screen — hardware detection and model recommendations" width="760">

</div>

---

## Executive Summary

Most local LLM apps treat Apple Silicon as the only Mac platform. Intel Macs, Mac Pros, eGPU workstations, and Hackintosh builds with discrete AMD Radeon GPUs are left behind: stock `llama.cpp` produces **corrupted output** on AMD Metal wave64 GPUs, drops Flash Attention to slow CPU fallbacks, and stalls the AMD driver during long Mixture-of-Experts (MoE) generations.

**Kestrel solves that at the Metal kernel level and packages the entire stack inside a native macOS 14+ SwiftUI application.** It ships reproducibly patched static engines (`llama.cpp`, `whisper.cpp`, `stable-diffusion.cpp`) with zero external Swift dependencies, giving discrete AMD GPUs reliable, high-throughput inference alongside full support for Apple Silicon Macs:

| Workload on AMD Radeon RX 6700 XT (12 GB) | Stock `llama.cpp` on Metal | Kestrel Bundled Engine |
|---|---|---|
| Attention & matrix output | Corrupted on wave64 / CPU fallback on quantized KV | Bit-exact GPU kernels (`KestrelGEMM` + AMD FA) |
| **Qwen3-8B (Q4_K_M)** decode speed | 0.6–2.6 t/s | **~61 t/s** (`851 t/s` prompt) |
| **Qwen3.6-35B-A3B (Q4_K_S, MoE)** | Unusable / driver stall | **~29 t/s**, flat across long runs (`475 t/s` prompt) |

---

## Who Kestrel Is For

| Audience | Core Pain Solved | Key Kestrel Capabilities |
|---|---|---|
| **Intel Mac, Mac Pro & Hackintosh AMD GPU Owners** | Corrupted output, `0.6–2.6 t/s` CPU fallbacks, driver hangs on MoE/eGPU setups | Custom `KestrelGEMM` RDNA prefill kernels, wave64 GCN/Vega shaders, persistent staging buffers, TurboQuant KV cache |
| **Apple Silicon (`M1`–`M4`) Power Users & Builders** | Bloated Electron wrappers, cloud token spend, lack of verified local tool safety | Zero-dependency SwiftUI app (`~70 MB` DMG), local OpenAI/Anthropic routing, sandboxed tools & Merlin verified runtime |
| **Software Engineers & Local Coding Agent Users** | Slow IDE cold prefills (`VS Code`, `Cline`, `Continue`), manual GGUF tuning | OpenAI-compatible loopback API (`127.0.0.1:8080/v1`), auto-loading Router Mode, KV disk persistence, VRAM Safe-Fit guardrails |
| **Privacy-First Teams, Legal, Medical & Media Creators** | Confidential documents, audio, and images cannot be uploaded to cloud APIs | Local-only Whisper dictation & subtitle studio (SRT/VTT/MOV), vision (`mmproj`), `stable-diffusion.cpp` images/upscaling |

---

## Download & Requirements

> **Platform Availability Truth (for users and contributors):**
> - **Available today (`v0.93.1`):** **macOS 14 (Sonoma) or later** on **Apple Silicon (`arm64`)**, **Intel AVX2 (`x86_64`)**, and **Legacy pre-AVX2 Intel Xeon (`noavx2`)**.
> - **Not yet available:** Native **Windows** and **Linux** installers are **not shipped today** (Kestrel's app UI and Metal stack are SwiftUI/AppKit/Metal/IOKit). Cross-platform extraction is tracked in [ROADMAP.md](ROADMAP.md).

### Release Builds ([`v0.93.1`](https://github.com/0xda7/kestrel/releases/tag/v0.93.1))

| Mac Architecture | Download Asset | Size | SHA-256 Digest |
|---|---|---:|---|
| **Apple Silicon (`M1` / `M2` / `M3` / `M4`)** | [`Kestrel-v0.93.1-arm64.dmg`](https://github.com/0xda7/kestrel/releases/download/v0.93.1/Kestrel-v0.93.1-arm64.dmg) | 68.15 MiB | `2acc477d0e1bd69a148533a5e50a89f146affa60b64c4f791d4fb7984ae8210b` |
| **Intel Mac (AVX2, 2013+ / Hackintosh)** | [`Kestrel-v0.93.1.dmg`](https://github.com/0xda7/kestrel/releases/download/v0.93.1/Kestrel-v0.93.1.dmg) | 71.94 MiB | `89a735a3d1f7ce1261321071c0fbef74cba066324f54f992199cc4a68ac0dc38` |
| **Legacy Intel Mac (pre-AVX2 Xeon, Mac Pro 5,1)** | [`Kestrel-v0.93.1-noavx2.dmg`](https://github.com/0xda7/kestrel/releases/download/v0.93.1/Kestrel-v0.93.1-noavx2.dmg) | 70.82 MiB | `93517ca81cd1a40a84e17a43b6bfbee8db1c2ce24d06f48c70a56e38bca136c9` |

### First-Launch Note (Ad-Hoc Signed — No Apple Developer ID)

Public Kestrel builds are **ad-hoc signed** and not notarized with a paid Apple Developer ID. On first launch after dragging `Kestrel.app` into `/Applications`, macOS Gatekeeper will report that the developer cannot be verified. That is expected:

1. Verify the downloaded `.dmg` against [`checksums.txt`](https://github.com/0xda7/kestrel/releases/download/v0.93.1/checksums.txt) (`shasum -a 256 -c checksums.txt`).
2. Open **System Settings → Privacy & Security** and click **Open Anyway**, or run once in Terminal:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Kestrel.app
   ```
3. **Self-contained & self-updating:** All inference engines live inside `Kestrel.app` (no Homebrew or Python required). In-app updates download without browser quarantine, verify exact `checksums.txt` SHA-256 digests over GitHub HTTPS, and stay pinned to your architecture channel (`arm64`, `standard`, or `noavx2`).

### Hardware Requirements

- **OS:** macOS 14.0+
- **GPU:** Apple Silicon unified memory **or** Intel Mac / Hackintosh with a Metal-capable AMD GPU (e.g., RDNA RX 5000/6000 series, Radeon Pro 5000M series, Vega, Radeon VII, RX 500 series; Hackintosh RDNA 2 works with [NootRX](https://github.com/ChefKissInc/NootRX))
- **Memory:** 16 GB system RAM minimum (32 GB+ recommended for 35B-class MoE offload)

---

## Product Capabilities

### 1. Native Chat, Vision & Persistent Context
- **Full conversation workspace:** Multiple persistent threads, branch forking, Markdown rendering with one-click code copy, inline reasoning bubbles (`<think>`), file attachments, and per-message prompt/generation tok/s metrics.
- **Multimodal vision:** Attach images or paste screenshots (`Cmd+V`) across Gemma 3, Gemma 4, Qwen3-VL, and Qwen3.5/3.6; sibling `mmproj` projectors pair automatically and run attention on AMD GPUs (~250–360 MB VRAM vs 3.4–4.7 GB fallback).
- **Per-backend routing:** Run each conversation against the bundled local `llama-server` (with **VRAM Safe-Fit** automatic layer/context guardrails), a configured **OpenAI- or Anthropic-compatible remote provider**, or **Merlin**.

<div align="center">
  <img src="Assets/chat.jpg" alt="Kestrel native chat" width="760">
</div>

### 2. Sandboxed Agentic Runtime & MCP
- **Built-in tool loop & permission gates:** Read, edit, write, search (`grep`/glob), fetch URLs, and run shell commands gated behind explicit per-conversation folder selection (`toolCwd`), per-turn consent prompts, and configurable turn budgets.
- **Merlin Verified Agent Kernel:** Optional deterministic runtime featuring a workspace-locked JSONL ledger, macOS `sandbox-exec` confinement (plus opt-in fail-closed `requireOSConfinement`), post-condition **Guardian**, adversarial **Completion Verifier**, preemptive Stop cancellation (`SIGTERM` → `SIGKILL`), and per-family model profiles (Gemma 4/3, Qwen3/3.5, Llama 3, Mistral, Spark, LFM2.5, DeepSeek, GLM-4).
- **Isolated JavaScript Sandbox (`run_javascript`):** Runs compute snippets inside a non-persistent `WKWebView` + Web Worker with `connect-src 'none'` CSP and bounded execution timeouts.
- **Model Context Protocol (MCP):** Connect external stdio, HTTP, SSE, or WebSocket MCP tool servers. Local stdio MCP children run with an explicit session-key environment allowlist (stripping ambient API keys and `SSH_AUTH_SOCK`), a `4 MiB` frame cap, and secret-scrubbed logs.

### 3. Hardware-Aware Model Manager & Multi-Server Engine Control
- **Honest local fit estimates:** Reads your exact GPU VRAM, memory bandwidth, and system RAM to size models before downloading, and computes `--n-cpu-moe` automatically for MoE models.
- **Hugging Face discovery & resilient downloads:** Browse curated models or search Hugging Face live. Downloads verify file SHA-256 checksums, recover automatically from interrupted `.download` partials across app restarts (newest-first across `~/models`, `imagen/`, and `whisper/`), and bound concurrent transfers (`2` active) with **Resume all / Pause all / Cancel** controls.
- **Router Mode & Multi-Server Dashboard:** Serve OpenAI-compatible clients at `http://127.0.0.1:8080/v1` with dynamic on-demand model switching, or run multiple isolated engine instances pinned to separate GPUs/ports.
- **Speculative Decoding (MTP & DFlash):** Automatically activates embedded Multi-Token Prediction heads or downloaded DFlash drafts when VRAM permits, backing off dynamically on low-acceptance workloads.

<div align="center">
  <img src="Assets/models.jpg" alt="Kestrel model manager" width="760">
</div>

### 4. On-Device Audio, Vision, Image & Video Studios
- **GPU Speech & Subtitle Studio:** Powered by `whisper.cpp` on Metal and Silero VAD. Supports live microphone dictation into Chat, full audio/video timeline review with synchronized editable cues, context-aware offline subtitle translation preserving original/translated tracks, and export to `SRT`, `VTT`, `TXT`, `JSON`, or burned-in `.mov`.
- **Image Studio (Beta):** Built on `stable-diffusion.cpp` using Kestrel's Metal stack — text-to-image, image-to-image with mask editor, live step previews, and batch `2×`/`4×` upscaling with drag-to-compare preview.
- **Video Studio (Experimental):** Supports Wan 2.1/2.2, LTX-2, and HunyuanVideo. Explicit VRAM check before generation: 49 frames at 480p fills a 12 GB card, and only Wan 2.1 1.3B fits 12 GB cards today (larger models require 24 GB+).

<div align="center">
  <img src="Assets/benchmarks.jpg" alt="Kestrel benchmarks comparison" width="760">
</div>

---

## Security & Privacy Architecture

Kestrel enforces defense in depth across every local and network boundary (see [SECURITY.md](SECURITY.md) and [docs/adr/](docs/adr/README.md)):

- **Loopback-only by default:** `llama-server` binds `127.0.0.1` and strips user `--host 0.0.0.0` overrides unless LAN mode and an API key are both explicitly enabled.
- **Zero argv credential leaks:** Engine Bearer keys live in owner-only (`0600`) files under `~/Library/Application Support/Kestrel/secrets/` passed via `--api-key-file` (never exposed in `ps` arguments), and provider keys are isolated per route.
- **Encrypted optional LAN access:** Enabling LAN sharing runs traffic through [`LocalTLSProxy`](Sources/Servers/LocalTLSProxy.swift) (TLS 1.2+ with an owner-only RSA-2048 identity capped at `64` concurrent connections).
- **Strict off-loopback TLS:** Remote inference providers, remote MCP endpoints, and memory webhooks require `https://` / `wss://` off-loopback.
- **Supply-chain integrity:** Zero external SwiftPM dependencies, CodeQL Swift scanning on every push/PR, scoped CI `GITHUB_TOKEN` (`contents: read` except tag `release`), and bundled C++/Metal binaries compiled statically from pinned 40-character upstream commits in [`scripts/build-engines.sh`](scripts/build-engines.sh) plus audited [`patches/`](patches/).

---

## Verified Benchmarks

### Reference Hardware (AMD Radeon RX 6700 XT 12 GB, RDNA 2, KV `f16`, `pp512` / `tg128`)

| Model | Class | Prompt (t/s) | Generation (t/s) |
|---|---|---:|---:|
| Llama-3.2-1B Q4_K_M | Dense | 5,770 | 254 |
| Gemma-3-4B Q4_K_M | Dense | 1,751 | 89 |
| Qwen3-4B Q4_K_M | Dense | 1,562 | 98 |
| Qwen3-8B Q4_K_M | Dense | 851 | 61 |
| Qwen3.5-9B Q4_K_M | Dense | 743 | 52 |
| Gemma-4-12B Q4_K_XL | Dense | 534 | 37 |
| Qwen3.6-14B-A3B Q5_K_M | MoE (all experts in VRAM) | 1,243 | 67 |
| gpt-oss-20B Q4_K_M | MoE (all experts in VRAM) | 1,305 | 94 |
| Gemma-4-26B-A4B MXFP4 | MoE (`--n-cpu-moe 16`) | 595 | 25 |
| Qwen3.6-35B-A3B Q4_K_S | MoE (`--n-cpu-moe 24`) | 475 | 29 |

### `gpt-oss-20B` vs Apple Silicon Reference (`-ngl 99 -t 1 -fa 1 -b 2048 -ub 2048`)

| Test | RX 6700 XT 12 GB | [Mac mini M4 Pro 64 GB](https://github.com/ggml-org/llama.cpp/discussions/15396#discussioncomment-14226807) | [MBP M3 Max 128 GB](https://github.com/ggml-org/llama.cpp/discussions/15396#discussioncomment-14224424) | [M4 Max 36 GB](https://github.com/ggml-org/llama.cpp/discussions/15396#discussioncomment-14225207) |
|---|---:|---:|---:|---:|
| pp2048 | 1,233 | 701 | 1,348 | — |
| pp8192 | **1,088** | 619 | 1,040 | — |
| pp16384 | **919** | 535 | 908 | — |
| pp32768 | **610** | 420 | 531 | — |
| tg128 | 95.0 | 63.3 | 64.3* | 95.9 |

*\*M3 Max `tg128` reference was thermally throttled per the linked upstream post; compare decode throughput against M4 Max (`95.9 t/s`). Both files retain native MXFP4 expert weights (`10.81 GiB` Q4_K_M repack vs `11.27 GiB` stock MXFP4).*

### Community Contributed Benchmarks (`pp512` / `tg128`)

| GPU | System | Model | Prompt (t/s) | Generation (t/s) |
|---|---|---|---:|---:|
| Radeon RX 6950 XT 16 GB | Unreported | Qwen3-Coder-30B-A3B Q4_K_M (`ncmoe 23`) | 587.3 | 47.8 |
| Radeon RX 6950 XT 16 GB | Unreported | Gemma-4-12B Q4_K_M (dense) | 595.7 | 53.4 |
| Radeon Pro Vega II 32 GB (GCN) | Mac Pro 2019 (Xeon W 12-core, 96 GB) | Qwen3.6-35B-A3B Q4_K_S (all VRAM) | 284.7 | 42.1 |
| Radeon Pro Vega II 32 GB (GCN) | Mac Pro 2019 (Xeon W 12-core, 96 GB) | Gemma-4-26B-A4B Q4_K_M (MoE) | 190.3 | 47.9 |
| Radeon RX 6900 XT 16 GB | Mac Pro 2019 (Xeon W 16-core, 96 GB) | Qwen3-4B Q4_K_M (dense) | 291.4 | 97.5 |
| Radeon RX 5600 XT 6 GB | Hackintosh (i5-12400F, DDR5) | Qwen3-4B Q4_K_M (dense) | 100.0 | 52.1 |
| Radeon Pro 5500M 8 GB | MacBook Pro 16" 2019 (Core i9-9980HK) | Spark-X2.5 1.7B Q8_0 (dense) | 1,013.9 | 54.9 |
| Radeon Pro 5500M 8 GB | MacBook Pro 16" 2019 (Core i9-9980HK) | Spark-X2.5 4B Q4_K_M (dense) | 395.9 | 33.0 |

---

## Messaging & Positioning Rails (For Contributors & Marketing Agents)

All external communications, landing pages, release announcements, and campaign copy must remain strictly aligned with verified facts below:

| Verified Claims You Can Lead With | Guardrails — Never Claim These |
|---|---|
| Native **macOS 14+** app for **Apple Silicon (`arm64`), Intel AVX2, and Legacy pre-AVX2 Macs** | Do **not** claim Windows or Linux downloads exist today (tracked on [ROADMAP.md](ROADMAP.md)) |
| Fixes AMD dGPU corruption & CPU fallback: **~61 t/s** on Qwen3-8B and **~29 t/s** sustained on Qwen3.6-35B MoE (vs 0.6–2.6 t/s / broken stock `llama.cpp` on RX 6700 XT) | Do **not** claim identical tok/s across smaller GPUs; always name hardware (`RX 6700 XT 12 GB`) and quant |
| **100% local by default:** `127.0.0.1` loopback bind, zero accounts, zero telemetry, file-backed `0600` keys | Do **not** claim remote provider routes are local inference (users can opt in to remote APIs explicitly) |
| **Sandboxed AI execution:** macOS `sandbox-exec` workspace shell, isolated `WKWebView` CSP JS worker, allowlisted MCP stdio env | Do **not** hide the ad-hoc signing caveat: builds have no paid Apple Developer ID / notarization |
| **Zero external Swift dependencies**, GPL-3.0 open source, built reproducibly from pinned upstream commits + audited patches | Do **not** advertise experimental features (`Video Studio`, `Dynamic MoE` behind `KESTREL_MOE_UI=1`) as GA without their VRAM/RAM caveats |

---

## Research Deep-Dive: AMD GPUs on Metal

<details>
<summary><strong>1. KestrelGEMM (Tiled Prefill Matrix Multiplication on RDNA)</strong></summary>

Stock `llama.cpp` prefill falls back to slow matrix-vector execution on AMD because Metal's `mul_mm` kernel uses `simdgroup_matrix`, which crashes on AMD drivers. **KestrelGEMM** implements tiled packed-half matrix multiplication with double-buffered 8 KiB tiles for dense and MoE expert (`mul_mm_id`) layers on AMD RDNA (`wave32`), leaving Apple Silicon and GCN untouched (`GGML_METAL_MM_MANUAL_DISABLE=1` reverts). On RX 6700 XT (`Qwen3-8B Q4_K_M`), `pp512` rises from `93 → 228 t/s` (initial) to **`764–851 t/s`**, and `Qwen3-Coder-30B-A3B` (`ncmoe 20`) improves `+37%` (`90 → 124 t/s`).

</details>

<details>
<summary><strong>2. AMD Flash Attention & TurboQuant KV Compression</strong></summary>

Any quantized KV cache requires Flash Attention, which on discrete AMD GPUs falls back silently to CPU (`3.9–13.6 t/s`). Kestrel ships a validated AMD Metal Flash Attention kernel (head dims **64, 72, 128, 256, 512**) supporting `f16`, `q8_0`, `q4_0`, and **TurboQuant** (`Turbo3` / `Turbo4`, head dims `128–640` on wave32 and wave64):
- `Qwen3-8B q8_0` decode (`1k` ctx, RX 6700 XT): `3.9 t/s (CPU) → 30.3 t/s (GPU)` (`pp2048`: `40 → 100 t/s`).
- `q8_0` keys + `Turbo4` values (`6` bits/channel) holds perplexity within `-0.7% / +0.2% / +0.4%` vs `f16` across Qwen3-4B, Qwen3-8B, and Qwen3.6-35B while cutting KV footprint ~38% below `q8_0`.

</details>

<details>
<summary><strong>3. Persistent Staging Buffers (Flat Long-Run MoE Generation)</strong></summary>

Without persistent staging, MoE layers crossing CPU↔VRAM allocate thousands of `IOAccelerator` resources per generation (`11,000+` regions captured in `IOAccelResourceCreate`), degrading throughput from `14 → 5.7 t/s` and stalling the GPU driver. Persistent single-buffer staging per device eliminates per-copy resource allocation (`Qwen3.6-35B-A3B` on RX 6700 XT: `pp512` `155.3 ± 7.7 → 179.9 ± 0.2 t/s`, `tg128` `18.2 ± 1.4 → 23.3 ± 0.4 t/s`, flat `~21–22 t/s` over 2,200+ tokens).

</details>

<details>
<summary><strong>4. AMD GCN / Vega Wave64 Kernels (RX 500, Vega, Radeon VII)</strong></summary>

Pre-RDNA AMD GPUs execute 64-wide wavefronts (`wave64`) and lack simdgroup reductions. Kestrel detects `wave64` automatically at startup (switching Polaris/pre-Vega `gfx803` onto 16-bit aligned reads via `MTLDevice.architecture`, overrideable with `KESTREL_MV_ALIGN=1|0`):
- **RX 580:** K-quant decode `1.3 t/s (CPU) → ~51 t/s (GPU)`.
- **Radeon RX Vega 64:** Qwen3-4B Q3_K_M `3.96 → 44 t/s` decode; `pp8k` `295 → 457 t/s`.
- **Radeon Pro Vega II (Mac Pro 2019):** Qwen3.6-35B-A3B `285 t/s` prompt / `42 t/s` decode.

</details>

<details>
<summary><strong>5. Dynamic MoE Bounded Expert Cache (Experimental, <code>KESTREL_MOE_UI=1</code>)</strong></summary>

Enabled by setting `KESTREL_MOE_UI=1` in **Settings → Extra arguments** on single-GPU setups with sufficient host RAM headroom (`W + max(0.25×W, 4 GiB)`). Keeps `K` GPU-resident expert cache slots (`A ≤ K ≤ E`) in VRAM via an on-GPU LRU table while holding the full expert bank in wired host RAM. On RX 6700 XT (`Qwen3.6-35B-A3B Q2_K_XL`, `L=40, E=256, A=8`), `Dynamic K8` drops PP VRAM from `~6 GiB → 2.78 GiB` (`~54%` reduction) and lifts `tg128` from `~22–24.5 → 32.44 ± 0.45 t/s`. Disabled automatically if RAM headroom is insufficient.

</details>

---

## Architecture & Build From Source

```text
Kestrel
├── Sources/                Swift 6 (StrictConcurrency) KestrelCore + Kestrel + merlin CLIs
├── Assets/                 App icon, screenshots, bundled rebranded Web UI
├── patches/                Audited Metal, wave64, MoE cache & template patches
├── scripts/                Reproducible static engine build, packaging & test scripts
├── Tests/                  833 deterministic checks (kestrel-checks)
└── docs/                   Architecture Decision Records (docs/adr/), manuals & benchmarks
```

**Build Prerequisites:** macOS 14+, Xcode Command Line Tools (`xcode-select --install`), CMake.

```bash
git clone https://github.com/0xda7/kestrel
cd kestrel
./scripts/build-engines.sh      # clones pinned llama.cpp/whisper/sd, applies patches, builds static bins
./scripts/test.sh               # runs the 833-check verification suite
KESTREL_NO_BUMP=1 ./make-app.sh # builds Swift 6 app and packages dist/Kestrel.app
./scripts/make-dmg.sh           # creates installable dist/Kestrel-v<VERSION>.dmg
```

Key project references: [SECURITY.md](SECURITY.md) · [ROADMAP.md](ROADMAP.md) · [docs/adr/](docs/adr/README.md) · [CONTRIBUTING.md](CONTRIBUTING.md) · [CHANGELOG.md](CHANGELOG.md)

---

## Good to Know (Current Beta Caveats)

- **IDE clients (`VS Code`, `Cline`, `Continue`):** External extensions send large (`15–19k` token) system/tool prompts per request; cold runs saturate GPUs without Flash Attention, though single-slot resumable prefill, prompt-cache reuse, and inline reasoning mitigate repeat turns.
- **Vision KV slot persistence:** Upstream `llama.cpp` cannot serialize slot KV state while an `mmproj` projector is loaded; Kestrel disables slot persistence automatically on multimodal sessions.
- **Diagnostics:** Export redacted logs from **Settings → Server log** and open bug reports in [GitHub Issues](https://github.com/0xda7/kestrel/issues).

---

## License, Credits & Support

**GPL-3.0-or-later** — see [LICENSE](LICENSE). Free to use, study, modify, and redistribute; any distributed derivative must remain GPL-3.0.

- **Inference engines:** [`llama.cpp`](https://github.com/ggml-org/llama.cpp), [`whisper.cpp`](https://github.com/ggml-org/whisper.cpp), [`stable-diffusion.cpp`](https://github.com/leejet/stable-diffusion.cpp)
- **AMD Metal inspiration & hardware testing:** [`iRon-Llama`](https://github.com/Basten7/iRon-Llama-RC1) (Basten7), Chris Hafey (multi-GPU Mac Pro benchmarks)
- **Maintainer:** Northlatch Labs ([@Northlatch-Labs-LLC](https://github.com/Northlatch-Labs-LLC))

### Support the Project

Kestrel is open source and independent. [Sponsor Kestrel on GitHub](https://github.com/0xda7/kestrel#support-the-project) to help fund hardware validation and multi-platform engineering.
