# `flutter_slug` 4-Step Interactive Codelab

A self-contained, multi-file Flutter project designed to run directly in [DartPad](https://dartpad.dev/?url=https://jtmcdole.github.io/flutter_slug/codelab_steps.tar.gz&file=lib/main.dart) (once `slug_font` and `flutter_slug` `0.1.1+` publish to `pub.dev`) as well as locally with `flutter run -d chrome --wasm`.

## Files

- `lib/main.dart` — 4-step selector and live `SlugTelemetryController` status bar (`retainedCache` vs `liveVector`, draw count, `meshBuildMs`).
- `lib/font_loader.dart` — Fetches open-licensed `.ttf` bytes over HTTPS from jsDelivr (`http.readBytes`) and relies on `slug_font`'s automatic jsDelivr `harfbuzz.wasm` fallback in browser sandboxes.
- `lib/step1_plain_text.dart` — Static `SlugText` showing `autoRetained` promotion (`0` GPU draws on Frame 2+).
- `lib/step2_kinetic_cascade.dart` — `SlugGlyphMotionModifier.cascade` animation with replay (`meshBuildMs == 0.0`).
- `lib/step3_wave_ligatures.dart` — `SlugDeformer.wave` on `'office waffle · a !== b => c 🔥'` with inverse-mapped `GDEF` ligature tap-to-caret readout.
- `lib/step4_stenciled_curl.dart` — 2-layer hardware-stenciled `SlugScene` with `SlugDeformer.pageTurn` curl slider and `1x..6x` `SlugCamera` live-vector zoom.
