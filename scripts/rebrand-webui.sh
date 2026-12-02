#!/bin/zsh
# Rebrands the prebuilt llama.cpp web UI (MIT) into Assets/web-ui, served with --path.
# Only user-visible strings change; wire identifiers and storage keys are left alone.
# A substitution that stops matching is a hard error, not a silent pass-through.
set -e

ROOT="${0:a:h:h}"
SRC="${1:-$ROOT/vendor/llama.cpp/build-static/tools/ui/dist}"
OUT="$ROOT/Assets/web-ui"

[ -f "$SRC/index.html" ] || { echo "no web UI assets at $SRC (build the engine first)"; exit 1; }

rm -rf "$OUT"
mkdir -p "$OUT"
# _gzip is the pre-compressed copy for the embedded server; --path wants plain files
(cd "$SRC" && tar cf - --exclude=_gzip .) | (cd "$OUT" && tar xf -)

bundle=$(find "$OUT/_app" -name 'bundle.*.js' | head -1)
[ -n "$bundle" ] || { echo "no bundle.*.js under $OUT/_app"; exit 1; }

python3 - "$bundle" "$OUT/manifest.webmanifest" "$OUT/index.html" <<'PY'
import json, sys

bundle, manifest, index = sys.argv[1], sys.argv[2], sys.argv[3]

# `llama-ui` is the app name the document title interpolates; the other is the one
# hardcoded title in the bundle.
subs = [
    ('VITE_PUBLIC_APP_NAME||"llama-ui"', 'VITE_PUBLIC_APP_NAME||"Kestrel"'),
    ('"Search · llama.cpp"',             '"Search · Kestrel"'),
    ('`llama_settings_${',               '`kestrel_settings_${'),
]
src = open(bundle, encoding="utf-8").read()
for old, new in subs:
    if old not in src:
        raise SystemExit(f"rebrand: pattern not found in bundle: {old}")
    src = src.replace(old, new)
open(bundle, "w", encoding="utf-8").write(src)

m = json.load(open(manifest, encoding="utf-8"))
m["name"] = m["short_name"] = "Kestrel"
m["description"] = "Local AI chat interface. llama.cpp web UI, rebranded for Kestrel."
m["background_color"] = m["theme_color"] = "#191410"
json.dump(m, open(manifest, "w", encoding="utf-8"), ensure_ascii=False, separators=(",", ":"))

# The UI is upstream's work, so credit it where a user can see it.
badge = """<style>
#kestrel-upstream-credit{position:fixed;right:8px;bottom:6px;z-index:2147483647;
 font:11px/1.4 -apple-system,BlinkMacSystemFont,sans-serif;opacity:.45;
 color:currentColor;text-decoration:none;pointer-events:auto}
#kestrel-upstream-credit:hover{opacity:.9}
@media (max-width:640px){#kestrel-upstream-credit{display:none}}
</style>
<a id="kestrel-upstream-credit" href="https://github.com/ggml-org/llama.cpp" target="_blank"
   rel="noopener">llama.cpp web UI (MIT), rebranded for Kestrel</a>
"""
html = open(index, encoding="utf-8").read()
if "kestrel-upstream-credit" not in html:
    if "</body>" not in html:
        raise SystemExit("rebrand: no </body> in index.html")
    html = html.replace("</body>", badge + "</body>", 1)
open(index, "w", encoding="utf-8").write(html)
PY

# App icon: our art under the filenames the bundle swaps at runtime (it picks
# ico/svg by theme). The iOS splash screens carry upstream's logo and only matter
# for "add to home screen", so they go, and the service worker manifest is rebuilt
# to match: a stale precache is what keeps serving the old icon.
ICON="$ROOT/Assets/kestrel-icon-1024.png"
[ -f "$ICON" ] || ICON="$ROOT/icon-1024.png"
if [ -f "$ICON" ]; then
    for spec in "apple-touch-icon-180x180.png 180" "pwa-64x64.png 64" "pwa-192x192.png 192" \
                "pwa-512x512.png 512" "maskable-icon-512x512.png 512"; do
        set -- ${=spec}
        sips -s format png -z "$2" "$2" "$ICON" --out "$OUT/$1" >/dev/null
    done
    sips -s format png -z 48 48   "$ICON" --out "$OUT/.ico48.png"  >/dev/null
    sips -s format png -z 512 512 "$ICON" --out "$OUT/.icon512.png" >/dev/null
    rm -f "$OUT"/apple-splash-*.png
    GLYPH="$ROOT/AppIcon.icon/Assets/glyph.png"
    sips -s format png -z 256 256 "${GLYPH:-$ICON}" --out "$OUT/.icon256.png" >/dev/null
    python3 - "$OUT" "$ROOT" <<'PYICON'
