# Security Policy

## Supported versions

Only the latest release receives security fixes.

## Threat Model & Trust Boundaries

Kestrel is local-first by default with explicit, fail-closed controls across each external and privileged boundary:

1. **Local Inference Server (`llama-server`)**
   - Binds to `127.0.0.1` by default and always enforces an engine Bearer key read from an owner-only (`0600`) file under `~/Library/Application Support/Kestrel/secrets/` via `--api-key-file` (never passed in CLI `argv`, which is visible via `ps`).
   - Optional LAN sharing requires enabling the API key AND runs through [LocalTLSProxy.swift](Sources/Servers/LocalTLSProxy.swift) (TLS 1.2+ with an owner-only `0600` RSA-2048 identity and a concurrent connection cap of `64`).
2. **External Network Egress (User-Initiated / Opt-In Only)**
   - **Model downloads**: `huggingface.co` when explicitly initiated by the user.
   - **Auto-updates**: GitHub Releases API (`api.github.com`) and release asset downloads restricted to `https://` on `github.com`, `api.github.com`, and `*.githubusercontent.com`. Downloads require `checksums.txt` with exact filename + 64-hex SHA-256 validation and code-signature/Team-ID verification before swapping the bundle.
   - **Remote Inference Routes**: Off-loopback routes require `https://` (`InferenceRoute.normalizedURL`). Credentials live per-route in `LocalSecretStore` (`0600`).
   - **Remote MCP Servers**: Off-loopback HTTP/WebSocket/SSE servers require `https://` or `wss://` (`MCPTransportSecurity`).
   - **Memory Archive Hook**: Off-loopback webhooks require `https://`.
   - **Telemetry**: Zero analytics, tracking, or account servers.
3. **Agentic Execution & Tool Isolation**
   - **Classic agent & Merlin kernel**: `exec_shell_command` runs inside a workspace-rooted macOS `sandbox-exec` profile (`MerlinShell` supports opt-in fail-closed `requireOSConfinement`) and never runs when no conversation folder is selected (`toolCwd == nil`).
   - **JavaScript sandbox (`run_javascript`)**: Non-persistent `WKWebView` with a strict `connect-src 'none'` Content Security Policy and Web Worker isolation.
   - **Local stdio MCP children (`MCPStdioTransport`)**: Spawned with an explicit session-key allowlist (ambient host tokens such as `OPENAI_API_KEY`, `AWS_SECRET_ACCESS_KEY`, `GITHUB_TOKEN`, and `SSH_AUTH_SOCK` are stripped), a 4 MiB frame-buffer ceiling, and URL credential redaction on logged stderr (`SecretRedactor`).

## Automated Checks & Supply Chain

- **CodeQL** static Swift analysis runs on every push/PR (`.github/workflows/codeql.yml`).
- **CI Test Gate & Scoped Token**: Every push executes `kestrel-checks`; workflow tokens default to `contents: read` with `contents: write` scoped strictly to the tag `release` job (`.github/workflows/build.yml`).
- **Dependency Hygiene**: Kestrel uses zero external SwiftPM dependencies. Bundled C++/Metal binaries (`llama.cpp`, `whisper.cpp`, `stable-diffusion.cpp`) are built statically in CI from **40-character commit pins** (`scripts/build-engines.sh`) plus audited patches in [`patches/`](patches/).

## Reporting a Vulnerability

Please open a [private security advisory](https://github.com/0xda7/kestrel/security/advisories/new) or contact the maintainer via GitHub. Do not open public issues for security-sensitive reports.
