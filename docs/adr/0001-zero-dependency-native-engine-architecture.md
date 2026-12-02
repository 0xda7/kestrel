# ADR 0001: Zero-Dependency SwiftPM App & Reproducibly Patched Native Engines

- **Status**: Accepted
- **Date**: 2026-12-02

## Context
Kestrel targets local LLM, vision, audio, and diffusion workloads on both Intel Macs with AMD Radeon dGPUs/eGPUs and Apple Silicon Macs. Upstream `llama.cpp`, `whisper.cpp`, and `stable-diffusion.cpp` require custom AMD RDNA/Vega Metal shaders, TurboQuant KV kernels, and Dynamic MoE caching, while Swift dependency trees introduce supply-chain surface and binary bloat.

## Decision
1. Keep the SwiftPM manifest (`Package.swift`) at **zero external dependencies**, compiling all domain logic into `KestrelCore` under Swift 6 (`StrictConcurrency`) across all executables (`Kestrel`, `merlin`, `merlin-eval`, `kestrel-checks`).
2. Build static C++/Metal engine binaries from pinned 40-character upstream commits in `scripts/build-engines.sh` combined with quilt-style audited patch series in `patches/`. Refuse CI environment pin overrides (`KES-11`).

## Consequences
- **Positive**: Zero third-party Swift package CVEs, fast incremental builds, auditable Metal kernel diffs, and deterministic CI artifacts.
- **Trade-off**: Maintainers own weekly rebase checks (`.github/workflows/bump-engines.yml`) when upstream `llama.cpp` refactors Metal kernels.
