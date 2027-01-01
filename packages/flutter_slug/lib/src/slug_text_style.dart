import 'dart:ui' show Color;

import 'package:meta/meta.dart';
import 'package:slug_font/slug_font.dart';

/// Strongly-typed styling specification for GPU-rendered Slug typography.
///
/// Accepts either a single `font` or an ordered [fontChain] (for script,
/// symbol, and color emoji fallbacks) and normalizes internally to [fontChain].
@immutable
final class SlugTextStyle {
  /// Creates a text style from either [font] or [fontChain] at logical
  /// [fontSize].
  ///
  /// Throws an [ArgumentError] if neither or both of [font] and [fontChain]
  /// are provided, or if [fontSize], [lineHeight], [letterSpacing], or
  /// [colorPaletteIndex] are invalid.
  SlugTextStyle({
    SlugFontFace? font,
    SlugFontChain? fontChain,
    required this.fontSize,
    this.color = const Color(0xFF1E1A16),
    List<SlugFontVariation> variations = const [],
    this.features = const SlugFontFeatures(),
    this.lineHeight,
    this.letterSpacing = 0.0,
    this.colorPaletteIndex = 0,
    this.textAlign = .start,
    this.firstLineIndent = 0.0,
  }) : fontChain = _resolveChain(font, fontChain),
       variations = List<SlugFontVariation>.unmodifiable(variations) {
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
    if (colorPaletteIndex < 0) {
      throw ArgumentError.value(
        colorPaletteIndex,
        'colorPaletteIndex',
        'Must be non-negative.',
      );
    }
    if (!firstLineIndent.isFinite || firstLineIndent < 0.0) {
      throw ArgumentError.value(
        firstLineIndent,
        'firstLineIndent',
        'Must be finite and non-negative.',
      );
    }
  }

  static SlugFontChain _resolveChain(
    SlugFontFace? font,
    SlugFontChain? fontChain,
  ) {
    if (font != null && fontChain != null) {
      throw ArgumentError('Provide either font or fontChain, not both.');
    }
    if (fontChain != null) {
      return fontChain;
    }
    if (font != null) {
      return SlugFontChain.single(font);
    }
    throw ArgumentError('Either font or fontChain must be provided.');
  }

  /// Normalized primary + fallback font chain used for shaping and emoji
  /// resolution.
  final SlugFontChain fontChain;

  /// Primary font face (convenience alias for `fontChain.primary`).
  SlugFontFace get primaryFont => fontChain.primary;

  /// Font size in logical pixels.
  final double fontSize;

  /// Ink color applied to rendered glyphs and `COLR` foreground layers.
  final Color color;

  /// Variable-font axis overrides applied to [fontChain].
  final List<SlugFontVariation> variations;

  /// Structured OpenType feature configuration.
  final SlugFontFeatures features;

  /// Optional line-height multiplier (defaults to the primary font's metrics).
  final double? lineHeight;

  /// Extra horizontal tracking in logical pixels added between clusters.
  final double letterSpacing;

  /// Active OpenType `CPAL` palette index for `COLRv0`/`COLRv1` color emojis.
  final int colorPaletteIndex;

  /// Horizontal line alignment (`start`, `center`, `end`, or `justify`).
  final SlugTextAlign textAlign;

  /// First-line paragraph indentation in logical pixels (`>= 0.0`).
  final double firstLineIndent;
}
