import 'package:meta/meta.dart';

import 'open_type_tag.dart';

/// Controls which OpenType ligature tables HarfBuzz activates during shaping.
enum SlugLigatureMode {
  /// Disables standard, contextual, and discretionary ligatures.
  none,

  /// Enables standard ligatures (`liga`) while disabling contextual ligatures.
  standard,

  /// Enables both standard (`liga`) and contextual (`clig`) ligatures.
  contextualAndStandard,

  /// Enables standard (`liga`), contextual (`clig`), and discretionary (`dlig`).
  allDiscretionary,
}

/// Controls OpenType numeral style and spacing features.
enum SlugNumericFigure {
  /// Leaves the font's default numeral style untouched.
  defaultFigure,

  /// Lining proportional numerals (`lnum`, `pnum`).
  liningProportional,

  /// Lining tabular numerals (`lnum`, `tnum`) for aligned columns.
  liningTabular,

  /// Oldstyle proportional numerals (`onum`, `pnum`) for running prose.
  oldstyleProportional,

  /// Oldstyle tabular numerals (`onum`, `tnum`).
  oldstyleTabular,
}

/// A single OpenType layout feature directive matching HarfBuzz `hb_feature_t`.
@immutable
final class SlugOpenTypeFeature {
  /// HarfBuzz `HB_FEATURE_GLOBAL_END` sentinel covering the entire text run.
  static const int globalEnd = 0xFFFFFFFF;

  /// Creates a feature entry for [tag] with integer [value] over `[start, end)`.
  const SlugOpenTypeFeature(
    this.tag, {
    this.value = 1,
    this.start = 0,
    this.end = globalEnd,
  }) : assert(value >= 0, 'Feature value must be non-negative.'),
       assert(start >= 0, 'Feature start index must be non-negative.'),
       assert(end >= start, 'Feature end index must be >= start.');

  /// Creates an enabled (`value = 1`) feature entry for [tag].
  const SlugOpenTypeFeature.enabled(
    this.tag, {
    this.start = 0,
    this.end = globalEnd,
  }) : value = 1,
       assert(start >= 0, 'Feature start index must be non-negative.'),
       assert(end >= start, 'Feature end index must be >= start.');

  /// Creates a disabled (`value = 0`) feature entry for [tag].
  const SlugOpenTypeFeature.disabled(
    this.tag, {
    this.start = 0,
    this.end = globalEnd,
  }) : value = 0,
       assert(start >= 0, 'Feature start index must be non-negative.'),
       assert(end >= start, 'Feature end index must be >= start.');

  /// Creates a stylistic set feature (`ss01`..`ss20`) for [setNumber] in `1..20`.
  factory SlugOpenTypeFeature.stylisticSet(
    int setNumber, {
    bool enabled = true,
    int start = 0,
    int end = globalEnd,
  }) {
    RangeError.checkValueInInterval(setNumber, 1, 20, 'setNumber');
    _validateRange(start, end);
    final tens = 0x30 + (setNumber ~/ 10);
    final ones = 0x30 + (setNumber % 10);
    return SlugOpenTypeFeature(
      OpenTypeTag.fromBytes(0x73, 0x73, tens, ones),
      value: enabled ? 1 : 0,
      start: start,
      end: end,
    );
  }

  /// Creates a character variant feature (`cv01`..`cv99`) for [variantNumber]
  /// in `1..99`.
  factory SlugOpenTypeFeature.characterVariant(
    int variantNumber, {
    int value = 1,
    int start = 0,
    int end = globalEnd,
  }) {
    RangeError.checkValueInInterval(variantNumber, 1, 99, 'variantNumber');
    if (value < 0) {
      throw ArgumentError.value(value, 'value', 'Must be non-negative.');
    }
    _validateRange(start, end);
    final tens = 0x30 + (variantNumber ~/ 10);
    final ones = 0x30 + (variantNumber % 10);
    return SlugOpenTypeFeature(
      OpenTypeTag.fromBytes(0x63, 0x76, tens, ones),
      value: value,
      start: start,
      end: end,
    );
  }

  static void _validateRange(int start, int end) {
    if (start < 0) {
      throw ArgumentError.value(start, 'start', 'Must be non-negative.');
    }
    if (end < start) {
      throw ArgumentError.value(end, 'end', 'Must be >= start ($start).');
    }
  }

  /// The packed 32-bit OpenType feature tag.
  final OpenTypeTag tag;

