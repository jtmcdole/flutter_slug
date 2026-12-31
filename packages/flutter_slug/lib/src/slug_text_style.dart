import 'dart:ui' show Color;

import 'package:meta/meta.dart';
import 'package:slug_font/slug_font.dart';

/// Strongly-typed styling specification for GPU-rendered Slug typography.
@immutable
final class SlugTextStyle {
  /// Creates a text style backed by [font] at logical [fontSize].
  SlugTextStyle({
    required this.font,
    required this.fontSize,
    this.color = const Color(0xFF1E1A16),
    List<SlugFontVariation> variations = const [],
    this.features = const SlugFontFeatures(),
    this.lineHeight,
    this.letterSpacing = 0.0,
  }) : variations = List<SlugFontVariation>.unmodifiable(variations) {
    if (!fontSize.isFinite || fontSize <= 0.0) {
      throw ArgumentError.value(
        fontSize,
        'fontSize',
        'Must be finite and positive.',
      );
    }
    if (lineHeight != null && (!lineHeight!.isFinite || lineHeight! <= 0.0)) {
      throw ArgumentError.value(
        lineHeight,
        'lineHeight',
        'Must be finite and positive when specified.',
      );
    }
    if (!letterSpacing.isFinite) {
      throw ArgumentError.value(
        letterSpacing,
        'letterSpacing',
        'Must be finite.',
      );
    }
  }

  /// Loaded HarfBuzz font face used for shaping and outline extraction.
  final SlugFontFace font;

  /// Font size in logical pixels.
  final double fontSize;

  /// Ink color applied to rendered glyphs.
  final Color color;

  /// Variable-font axis overrides applied to [font].
  final List<SlugFontVariation> variations;

  /// Structured OpenType feature configuration.
  final SlugFontFeatures features;

  /// Optional line-height multiplier (defaults to the font's normalized metrics).
  final double? lineHeight;

  /// Extra horizontal tracking in logical pixels added between clusters.
  final double letterSpacing;
}
