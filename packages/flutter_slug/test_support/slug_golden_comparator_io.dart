import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'slug_pixel_diff.dart';

/// Fuzzy cross-GPU [LocalFileComparator] enforcing [SlugPixelDiffTolerance]
/// and writing diff PNG artifacts on failure.
final class SlugGoldenComparator extends LocalFileComparator {
  /// Creates a comparator resolving golden paths relative to [testFile].
  SlugGoldenComparator(
    super.testFile, {
    this.tolerance = const SlugPixelDiffTolerance(),
    super.pathStyle,
  });

  /// Active per-channel and pixel-ratio tolerance thresholds.
  final SlugPixelDiffTolerance tolerance;

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final masterBytes = await getGoldenBytes(golden);
    if (listEquals(imageBytes, masterBytes)) {
      return true;
    }

    final testImage = await _decodePng(imageBytes);
    ui.Image? masterImage;
    try {
      masterImage = await _decodePng(Uint8List.fromList(masterBytes));
      final testRgba = await testImage.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      final masterRgba = await masterImage.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (testRgba == null || masterRgba == null) {
        throw FlutterError('Failed to decode RGBA bytes for golden "$golden".');
      }

      final diff = compareRgbaBuffers(
        testRgba: testRgba.buffer.asUint8List(
          testRgba.offsetInBytes,
          testRgba.lengthInBytes,
        ),
        testWidth: testImage.width,
        testHeight: testImage.height,
        masterRgba: masterRgba.buffer.asUint8List(
          masterRgba.offsetInBytes,
          masterRgba.lengthInBytes,
        ),
        masterWidth: masterImage.width,
        masterHeight: masterImage.height,
        tolerance: tolerance,
      );

      if (diff.passed) {
        return true;
      }

      final diffs = <String, ui.Image>{
        'masterImage': masterImage,
        'testImage': testImage,
      };
      if (diff.isolatedDiffRgba case final isolatedRgba?) {
        diffs['isolatedDiff'] = await _encodeRgbaImage(
          isolatedRgba,
          diff.width,
          diff.height,
        );
      }
      if (diff.maskedDiffRgba case final maskedRgba?) {
        diffs['maskedDiff'] = await _encodeRgbaImage(
          maskedRgba,
          diff.width,
          diff.height,
        );
      }

      final comparison = ComparisonResult(
        passed: false,
        diffPercent: diff.diffRatio,
        error: diff.mismatchReason,
        diffs: diffs,
      );
      // Ownership of masterImage/testImage transfers to comparison.dispose().
      masterImage = null;
      try {
        final error = await generateFailureOutput(comparison, golden, basedir);
        throw FlutterError(error);
      } finally {
        comparison.dispose();
      }
    } finally {
      if (masterImage != null) {
        masterImage.dispose();
        testImage.dispose();
      }
    }
  }

  static Future<ui.Image> _decodePng(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  static Future<ui.Image> _encodeRgbaImage(
    Uint8List rgba,
    int width,
    int height,
  ) {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      rgba,
      width,
      height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }
}

/// Installs [SlugGoldenComparator] when running under a host [LocalFileComparator].
///
/// This covers both native desktop tests (`flutter test --enable-impeller`) and
/// the host golden worker process spawned by `flutter test --platform chrome --wasm`.
void installSlugGoldenComparator({
  SlugPixelDiffTolerance tolerance = const SlugPixelDiffTolerance(),
}) {
  if (goldenFileComparator case LocalFileComparator(:final basedir)) {
    goldenFileComparator = SlugGoldenComparator(
      basedir.resolve('_slug_golden_anchor.dart'),
      tolerance: tolerance,
    );
  }
}
