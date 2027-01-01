import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_slug/src/slug_motion_table.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slug_font/slug_font.dart';

import 'test_font_loader.dart';

Future<({Uint8List rgba, int width, int height})> _captureBoundaryRgba(
  WidgetTester tester,
  Key key,
) async {
  final boundary =
      tester.renderObject(find.byKey(key)) as RenderRepaintBoundary;
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 1.0));
  expect(image, isNotNull);
  final data = await tester.runAsync(
    () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
  );
  final width = image!.width;
  final height = image.height;
  image.dispose();
  expect(data, isNotNull);
  return (rgba: data!.buffer.asUint8List(), width: width, height: height);
}

double _exactDiffRatio(Uint8List a, Uint8List b) {
  if (a.length != b.length) return 1.0;
  final totalPixels = a.length ~/ 4;
  if (totalPixels == 0) return 0.0;
  var mismatched = 0;
  for (var i = 0; i < a.length; i += 4) {
    if (a[i] != b[i] ||
        a[i + 1] != b[i + 1] ||
        a[i + 2] != b[i + 2] ||
        a[i + 3] != b[i + 3]) {
      mismatched++;
    }
  }
  return mismatched / totalPixels;
}

int _countInkPixels(Uint8List rgba, {int minAlpha = 20}) {
  var count = 0;
  for (var i = 0; i < rgba.length; i += 4) {
    if (rgba[i + 3] >= minAlpha) {
      count++;
    }
  }
  return count;
}

