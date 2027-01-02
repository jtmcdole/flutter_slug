# `card_hand` — 255-Layer Stenciled 3D Card Hand (`flutter_slug`)

Runnable micro-example demonstrating `flutter_slug`'s 255-layer monotonic 8-bit hardware stencil occlusion (`255 -> 1`):

- Fanned 12-card (adjustable `5..24`) Balatro-style opaque hand rendered in a single `SlugScene` pass using `SlugDeformer.planar3D` with 3D perspective tilt and specular sheen.
- Multi-block card faces composed once via `SlugParagraphLayout.compose` across `EBGaramond`, `FiraCode`, `NotoColorEmoji` (`COLRv1`), and `TwemojiMozilla` (`COLRv0`).
- Hover/tap card elevation, idle sine float, `SlugCamera` `1x..6x` vector zoom slider, and an `.overdraw` overlay toggle to inspect hardware stencil culling.

## Run

```bash
flutter run -d windows --enable-impeller --enable-flutter-gpu
flutter run -d macos --enable-impeller --enable-flutter-gpu
flutter run -d linux --enable-impeller --enable-flutter-gpu
flutter run -d chrome --wasm
```
