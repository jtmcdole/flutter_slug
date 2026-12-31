import 'slug_atlas_types.dart';

/// CPU reference evaluator for [SlugAtlas] textures used to verify GPU shader
/// coverage mathematically in unit tests.
final class SlugCpuEvaluator {
  /// Creates an evaluator bound to [atlas].
  const SlugCpuEvaluator(this.atlas);

  /// The baked curve and band atlas evaluated by this instance.
  final SlugAtlas atlas;

  /// Rasterizes [glyph] into a `height x width` coverage grid in `[0.0, 1.0]`.
  List<List<double>> rasterizeGlyph(
    SlugGlyphEntry glyph, {
    required int width,
    required int height,
  }) {
    throw UnimplementedError('Step 1');
  }
}
