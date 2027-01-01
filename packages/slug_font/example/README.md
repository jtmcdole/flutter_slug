# `slug_font` Example

`example.dart` loads a TrueType or OpenType font file in pure Dart, shapes and lays out justified paragraph text with `SlugTextLayout.layout`, queries ligature-aware hit-testing, and packs quadratic Bezier glyph outlines into 4096-wide Lengyel Slug textures via `SlugAtlasBaker`.

## Run Locally

```bash
dart run example/example.dart /path/to/font.ttf
```

From the monorepo workspace root, you can pass one of the bundled open-licensed fonts:

```bash
cd packages/slug_font
dart run example/example.dart ../slug_test_fonts/lib/fonts/EBGaramond.ttf
```

## Full Applications

For complete GPU-rendered desktop and WebAssembly applications built on `slug_font` and `flutter_slug`, see the repository apps:

- [apps/maltese_reader](https://github.com/jtmcdole/flutter_slug/tree/main/apps/maltese_reader): 253-page *The Maltese Falcon* GPU vector book reader with justified spreads, page-turn physics, and 6x live-vector zoom.
- [apps/gallery_bench](https://github.com/jtmcdole/flutter_slug/tree/main/apps/gallery_bench): Four-tab GPU typography studio and Perfetto benchmark runner.
