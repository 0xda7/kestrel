# Kestrel Modernization & Security Roadmap (`v0.93.0`)

Living engineering roadmap tracking Kestrel's progression from `v0.92.1` to a hardened, documented, market-ready `v0.93.0` release.

## Status Summary

| Phase | Focus | Status |
| :--- | :--- | :--- |
| **Phase 1 — Foundation** | Swift 6 target parity, compiler-warning elimination, CI least-privilege & 40-char SHA pinning | **Complete** |
| **Phase 2 — Hardening** | MCP env isolation & buffer bounds (`SEC-01`, `SEC-02`, `SEC-06`), updater SHA-256/origin pinning (`SEC-03`), TLS proxy connection cap (`SEC-05`) | **Complete** |
| **Phase 3 — Architecture & Reliability** | Testable pure security policy seams + deterministic unit & integration regression checks in `kestrel-checks` | **Complete** |
| **Phase 4 — Delivery** | Accurate `SECURITY.md`, Architecture Decision Records (`docs/adr/`), `v0.93.0` release packaging & live verification | **Complete** |

---

## Phase 1: Foundation — Tooling, Compiler Hygiene & CI Supply Chain
- **Objectives**: Enforce uniform Swift 6 strict concurrency across every target, eliminate actionable compiler warnings in `KestrelCore`, and harden CI workflows against token over-privilege and truncated commit pins.
- **Tasks**:
  1. Add `swiftSettings: concurrencySettings` to the `Kestrel` executable target in `Package.swift`.
  2. Replace deprecated `String(cString:)` calls in `Sources/App/Support.swift` with null-terminated UTF-8 decoding and silence unused lock-return warning in `Sources/Chat/ChatToolsService.swift`.
  3. Restrict `.github/workflows/build.yml` top-level permissions to `contents: read` (granting `contents: write` only on the `release` job) and fix `.github/workflows/bump-engines.yml` to pin full 40-character hexadecimal SHAs (`SEC-04`, `ARCH-01`).
- **Acceptance Criteria**: `Kestrel` and `kestrel-checks` build cleanly in Swift 6 mode without `Support.swift` / `ChatToolsService.swift` warnings; workflow YAML passes structural validation.
- **Learning Goal**: Understand CI least-privilege token scoping and why 7-character git short SHAs are unsafe for supply-chain pinning.

## Phase 2: Hardening — Defense-in-Depth Across Process, Network & Update Boundaries
- **Objectives**: Remediate all High and Medium security findings (`SEC-01`, `SEC-02`, `SEC-03`, `SEC-05`, `SEC-06`).
- **Tasks**:
  1. **`MCPStdioTransport` (`SEC-01`, `SEC-02`, `SEC-06`)**: Introduce an explicit base environment allowlist (`sanitizedEnvironment(base:overrides:)`), enforce a `maxBufferedBytes` cap (4 MiB) on stdout framing, and scrub stderr logs via `SecretRedactor`.
  2. **`UpdateChecker` (`SEC-03`)**: Harden `expectedChecksum(in:forDMGBasename:)` to require exact filename matching and valid 64-character hex SHA-256 digests; enforce `isTrustedReleaseAssetURL(_:)` (`https` + GitHub release asset hosts) before storing or downloading `dmgURL` / `checksumsURL`.
  3. **`LocalTLSProxy` (`SEC-05`)**: Add `maxConcurrentConnections` (default `64`) to bound LAN file-descriptor and memory consumption under connection floods.
- **Acceptance Criteria**: No parent credentials leak to MCP stdio children; oversized newline-free frames fail closed; forged/substring checksums and non-GitHub/HTTP update URLs are rejected; excess TLS connections are refused cleanly.
- **Learning Goal**: Apply defense-in-depth at trust boundaries (child processes, auto-updaters, and network proxies).

## Phase 3: Architecture & Reliability — Pure Seams, Observability & Regression Suite
- **Objectives**: Expose pure, deterministic verification seams for every Phase 2 security control and lock them down in `kestrel-checks`.
- **Tasks**:
  1. Extract clean, unit-testable static/internal seams for MCP environment sanitization, MCP frame-buffer overflow handling, updater checksum/URL validation, and `LocalTLSProxy` connection-cap enforcement.
  2. Add comprehensive regression suite (`SecurityHardeningModernizationTests` or extensions registered in `__checkSet` / `CheckRegistry+Generated.swift`) covering all hardened paths and failure modes.
- **Acceptance Criteria**: `./scripts/test.sh` executes 100% green with new security & reliability checks registered and passing.
- **Learning Goal**: Design "deep modules with pure verification seams" so security invariants are provable in milliseconds without flaky network sockets.

## Phase 4: Delivery — Security Model Docs, ADRs & Market-Ready `v0.93.0` Release
- **Objectives**: Align documentation with reality, record architectural decisions in ADRs, and ship a verified `v0.93.0` build.
- **Tasks**:
  1. Update `SECURITY.md` to document every real ingress/egress boundary, credential store (`LocalSecretStore`), sandboxing layer (Merlin seatbelt, WebKit CSP worker, MCP env allowlist), and CI provenance control.
  2. Create `docs/adr/` with concise Architecture Decision Records (`ADR-0001` Zero-Dependency Native Engine Architecture, `ADR-0002` Defense-in-Depth Agent & MCP Sandboxing, `ADR-0003` Loopback-First Auth & Local TLS Proxy, `ADR-0004` Fail-Closed Release & Update Integrity).
  3. Update `ROADMAP.md` to all-complete, cut `v0.93.0` (`VERSION`, `AboutTab.swift`, `CITATION.cff`, `CHANGELOG.md`, `make-app.sh`, `make-dmg.sh`, `release.sh`), verify post-tag test suite, and relaunch `dist/Kestrel.app`.
- **Acceptance Criteria**: All Definition-of-Done gates green, `v0.93.0` tagged & pushed to `origin/main`, `dist/Kestrel.app` (`0.93.0`) running live.
- **Learning Goal**: Understand how ADRs and accurate threat-model documentation turn a solo codebase into an auditable, investor- and enterprise-ready product.
