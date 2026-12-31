import 'dart:developer' as developer;

/// Canonical Perfetto / DevTools `Timeline` span names emitted by `flutter_slug`.
abstract final class SlugTimelineSpans {
  /// Text shaping span inside HarfBuzz.
  static const String shape = 'flutter_slug.shape';

  /// Curve and band atlas packing span.
  static const String bakeAtlas = 'flutter_slug.bakeAtlas';

  /// Glyph quad/strip vertex and index buffer generation span.
  static const String buildMesh = 'flutter_slug.buildMesh';

  /// Atlas texture upload to GPU VRAM span.
  static const String uploadAtlas = 'flutter_slug.uploadAtlas';

  /// Top-level per-frame render span.
  static const String renderFrame = 'flutter_slug.renderFrame';

  /// GPU render-pass command encoding span.
  static const String encodePass = 'flutter_slug.encodePass';

  /// GPU command-buffer submission span.
  static const String submit = 'flutter_slug.submit';

  /// Presentation handoff into Flutter's `Canvas` / `ui.Image` span.
  static const String present = 'flutter_slug.present';

  /// Executes [action] wrapped in a synchronous `dart:developer` `Timeline` span.
  @pragma('vm:prefer-inline')
  static T traceSync<T>(String name, T Function() action) {
    developer.Timeline.startSync(name);
    try {
      return action();
    } finally {
      developer.Timeline.finishSync();
    }
  }
}
