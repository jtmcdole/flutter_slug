/// Zero-cost wrapper around a 4-byte OpenType tag packed into HarfBuzz's
/// big-endian 32-bit `HB_TAG` integer representation.
///
/// Every byte must be printable ASCII (`0x20..0x7E`). Trailing spaces are
/// allowed (for example `'a   '`), while leading spaces and spaces followed by
/// non-space characters are rejected.
extension type const OpenTypeTag._(int hbTag) {
  /// Packs four printable ASCII bytes into HarfBuzz's big-endian `HB_TAG`.
  ///
  /// The byte order places [b0] in bits `31..24` and [b3] in bits `7..0`.
  const OpenTypeTag.fromBytes(int b0, int b1, int b2, int b3)
    : assert(
        b0 > 0x20 && b0 <= 0x7E,
        'Byte 0 must be non-space printable ASCII (0x21..0x7E).',
      ),
      assert(
        b1 >= 0x20 && b1 <= 0x7E,
        'Byte 1 must be printable ASCII (0x20..0x7E).',
      ),
      assert(
        b2 >= 0x20 && b2 <= 0x7E,
        'Byte 2 must be printable ASCII (0x20..0x7E).',
      ),
      assert(
        b3 >= 0x20 && b3 <= 0x7E,
        'Byte 3 must be printable ASCII (0x20..0x7E).',
      ),
      assert(
        (b1 != 0x20 || (b2 == 0x20 && b3 == 0x20)) &&
            (b2 != 0x20 || b3 == 0x20),
        'Spaces in an OpenType tag may only appear as trailing padding.',
      ),
      hbTag =
          ((b0 & 0xFF) << 24) |
          ((b1 & 0xFF) << 16) |
          ((b2 & 0xFF) << 8) |
          (b3 & 0xFF);

  /// Parses and validates a 4-character ASCII OpenType [tag].
  ///
  /// Throws an [ArgumentError] if [tag] does not have length 4, contains
  /// non-printable or non-ASCII characters, starts with a space, or has
  /// non-space characters after a space.
  factory OpenTypeTag.fromAscii(String tag) {
    final parsed = tryParse(tag);
    if (parsed == null) {
      throw ArgumentError.value(
        tag,
        'tag',
        'Must be 4 printable ASCII bytes with optional trailing spaces only.',
      );
    }
    return parsed;
  }

  /// Validates and wraps a raw big-endian 32-bit HarfBuzz [hbTag].
  ///
  /// Throws an [ArgumentError] if the unpacked bytes do not form a legal
  /// OpenType tag.
  factory OpenTypeTag.fromHbTag(int hbTag) {
    if (hbTag < 0 || hbTag > 0xFFFFFFFF) {
      throw ArgumentError.value(hbTag, 'hbTag', 'Must fit in unsigned uint32.');
    }
    final b0 = (hbTag >>> 24) & 0xFF;
    final b1 = (hbTag >>> 16) & 0xFF;
    final b2 = (hbTag >>> 8) & 0xFF;
    final b3 = hbTag & 0xFF;
    if (!_areValidBytes(b0, b1, b2, b3)) {
      throw ArgumentError.value(
        hbTag,
        'hbTag',
        'Unpacked bytes do not form a valid printable ASCII OpenType tag.',
      );
    }
    return OpenTypeTag._(hbTag);
  }

  /// Parses a 4-character ASCII OpenType [tag], or returns `null` if invalid.
  static OpenTypeTag? tryParse(String tag) {
    if (tag.length != 4) {
      return null;
    }
    final b0 = tag.codeUnitAt(0);
    final b1 = tag.codeUnitAt(1);
    final b2 = tag.codeUnitAt(2);
    final b3 = tag.codeUnitAt(3);
    if (!_areValidBytes(b0, b1, b2, b3)) {
      return null;
    }
    return OpenTypeTag._((b0 << 24) | (b1 << 16) | (b2 << 8) | b3);
  }

  static bool _areValidBytes(int b0, int b1, int b2, int b3) {
    if (b0 <= 0x20 || b0 > 0x7E) {
      return false;
    }
    if (b1 < 0x20 ||
        b1 > 0x7E ||
        b2 < 0x20 ||
        b2 > 0x7E ||
        b3 < 0x20 ||
        b3 > 0x7E) {
      return false;
    }
    if (b1 == 0x20 && (b2 != 0x20 || b3 != 0x20)) {
      return false;
    }
    if (b2 == 0x20 && b3 != 0x20) {
      return false;
    }
    return true;
  }

