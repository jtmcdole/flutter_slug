import 'slug_atlas_types.dart';
import 'slug_font_face.dart';

/// Bakes quadratic Bezier outlines extracted from a [SlugFontFace] into
/// 4096-wide Lengyel Slug curve (`RGBA32F`) and band (`RGBA8`) textures.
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

  /// Bakes every unique glyph ID in [glyphIds] from [font] into a [SlugAtlas].
  SlugAtlas bake(SlugFontFace font, Iterable<int> glyphIds) {
    throw UnimplementedError('Step 1');
  }
}