  /// The feature value (`0` disables, `1` enables, `> 1` selects alternates).
  final int value;

  /// Inclusive cluster start index.
  final int start;

  /// Exclusive cluster end index (`globalEnd` applies to the full run).
  final int end;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugOpenTypeFeature &&
            other.tag == tag &&
            other.value == value &&
            other.start == start &&
            other.end == end);
  }

  @override
  int get hashCode => Object.hash(tag, value, start, end);

  @override
  String toString() =>
      'SlugOpenTypeFeature(${tag.toAscii()}=$value, range: [$start, $end))';
}

/// Strongly-typed OpenType feature configuration for text shaping.
@immutable
final class SlugFontFeatures {
  /// Creates an OpenType feature set with typed toggles and optional [extras].
  const SlugFontFeatures({
    this.ligatures = .contextualAndStandard,
    this.numericFigure = .defaultFigure,
    this.kerning = true,
    this.smallCaps = false,
    this.slashedZero = false,
    this.extras = const [],
  });

  /// Ligature activation mode.
  final SlugLigatureMode ligatures;

  /// Numeral style and proportional/tabular spacing mode.
  final SlugNumericFigure numericFigure;

  /// Whether pair kerning (`kern`) is enabled.
  final bool kerning;

  /// Whether small capitals (`smcp`) are enabled.
  final bool smallCaps;

  /// Whether slashed zeros (`zero`) are enabled.
  final bool slashedZero;

  /// Additional explicit OpenType features applied after the structured fields.
  final List<SlugOpenTypeFeature> extras;

  /// Compiles the structured feature flags and [extras] into an ordered list
  /// ready for HarfBuzz `hb_shape`.
  List<SlugOpenTypeFeature> toOpenTypeFeatures() {
    return [
      kerning
          ? const SlugOpenTypeFeature.enabled(.kern)
          : const SlugOpenTypeFeature.disabled(.kern),
      ...switch (ligatures) {
        .none => const [
          SlugOpenTypeFeature.disabled(.liga),
          SlugOpenTypeFeature.disabled(.clig),
          SlugOpenTypeFeature.disabled(.dlig),
        ],
        .standard => const [
          SlugOpenTypeFeature.enabled(.liga),
          SlugOpenTypeFeature.disabled(.clig),
        ],
        .contextualAndStandard => const [
          SlugOpenTypeFeature.enabled(.liga),
          SlugOpenTypeFeature.enabled(.clig),
        ],
        .allDiscretionary => const [
          SlugOpenTypeFeature.enabled(.liga),
          SlugOpenTypeFeature.enabled(.clig),
          SlugOpenTypeFeature.enabled(.dlig),
        ],
      },
      ...switch (numericFigure) {
        .defaultFigure => const <SlugOpenTypeFeature>[],
        .liningProportional => const [
          SlugOpenTypeFeature.enabled(.lnum),
          SlugOpenTypeFeature.enabled(.pnum),
        ],
        .liningTabular => const [
          SlugOpenTypeFeature.enabled(.lnum),
          SlugOpenTypeFeature.enabled(.tnum),
        ],
        .oldstyleProportional => const [
          SlugOpenTypeFeature.enabled(.onum),
          SlugOpenTypeFeature.enabled(.pnum),
        ],
        .oldstyleTabular => const [
          SlugOpenTypeFeature.enabled(.onum),
          SlugOpenTypeFeature.enabled(.tnum),
        ],
      },
      if (smallCaps) const SlugOpenTypeFeature.enabled(.smcp),
      if (slashedZero) const SlugOpenTypeFeature.enabled(.zero),
      ...extras,
    ];
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! SlugFontFeatures ||
        other.ligatures != ligatures ||
        other.numericFigure != numericFigure ||
        other.kerning != kerning ||
        other.smallCaps != smallCaps ||
        other.slashedZero != slashedZero ||
        other.extras.length != extras.length) {
      return false;
    }
    for (var i = 0; i < extras.length; i++) {
      if (other.extras[i] != extras[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    ligatures,
    numericFigure,
    kerning,
    smallCaps,
    slashedZero,
    Object.hashAll(extras),
  );

  @override
  String toString() =>
      'SlugFontFeatures(ligatures: $ligatures, numericFigure: $numericFigure, '
      'kerning: $kerning, smallCaps: $smallCaps, slashedZero: $slashedZero, '
      'extras: $extras)';
}
