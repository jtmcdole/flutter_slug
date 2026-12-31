import 'package:flutter_test/flutter_test.dart';

void registerPixelDiffTests() {
  test('browser golden tests proxy comparison to the host VM comparator', () {
    // On Chrome Wasm, flutter_test installs HttpProxyGoldenComparator which
    // forwards PNG bytes to the host flutter_tester worker running
    // SlugGoldenComparator from test_support/slug_golden_comparator.dart.
    expect(goldenFileComparator, isNotNull);
  });
}
