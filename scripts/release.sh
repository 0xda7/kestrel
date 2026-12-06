#!/bin/zsh
# One-shot release: runs patch-series and unit-test gates, stamps CHANGELOG.md,
# AboutTab.swift, and CITATION.cff for the current VERSION, commits, tags,
# re-verifies ReleaseHygieneChecks, and pushes. CI publishes the DMG from the
# tag and extracts release notes from that CHANGELOG section.
set -e
cd "$(dirname "$0")/.."

V="$(tr -d '[:space:]' < VERSION)"

if ! print -r -- "$V" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$'; then
    echo "VERSION must be X.Y.Z (got '$V')" >&2
    exit 1
fi

if git rev-parse -q --verify "refs/tags/v$V" > /dev/null; then
    echo "tag v$V already exists; bump VERSION (./make-app.sh) first" >&2
    exit 1
fi

# Require a clean tree (including untracked non-ignored files) aside from release metadata files that this script stamps.
dirty=$(git status --porcelain | awk '{print $2}' | grep -Ev '^(CHANGELOG\.md|VERSION|Sources/App/AboutTab\.swift|CITATION\.cff)$' || true)
if [ -n "$dirty" ]; then
    echo "refusing to release with uncommitted changes outside release metadata:" >&2
    print -r -- "$dirty" >&2
    exit 1
fi

extract_section() {
    local header="$1"
    awk -v h="$header" '
        index($0, "## [" h "]") == 1 { p = 1; next }
        p && /^## \[/ { exit }
        p { print }
    ' CHANGELOG.md
}

if grep -q '^## \[Unreleased\]' CHANGELOG.md; then
    notes=$(extract_section "Unreleased")
elif grep -q "^## \[$V\]" CHANGELOG.md; then
    notes=$(extract_section "$V")
else
    echo "CHANGELOG.md has no '## [$V]' section and no '## [Unreleased]' to stamp" >&2
    exit 1
fi

if ! print -r -- "$notes" | grep -q '[^[:space:]]'; then
    echo "CHANGELOG.md release section for $V is empty" >&2
    exit 1
fi

# AppInfo.version now reads the bundle's CFBundleShortVersionString (stamped from
# VERSION by make-app.sh); the literal below is only the CLI-checks fallback and the
# sed target. Stamp it here too so a release can never ship mislabeled (v0.89.1 and
# v0.90.0 both shipped mislabeled because the old constant was edited by hand).
sed -i '' "s/static let versionFallback = \"[^\"]*\"/static let versionFallback = \"$V\"/" Sources/App/AboutTab.swift
# Post-condition: the stamp must have matched.
grep -q "static let versionFallback = \"$V\"" Sources/App/AboutTab.swift || {
    echo "error: failed to stamp version $V into Sources/App/AboutTab.swift" >&2; exit 1; }

# Citation metadata rode ~30 releases stale (frozen at 0.83.21) because nothing
# stamped it (audit G6). Stamp it beside the CHANGELOG so it can't drift again.
if [ -f CITATION.cff ]; then
    sed -i '' -E "s/^version: ['\"]?[0-9][^'\"]*['\"]?/version: \"$V\"/" CITATION.cff
    sed -i '' -E "s/^(date-released: ).*/\1'$(date +%Y-%m-%d)'/" CITATION.cff
fi

# Pre-tag verification gates (before stamping CHANGELOG/creating tag so a failure
# leaves no partial tag or stamped changelog without its tag).
PIN="$(grep -oE 'LLAMA_COMMIT:-[a-f0-9]+' scripts/build-engines.sh | cut -d- -f2)"
./scripts/check-patch-series.sh "$PIN"
./scripts/test.sh

if grep -q '^## \[Unreleased\]' CHANGELOG.md; then
    sed -i '' "s/^## \[Unreleased\]/## [$V] - $(date +%F)/" CHANGELOG.md
fi

if ! extract_section "$V" | grep -q '[^[:space:]]'; then
    echo "error: CHANGELOG.md has no non-empty '## [$V]' section after stamping" >&2
    exit 1
fi

git add CHANGELOG.md VERSION Sources/App/AboutTab.swift CITATION.cff
git diff --cached --quiet || git commit -m "release: $V"

# annotated so the tag is a real object and tag.gpgsign can sign it; a lightweight tag cannot be
git tag -a "v$V" -m "Kestrel v$V"

# Re-verify release hygiene with the new tag and stamped CHANGELOG in place.
./scripts/test.sh

git push origin main "v$V"
echo "released v$V"
