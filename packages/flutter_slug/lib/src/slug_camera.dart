import 'dart:ui' as ui;

import 'package:meta/meta.dart';

/// Camera magnification and focus center for GPU vector typography scenes.
///
/// Applies live-vector zoom, lens panning, and responsive viewport fit-scaling
/// directly in `surface_math.glsl` with exact analytic screen-space Jacobians
/// and zero text re-layout or GPU mesh rebuilds.
@immutable
final class SlugCamera {
  /// Creates a camera with [zoom] magnification focused on [center].
  ///
  /// When [center] is `null`, the camera focuses on the viewport midpoint
  /// `(logicalSize.width * 0.5, logicalSize.height * 0.5)`.
  const SlugCamera({
    this.zoom = 1.0,
    this.center,
  }) : assert(
         zoom > 0.0 && zoom != double.infinity,
         'zoom must be finite and positive.',
       );

  /// Identity viewport camera (`zoom: 1.0`, centered on the viewport).
  const SlugCamera.identity() : zoom = 1.0, center = null;

  /// Magnification factor applied to surface logical coordinates (`> 0.0`).
  final double zoom;

  /// Optional focus point in logical surface coordinates mapped to the center
  /// of the viewport. Defaults to the viewport center when `null`.
  final ui.Offset? center;

  /// Resolves the camera focus point for a viewport of [logicalSize].
  ui.Offset resolveCenter(ui.Size logicalSize) =>
      center ?? ui.Offset(logicalSize.width * 0.5, logicalSize.height * 0.5);

  /// Returns a copy of this camera with selected fields replaced.
  SlugCamera copyWith({
    double? zoom,
    ui.Offset? center,
    bool clearCenter = false,
  }) => SlugCamera(
    zoom: zoom ?? this.zoom,
    center: clearCenter ? null : (center ?? this.center),
  );

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugCamera && other.zoom == zoom && other.center == center);
  }

  @override
  int get hashCode => Object.hash(zoom, center);

  @override
  String toString() => 'SlugCamera(zoom: $zoom, center: $center)';
}
