import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_slug/src/slug_surface_target.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slug_font/slug_font.dart';

import 'test_font_loader.dart';

void main() {
  group('SlugSurfaceMetrics resolution, ancestor scale & pixel snapping', () {
    test('exact integer physical bounds preserve identity blit with '
        'FilterQuality.none', () {
      const size = Size(420.0, 120.0);
      final metrics = SlugSurfaceMetrics.resolve(
        logicalSize: size,
        devicePixelRatio: 2.0,
        logicalToRoot: Matrix4.translationValues(16.0, 24.0, 0.0),
      );

      expect(metrics.isPixelSnapped, isTrue);
      expect(metrics.isCapped, isFalse);
      expect(metrics.targetPhysicalWidth, equals(840));
      expect(metrics.targetPhysicalHeight, equals(240));
      expect(metrics.effectiveDevicePixelRatio, closeTo(2.0, 1e-6));
      expect(metrics.renderLogicalSize, equals(size));
      expect(metrics.renderCamera, equals(const SlugCamera.identity()));
      expect(metrics.destinationRect, equals(Offset.zero & size));
      expect(metrics.filterQuality, equals(FilterQuality.none));
    });

    test('fractional DPR offset and non-integer size snap 1:1 to physical '
        'pixel grid without shifting origin or skipping columns', () {
      const size = Size(457.333, 331.401);
      const dpr = 1.25;
      const offsetX = 14.0; // 14.0 * 1.25 = 17.5 physical px
      const offsetY = 191.2; // 191.2 * 1.25 = 239.0 physical px
      const cam = SlugCamera(zoom: 1.5, center: Offset(200.0, 150.0));

      final metrics = SlugSurfaceMetrics.resolve(
        logicalSize: size,
        devicePixelRatio: dpr,
        logicalToRoot: Matrix4.translationValues(offsetX, offsetY, 0.0),
        camera: cam,
      );

      expect(metrics.isPixelSnapped, isTrue);
      expect(metrics.isCapped, isFalse);
      expect(metrics.filterQuality, equals(FilterQuality.none));

      // Rendered logical size * effective DPR must equal integer physical size.
      expect(
        metrics.renderLogicalSize.width * metrics.effectiveDevicePixelRatio,
        closeTo(metrics.targetPhysicalWidth.toDouble(), 1e-6),
      );
      expect(
        metrics.renderLogicalSize.height * metrics.effectiveDevicePixelRatio,
        closeTo(metrics.targetPhysicalHeight.toDouble(), 1e-6),
      );

      // Destination physical edges must land on exact integer monitor pixels.
      final physLeft = (offsetX + metrics.destinationRect.left) * dpr;
      final physTop = (offsetY + metrics.destinationRect.top) * dpr;
      final physW = metrics.destinationRect.width * dpr;
      final physH = metrics.destinationRect.height * dpr;
      expect(physLeft, closeTo(physLeft.roundToDouble(), 1e-5));
      expect(physTop, closeTo(physTop.roundToDouble(), 1e-5));
      expect(physW, closeTo(metrics.targetPhysicalWidth.toDouble(), 1e-5));
      expect(physH, closeTo(metrics.targetPhysicalHeight.toDouble(), 1e-5));

      // Adjusted camera keeps original local (0, 0) anchored at texel (0, 0).
      final origCenter = cam.resolveCenter(size);
      final deltaW = metrics.renderLogicalSize.width - size.width;
      final deltaH = metrics.renderLogicalSize.height - size.height;
      expect(
        metrics.renderCamera.center!.dx,
        closeTo(origCenter.dx + (deltaW * 0.5) / cam.zoom, 1e-6),
      );
      expect(
        metrics.renderCamera.center!.dy,
        closeTo(origCenter.dy + (deltaH * 0.5) / cam.zoom, 1e-6),
      );
    });

    test('boosts backing resolution for ancestor FittedBox / Transform.scale '
        'and clamps safely at maxBackingDimension (4096)', () {
      const size = Size(200.0, 100.0);
      final scaled = SlugSurfaceMetrics.resolve(
        logicalSize: size,
        devicePixelRatio: 2.0,
        logicalToRoot: Matrix4.diagonal3Values(3.0, 3.0, 1.0),
      );
      expect(scaled.isCapped, isFalse);
      expect(scaled.isPixelSnapped, isTrue);
      expect(scaled.effectiveDevicePixelRatio, closeTo(6.0, 1e-6));
      expect(scaled.targetPhysicalWidth, equals(1200));
      expect(scaled.targetPhysicalHeight, equals(600));
      expect(scaled.scaleKeyX, equals(3000));
      expect(scaled.scaleKeyY, equals(3000));

      // Extreme scale exceeding 4096 cap clamps cleanly while preserving ratio.
      final huge = SlugSurfaceMetrics.resolve(
        logicalSize: const Size(600.0, 300.0),
        devicePixelRatio: 2.0,
        logicalToRoot: Matrix4.diagonal3Values(10.0, 10.0, 1.0),
      );
      expect(huge.isCapped, isTrue);
      expect(
        huge.targetPhysicalWidth,
        lessThanOrEqualTo(SlugSurfaceMetrics.maxBackingDimension),
      );
      expect(
        huge.targetPhysicalHeight,
        lessThanOrEqualTo(SlugSurfaceMetrics.maxBackingDimension),
      );
      expect(huge.targetPhysicalWidth, equals(4096));
      expect(huge.targetPhysicalHeight, equals(2048));
      expect(huge.filterQuality, equals(FilterQuality.low));
    });

    test('uses bilinear FilterQuality.low for rotated or anisotropic ancestor '
        'transforms without snapping', () {
      final rot = Matrix4.rotationZ(math.pi / 6.0)
        ..scaleByDouble(2.0, 2.0, 1.0, 1.0);
      final rotated = SlugSurfaceMetrics.resolve(
        logicalSize: const Size(200.0, 100.0),
        devicePixelRatio: 1.0,
        logicalToRoot: rot,
      );
      expect(rotated.isPixelSnapped, isFalse);
      expect(rotated.filterQuality, equals(FilterQuality.low));
      expect(rotated.targetPhysicalWidth, equals(400));
      expect(rotated.targetPhysicalHeight, equals(200));

      final aniso = SlugSurfaceMetrics.resolve(
        logicalSize: const Size(200.0, 100.0),
        devicePixelRatio: 1.0,
        logicalToRoot: Matrix4.diagonal3Values(2.0, 1.5, 1.0),
      );
      expect(aniso.isPixelSnapped, isFalse);
      expect(aniso.filterQuality, equals(FilterQuality.low));
      expect(aniso.effectiveDevicePixelRatio, closeTo(2.0, 1e-6));
    });
  });

  group('SlugScene & SlugText ancestor scaling and retained cache hardening', () {
    testWidgets('SlugScene inside FittedBox allocates full scaled physical framebuffer '
        'and invalidates retained cache on camera, DPR, and scale changes under '
        'autoRetained and aggressiveCache', (tester) async {
      tester.view.physicalSize = const Size(1200, 600);
      tester.view.devicePixelRatio = 1.5; // logical 800 x 400
      addTearDown(tester.view.reset);

      final ebBytes = await tester.runAsync(
        () => loadSlugTestFontBytes('EBGaramond.ttf'),
      );
      final eb = await tester.runAsync(
        () => SlugFontFace.loadFromBytes(ebBytes!),
      );
      final engine = await tester.runAsync(() => SlugEngine.create());
      final telemetry = SlugTelemetryController(capacity: 64)..startCapture();
      addTearDown(() {
        telemetry.dispose();
        engine!.dispose();
        eb!.dispose();
      });

      final layout = SlugTextLayout.layout(
        text: 'Spade & Archer ffi',
        fontChain: SlugFontChain.single(eb!),
        fontSize: 18.0,
        maxWidth: 180.0,
      );
      engine!.ensureLayoutBaked(layout);

      Widget buildFittedScene({
        double boxWidth = 800.0,
        double boxHeight = 400.0,
        SlugCamera camera = const .identity(),
        SlugTuning tuning = .autoRetained,
        SlugDeformer deformer = const .flat(),
      }) {
        return Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: boxWidth,
              height: boxHeight,
              child: FittedBox(
                fit: BoxFit.contain,
                child: SizedBox(
                  width: 200.0,
                  height: 100.0,
                  child: SlugScene(
                    engine: engine,
                    camera: camera,
                    tuning: tuning,
                    telemetry: telemetry,
                    backgroundColor: const Color(0xFFFAF6EE),
                    layers: [
                      SlugLayer(
                        deformer: deformer,
                        layout: layout,
                        contentOffset: const Offset(10, 10),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      }

      // 200x100 fitted into 800x400 (4x FittedBox scale) @ 1.5x DPR => 1200x600!
      await tester.pumpWidget(buildFittedScene());
      expect(telemetry.latest, isNotNull);
      expect(telemetry.latest!.renderPath, equals(SlugRenderPath.liveVector));
      expect(telemetry.latest!.framebufferWidth, equals(1200));
      expect(telemetry.latest!.framebufferHeight, equals(600));
      expect(engine.retainedSnapshotCount, equals(1));

      // Second pump hits retainedCache at exact 1200x600 with 0 GPU draws.
      await tester.pumpWidget(buildFittedScene());
      expect(
        telemetry.latest!.renderPath,
        equals(SlugRenderPath.retainedCache),
      );
      expect(telemetry.latest!.drawCallCount, equals(0));
      expect(telemetry.latest!.framebufferWidth, equals(1200));
      expect(telemetry.latest!.framebufferHeight, equals(600));

      // Change SlugCamera zoom -> invalidates retained cache and re-renders live.
      await tester.pumpWidget(
        buildFittedScene(camera: const SlugCamera(zoom: 3.0)),
      );
      expect(telemetry.latest!.renderPath, equals(SlugRenderPath.liveVector));
      expect(telemetry.latest!.framebufferWidth, equals(1200));
      expect(telemetry.latest!.framebufferHeight, equals(600));

      // Change FittedBox target container size (400x200 => 2x * 1.5 DPR = 600x300).
      await tester.pumpWidget(
        buildFittedScene(
          boxWidth: 400.0,
          boxHeight: 200.0,
          camera: const SlugCamera(zoom: 3.0),
        ),
      );
      expect(telemetry.latest!.renderPath, equals(SlugRenderPath.liveVector));
      expect(telemetry.latest!.framebufferWidth, equals(600));
      expect(telemetry.latest!.framebufferHeight, equals(300));

      // Change devicePixelRatio -> invalidates retained cache under aggressiveCache!
      const curved = SlugDeformer.curvedPanel(radius: 300.0, arcRadians: 0.6);
      await tester.pumpWidget(
        buildFittedScene(
          boxWidth: 400.0,
          boxHeight: 200.0,
          deformer: curved,
          tuning: .aggressiveCache,
        ),
      );
      expect(telemetry.latest!.renderPath, equals(SlugRenderPath.liveVector));
      expect(telemetry.latest!.framebufferWidth, equals(600));
      expect(telemetry.latest!.framebufferHeight, equals(300));

      // Steady-state hit under aggressiveCache.
      await tester.pumpWidget(
        buildFittedScene(
          boxWidth: 400.0,
          boxHeight: 200.0,
          deformer: curved,
          tuning: .aggressiveCache,
        ),
      );
      expect(
        telemetry.latest!.renderPath,
        equals(SlugRenderPath.retainedCache),
      );

      // Bump DPR from 1.5 -> 2.0 (logical 600x300; FittedBox 400x200 => 2x * 2.0 = 800x400).
      tester.view.devicePixelRatio = 2.0;
      await tester.pumpWidget(
        buildFittedScene(
          boxWidth: 400.0,
          boxHeight: 200.0,
          deformer: curved,
          tuning: .aggressiveCache,
        ),
      );
      expect(telemetry.latest!.renderPath, equals(SlugRenderPath.liveVector));
      expect(telemetry.latest!.framebufferWidth, equals(800));
      expect(telemetry.latest!.framebufferHeight, equals(400));

      // Camera change under aggressiveCache also invalidates cleanly.
      await tester.pumpWidget(
        buildFittedScene(
          boxWidth: 400.0,
          boxHeight: 200.0,
          deformer: curved,
          camera: const SlugCamera(zoom: 6.0),
          tuning: .aggressiveCache,
        ),
      );
      expect(telemetry.latest!.renderPath, equals(SlugRenderPath.liveVector));
    });

    testWidgets(
      'SlugText inside Transform.scale scales physical framebuffer and clamps '
      'extreme scales to maxBackingDimension (4096)',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 600);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.reset);

        final ebBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('EBGaramond.ttf'),
        );
        final eb = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(ebBytes!),
        );
        final engine = await tester.runAsync(() => SlugEngine.create());
        final telemetry = SlugTelemetryController(capacity: 32)..startCapture();
        addTearDown(() {
          telemetry.dispose();
          engine!.dispose();
          eb!.dispose();
        });

        Widget buildScaledText(double scale) {
          return Directionality(
            textDirection: TextDirection.ltr,
            child: Align(
              alignment: Alignment.topLeft,
              child: Transform.scale(
                scale: scale,
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 160.0,
                  height: 60.0,
                  child: SlugText(
                    'office ffi',
                    engine: engine,
                    tuning: .alwaysLiveVector,
                    telemetry: telemetry,
                    style: SlugTextStyle(font: eb, fontSize: 28.0),
                  ),
                ),
              ),
            ),
          );
        }

        // 160x60 @ dpr=2.0 * scale=3.0 => 960x360 physical pixels.
        await tester.pumpWidget(buildScaledText(3.0));
        expect(telemetry.latest, isNotNull);
        expect(telemetry.latest!.framebufferWidth, equals(960));
        expect(telemetry.latest!.framebufferHeight, equals(360));

        // 160x60 @ dpr=2.0 * scale=30.0 => raw 9600x3600 -> capped to 4096x1536.
        await tester.pumpWidget(buildScaledText(30.0));
        expect(telemetry.latest!.framebufferWidth, equals(4096));
        expect(telemetry.latest!.framebufferHeight, equals(1536));
      },
    );
  });
}