  // Standard OpenType variation axis tags.

  /// Weight axis (`'wght'`).
  static const OpenTypeTag wght = OpenTypeTag.fromBytes(0x77, 0x67, 0x68, 0x74);

  /// Width axis (`'wdth'`).
  static const OpenTypeTag wdth = OpenTypeTag.fromBytes(0x77, 0x64, 0x74, 0x68);

  /// Optical size axis (`'opsz'`).
  static const OpenTypeTag opsz = OpenTypeTag.fromBytes(0x6F, 0x70, 0x73, 0x7A);

  /// Slant axis (`'slnt'`).
  static const OpenTypeTag slnt = OpenTypeTag.fromBytes(0x73, 0x6C, 0x6E, 0x74);

  /// Italic axis (`'ital'`).
  static const OpenTypeTag ital = OpenTypeTag.fromBytes(0x69, 0x74, 0x61, 0x6C);

  /// Grade axis (`'GRAD'`).
  static const OpenTypeTag grad = OpenTypeTag.fromBytes(0x47, 0x52, 0x41, 0x44);

  // Standard OpenType layout feature tags.

  /// Kerning (`'kern'`).
  static const OpenTypeTag kern = OpenTypeTag.fromBytes(0x6B, 0x65, 0x72, 0x6E);

  /// Standard ligatures (`'liga'`).
  static const OpenTypeTag liga = OpenTypeTag.fromBytes(0x6C, 0x69, 0x67, 0x61);

  /// Contextual ligatures (`'clig'`).
  static const OpenTypeTag clig = OpenTypeTag.fromBytes(0x63, 0x6C, 0x69, 0x67);

  /// Discretionary ligatures (`'dlig'`).
  static const OpenTypeTag dlig = OpenTypeTag.fromBytes(0x64, 0x6C, 0x69, 0x67);

  /// Historical ligatures (`'hlig'`).
  static const OpenTypeTag hlig = OpenTypeTag.fromBytes(0x68, 0x6C, 0x69, 0x67);

  /// Small capitals (`'smcp'`).
  static const OpenTypeTag smcp = OpenTypeTag.fromBytes(0x73, 0x6D, 0x63, 0x70);

  /// Slashed zero (`'zero'`).
  static const OpenTypeTag zero = OpenTypeTag.fromBytes(0x7A, 0x65, 0x72, 0x6F);

  /// Lining figures (`'lnum'`).
  static const OpenTypeTag lnum = OpenTypeTag.fromBytes(0x6C, 0x6E, 0x75, 0x6D);

  /// Oldstyle figures (`'onum'`).
  static const OpenTypeTag onum = OpenTypeTag.fromBytes(0x6F, 0x6E, 0x75, 0x6D);

  /// Proportional figures (`'pnum'`).
  static const OpenTypeTag pnum = OpenTypeTag.fromBytes(0x70, 0x6E, 0x75, 0x6D);

  /// Tabular figures (`'tnum'`).
  static const OpenTypeTag tnum = OpenTypeTag.fromBytes(0x74, 0x6E, 0x75, 0x6D);

  // Common ISO 15924 script tags.

  /// Latin script (`'Latn'`).
  static const OpenTypeTag latn = OpenTypeTag.fromBytes(0x4C, 0x61, 0x74, 0x6E);

  /// Arabic script (`'Arab'`).
  static const OpenTypeTag arab = OpenTypeTag.fromBytes(0x41, 0x72, 0x61, 0x62);

  /// Greek script (`'Grek'`).
  static const OpenTypeTag grek = OpenTypeTag.fromBytes(0x47, 0x72, 0x65, 0x6B);

  /// Cyrillic script (`'Cyrl'`).
  static const OpenTypeTag cyrl = OpenTypeTag.fromBytes(0x43, 0x79, 0x72, 0x6C);

  /// Unpacks this tag into its 4-character ASCII representation.
  String toAscii() {
    return String.fromCharCodes([
      (hbTag >>> 24) & 0xFF,
      (hbTag >>> 16) & 0xFF,
      (hbTag >>> 8) & 0xFF,
      hbTag & 0xFF,
    ]);
  }
}
