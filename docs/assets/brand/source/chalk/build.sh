#!/bin/bash
# Renders the README's chalk set into the places README.md reads them from.
#   bash docs/assets/brand/source/chalk/build.sh [all|grids|buttons|hero|demo]
# Needs Node with playwright-core (or PLAYWRIGHT_CORE=/path/to/playwright-core),
# Google Chrome, bun, gifski, and Python 3 with Pillow, NumPy and fontTools.
# The demo also needs a take in rec/ (see the brand README).
set -euo pipefail
C="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$C/../../../../.." && pwd)"
PART="${1:-all}"
BRAND="$REPO/docs/assets/brand"; READ="$REPO/docs/assets/readme"
HERO_FPS=25; HERO_MAX=$((3400 * 1024))
DEMO_FPS=20; DEMO_TARGET=28; DEMO_W=1200; DEMO_H=675; DEMO_MAX=8000000
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
want() { [ "$PART" = all ] || [ "$PART" = "$1" ]; }
R() { node "$C/render.mjs" "$@"; }
cd "$C"
bun build clawd-entry.ts --outfile pages/clawd.js --target browser >/dev/null

# encode <frames dir> <fps> <out.gif> <max bytes> <width>: lower quality, then narrower,
# then (20 fps or more) every other frame, until it fits.
encode() {
  local dir="$1" fps="$2" out="$3" max="$4" w="$5" q s=0 step ww src
  for step in 1 2; do
    src="$dir"
    if [ "$step" = 2 ]; then
      [ "$fps" -ge 20 ] || break
      src="$TMP/half"; rm -rf "$src"; mkdir -p "$src"
      local k=0
      for f in "$dir"/*.png; do
        if [ $((k % 2)) = 0 ]; then ln -s "$f" "$src/$(basename "$f")"; fi
        k=$((k + 1))
      done
      fps=$((fps / 2))
    fi
    for ww in "$w" $((w * 5 / 6)) $((w * 3 / 4)); do
      for q in 90 80 70 60 50 40; do
        gifski --quiet --motion-quality 100 --lossy-quality 100 --fps "$fps" --width "$ww" --quality "$q" -o "$out" "$src"/*.png
        s=$(stat -f%z "$out" 2>/dev/null || stat -c%s "$out")
        if [ "$s" -le "$max" ]; then echo "  $(basename "$out"): ${ww}px q$q ${fps}fps $((s / 1024)) KB"; return 0; fi
      done
    done
  done
  echo "  $out still over budget ($((s / 1024)) KB)" >&2
  return 1
}

if want grids; then
  python3 grids.py grid.json "$TMP/grids"
  python3 gridfix.py grid.json "$TMP/grids"
  for k in agents terminals; do for m in dark light; do cp "$TMP/grids/$k-$m.svg" "$READ/$k/$k-$m.svg"; done; done
  echo "  grids done"
fi
if want buttons; then
  for os in mac windows linux; do R still "pages/button.html?os=$os" "$READ/download/$os.png" 1120 320 0 1 --transparent >/dev/null; done
  R still "pages/button.html?os=x" "$READ/social/x.png" 1120 320 0 1 --transparent >/dev/null
  echo "  buttons done"
fi
if want hero; then
  R frames pages/hero.html "$TMP/hero" 1600 450 "$HERO_FPS" 1 >/dev/null
  encode "$TMP/hero" "$HERO_FPS" "$BRAND/openbar-hero.gif" "$HERO_MAX" 1600
  R still pages/hero.html "$BRAND/openbar-hero.png" 1600 450 1.2 1 >/dev/null
  # social preview: the banner on black, 1280 x 640
  python3 - "$BRAND/openbar-hero.png" "$BRAND/social-preview.png" <<'PY'
import sys
from PIL import Image
hero = Image.open(sys.argv[1]).convert("RGB").resize((1280, 360), Image.LANCZOS)
card = Image.new("RGB", (1280, 640), (8, 8, 8))
card.paste(hero, (0, 140))
card.save(sys.argv[2], optimize=True)
PY
fi
if want demo; then
  [ -f rec/meta.json ] || { echo "no take in rec/ (see the brand README)" >&2; exit 1; }
  mkdir -p build
  python3 timemap.py rec build/timemap.json "$DEMO_FPS" "$DEMO_TARGET"
  R frames "pages/demo.html?tm=../build/timemap.json" "$TMP/demo" "$DEMO_W" "$DEMO_H" "$DEMO_FPS" 1 >/dev/null
  encode "$TMP/demo" "$DEMO_FPS" "$READ/openbar-demo.gif" "$DEMO_MAX" "$DEMO_W"
fi
