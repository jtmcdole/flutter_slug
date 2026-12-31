import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import '../test_support/slug_golden_comparator.dart';

Uint8List _solidRgba(int width, int height, int r, int g, int b, int a) {
  final out = Uint8List(width * height * 4);
  for (var i = 0; i < out.length; i += 4) {
    out[i] = r;
    out[i + 1] = g;
    out[i + 2] = b;
    out[i + 3] = a;
  }
  return out;
}

void registerPixelDiffTests() {
  group('SlugGoldenComparator & compareRgbaBuffers', () {
    test('installs SlugGoldenComparator on VM test hosts', () {
      expect(goldenFileComparator, isA<SlugGoldenComparator>());
    });

    test('passes when per-channel deltas stay within maxChannelDelta <= 4', () {
      final master = _solidRgba(100, 100, 40, 80, 120, 255);
      final testImg = _solidRgba(100, 100, 44, 76, 123, 255);

      final result = compareRgbaBuffers(
        testRgba: testImg,
        testWidth: 100,
        testHeight: 100,
        masterRgba: master,
        masterWidth: 100,
        masterHeight: 100,
      );

      expect(result.passed, isTrue);
      expect(result.observedMaxChannelDelta, equals(4));
      expect(result.mismatchedPixelCount, equals(0));
      expect(result.diffRatio, equals(0.0));
      expect(result.isolatedDiffRgba, isNull);
    });

    test('passes when exceeding pixels stay within diffRatio <= 0.0015', () {
      // 100x100 = 10,000 pixels -> 0.0015 allows up to 15 pixels.
      final master = _solidRgba(100, 100, 20, 20, 20, 255);
      final testImg = _solidRgba(100, 100, 20, 20, 20, 255);
      for (var p = 0; p < 15; p++) {
        testImg[p * 4] = 80;
      }

      final result = compareRgbaBuffers(
        testRgba: testImg,
        testWidth: 100,
        testHeight: 100,
        masterRgba: master,
        masterWidth: 100,
        masterHeight: 100,
      );

      expect(result.passed, isTrue);
      expect(result.mismatchedPixelCount, equals(15));
      expect(result.diffRatio, closeTo(0.0015, 1e-12));
    });

    test('fails and populates diff images when diffRatio exceeds 0.0015', () {
      final master = _solidRgba(100, 100, 20, 20, 20, 255);
      final testImg = _solidRgba(100, 100, 20, 20, 20, 255);
      for (var p = 0; p < 16; p++) {
        testImg[p * 4] = 200;
      }

      final result = compareRgbaBuffers(
        testRgba: testImg,
        testWidth: 100,
        testHeight: 100,
        masterRgba: master,
        masterWidth: 100,
        masterHeight: 100,
      );

      expect(result.passed, isFalse);
      expect(result.mismatchedPixelCount, equals(16));
      expect(result.observedMaxChannelDelta, equals(180));
      expect(result.diffRatio, closeTo(0.0016, 1e-12));
      expect(result.isolatedDiffRgba, isNotNull);
      expect(result.maskedDiffRgba, isNotNull);
      expect(result.mismatchReason, contains('16/10000'));
    });

    test('fails immediately on dimension mismatch', () {
      final result = compareRgbaBuffers(
        testRgba: _solidRgba(10, 10, 0, 0, 0, 255),
        testWidth: 10,
        testHeight: 10,
        masterRgba: _solidRgba(12, 10, 0, 0, 0, 255),
        masterWidth: 12,
        masterHeight: 10,
      );

      expect(result.passed, isFalse);
      expect(result.diffRatio, equals(1.0));
      expect(result.mismatchReason, contains('dimensions do not match'));
    });
  });
}
