import 'package:meta/meta.dart';

import 'slug_font_face.dart';

/// Ordered non-empty chain of font faces (`primary` + `fallbacks`) for script,
/// symbol, and color emoji fallback resolution.
///
/// Ownership of the underlying [SlugFontFace] handles stays with the caller;
/// a [SlugFontChain] never disposes faces shared across styles or widgets.
@immutable
final class SlugFontChain {
  /// Creates a fallback chain starting with [primary] followed by [fallbacks].
  SlugFontChain({
    required SlugFontFace primary,
    List<SlugFontFace> fallbacks = const [],
  }) : faces = List<SlugFontFace>.unmodifiable([primary, ...fallbacks]),
       fallbacks = List<SlugFontFace>.unmodifiable(fallbacks);

  /// Creates a single-face chain containing only [primary].
  SlugFontChain.single(SlugFontFace primary)
    : faces = List<SlugFontFace>.unmodifiable([primary]),
      fallbacks = const [];

  /// Creates a fallback chain from a non-empty list of [faces].
  ///
  /// Throws an [ArgumentError] if [faces] is empty.
  factory SlugFontChain.fromFaces(List<SlugFontFace> faces) {
    if (faces.isEmpty) {
      throw ArgumentError.value(
        faces,
        'faces',
        'A SlugFontChain must contain at least one SlugFontFace.',
      );
    }
    return SlugFontChain(primary: faces.first, fallbacks: faces.sublist(1));
  }

  /// All font faces in priority resolution order (`[primary, ...fallbacks]`).
  final List<SlugFontFace> faces;

  /// Fallback faces consulted after [primary].
  final List<SlugFontFace> fallbacks;

  /// Primary font face consulted first during shaping and fallback resolution.
  SlugFontFace get primary => faces.first;

  /// Returns the first face in [faces] that defines a glyph for [rune] (with
  /// optional [variationSelector]), or `null` if none in the chain covers it.
  SlugFontFace? resolveFaceForRune(int rune, {int? variationSelector}) {
    for (final face in faces) {
      if (face.hasGlyph(rune, variationSelector: variationSelector)) {
        return face;
      }
    }
    return null;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! SlugFontChain || other.faces.length != faces.length) {
      return false;
    }
    for (var i = 0; i < faces.length; i++) {
      if (other.faces[i].faceId != faces[i].faceId) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll([for (final f in faces) f.faceId]);

  @override
  String toString() =>
      'SlugFontChain(faceIds: [${[for (final f in faces) f.faceId].join(', ')}])';
}
