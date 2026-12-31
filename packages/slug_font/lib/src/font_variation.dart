import 'package:meta/meta.dart';

import 'open_type_tag.dart';

/// A single strongly-typed OpenType variable font axis coordinate.
@immutable
final class SlugFontVariation {
  /// Creates a variation from a validated [tag] and finite [value].
  const SlugFontVariation.fromTag(this.tag, this.value)
    : assert(
        value == value &&
            value != double.infinity &&
            value != double.negativeInfinity,
        'Variation value must be finite.',
      );

  /// Sets the weight axis (`'wght'`), in the OpenType range `1.0..1000.0`.
  const SlugFontVariation.weight(this.value)
    : tag = .wght,
      assert(
        value >= 1.0 && value <= 1000.0,
        'Weight must be finite and within 1.0..1000.0.',
      );

  /// Sets the width axis (`'wdth'`), a strictly positive percentage.
  const SlugFontVariation.width(this.value)
    : tag = .wdth,
      assert(
        value > 0.0 && value != double.infinity,
        'Width must be finite and greater than 0.',
      );

  /// Sets the optical size axis (`'opsz'`), in strictly positive typographic points.
  const SlugFontVariation.opticalSize(this.value)
    : tag = .opsz,
      assert(
        value > 0.0 && value != double.infinity,
        'Optical size must be finite and greater than 0.',
      );

  /// Sets the slant axis (`'slnt'`), in degrees within `-90.0..90.0`.
  const SlugFontVariation.slant(this.value)
    : tag = .slnt,
      assert(
        value >= -90.0 && value <= 90.0,
        'Slant must be finite and within -90.0..90.0 degrees.',
      );

  /// Sets the italic axis (`'ital'`), within `0.0..1.0`.
  const SlugFontVariation.italic(this.value)
    : tag = .ital,
      assert(
        value >= 0.0 && value <= 1.0,
        'Italic must be finite and within 0.0..1.0.',
      );

  /// Sets the grade axis (`'GRAD'`), accepting any finite signed value.
  const SlugFontVariation.grade(this.value)
    : tag = .grad,
      assert(
        value == value &&
            value != double.infinity &&
            value != double.negativeInfinity,
        'Grade must be finite.',
      );

  /// Creates a variation for a custom 4-character OpenType axis tag.
  ///
  /// Throws an [ArgumentError] if [fourCharTag] is not a valid OpenType tag
  /// or if [value] is not finite.
  factory SlugFontVariation.custom(String fourCharTag, double value) {
    if (!value.isFinite) {
      throw ArgumentError.value(value, 'value', 'Must be finite.');
    }
    return SlugFontVariation.fromTag(OpenTypeTag.fromAscii(fourCharTag), value);
  }

  /// The packed 32-bit OpenType axis tag.
  final OpenTypeTag tag;

  /// The axis coordinate value in font-design units.
  final double value;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugFontVariation &&
            other.tag == tag &&
            other.value == value);
  }

  @override
  int get hashCode => Object.hash(tag, value);

  @override
  String toString() => 'SlugFontVariation(${tag.toAscii()}: $value)';
}
