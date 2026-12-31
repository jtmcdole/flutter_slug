import 'package:flutter/widgets.dart';

import 'deformer.dart';
import 'glyph_motion.dart';
import 'slug_text_style.dart';
import 'telemetry.dart';
import 'tuning.dart';

/// Declarative Flutter widget for pure-GPU Lengyel Slug vector typography.
///
/// Never calls `TextPainter`, `Paragraph`, or `Canvas.drawParagraph`.
/// Rendering implementation lands in Steps 2-4.
final class SlugText extends StatelessWidget {
  /// Creates a GPU vector text widget.
  const SlugText(
    this.text, {
    required this.style,
    this.deformer = const .flat(),
    this.motion = const .none(),
    this.tuning = .autoRetained,
    this.telemetry,
    super.key,
  });

  /// UTF-16 text string to shape via HarfBuzz and evaluate on the GPU.
  final String text;

  /// Font face, size, color, OpenType variations, and layout features.
  final SlugTextStyle style;

  /// Surface geometry deformer evaluated analytically in the vertex shader.
  final SlugDeformer deformer;

  /// Orthogonal per-cluster motion modifier composed before [deformer].
  final SlugGlyphMotionModifier motion;

  /// Caching policy, band count, ring size, and debug overlay configuration.
  final SlugTuning tuning;

  /// Optional controller receiving per-frame [SlugFrameSample] telemetry.
  final SlugTelemetryController? telemetry;

  @override
  Widget build(BuildContext context) {
    throw UnimplementedError('Step 1');
  }
}
