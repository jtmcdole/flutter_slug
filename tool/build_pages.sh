#!/usr/bin/env bash
# Builds the GitHub Pages deployment bundle into build/pages/:
#   - /flutter_slug/                     -> apps/maltese_reader (253-page GPU book reader)
#   - /flutter_slug/studio/              -> apps/gallery_bench  (4-tab GPU typography studio)
#   - /flutter_slug/visor/               -> examples/visor_hud  (curved visor HUD + core_bus)
#   - /flutter_slug/cards/               -> examples/card_hand  (255-layer stenciled card hand)
#   - /flutter_slug/codelab/             -> examples/codelab_steps (4-step interactive codelab)
#   - /flutter_slug/codelab_steps.tar.gz -> clean DartPad ?url= archive (pubspec + lib only)
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${1:-$ROOT_DIR/build/pages}"
CODELAB_DIR="$ROOT_DIR/examples/codelab_steps"

cleanup_codelab() {
  rm -f "$CODELAB_DIR/pubspec_overrides.yaml" "$CODELAB_DIR/pubspec.lock"
}
trap cleanup_codelab EXIT

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR/studio" "$OUT_DIR/visor" "$OUT_DIR/cards" "$OUT_DIR/codelab"

build_web_target() {
  local rel_dir="$1"
  local base_href="$2"
  local dest_dir="$3"
  echo "Building $rel_dir for $base_href ..."
  (
    cd "$ROOT_DIR/$rel_dir"
    flutter build web --wasm --release --base-href "$base_href"
  )
  cp -R "$ROOT_DIR/$rel_dir/build/web/." "$dest_dir/"
}

build_web_target "apps/maltese_reader" "/flutter_slug/" "$OUT_DIR"
build_web_target "apps/gallery_bench" "/flutter_slug/studio/" "$OUT_DIR/studio"
build_web_target "examples/visor_hud" "/flutter_slug/visor/" "$OUT_DIR/visor"
build_web_target "examples/card_hand" "/flutter_slug/cards/" "$OUT_DIR/cards"

cat <<'EOF' > "$CODELAB_DIR/pubspec_overrides.yaml"
dependency_overrides:
  flutter_slug:
    path: ../../packages/flutter_slug
  slug_font:
    path: ../../packages/slug_font
EOF
(
  cd "$CODELAB_DIR"
  flutter pub get
)
build_web_target "examples/codelab_steps" "/flutter_slug/codelab/" "$OUT_DIR/codelab"
cleanup_codelab

echo "Packing codelab_steps.tar.gz for DartPad (?url=) ..."
tar -czf "$OUT_DIR/codelab_steps.tar.gz" -C "$CODELAB_DIR" \
  pubspec.yaml analysis_options.yaml README.md lib

touch "$OUT_DIR/.nojekyll"
echo "GitHub Pages bundle ready at $OUT_DIR"
