import 'dart:ui' as ui;

import 'package:slug_font/slug_font.dart';

import 'deformer.dart';
import 'glyph_motion.dart';
import 'telemetry.dart';
import 'tuning.dart';

/// Core GPU rendering engine owning Slug shader pipelines, VRAM atlases, the
/// bounded 4-slot native color ring, and mesh LRU caches.
///
/// Native platforms bind `flutter_gpu`; Web binds a zero-PlatformView WebGL2
/// `OffscreenCanvas`. Implementation begins in Step 1/Step 2.
final class SlugEngine {
  SlugEngine._();

  /// Initializes the platform GPU backend and compiles/loads Slug shaders.
  static Future<SlugEngine> create({SlugTuning tuning = .autoRetained}) {
    throw UnimplementedError('Step 1');
  }

  /// Stages a complete baked [SlugAtlas] into GPU VRAM (`RGBA32F` curve texture
  /// + `RGBA8` band texture).
  void uploadAtlas(SlugAtlas atlas) {
    throw UnimplementedError('Step 1');
  }

  /// Uploads only the dirty curve and band row ranges recorded in [delta] from
  /// [atlas] (`texSubImage2D` / `copyBufferToTexture`), reallocating only when
  /// [SlugAtlasDelta.curveTextureResized] or [SlugAtlasDelta.bandTextureResized]
  /// is set.
  void uploadAtlasDelta(SlugAtlas atlas, SlugAtlasDelta delta) {
    throw UnimplementedError('Step 1');
  }

  /// Renders a Slug typography frame into the next color-ring slot and returns
  /// a caller-owned [ui.Image] (which must be disposed after `Canvas.drawImageRect`).
  ui.Image? renderFrame({
    required ui.Size logicalSize,
    required double devicePixelRatio,
    required SlugDeformer deformer,
    SlugGlyphMotionModifier motion = const .none(),
    SlugTuning tuning = .autoRetained,
    SlugTelemetryController? telemetry,
  }) {
    throw UnimplementedError('Step 1');
  }

  /// Releases GPU buffers, textures, and pipeline handles.
  void dispose() {
    throw UnimplementedError('Step 1');
  }
}
