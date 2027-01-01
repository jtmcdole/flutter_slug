/// @docImport 'tuning.dart';
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'telemetry.dart';

/// Paints the [SlugDebugOverlayMode.cacheStatus] diagnostic overlay onto
/// [canvas] using pure geometric primitives (zero `TextPainter`/`Paragraph`).
///
/// - [SlugRenderPath.liveVector]: warm amber translucent tint, crisp amber
///   frame, and a top-right lightning vector badge.
/// - [SlugRenderPath.retainedCache]: cool emerald green translucent tint, crisp
///   emerald frame, and a top-right cached-layer check badge.
void paintSlugCacheStatusOverlay(
  ui.Canvas canvas,
  ui.Size size,
  SlugRenderPath renderPath,
) {
  if (size.width <= 0.0 || size.height <= 0.0) {
    return;
  }

  final isLive = renderPath == .liveVector;
  final tintColor = isLive
      ? const ui.Color(0x28F59E0B)
      : const ui.Color(0x2410B981);
  final borderColor = isLive
      ? const ui.Color(0xFFF59E0B)
      : const ui.Color(0xFF10B981);
  final badgeFill = isLive
      ? const ui.Color(0xFFD97706)
      : const ui.Color(0xFF059669);

  final bounds = ui.Offset.zero & size;
  canvas.drawRect(bounds, ui.Paint()..color = tintColor);

  const strokeW = 2.5;
  final borderRect = bounds.deflate(strokeW * 0.5);
  if (borderRect.width > 0.0 && borderRect.height > 0.0) {
    canvas.drawRect(
      borderRect,
      ui.Paint()
        ..color = borderColor
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = strokeW,
    );
  }

  // Draw a compact geometric vector badge in the top-right corner when space
  // permits.
  final badgeSize = math.min(20.0, math.min(size.width, size.height) - 8.0);
  if (badgeSize < 12.0) {
    return;
  }

  final badgeRect = ui.Rect.fromLTWH(
    size.width - badgeSize - 5.0,
    5.0,
    badgeSize,
    badgeSize,
  );
  canvas.drawRRect(
    ui.RRect.fromRectAndRadius(badgeRect, const ui.Radius.circular(4.0)),
    ui.Paint()..color = badgeFill,
  );

  final bx = badgeRect.left;
  final by = badgeRect.top;
  final s = badgeSize;

  if (isLive) {
    // Crisp lightning bolt glyph for live GPU curve evaluation.
    final bolt = ui.Path()
      ..moveTo(bx + s * 0.56, by + s * 0.16)
      ..lineTo(bx + s * 0.28, by + s * 0.55)
      ..lineTo(bx + s * 0.50, by + s * 0.55)
      ..lineTo(bx + s * 0.42, by + s * 0.86)
      ..lineTo(bx + s * 0.72, by + s * 0.45)
      ..lineTo(bx + s * 0.50, by + s * 0.45)
      ..close();
    canvas.drawPath(bolt, ui.Paint()..color = const ui.Color(0xFFFFFFFF));
  } else {
    // Crisp checkmark glyph for zero-GPU-draw retained cache hit.
    final check = ui.Path()
      ..moveTo(bx + s * 0.22, by + s * 0.52)
      ..lineTo(bx + s * 0.43, by + s * 0.72)
      ..lineTo(bx + s * 0.78, by + s * 0.30);
    canvas.drawPath(
      check,
      ui.Paint()
        ..color = const ui.Color(0xFFFFFFFF)
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = math.max(1.8, s * 0.12)
        ..strokeCap = ui.StrokeCap.round
        ..strokeJoin = ui.StrokeJoin.round,
    );
  }
}
