# `visor_hud` — Pre-Warmed Curved Helmet-Visor HUD (`flutter_slug`)

Runnable micro-example implementing the `HudSlugDirector` recipe from [`docs/CODELAB_FLUTTER_SLUG.md`](../../docs/CODELAB_FLUTTER_SLUG.md):

- `package:core_bus`: `Event<DamageDealt>.broadcast` + synchronous `addListener` for high-frequency damage spawns, plus `Event<VisorTelemetry>.replay` for stateful ammo/shield/wave hydration.
- Boot-time VRAM glyph pre-warming via `engine.ensureLayoutBaked(...)` (`0` mid-combat HarfBuzz outline extractions or atlas uploads).
- Two-tier `SlugScene` batching: curved helmet-visor telemetry panels (`SlugDeformer.curvedPanel` + `liningTabular`/`slashedZero`) and a single composed floating damage swarm (`SlugParagraphLayout.compose` + `SlugGlyphMotionModifier.clusters`) over a lightweight procedural starfield/reticle `CustomPainter`.

## Run

```bash
flutter run -d windows --enable-impeller --enable-flutter-gpu
flutter run -d macos --enable-impeller --enable-flutter-gpu
flutter run -d linux --enable-impeller --enable-flutter-gpu
flutter run -d chrome --wasm
```