void main() {
  group('Step 4 Pure Motion Table & Surface Hit Mapper', () {
    test(
      'SlugMotionTable evaluates cascade endpoints, monotonic stagger, and '
      'explicit cluster transforms cleanly',
      () {
        const count = 12;
        final atZero = SlugMotionTable.evaluateCluster(
          motion: const SlugGlyphMotionModifier.cascade(
            progress: 0.0,
            stagger: 0.06,
            entryOffset: Offset(0, 16),
            startScale: 0.8,
          ),
          clusterIndex: 0,
          clusterCount: count,
        );
        expect(atZero.opacity, equals(0.0));
        expect(atZero.scale, closeTo(0.8, 1e-6));
        expect(atZero.translation, equals(const Offset(0, 16)));

        final atOne = SlugMotionTable.evaluateCluster(
          motion: const SlugGlyphMotionModifier.cascade(
            progress: 1.0,
            stagger: 0.06,
            entryOffset: Offset(0, 16),
            startScale: 0.8,
          ),
          clusterIndex: count - 1,
          clusterCount: count,
        );
        expect(atOne.opacity, equals(1.0));
        expect(atOne.scale, closeTo(1.0, 1e-6));
        expect(atOne.translation, equals(Offset.zero));

        // Mid-cascade must be monotonically non-increasing across clusters.
        const midCascade = SlugGlyphMotionModifier.cascade(
          progress: 0.55,
          stagger: 0.06,
          entryOffset: Offset(0, 14),
          startScale: 0.85,
        );
        var prevOpacity = 1.0;
        for (var i = 0; i < count; i++) {
          final c = SlugMotionTable.evaluateCluster(
            motion: midCascade,
            clusterIndex: i,
            clusterCount: count,
          );
          expect(c.opacity, lessThanOrEqualTo(prevOpacity + 1e-9));
          prevOpacity = c.opacity;
        }

        // Packing multiple sub-passes produces disjoint baseCluster slices.
        final table = SlugMotionTable();
        expect(table.isActive, isFalse);

        final staticSlice = table.append(
          motion: const SlugGlyphMotionModifier.none(),
          layoutClusterCount: 8,
        );
        expect(staticSlice.clusterCount, equals(0));
        expect(table.isActive, isFalse);

        final s1 = table.append(motion: midCascade, layoutClusterCount: 10);
        final s2 = table.append(
          motion: SlugGlyphMotionModifier.clusters(const [
            SlugClusterTransform(
              translation: Offset(4, -6),
              scale: 1.25,
              rotationRadians: 0.2,
              opacity: 0.9,
              tintOverride: Color(0xFFFFB703),
            ),
          ]),
          layoutClusterCount: 5,
        );
        expect(s1.baseCluster, equals(0));
        expect(s1.clusterCount, equals(10));
        expect(s2.baseCluster, equals(10));
        expect(s2.clusterCount, equals(1));
        expect(table.totalClusters, equals(11));
        expect(table.isActive, isTrue);
      },
    );

    test(
      'SlugSurfaceHitMapper round-trips projectToWidget / unprojectToLayout '
      'across flat, planar3D, curvedPanel, and wave deformers',
      () {
        const size = Size(600, 320);
        const contentOffset = Offset(48, 36);
        const sampleLayoutPt = Offset(185.5, 74.25);
        final localPt = sampleLayoutPt + contentOffset;

        final planarMatrix = Matrix4.identity()
          ..translateByDouble(300.0, 160.0, 0.0, 1.0)
          ..setEntry(3, 2, 0.0012)
          ..rotateY(0.36)
          ..rotateX(-0.15)
          ..translateByDouble(-300.0, -160.0, 0.0, 1.0);

        final deformers = <SlugDeformer>[
          const SlugDeformer.flat(),
          SlugDeformer.planar3D(transform: planarMatrix),
          const SlugDeformer.curvedPanel(
            radius: 340.0,
            arcRadians: 0.95,
            verticalCurvature: 0.16,
          ),
          const SlugDeformer.wave(
            amplitude: 14.0,
            wavelength: 220.0,
            phase: 0.7,
            angleRadians: 0.18,
          ),
        ];

        for (final deformer in deformers) {
          final projected = SlugSurfaceHitMapper.projectToWidget(
            localPos: localPt,
            logicalSize: size,
            deformer: deformer,
          );
          final recovered = SlugSurfaceHitMapper.unprojectToLayout(
            pointerLocal: projected,
            logicalSize: size,
            deformer: deformer,
            contentOffset: contentOffset,
          );
          expect(
            (recovered - sampleLayoutPt).distance,
            lessThan(0.05),
            reason: 'Unproject round-trip failed for $deformer',
          );
        }
      },
    );
  });

  group('Step 4 Motion Zero-Rebuild & Degenerate Safety', () {
    testWidgets(
      'animates cascade and cluster transforms across 10 frames with zero '
      'mesh rebuilds and handles scale==0 / opacity==0 cleanly without NaNs',
      (tester) async {
        final ebBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('EBGaramond.ttf'),
        );
        final cbdtBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('NotoColorEmoji-CBDT-subset.ttf'),
        );
        final eb = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(ebBytes!),
        );
        final cbdt = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(cbdtBytes!),
        );
        final engine = await tester.runAsync(() => SlugEngine.create());
        final telemetry = SlugTelemetryController(capacity: 64)..startCapture();
        addTearDown(() {
          telemetry.dispose();
          engine!.dispose();
          eb!.dispose();
          cbdt!.dispose();
        });

        final chain = SlugFontChain(primary: eb!, fallbacks: [cbdt!]);
        final layout = SlugTextLayout.layout(
          text: 'office 🔥',
          fontChain: chain,
          fontSize: 36.0,
        );
        engine!.ensureLayoutBaked(layout);

        // Animate cascade across 10 frames on a curvedPanel deformer:
        // Frame 0 builds the mesh once; Frames 1..9 must hit the cached mesh
        // with meshBuildMs == 0.0 and cachedMeshCount == 1!
        for (var i = 0; i < 10; i++) {
          final img = engine.renderFrame(
            logicalSize: const Size(280, 96),
            devicePixelRatio: 1.0,
            deformer: const SlugDeformer.curvedPanel(
              radius: 320.0,
              arcRadians: 0.75,
            ),
            layout: layout,
            contentOffset: const Offset(20, 20),
            motion: SlugGlyphMotionModifier.cascade(
              progress: i / 9.0,
              stagger: 0.08,
              entryOffset: const Offset(0, 14),
              startScale: 0.75,
            ),
            telemetry: telemetry,
          );
          expect(img, isNotNull);
          img!.dispose();
          if (i > 0) {
            expect(telemetry.latest!.meshBuildMs, equals(0.0));
          }
        }
        expect(engine.cachedMeshCount, equals(1));

        // Verify scale == 0.0 and opacity == 0.0 produce zero visible pixels
        // and no NaN corruption across both vector glyphs and CBDT sprites.
        final hiddenTransforms = List<SlugClusterTransform>.generate(
          layout.clusters.length,
          (idx) => idx.isEven
              ? const SlugClusterTransform(scale: 0.0, opacity: 1.0)
              : const SlugClusterTransform(scale: 1.0, opacity: 0.0),
        );
        final hiddenImg = engine.renderFrame(
          logicalSize: const Size(280, 96),
          devicePixelRatio: 1.0,
          deformer: const SlugDeformer.flat(),
          layout: layout,
          contentOffset: const Offset(20, 20),
          motion: SlugGlyphMotionModifier.clusters(hiddenTransforms),
        );
        expect(hiddenImg, isNotNull);
        final hiddenBytes = await tester.runAsync(
          () => hiddenImg!.toByteData(format: ui.ImageByteFormat.rawRgba),
        );
        hiddenImg!.dispose();
        expect(
          _countInkPixels(hiddenBytes!.buffer.asUint8List()),
          equals(0),
          reason: 'Zero-scale and zero-opacity clusters must render invisible.',
        );
      },
    );
  });

  group('Step 4 Retained Surface Cache, Isolation & Hit-Testing UX', () {
    testWidgets(
      'autoRetained promotes Frame 1 liveVector -> Frames 2..5 retainedCache '
      'with drawCallCount==0, diffRatio==0.0 parity, and instant wake on '
      'deformer, motion, or canvas zoom change',
      (tester) async {
        tester.view.physicalSize = const Size(420, 120);
        tester.view.devicePixelRatio = 1.0;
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

        const boundaryKey = Key('retained_parity_boundary');
        final style = SlugTextStyle(
          font: eb,
          fontSize: 36.0,
          color: const Color(0xFF1E1A16),
        );

        Widget buildTree({
          SlugDeformer deformer = const SlugDeformer.flat(),
          SlugGlyphMotionModifier motion = const SlugGlyphMotionModifier.none(),
          SlugTuning tuning = SlugTuning.autoRetained,
          double scale = 1.0,
        }) {
          return Directionality(
            textDirection: TextDirection.ltr,
            child: ColoredBox(
              color: const Color(0xFFFAF6EE),
              child: Align(
                alignment: Alignment.topLeft,
                child: RepaintBoundary(
                  key: boundaryKey,
                  child: Transform.scale(
                    scale: scale,
                    alignment: Alignment.topLeft,
                    child: SlugText(
                      'office waffle',
                      engine: engine,
                      style: style,
                      deformer: deformer,
                      motion: motion,
                      tuning: tuning,
                      telemetry: telemetry,
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        // Frame 1: liveVector -> promotes to isolated retained snapshot.
        await tester.pumpWidget(buildTree());
        final livePixels = await _captureBoundaryRgba(tester, boundaryKey);
        expect(telemetry.sampleCount, equals(1));
        expect(telemetry.latest!.renderPath, equals(SlugRenderPath.liveVector));
        expect(telemetry.latest!.drawCallCount, greaterThan(0));
        expect(engine!.retainedSnapshotCount, equals(1));

        // Frames 2..5: retainedCache with drawCallCount == 0.
        for (var frame = 2; frame <= 5; frame++) {
          await tester.pumpWidget(buildTree());
          expect(telemetry.sampleCount, equals(frame));
          expect(
            telemetry.latest!.renderPath,
            equals(SlugRenderPath.retainedCache),
          );
          expect(telemetry.latest!.drawCallCount, equals(0));
          expect(telemetry.latest!.triangleCount, equals(0));
        }

        // Assert exact bit-for-bit pixel parity (diffRatio == 0.0) between
        // Frame 1 (liveVector) and Frame 5 (retainedCache).
        final retainedPixels = await _captureBoundaryRgba(tester, boundaryKey);
        expect(retainedPixels.width, equals(livePixels.width));
        expect(retainedPixels.height, equals(livePixels.height));
        expect(
          _exactDiffRatio(livePixels.rgba, retainedPixels.rgba),
          equals(0.0),
        );

        // Mutate deformer -> immediate wake back to liveVector & dispose snapshot.
        await tester.pumpWidget(
          buildTree(
            deformer: const SlugDeformer.wave(
              amplitude: 8.0,
              wavelength: 180.0,
            ),
          ),
        );
        expect(telemetry.latest!.renderPath, equals(SlugRenderPath.liveVector));
        expect(telemetry.latest!.drawCallCount, greaterThan(0));
        expect(engine.retainedSnapshotCount, equals(0));

        // Return to flat + engage cluster motion -> stays liveVector.
        await tester.pumpWidget(
          buildTree(
            motion: const SlugGlyphMotionModifier.cascade(progress: 0.5),
          ),
        );
        expect(telemetry.latest!.renderPath, equals(SlugRenderPath.liveVector));
        expect(engine.retainedSnapshotCount, equals(0));

        // Settle back to flat static -> re-retains; then mutate canvas scale -> wakes liveVector.
        await tester.pumpWidget(buildTree());
        expect(telemetry.latest!.renderPath, equals(SlugRenderPath.liveVector));
        expect(engine.retainedSnapshotCount, equals(1));
        await tester.pumpWidget(buildTree());
        expect(
          telemetry.latest!.renderPath,
          equals(SlugRenderPath.retainedCache),
        );
        await tester.pumpWidget(buildTree(scale: 1.5));
        expect(telemetry.latest!.renderPath, equals(SlugRenderPath.liveVector));

        // aggressiveCache retains even a stationary 3D curved deformer!
        const curved = SlugDeformer.curvedPanel(
          radius: 320.0,
          arcRadians: 0.7,
        );
        await tester.pumpWidget(
          buildTree(deformer: curved, tuning: SlugTuning.aggressiveCache),
        );
        expect(telemetry.latest!.renderPath, equals(SlugRenderPath.liveVector));
        expect(engine.retainedSnapshotCount, equals(1));
        await tester.pumpWidget(
          buildTree(deformer: curved, tuning: SlugTuning.aggressiveCache),
        );
        expect(
          telemetry.latest!.renderPath,
          equals(SlugRenderPath.retainedCache),
        );
        expect(telemetry.latest!.drawCallCount, equals(0));

        // alwaysLiveVector never retains snapshots.
        await tester.pumpWidget(
          buildTree(tuning: SlugTuning.alwaysLiveVector),
        );
        expect(telemetry.latest!.renderPath, equals(SlugRenderPath.liveVector));
        expect(engine.retainedSnapshotCount, equals(0));
        await tester.pumpWidget(
          buildTree(tuning: SlugTuning.alwaysLiveVector),
        );
        expect(telemetry.latest!.renderPath, equals(SlugRenderPath.liveVector));
        expect(engine.retainedSnapshotCount, equals(0));
      },
    );

    testWidgets(
      '6 distinct static SlugText widgets sharing one 4-slot SlugEngine '
      'under autoRetained remain completely isolated and release all handles '
      'cleanly on dispose',
      (tester) async {
        tester.view.physicalSize = const Size(420, 420);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final ebBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('EBGaramond.ttf'),
        );
        final eb = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(ebBytes!),
        );
        final engine = await tester.runAsync(
          () => SlugEngine.create(
            tuning: const SlugTuning(
              renderPolicy: .autoRetained,
              colorRingSlots: 4,
            ),
          ),
        );
        addTearDown(() {
          engine!.dispose();
          eb!.dispose();
        });

        const entries = <(String, Color)>[
          ('Alpha — office', Color(0xFFDC2626)),
          ('Bravo — waffle', Color(0xFF2563EB)),
          ('Charlie — serif', Color(0xFF059669)),
          ('Delta — vector', Color(0xFFD97706)),
          ('Echo — Bezier', Color(0xFF7C3AED)),
          ('Foxtrot — Slug', Color(0xFF0891B2)),
        ];
        final keys = [for (var i = 0; i < 6; i++) Key('isolated_slug_$i')];

        Widget buildSixWidgets() {
          return Directionality(
            textDirection: TextDirection.ltr,
            child: ColoredBox(
              color: const Color(0xFFFAF6EE),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < entries.length; i++)
                    RepaintBoundary(
                      key: keys[i],
                      child: SizedBox(
                        width: 260,
                        height: 46,
                        child: SlugText(
                          entries[i].$1,
                          engine: engine,
                          tuning: SlugTuning.autoRetained,
                          style: SlugTextStyle(
                            font: eb,
                            fontSize: 28.0,
                            color: entries[i].$2,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        }

        await tester.pumpWidget(buildSixWidgets());
        expect(engine!.retainedSnapshotCount, equals(6));

        final frame1Snaps = <({Uint8List rgba, int width, int height})>[];
        for (final key in keys) {
          final snap = await _captureBoundaryRgba(tester, key);
          expect(_countInkPixels(snap.rgba), greaterThan(100));
          frame1Snaps.add(snap);
        }

        // Verify all 6 widgets rendered distinct images (zero ring aliasing).
        for (var i = 0; i < frame1Snaps.length; i++) {
          for (var j = i + 1; j < frame1Snaps.length; j++) {
            expect(
              _exactDiffRatio(frame1Snaps[i].rgba, frame1Snaps[j].rgba),
              greaterThan(0.005),
              reason: 'Widgets $i and $j must not alias the same color texture',
            );
          }
        }

        // Churn the engine's shared 4-slot color ring with 8 live renders.
        final churnLayout = SlugTextLayout.layout(
          text: 'CHURN RING',
          fontChain: SlugFontChain.single(eb!),
          fontSize: 32.0,
        );
        engine.ensureLayoutBaked(churnLayout);
        for (var k = 0; k < 8; k++) {
          final liveImg = engine.renderFrame(
            logicalSize: const Size(260, 46),
            devicePixelRatio: 1.0,
            deformer: const SlugDeformer.flat(),
            layout: churnLayout,
            inkColor: const Color(0xFF000000),
          );
          expect(liveImg, isNotNull);
          liveImg!.dispose();
        }

        // Repaint all 6 retained widgets: EVERY retained widget must stay
        // bit-for-bit identical to Frame 1 despite the 4-slot ring churn!
        await tester.pumpWidget(buildSixWidgets());
        for (var i = 0; i < keys.length; i++) {
          final afterChurn = await _captureBoundaryRgba(tester, keys[i]);
          expect(
            _exactDiffRatio(frame1Snaps[i].rgba, afterChurn.rgba),
            equals(0.0),
            reason:
                'Retained widget $i was corrupted after 4-slot color ring churn',
          );
        }

        // Unmount all 6 widgets -> every retained ui.Image handle must dispose.
        await tester.pumpWidget(const SizedBox.shrink());
        expect(engine.retainedSnapshotCount, equals(0));
      },
    );

    testWidgets(
      '6 simultaneous alwaysLiveVector widgets sharing one 4-slot SlugEngine '
      'in a single frame preserve distinct uniforms and outputs without '
      'HostBuffer or color-ring aliasing',
      (tester) async {
        tester.view.physicalSize = const Size(320, 360);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final ebBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('EBGaramond.ttf'),
        );
        final eb = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(ebBytes!),
        );
        final engine = await tester.runAsync(
          () => SlugEngine.create(
            tuning: const SlugTuning(
              renderPolicy: .alwaysLiveVector,
              colorRingSlots: 4,
            ),
          ),
        );
        addTearDown(() {
          engine!.dispose();
          eb!.dispose();
        });

        const configs = <(String, Color, SlugDebugOverlayMode)>[
          ('One ffi', Color(0xFFEF4444), .none),
          ('Two ffl', Color(0xFF3B82F6), .wireframe),
          ('Three A', Color(0xFF10B981), .bandHeatmap),
          ('Four B', Color(0xFFF59E0B), .overdraw),
          ('Five C', Color(0xFF8B5CF6), .none),
          ('Six D', Color(0xFF06B6D4), .wireframe),
        ];
        final keys = [for (var i = 0; i < 6; i++) Key('live_multi_$i')];

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: ColoredBox(
              color: const Color(0xFF0F172A),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < configs.length; i++)
                    RepaintBoundary(
                      key: keys[i],
                      child: SizedBox(
                        width: 220,
                        height: 52,
                        child: SlugText(
                          configs[i].$1,
                          engine: engine,
                          tuning: SlugTuning(
                            renderPolicy: .alwaysLiveVector,
                            debugOverlay: configs[i].$3,
                          ),
                          style: SlugTextStyle(
                            font: eb,
                            fontSize: 30.0,
                            color: configs[i].$2,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );

        final snaps = <Uint8List>[];
        for (final key in keys) {
          final cap = await _captureBoundaryRgba(tester, key);
          expect(_countInkPixels(cap.rgba), greaterThan(50));
          snaps.add(cap.rgba);
        }

        // Every single one of the 6 same-sized live widgets must be visually
        // distinct (proving neither HostBuffer uniforms nor color ring textures
        // aliased within the frame) while keeping colorRingTextureCount <= 4.
        for (var i = 0; i < snaps.length; i++) {
          for (var j = i + 1; j < snaps.length; j++) {
            expect(
              _exactDiffRatio(snaps[i], snaps[j]),
              greaterThan(0.005),
              reason: 'Live widgets $i and $j aliased in the same frame',
            );
          }
        }
        expect(engine!.colorRingTextureCount, lessThanOrEqualTo(4));
        expect(engine.retainedSnapshotCount, equals(0));
      },
    );

    testWidgets(
      'tapping 1st, 2nd, and 3rd third of "ffi" on SlugText reports '
      'ligatureComponentIndex 0, 1, 2 and exact UTF-16 caret offsets (both '
      'flat and planar3D inverse-homography)',
      (tester) async {
        tester.view.physicalSize = const Size(520, 260);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final ebBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('EBGaramond.ttf'),
        );
        final eb = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(ebBytes!),
        );
        final engine = await tester.runAsync(() => SlugEngine.create());
        addTearDown(() {
          engine!.dispose();
          eb!.dispose();
        });

        const sample = 'office';
        const fontSize = 56.0;
        final refLayout = SlugTextLayout.layout(
          text: sample,
          fontChain: SlugFontChain.single(eb!),
          fontSize: fontSize,
        );
        // Find the 'ffi' ligature cluster (utf16Start=1, utf16End=4, 3 components).
        final ffiCluster = refLayout.clusters.firstWhere(
          (c) => c.ligatureComponentCount == 3,
        );
        expect(ffiCluster.utf16Start, equals(1));
        expect(ffiCluster.utf16End, equals(4));

        final taps = <SlugHitTestResult>[];
        const flatKey = Key('flat_hit_test_slug');

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Align(
              alignment: Alignment.topLeft,
              child: SlugText(
                sample,
                key: flatKey,
                engine: engine,
                style: SlugTextStyle(font: eb, fontSize: fontSize),
                onTapDown: taps.add,
              ),
            ),
          ),
        );

        final widgetOrigin = tester.getTopLeft(find.byKey(flatKey));
        final midY =
            widgetOrigin.dy + 0.5 * (ffiCluster.minY + ffiCluster.maxY);
        final thirdW = ffiCluster.width / 3.0;

        // Tap inside the leading half of each of the 3 thirds of 'ffi' so
        // caret offsets land cleanly on 1 ('f'), 2 ('f'), 3 ('i').
        for (var comp = 0; comp < 3; comp++) {
          final tapX = widgetOrigin.dx + ffiCluster.minX + (comp + 0.25) * thirdW;
          await tester.tapAt(Offset(tapX, midY));
          await tester.pump();
          expect(taps.last.ligatureComponentIndex, equals(comp));
          expect(taps.last.caret.utf16Offset, equals(ffiCluster.utf16Start + comp));
          expect(taps.last.isInsideGlyphBounds, isTrue);
        }

        // Also tap the trailing half of the 3rd third -> caret offset 4 ('c').
        await tester.tapAt(
          Offset(widgetOrigin.dx + ffiCluster.minX + 2.80 * thirdW, midY),
        );
        await tester.pump();
        expect(taps.last.ligatureComponentIndex, equals(2));
        expect(taps.last.caret.utf16Offset, equals(4));

        // Verify planar3D inverse-homography hit-testing inside the 3 thirds of 'ffi'.
        const surfaceSize = Size(480, 180);
        const contentOffset = Offset(64, 42);
        final tiltMatrix = Matrix4.identity()
          ..translateByDouble(240.0, 90.0, 0.0, 1.0)
          ..setEntry(3, 2, 0.0011)
          ..rotateY(0.32)
          ..rotateX(-0.12)
          ..translateByDouble(-240.0, -90.0, 0.0, 1.0);
        final planarDeformer = SlugDeformer.planar3D(transform: tiltMatrix);

        final planarTaps = <SlugHitTestResult>[];
        const planarKey = Key('planar3d_hit_test_slug');

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: surfaceSize.width,
                height: surfaceSize.height,
                child: SlugText(
                  sample,
                  key: planarKey,
                  engine: engine,
                  deformer: planarDeformer,
                  contentOffset: contentOffset,
                  style: SlugTextStyle(font: eb, fontSize: fontSize),
                  onTapDown: planarTaps.add,
                ),
              ),
            ),
          ),
        );

        final planarOrigin = tester.getTopLeft(find.byKey(planarKey));
        final layoutMidY = 0.5 * (ffiCluster.minY + ffiCluster.maxY);

        for (var comp = 0; comp < 3; comp++) {
          final localLayoutPt = Offset(
            ffiCluster.minX + (comp + 0.25) * thirdW,
            layoutMidY,
          );
          final projected = SlugSurfaceHitMapper.projectToWidget(
            localPos: localLayoutPt + contentOffset,
            logicalSize: surfaceSize,
            deformer: planarDeformer,
          );
          await tester.tapAt(planarOrigin + projected);
          await tester.pump();
          expect(planarTaps.last.ligatureComponentIndex, equals(comp));
          expect(
            planarTaps.last.caret.utf16Offset,
            equals(ffiCluster.utf16Start + comp),
          );
        }
      },
    );
  });
}
