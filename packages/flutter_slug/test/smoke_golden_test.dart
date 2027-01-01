@Tags(['local-gpu'])
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Deterministic geometric vector smoke painter (zero Flutter text APIs) used
/// in Step 0 to verify the cross-GPU fuzzy golden pipeline on Impeller and
/// Chrome Wasm before Step 2 adds real Slug GPU shaders.
final class _SmokeBezierPainter extends CustomPainter {
  const _SmokeBezierPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()..color = const Color(0xFF231F1C);
    canvas.drawRect(Offset.zero & size, bg);

    final paper = Paint()..color = const Color(0xFFFAF6EE);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(16, 16, 224, 96),
        const Radius.circular(8),
      ),
      paper,
    );

    final curvePaint = Paint()
      ..color = const Color(0xFF1E1A16)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.0
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    final path = Path()
      ..moveTo(40, 88)
      ..quadraticBezierTo(96, 24, 148, 84)
      ..quadraticBezierTo(184, 110, 216, 44);
    canvas.drawPath(path, curvePaint);

    final accent = Paint()..color = const Color(0xFFC85A32);
    canvas.drawCircle(const Offset(96, 64), 10, accent);
    canvas.drawCircle(const Offset(184, 68), 8, accent);
  }

  @override
  bool shouldRepaint(covariant _SmokeBezierPainter oldDelegate) => false;
}

void main() {
  testWidgets(
    'smoke vector surface matches golden across Impeller and Chrome Wasm',
    (tester) async {
      tester.view.physicalSize = const Size(256, 128);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const surfaceKey = Key('slug_smoke_surface');
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: RepaintBoundary(
            key: surfaceKey,
            child: SizedBox(
              width: 256,
              height: 128,
              child: CustomPaint(painter: _SmokeBezierPainter()),
            ),
          ),
        ),
      );
      await tester.pump();

      await expectLater(
        find.byKey(surfaceKey),
        matchesGoldenFile('goldens/smoke_surface.png'),
      );
    },
  );
}
