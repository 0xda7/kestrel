# ADR 0004: Fail-Closed Release and Update Integrity

- **Status**: Accepted
- **Date**: 2026-12-02

## Context
Ad-hoc and Developer-ID macOS updates over GitHub Releases must prevent downgraded binaries, partial-filename checksum spoofing, cross-architecture installs, and CI token over-privilege.

## Decision
1. Release workflows (`.github/workflows/build.yml`) default `GITHUB_TOKEN` to `contents: read`, elevating to `contents: write` exclusively inside the tag-gated `release` job.
2. `UpdateChecker` accepts release metadata and DMG assets only over `https://` on `github.com`, `api.github.com`, or `*.githubusercontent.com`, selects assets strictly by `(arm64 | x86_64 AVX2 | x86_64 no-AVX2)` channel, validates exact-filename 64-hex SHA-256 digests (`validatedSHA256Checksum`), and verifies code signature / Team ID before atomic bundle swap.

## Consequences
- **Positive**: PR/test CI jobs cannot mutate repo contents; unverified or channel-mismatched DMGs are deleted before mounting.
- **Trade-off**: Release tooling must always attach `checksums.txt` and stamp `VERSION`, `AboutTab.swift`, `CITATION.cff`, and `CHANGELOG.md` via `scripts/release.sh`.
