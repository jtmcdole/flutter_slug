import 'slug_atlas_types.dart';
import 'slug_font_face.dart';
import 'slug_glyph_key.dart';

/// Incremental multi-face Slug atlas builder that appends newly discovered
/// glyphs across primary, fallback, variable-weight, and `COLR` faces while
/// tracking dirty texture row ranges for partial GPU uploads.
final class SlugAtlasAccumulator {
  /// Creates an empty accumulator configured with [bandCount] bands per glyph.
  ///
  /// Throws an [ArgumentError] if [bandCount] is outside `1..64`.
  SlugAtlasAccumulator({this.bandCount = kSlugDefaultBandCount}) {
    if (bandCount < 1 || bandCount > 64) {
      throw ArgumentError.value(bandCount, 'bandCount', 'Must be in 1..64.');
    }
  }

  /// Number of horizontal (and vertical) bands generated per glyph.
  final int bandCount;

  /// Whether [key] has already been baked into this accumulator.
  bool contains(SlugGlyphKey key) {
    throw UnimplementedError('Step 1');
  }

  /// Appends any unbaked glyph IDs from [font] (keyed by `(font.faceId, id)`)
  /// and returns the [SlugAtlasDelta] dirty row ranges for GPU sub-upload.
  SlugAtlasDelta append(SlugFontFace font, Iterable<int> glyphIds) {
    throw UnimplementedError('Step 1');
  }

  /// Returns an immutable [SlugAtlas] view of all glyphs baked so far.
  SlugAtlas snapshot() {
    throw UnimplementedError('Step 1');
  }
}

/// Bakes quadratic Bezier outlines extracted from one or more [SlugFontFace]s
/// into 4096-wide Lengyel Slug curve (`RGBA32F`) and band (`RGBA8`) textures.
final class SlugAtlasBaker {
  /// Creates a baker using [bandCount] horizontal and vertical bands per glyph.
  ///
  /// Throws an [ArgumentError] if [bandCount] is outside `1..64`.
  SlugAtlasBaker({this.bandCount = kSlugDefaultBandCount}) {
    if (bandCount < 1 || bandCount > 64) {
      throw ArgumentError.value(bandCount, 'bandCount', 'Must be in 1..64.');
    }
  }

  /// Number of horizontal (and vertical) bands generated per glyph.
  final int bandCount;

  /// Creates a stateful [SlugAtlasAccumulator] for incremental multi-face
  /// glyph appending and dirty-row GPU sub-uploads.
  SlugAtlasAccumulator createAccumulator() {
    return SlugAtlasAccumulator(bandCount: bandCount);
  }

  /// Convenience batch entrypoint that bakes every unique glyph ID in
  /// [glyphIds] from [font] into a fresh [SlugAtlas].
  SlugAtlas bake(SlugFontFace font, Iterable<int> glyphIds) {
    throw UnimplementedError('Step 1');
  }

  /// Convenience batch entrypoint that bakes glyphs from multiple [batches]
  /// (primary, fallback, emoji, or variation faces) into one shared [SlugAtlas].
  SlugAtlas bakeMultiFace(
    Iterable<({SlugFontFace font, Iterable<int> glyphIds})> batches,
  ) {
    throw UnimplementedError('Step 1');
  }
}
