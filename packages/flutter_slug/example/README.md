# `flutter_slug` Example

`example.dart` initializes a `SlugEngine`, loads a bundled `.ttf` face with `SlugFontFace.loadFromBytes`, and renders both a curved-panel `SlugText` widget and a hardware-stenciled multi-layer `SlugScene` page curl without using `TextPainter` or `Paragraph`.

Add a `.ttf` font asset (for example `assets/fonts/EBGaramond.ttf`) to your app's `pubspec.yaml` and run with Impeller and `flutter_gpu` enabled on native targets, or WebAssembly on Chrome:

```bash
flutter run --enable-impeller --enable-flutter-gpu
flutter run -d chrome --wasm
```

## Full Applications

For complete desktop (`windows`, `macos`, `linux`) and WebAssembly showcase applications in this repository, see:

- [apps/gallery_bench](https://github.com/jtmcdole/flutter_slug/tree/main/apps/gallery_bench): Four-tab interactive GPU typography studio (book curl, 3D card tabletop, kinetic XR HUD, runtime font lab, and Perfetto benchmarks).
- [apps/maltese_reader](https://github.com/jtmcdole/flutter_slug/tree/main/apps/maltese_reader): Real-world 253-page *The Maltese Falcon* GPU book reader with 1-up/2-up spreads, rapid spring-chained turns, and 6x live-vector zoom.
