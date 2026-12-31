import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meta/meta.dart';

/// Tolerance thresholds for fuzzy cross-GPU golden image comparisons.
@immutable
final class SlugPixelDiffTolerance {
  /// Creates pixel comparison thresholds.
  ///
  /// Pixels whose maximum absolute channel difference across RGBA exceeds
  /// [maxChannelDelta] (on `0..255`) count as mismatched. Comparison passes
  /// when `mismatchedPixels / totalPixels <= maxDiffRatio`.
  const SlugPixelDiffTolerance({
    this.maxChannelDelta = 4,
    this.maxDiffRatio = 0.0015,
  }) : assert(
         maxChannelDelta >= 0 && maxChannelDelta <= 255,
         'maxChannelDelta must be in 0..255.',
       ),
       assert(
         maxDiffRatio >= 0.0 && maxDiffRatio <= 1.0,
         'maxDiffRatio must be in 0.0..1.0.',
       );

  /// Maximum allowed per-channel RGBA delta (`0..255`) treated as GPU noise.
  final int maxChannelDelta;

  /// Maximum allowed fraction of pixels exceeding [maxChannelDelta].
  final double maxDiffRatio;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugPixelDiffTolerance &&
            other.maxChannelDelta == maxChannelDelta &&
            other.maxDiffRatio == maxDiffRatio);
  }

  @override
  int get hashCode => Object.hash(maxChannelDelta, maxDiffRatio);
}

/// Outcome of comparing two raw RGBA8888 image buffers.
@immutable
final class SlugPixelDiffResult {
  /// Creates a pixel comparison result.
  const SlugPixelDiffResult({
    required this.passed,
    required this.width,
    required this.height,
    required this.observedMaxChannelDelta,
    required this.mismatchedPixelCount,
    required this.totalPixels,
    required this.diffRatio,
    this.isolatedDiffRgba,
    this.maskedDiffRgba,
    this.mismatchReason,
  });

  /// Whether the comparison satisfied the configured tolerance.
  final bool passed;

  /// Width in pixels of the test image.
  final int width;

  /// Height in pixels of the test image.
  final int height;

  /// Largest single-channel absolute delta observed across the entire image.
  final int observedMaxChannelDelta;

  /// Number of pixels whose max RGBA channel delta exceeded `maxChannelDelta`.
  final int mismatchedPixelCount;

  /// Total pixel count (`width * height`).
  final int totalPixels;

  /// Fraction of pixels exceeding `maxChannelDelta` (`0.0..1.0`).
  final double diffRatio;

  /// RGBA8888 visualization isolating mismatched pixels (populated on failure).
  final Uint8List? isolatedDiffRgba;

  /// RGBA8888 visualization overlaying mismatched pixels on the test image.
  final Uint8List? maskedDiffRgba;

  /// Human-readable explanation when [passed] is `false`.
  final String? mismatchReason;
}

/// Compares two raw RGBA8888 buffers with cross-GPU fuzzy channel and ratio
/// tolerances.
SlugPixelDiffResult compareRgbaBuffers({
  required Uint8List testRgba,
  required int testWidth,
  required int testHeight,
  required Uint8List masterRgba,
  required int masterWidth,
  required int masterHeight,
  SlugPixelDiffTolerance tolerance = const SlugPixelDiffTolerance(),
}) {
  if (testWidth != masterWidth || testHeight != masterHeight) {
    return SlugPixelDiffResult(
      passed: false,
      width: testWidth,
      height: testHeight,
      observedMaxChannelDelta: 255,
      mismatchedPixelCount: testWidth * testHeight,
      totalPixels: testWidth * testHeight,
      diffRatio: 1.0,
      mismatchReason:
          'Golden image dimensions do not match: '
          'master is ${masterWidth}x$masterHeight, '
          'test is ${testWidth}x$testHeight.',
    );
  }

  final totalPixels = testWidth * testHeight;
  final expectedBytes = totalPixels * 4;
  if (testRgba.length < expectedBytes || masterRgba.length < expectedBytes) {
    throw ArgumentError(
      'RGBA buffer length smaller than expected $expectedBytes bytes.',
    );
  }

  var observedMaxDelta = 0;
  var mismatchedPixels = 0;

  for (var offset = 0; offset < expectedBytes; offset += 4) {
    final dr = (testRgba[offset] - masterRgba[offset]).abs();
    final dg = (testRgba[offset + 1] - masterRgba[offset + 1]).abs();
    final db = (testRgba[offset + 2] - masterRgba[offset + 2]).abs();
    final da = (testRgba[offset + 3] - masterRgba[offset + 3]).abs();
    final pixelMax = math.max(math.max(dr, dg), math.max(db, da));
    if (pixelMax > observedMaxDelta) {
      observedMaxDelta = pixelMax;
    }
    if (pixelMax > tolerance.maxChannelDelta) {
      mismatchedPixels++;
    }
  }

  final diffRatio = totalPixels == 0 ? 0.0 : mismatchedPixels / totalPixels;
  if (diffRatio <= tolerance.maxDiffRatio) {
    return SlugPixelDiffResult(
      passed: true,
      width: testWidth,
      height: testHeight,
      observedMaxChannelDelta: observedMaxDelta,
      mismatchedPixelCount: mismatchedPixels,
      totalPixels: totalPixels,
      diffRatio: diffRatio,
    );
  }

  // Build isolated and masked diff images only when a failure occurs.
  final isolated = Uint8List(expectedBytes);
  final masked = Uint8List(expectedBytes)..setRange(0, expectedBytes, testRgba);

  for (var offset = 0; offset < expectedBytes; offset += 4) {
    final dr = (testRgba[offset] - masterRgba[offset]).abs();
    final dg = (testRgba[offset + 1] - masterRgba[offset + 1]).abs();
    final db = (testRgba[offset + 2] - masterRgba[offset + 2]).abs();
    final da = (testRgba[offset + 3] - masterRgba[offset + 3]).abs();
    final pixelMax = math.max(math.max(dr, dg), math.max(db, da));
    if (pixelMax > tolerance.maxChannelDelta) {
      // Vivid magenta highlight scaled so small deltas remain visible.
      final intensity = math.min(255, 128 + pixelMax);
      isolated[offset] = intensity;
      isolated[offset + 1] = 0;
      isolated[offset + 2] = intensity;
      isolated[offset + 3] = 255;

      masked[offset] = intensity;
      masked[offset + 1] = 0;
      masked[offset + 2] = intensity;
      masked[offset + 3] = 255;
    }
  }

  return SlugPixelDiffResult(
    passed: false,
    width: testWidth,
    height: testHeight,
    observedMaxChannelDelta: observedMaxDelta,
    mismatchedPixelCount: mismatchedPixels,
    totalPixels: totalPixels,
    diffRatio: diffRatio,
    isolatedDiffRgba: isolated,
    maskedDiffRgba: masked,
    mismatchReason:
        'Golden mismatch: $mismatchedPixels/$totalPixels pixels '
        '(${(diffRatio * 100).toStringAsFixed(4)}%) exceeded '
        'maxChannelDelta=${tolerance.maxChannelDelta} '
        '(observedMaxDelta=$observedMaxDelta, '
        'allowedDiffRatio=${(tolerance.maxDiffRatio * 100).toStringAsFixed(4)}%).',
  );
}
