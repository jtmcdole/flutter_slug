/// Cross-platform golden test comparator support for `flutter_slug`.
///
/// Exports the pure-Dart fuzzy RGBA pixel comparator plus conditional host
/// [installSlugGoldenComparator] wiring for VM and Chrome Wasm test runs.
library;

export 'slug_golden_comparator_io.dart'
    if (dart.library.js_interop) 'slug_golden_comparator_web.dart';
export 'slug_pixel_diff.dart';
