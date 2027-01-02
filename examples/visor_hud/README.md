# `visor_hud` — *Elite Dangerous*-Style 3D Holographic Cockpit HUD (`flutter_slug`)

Runnable micro-example implementing the `HudSlugDirector` recipe from [`docs/CODELAB_FLUTTER_SLUG.md`](../../docs/CODELAB_FLUTTER_SLUG.md) as a 3D space-cockpit HUD:

- `package:core_bus`: `Event<DamageDealt>.broadcast`, `Event<VisorTelemetry>.replay`, and `Event<String>.replays(limit: 3)` for high-frequency damage spawns, ship/target state, and tactical comms.
- Boot-time VRAM glyph pre-warming via `engine.ensureLayoutBaked(...)` (`0` mid-combat HarfBuzz outline extractions or atlas uploads).
- 4 angled `SlugDeformer.planar3D` obsidian wing panels (`COMMS`, `INFO / VRAM`, `TARGET / NAV`, `SYS | ENG | WEP`) + center `SlugDeformer.curvedPanel` heading/pitch arc + single composed floating damage swarm (`SlugParagraphLayout.compose` + `SlugGlyphMotionModifier.clusters`) with pointer head-look parallax (`meshBuildMs == 0.0`), radial warp stars, 3D wireframe targets, and twin hardpoint laser tracers.

## Run

```bash
flutter run -d windows --enable-impeller --enable-flutter-gpu
flutter run -d macos --enable-impeller --enable-flutter-gpu
flutter run -d linux --enable-impeller --enable-flutter-gpu
flutter run -d chrome --wasm
```
