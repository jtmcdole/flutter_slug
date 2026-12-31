import 'slug_pixel_diff.dart';

/// Web/Wasm no-op stub for [installSlugGoldenComparator].
///
/// Under `flutter test --platform chrome --wasm`, the browser isolate uses
/// `HttpProxyGoldenComparator` to forward captured PNG bytes to the host
/// `flutter_tester` worker, which loads `flutter_test_config.dart` on the VM
/// and runs the IO implementation of [installSlugGoldenComparator].
void installSlugGoldenComparator({
  SlugPixelDiffTolerance tolerance = const SlugPixelDiffTolerance(),
}) {}
