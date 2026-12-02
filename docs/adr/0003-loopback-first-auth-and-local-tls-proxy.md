# ADR 0003: Loopback-First Binding, File-Backed Secrets, and Local TLS Proxy

- **Status**: Accepted
- **Date**: 2026-12-02

## Context
Passing API keys on `llama-server` command lines exposes secrets to local `ps(1)` inspection, while exposing HTTP endpoints on LAN interfaces risks plaintext credential sniffing (`CWE-319`) and connection-flood resource exhaustion (`CWE-400`).

## Decision
1. `llama-server` always binds `127.0.0.1` unless LAN sharing + API auth are both enabled, and reads its mandatory Bearer credential from an owner-only (`0600`) file (`--api-key-file`), never argv (`KES-04`).
2. User `extraArgs` pass through `ServerSettings.loopbackGuardedCLI` so `--host 0.0.0.0` cannot silently bypass LAN policy.
3. Optional LAN access terminates TLS 1.2+ inside `LocalTLSProxy` using an owner-only RSA-2048 identity (`0600`) and enforces `maxConcurrentConnections = 64`. Off-loopback remote inference routes and HTTP/WS MCP servers require TLS.

## Consequences
- **Positive**: Eliminates process-table credential leaks and cleartext off-loopback token transmission.
- **Trade-off**: Self-signed LAN TLS certificates require explicit client trust on remote devices.
