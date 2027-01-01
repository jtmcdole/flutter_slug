#!/usr/bin/env bash
# Builds the dual GitHub Pages deployment bundle into build/pages/:
#   - /flutter_slug/         -> apps/maltese_reader (253-page GPU book reader)
#   - /flutter_slug/studio/  -> apps/gallery_bench  (4-tab GPU typography studio)
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${1:-$ROOT_DIR/build/pages}"

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR/studio"

echo "Building apps/maltese_reader for /flutter_slug/ ..."
(
  cd "$ROOT_DIR/apps/maltese_reader"
  flutter build web --wasm --release --base-href "/flutter_slug/"
)
cp -R "$ROOT_DIR/apps/maltese_reader/build/web/." "$OUT_DIR/"

echo "Building apps/gallery_bench for /flutter_slug/studio/ ..."
(
  cd "$ROOT_DIR/apps/gallery_bench"
  flutter build web --wasm --release --base-href "/flutter_slug/studio/"
)
cp -R "$ROOT_DIR/apps/gallery_bench/build/web/." "$OUT_DIR/studio/"

touch "$OUT_DIR/.nojekyll"
echo "Dual GitHub Pages bundle ready at $OUT_DIR"
