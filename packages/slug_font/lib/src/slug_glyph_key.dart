/// @docImport 'slug_font_face.dart';
library;

/// Zero-cost 31-bit SMI-safe composite key uniquely identifying a glyph across
/// multiple loaded [SlugFontFace] instances and variable-font siblings.
///
/// Packs a 15-bit [faceId] (`0..32767`) and 16-bit OpenType [glyphId]
/// (`0..65535`) as `((faceId & 0x7FFF) << 16) | (glyphId & 0xFFFF)`. Because the
/// result stays within `0..0x7FFFFFFF`, it remains an exact non-negative SMI
/// integer across Dart VM, `dart2wasm`, and `dart2js`.
extension type const SlugGlyphKey._(int packed) {
  /// Maximum supported face identifier (`15` bits, `32767`).
  static const int maxFaceId = 0x7FFF;

  /// Maximum supported OpenType glyph identifier (`16` bits, `65535`).
  static const int maxGlyphId = 0xFFFF;

  /// Compile-time constructor packing [faceId] and [glyphId].
  const SlugGlyphKey.raw(int faceId, int glyphId)
    : assert(
        faceId >= 0 && faceId <= maxFaceId,
        'faceId must be within 0..32767.',
      ),
      assert(
        glyphId >= 0 && glyphId <= maxGlyphId,
        'glyphId must be within 0..65535.',
      ),
      packed = ((faceId & maxFaceId) << 16) | (glyphId & maxGlyphId);

  /// Runtime-validated constructor packing [faceId] and [glyphId].
  ///
  /// Throws a [RangeError] if [faceId] is outside `0..32767` or [glyphId] is
  /// outside `0..65535`.
  factory SlugGlyphKey(int faceId, int glyphId) {
    RangeError.checkValueInInterval(faceId, 0, maxFaceId, 'faceId');
    RangeError.checkValueInInterval(glyphId, 0, maxGlyphId, 'glyphId');
    return SlugGlyphKey._((faceId << 16) | glyphId);
  }

  /// Wraps a raw packed 31-bit integer after bounds validation.
  factory SlugGlyphKey.fromPacked(int packed) {
    RangeError.checkValueInInterval(packed, 0, 0x7FFFFFFF, 'packed');
    return SlugGlyphKey._(packed);
  }

  /// Unpacked monotonic font-face identifier (`0..32767`).
  int get faceId => (packed >>> 16) & maxFaceId;

  /// Unpacked OpenType glyph identifier (`0..65535`).
  int get glyphId => packed & maxGlyphId;

  /// Human-readable debug label (`'face:<id>/glyph:<id>'`).
  String describe() => 'face:$faceId/glyph:$glyphId';
}