import base64, glob, hashlib, os, re, struct, sys, zlib
out, root = sys.argv[1], sys.argv[2]

png48  = open(os.path.join(out, ".ico48.png"), "rb").read()
png512 = open(os.path.join(out, ".icon512.png"), "rb").read()

# ICO container around a PNG frame (browsers have read PNG-in-ICO since Vista)
ico = struct.pack("<HHH", 0, 1, 1) + struct.pack("<BBBBHHII", 48, 48, 0, 0, 1, 32, len(png48), 22) + png48
svg_asset = os.path.join(root, "Assets", "kestrel-icon.svg")
if os.path.isfile(svg_asset):
    svg = open(svg_asset, "rb").read()
else:
    svg = ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512">'
           '<image width="512" height="512" href="data:image/png;base64,'
           + base64.b64encode(png512).decode() + '"/></svg>').encode()

for name, blob in [("favicon.ico", ico), ("favicon-dark.ico", ico),
                   ("favicon.svg", svg), ("favicon-dark.svg", svg)]:
    open(os.path.join(out, name), "wb").write(blob)
for tmp in (".ico48.png", ".icon512.png"):
    os.remove(os.path.join(out, tmp))

index = os.path.join(out, "index.html")
html = open(index, encoding="utf-8").read()
html = re.sub(r'\s*<link[^>]*rel="apple-touch-startup-image"[^>]*>', '', html)
open(index, "w", encoding="utf-8").write(html)

# The sidebar mark is upstream's logo inlined in the bundle as a template literal.
os.remove(os.path.join(out, ".icon256.png"))
bundle = glob.glob(os.path.join(out, "_app", "immutable", "bundle.*.js"))[0]
js = open(bundle, encoding="utf-8").read()
m = re.search(r'`<svg width="(?:512|600)" height="(?:512|600)" viewBox="0 0 (?:512|600) (?:512|600)" fill="none".*?</svg>\s*`', js, re.S)
if not m:
    raise SystemExit("rebrand: inline logo svg not found in bundle")
# Use pure vector K-mark geometry; upstream runtime replaces hex fills with currentColor,
# so rgb(200,86,30) preserves the copper ignition accent while stem/arms track currentColor.
ours = (
    '`<svg width="512" height="512" viewBox="132 122 268 268" fill="none" xmlns="http://www.w3.org/2000/svg">'
    '<rect x="150" y="126" width="62" height="260" rx="6" fill="currentColor"/>'
    '<polygon points="200,230 332,126 382,126 270,276" fill="currentColor"/>'
    '<polygon points="200,282 332,386 382,386 270,236" fill="currentColor"/>'
    '<rect x="201" y="225" width="62" height="62" rx="6" transform="rotate(45 232 256)" fill="rgb(200,86,30)"/>'
    '</svg>`'
)
open(bundle, "w", encoding="utf-8").write(js[:m.start()] + ours + js[m.end():])

sw = os.path.join(out, "sw.js")
if os.path.exists(sw):
    src = open(sw, encoding="utf-8").read()
    kept = dropped = 0
    def fix(m):
        global kept, dropped
        url = m.group(1)
        rel = url.split("?")[0]
        # the navigation entry ("./") stands for index.html
        path = os.path.join(out, "index.html" if rel in ("./", "/", "") else rel)
        if not os.path.isfile(path):
            dropped += 1
            return ""
        kept += 1
        rev = hashlib.md5(open(path, "rb").read()).hexdigest()
        return '{url:"%s",revision:"%s"},' % (url, rev)
    src = re.sub(r'\{url:"([^"]+)",revision:"[^"]*"\},?', fix, src)
    src = src.replace(",]", "]")
    open(sw, "w", encoding="utf-8").write(src)
    print(f"  service worker: {kept} entradas revalidadas, {dropped} obsoletas fuera")
PYICON
else
    echo "WARNING: icon-1024.png missing; keeping upstream art"
fi

echo "web UI rebranded into ${OUT#$ROOT/} ($(du -sh "$OUT" | cut -f1))"
