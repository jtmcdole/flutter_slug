import 'package:meta/meta.dart';

import 'grapheme_clusters.dart';
import 'shaping_types.dart';
import 'slug_font_face.dart';

/// A contiguous UTF-16 slice of source text resolved to a single [SlugFontFace]
/// during grapheme-safe [SlugFontChain.itemize] run segmentation.
@immutable
final class SlugTextRun {
  /// Creates an itemized text run over `[utf16Start, utf16End)`.
  const SlugTextRun({
    required this.face,
    required this.utf16Start,
    required this.utf16End,
    required this.text,
  }) : assert(utf16Start >= 0, 'utf16Start must be non-negative.'),
       assert(utf16End >= utf16Start, 'utf16End must be >= utf16Start.');

  /// Resolved font face used to shape [text].
  final SlugFontFace face;

  /// Inclusive start index in the original Dart UTF-16 `String`.
  final int utf16Start;

  /// Exclusive end index in the original Dart UTF-16 `String`.
  final int utf16End;

  /// Substring slice `source.substring(utf16Start, utf16End)`.
  final String text;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugTextRun &&
            other.face.faceId == face.faceId &&
            other.utf16Start == utf16Start &&
            other.utf16End == utf16End &&
            other.text == text);
  }

  @override
  int get hashCode => Object.hash(face.faceId, utf16Start, utf16End, text);

  @override
  String toString() =>
      'SlugTextRun(faceId: ${face.faceId}, range: [$utf16Start, $utf16End), '
      'text: "$text")';
}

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

  /// Resolves the best [SlugFontFace] in [faces] capable of shaping the single
  /// grapheme [cluster], keeping Variation Selectors (`U+FE0E`/`U+FE0F`),
  /// skin-tone modifiers (`U+1F3FB..U+1F3FF`), `ZWJ` (`U+200D`) sequences,
  /// flag pairs, and combining marks intact.
  ///
  /// Falls back to [primary] if no face in the chain covers [cluster].
  SlugFontFace resolveFaceForCluster(String cluster) {
    if (cluster.isEmpty || faces.length == 1) {
      return primary;
    }

    final runes = decodeRunesInRange(cluster);
    if (runes.isEmpty) {
      return primary;
    }

    final baseRune = runes.first;
    var hasEmojiVs16 = false;
    var hasTextVs15 = false;
    var hasEmojiSequenceMarker = false;
    int? explicitVs;

    for (var i = 1; i < runes.length; i++) {
      final r = runes[i];
      if (r == 0xFE0F) {
        hasEmojiVs16 = true;
        explicitVs ??= r;
      } else if (r == 0xFE0E) {
        hasTextVs15 = true;
        explicitVs ??= r;
      } else if (isVariationSelector(r)) {
        explicitVs ??= r;
      } else if (r == 0x200D ||
          isEmojiSkinToneModifier(r) ||
          r == 0x20E3 ||
          isRegionalIndicator(r)) {
        hasEmojiSequenceMarker = true;
      }
    }

    // 1. Multi-rune emoji sequences (ZWJ, skin-tone modifiers, keycaps, flags):
    //    prefer a face that shapes the full sequence without `.notdef` glyphs
    //    and yields a color glyph or ligated single glyph.
    if (hasEmojiSequenceMarker) {
      SlugFontFace? monochromeFallback;
      for (final face in faces) {
        if (!face.hasGlyph(baseRune)) {
          continue;
        }
        final shaped = face.shape(cluster);
        if (shaped.isEmpty || _containsNotdef(shaped)) {
          continue;
        }
        final firstIsColor =
            face.colorGlyphFormat(shaped.first.glyphId) != .monochromeOutline;
        if (firstIsColor) {
          return face;
        }
        monochromeFallback ??= face;
      }
      if (monochromeFallback != null) {
        return monochromeFallback;
      }
    }

    // 2. Explicit Variation Selector (e.g. U+FE0F emoji / U+FE0E text).
    if (explicitVs != null) {
      final direct = resolveFaceForRune(
        baseRune,
        variationSelector: explicitVs,
      );
      if (direct != null) {
        return direct;
      }
      if (hasEmojiVs16) {
        for (final face in faces) {
          if (!face.hasGlyph(baseRune)) {
            continue;
          }
          final shaped = face.shape(cluster);
          if (shaped.isNotEmpty &&
              !_containsNotdef(shaped) &&
              face.colorGlyphFormat(shaped.first.glyphId) !=
                  .monochromeOutline) {
            return face;
          }
        }
      } else if (hasTextVs15) {
        for (final face in faces) {
          if (!face.hasGlyph(baseRune)) {
            continue;
          }
          final shaped = face.shape(cluster);
          if (shaped.isNotEmpty &&
              !_containsNotdef(shaped) &&
              face.colorGlyphFormat(shaped.first.glyphId) ==
                  .monochromeOutline) {
            return face;
          }
        }
      }
    }

    // 3. Single rune or base + combining marks: prefer a face covering every
    //    non-variation rune in the cluster.
    if (runes.length > 1) {
      for (final face in faces) {
        var coversAll = true;
        for (final r in runes) {
          if (isVariationSelector(r) || r == 0x200D) {
            continue;
          }
          if (!face.hasGlyph(r)) {
            coversAll = false;
            break;
          }
        }
        if (coversAll) {
          return face;
        }
      }
    }

    // 4. Nominal coverage for the base scalar value, falling back to primary.
    return resolveFaceForRune(baseRune) ?? primary;
  }

  /// Segments [text] by extended grapheme clusters, resolves each cluster to
  /// the highest-priority [SlugFontFace] in [faces], and merges adjacent
  /// clusters sharing the same face into contiguous [SlugTextRun]s.
  List<SlugTextRun> itemize(String text) {
    if (text.isEmpty) {
      return const [];
    }
    if (faces.length == 1) {
      return [
        SlugTextRun(
          face: primary,
          utf16Start: 0,
          utf16End: text.length,
          text: text,
        ),
      ];
    }

    final graphemeSpans = segmentGraphemeClusters(text);
    final runs = <SlugTextRun>[];

    SlugFontFace? runFace;
    var runStart = 0;
    var runEnd = 0;

    for (final span in graphemeSpans) {
      final slice = text.substring(span.utf16Start, span.utf16End);
      final resolved = resolveFaceForCluster(slice);
      if (runFace == null) {
        runFace = resolved;
        runStart = span.utf16Start;
        runEnd = span.utf16End;
      } else if (resolved.faceId == runFace.faceId) {
        runEnd = span.utf16End;
      } else {
        runs.add(
          SlugTextRun(
            face: runFace,
            utf16Start: runStart,
            utf16End: runEnd,
            text: text.substring(runStart, runEnd),
          ),
        );
        runFace = resolved;
        runStart = span.utf16Start;
        runEnd = span.utf16End;
      }
    }

    if (runFace != null) {
      runs.add(
        SlugTextRun(
          face: runFace,
          utf16Start: runStart,
          utf16End: runEnd,
          text: text.substring(runStart, runEnd),
        ),
      );
    }

    return List<SlugTextRun>.unmodifiable(runs);
  }

  static bool _containsNotdef(List<SlugShapedGlyph> glyphs) {
    for (final g in glyphs) {
      if (g.glyphId == 0) {
        return true;
      }
    }
    return false;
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
