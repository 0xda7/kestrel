# ADR 0002: Defense-in-Depth Agent, WebKit Worker, and MCP Subprocess Sandboxing

- **Status**: Accepted
- **Date**: 2026-12-02

## Context
Kestrel exposes local filesystem, shell, JavaScript execution, and external MCP server tools to local and remote language models. Prompt injection or buggy/malicious MCP tools must not escape workspace bounds or harvest host credentials.

## Decision
1. **Workspace & Shell Isolation**: Without an explicit conversation folder (`toolCwd == nil`), all cwd-scoped tools are removed before prompt serialization. When active, shell commands run inside a workspace-scoped macOS `sandbox-exec` profile (`MerlinShell`), supporting fail-closed `requireOSConfinement` and process-group cancellation (`SIGTERM` -> `SIGKILL`).
2. **JavaScript Sandbox**: `run_javascript` runs inside an ephemeral `WKWebView` + Web Worker with `connect-src 'none'` CSP and bounded execution timeouts (`JavaScriptSandboxService`).
3. **MCP Stdio Isolation**: `MCPStdioTransport` constructs child environments from an explicit POSIX session allowlist merged only with per-server `0600`-stored overrides (`LocalSecretStore`), enforces a `4 MiB` stdout line-frame cap, and scrubs logged stderr via `SecretRedactor`.

## Consequences
- **Positive**: Ambient shell/API keys and SSH sockets never reach MCP children, unbounded stdout streams cannot crash the host, and prompt-injected shell commands stay confined.
- **Trade-off**: MCP servers requiring custom environment variables must declare them explicitly in server settings.
