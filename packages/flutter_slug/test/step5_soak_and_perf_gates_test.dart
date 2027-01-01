import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slug_font/slug_font.dart';

import 'test_font_loader.dart';

const bool _isWeb = bool.fromEnvironment('dart.library.js_interop');

void main() {
  group('Step 5 Memory Soak & Performance Gates', () {
    testWidgets(
      '500-frame multi-mode soak across all 5 deformers, cascade motion, '
      'all 5 vendored fonts, resizes, and autoRetained mount/unmount cycles '
      'holds strict GPU resource bounds with zero retained leaks',
      (tester) async {
        tester.view.physicalSize = const Size(800, 480);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const fontFiles = [
          'EBGaramond.ttf',
          'FiraCode-VariableFont_wght.ttf',
          'TwemojiMozilla-COLRv0-subset.ttf',
          'NotoColorEmoji-COLRv1-subset.ttf',
          'NotoColorEmoji-CBDT-subset.ttf',
        ];
        final rawBytes = <Uint8List>[];
        for (final name in fontFiles) {
          final bytes = await tester.runAsync(
            () => loadSlugTestFontBytes(name),
          );
          expect(bytes, isNotNull);
          rawBytes.add(bytes!);
        }

        final eb = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(rawBytes[0]),
        );
        final firaRegular = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(
            rawBytes[1],
            variations: const [SlugFontVariation.weight(400)],
          ),
        );
        final firaBold = firaRegular!.withVariations(const [
          SlugFontVariation.weight(700),
        ]);
        final twV0 = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(rawBytes[2]),
        );
        final notoV1 = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(rawBytes[3]),
        );
        final notoCbdt = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(rawBytes[4]),
        );

        const tuning = SlugTuning(
          renderPolicy: .autoRetained,
          bandCount: 16,
          colorRingSlots: 4,
          maxCachedMeshes: 24,
        );
        final engine = await tester.runAsync(
          () => SlugEngine.create(tuning: tuning),
        );
        final telemetry = SlugTelemetryController(capacity: 1024)
          ..startCapture();

        addTearDown(() {
          telemetry.dispose();
          engine!.dispose();
          eb!.dispose();
          firaBold.dispose();
          firaRegular.dispose();
          twV0!.dispose();
          notoV1!.dispose();
          notoCbdt!.dispose();
        });

        final chains = <SlugFontChain>[
          SlugFontChain(primary: eb!, fallbacks: [notoV1!]),
          SlugFontChain(primary: firaRegular, fallbacks: [twV0!]),
          SlugFontChain(primary: firaBold, fallbacks: [notoCbdt!]),
          SlugFontChain(primary: eb, fallbacks: [notoV1, twV0, notoCbdt]),
          SlugFontChain(
            primary: firaRegular,
            fallbacks: [notoV1, twV0, notoCbdt],
          ),
        ];

        const samples = [
          'Samuel Spade’s office smelled of coffee & waffles ffi ffl 🔥',
          'if (a !== b) => ok; encode <= 0.25ms -> 🚀 ♠️ ❤️',
          'CBDT strike 🔥🚀😀 + COLRv1 🎫🌈🎨 + serif filigree',
          'Chapter II ✨ — Hardware Stencil & Anisotropic Jacobians',
          '0123456789 != === >= <= -> => office waffle 🔥🚀✨🎫❤️',
        ];

        // Pre-prepare 30 distinct layouts (exceeding maxCachedMeshes = 24) to
        // continuously exercise LRU eviction & incremental ensureLayoutBaked.
        final layouts = <SlugParagraphLayout>[
          for (var i = 0; i < 30; i++)
            SlugTextLayout.layout(
              text: '${samples[i % samples.length]} [#$i]',
              fontChain: chains[i % chains.length],
              fontSize: 22.0 + (i % 4) * 3.0,
              maxWidth: 460.0,
              lineHeight: 1.38,
            ),
        ];

        const resizeSchedule = <(Size, double)>[
          (Size(640, 360), 1.0),
          (Size(480, 300), 1.5),
          (Size(720, 405), 1.0),
          (Size(360, 240), 2.0),
          (Size(560, 320), 1.0),
        ];

        const totalFrames = 500;
        for (var frame = 0; frame < totalFrames; frame++) {
          final layoutIndex = (frame ~/ 16) % layouts.length;
          final layout = layouts[layoutIndex];
          // Incrementally bake newly encountered fonts/glyphs throughout the soak.
          engine!.ensureLayoutBaked(layout);

          final (logicalSize, dpr) =
              resizeSchedule[(frame ~/ 100) % resizeSchedule.length];
          final phase = (frame % 50) / 50.0;
          final mode = frame % 5;

          final SlugDeformer deformer = switch (mode) {
            0 => const SlugDeformer.flat(),
            1 => SlugDeformer.planar3D(
              transform: Matrix4.identity()
                ..translateByDouble(
                  logicalSize.width * 0.5,
                  logicalSize.height * 0.5,
                  0.0,
                  1.0,
                )
                ..setEntry(3, 2, 0.0012)
                ..rotateY(0.35 * math.sin(phase * math.pi * 2.0))
                ..rotateX(-0.14 * math.cos(phase * math.pi * 2.0))
                ..translateByDouble(
                  -logicalSize.width * 0.5,
                  -logicalSize.height * 0.5,
                  0.0,
                  1.0,
                ),
              specularIntensity: 0.25,
            ),
            2 => SlugDeformer.pageTurn(
              progress: 0.1 + 0.8 * phase,
              radius: 42.0,
              tiltDegrees: 12.0,
            ),
            3 => const SlugDeformer.curvedPanel(
              radius: 340.0,
              arcRadians: 0.85,
              verticalCurvature: 0.15,
            ),
            _ => SlugDeformer.wave(
              amplitude: 12.0,
              wavelength: 220.0,
              phase: phase * math.pi * 2.0,
              angleRadians: 0.12,
            ),
          };

          final motion = mode >= 2
              ? SlugGlyphMotionModifier.cascade(
                  progress: 0.25 + 0.75 * phase,
                  stagger: 0.02,
                  entryOffset: const Offset(0, 14),
                  startScale: 0.82,
                )
              : const SlugGlyphMotionModifier.none();

          final sheetRect = Rect.fromLTWH(
            24,
            20,
            logicalSize.width - 48,
            logicalSize.height - 40,
          );

          final ui.Image? img;
          if (mode == 2) {
            // Exercise multi-layer front-to-back hardware stencil pass.
            img = engine.renderLayers(
              logicalSize: logicalSize,
              devicePixelRatio: dpr,
              backgroundColor: const Color(0xFF1A1714),
              tuning: tuning,
              telemetry: telemetry,
              layers: [
                SlugLayer(
                  deformer: const SlugDeformer.flat(),
                  layout: layouts[(layoutIndex + 1) % layouts.length],
                  inkColor: const Color(0xFF1E1A16),
                  contentOffset: const Offset(48, 42),
                  sheetColor: const Color(0xFFFAF6EE),
                  sheetRect: sheetRect,
                  meshCacheKey: 'soak_bg_$layoutIndex',
                ),
                SlugLayer(
                  deformer: deformer,
                  layout: layout,
                  inkColor: const Color(0xFF1E1A16),
                  contentOffset: const Offset(48, 42),
                  sheetColor: const Color(0xFFFAF6EE),
                  backSheetColor: const Color(0xFFF1E8DA),
                  sheetRect: sheetRect,
                  motion: motion,
                  meshCacheKey: 'soak_fg_$layoutIndex',
                ),
              ],
            );
          } else {
            img = engine.renderFrame(
              logicalSize: logicalSize,
              devicePixelRatio: dpr,
              deformer: deformer,
              layout: layout,
              contentOffset: const Offset(32, 28),
              motion: motion,
              meshCacheKey: 'soak_single_${layoutIndex}_$mode',
              tuning: tuning,
              telemetry: telemetry,
            );
          }

          expect(img, isNotNull);
          img!.dispose();

          // Assert hard GPU resource invariants every single frame.
          expect(
            engine.colorRingTextureCount,
            lessThanOrEqualTo(tuning.colorRingSlots),
            reason: 'Color ring exceeded ${tuning.colorRingSlots} on frame $frame',
          );
          expect(
            engine.stencilTextureCount,
            lessThanOrEqualTo(1),
            reason: 'Stencil texture count exceeded 1 on frame $frame',
          );
          expect(
            engine.cachedMeshCount,
            lessThanOrEqualTo(tuning.maxCachedMeshes),
            reason:
                'Cached mesh count exceeded ${tuning.maxCachedMeshes} on frame $frame',
          );
        }

        // Exercise 6 autoRetained widget mount -> promote -> unmount cycles
        // combining SlugText and SlugScene sharing the same SlugEngine.
        for (var cycle = 0; cycle < 6; cycle++) {
          final cycleChain = chains[cycle % chains.length];
          final sceneLayout = layouts[cycle % layouts.length];

          Widget buildCycleTree() {
            return Directionality(
              textDirection: TextDirection.ltr,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 360,
                    height: 64,
                    child: SlugText(
                      'Retained cycle $cycle — office 🔥🚀',
                      engine: engine,
                      tuning: tuning,
                      telemetry: telemetry,
                      style: SlugTextStyle(
                        fontChain: cycleChain,
                        fontSize: 26.0,
                        color: const Color(0xFFF8FAFC),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 360,
                    height: 120,
                    child: SlugScene(
                      engine: engine,
                      tuning: tuning,
                      telemetry: telemetry,
                      backgroundColor: const Color(0xFF0F172A),
                      layers: [
                        SlugLayer(
                          deformer: const SlugDeformer.flat(),
                          layout: sceneLayout,
                          inkColor: const Color(0xFFE2E8F0),
                          contentOffset: const Offset(16, 16),
                          sheetColor: const Color(0xFF1E293B),
                          sheetRect: const Rect.fromLTWH(8, 8, 344, 104),
                          meshCacheKey: 'soak_scene_cycle_$cycle',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }

          // Frame 1: liveVector -> stores 2 isolated retained snapshots.
          await tester.pumpWidget(buildCycleTree());
          expect(engine!.retainedSnapshotCount, equals(2));
          expect(
            engine.colorRingTextureCount,
            lessThanOrEqualTo(tuning.colorRingSlots),
          );
          expect(engine.stencilTextureCount, lessThanOrEqualTo(1));
          expect(
            engine.cachedMeshCount,
            lessThanOrEqualTo(tuning.maxCachedMeshes),
          );

          // Frame 2: retainedCache hit (0 GPU draws).
          await tester.pumpWidget(buildCycleTree());
          expect(
            telemetry.latest!.renderPath,
            equals(SlugRenderPath.retainedCache),
          );
          expect(telemetry.latest!.drawCallCount, equals(0));

          // Unmount widgets -> every retained handle MUST release immediately.
          await tester.pumpWidget(const SizedBox.shrink());
          expect(engine.retainedSnapshotCount, equals(0));
        }

        // Final teardown invariants.
        expect(engine!.colorRingTextureCount, lessThanOrEqualTo(4));
        expect(engine.stencilTextureCount, lessThanOrEqualTo(1));
        expect(engine.cachedMeshCount, lessThanOrEqualTo(24));
        expect(engine.retainedSnapshotCount, equals(0));

        final soakSummary = telemetry.summarize();
        debugPrint(
          '[Step 5 500-Frame Soak (${engine.backend.name})] '
          'samples=${soakSummary.sampleCount} '
          'cpuEncode=${soakSummary.cpuEncode} '
          'gpuTime=${soakSummary.gpuTime} '
          'meshBuild=${soakSummary.meshBuild} '
          'ring=${engine.colorRingTextureCount} '
          'stencil=${engine.stencilTextureCount} '
          'meshes=${engine.cachedMeshCount} '
          'retained=${engine.retainedSnapshotCount}',
        );
      },
    );

    testWidgets(
      'steady-state 1080p performance gate records exact p50/p95/p99 latencies '
      'with zero steady-state mesh rebuilds and bounded CPU encode latency',
      (tester) async {
        final ebBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('EBGaramond.ttf'),
        );
        final notoV1Bytes = await tester.runAsync(
          () => loadSlugTestFontBytes('NotoColorEmoji-COLRv1-subset.ttf'),
        );
        final eb = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(ebBytes!),
        );
        final notoV1 = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(notoV1Bytes!),
        );
        final engine = await tester.runAsync(
          () => SlugEngine.create(tuning: SlugTuning.alwaysLiveVector),
        );
        final telemetry = SlugTelemetryController(capacity: 512);

        addTearDown(() {
          telemetry.dispose();
          engine!.dispose();
          eb!.dispose();
          notoV1!.dispose();
        });

        final chain = SlugFontChain(primary: eb!, fallbacks: [notoV1!]);
        // Realistic dense 1080p book page (~460 glyphs + inline COLRv1 emojis).
        const pageProse =
            'CHAPTER I ✨ SPADE & ARCHER\n'
            'Samuel Spade’s jaw was long and bony, his chin a jutting v under '
            'the more flexible v of his mouth. His nostrils curved back to make '
            'another, smaller, v. His yellow-grey eyes were horizontal. He said '
            'to Effie Perine: “Yes, sweetheart?” She finished shutting the '
            'office door behind her, leaned against the frosted panel, and '
            'whispered softly about the difficult affair and warm waffle aroma '
            'drifting up from the corner bakery. 🔥🚀🎫\n'
            'Across the polished mahogany desk, fine filigree glyphs curved '
            'without a hint of jaggedness as every ffi and ffl ligature evaluated '
            'live from quadratic Bezier curves at 1080p native resolution.';

        final pageLayout = SlugTextLayout.layout(
          text: pageProse,
          fontChain: chain,
          fontSize: 28.0,
          maxWidth: 1480.0,
          lineHeight: 1.42,
        );
        engine!.ensureLayoutBaked(pageLayout);

        const size1080p = Size(1920, 1080);

        // Warm up GPU pipelines, 4-slot color ring, stencil buffer, and mesh cache.
        for (var i = 0; i < 8; i++) {
          final img = engine.renderFrame(
            logicalSize: size1080p,
            devicePixelRatio: 1.0,
            deformer: const SlugDeformer.flat(),
            layout: pageLayout,
            contentOffset: const Offset(220, 140),
            meshCacheKey: 'perf_1080p_flat',
          );
          expect(img, isNotNull);
          img!.dispose();
        }

        // Benchmark 1: 120 steady-state 1080p flat live-vector frames.
        telemetry
          ..reset()
          ..startCapture();
        for (var i = 0; i < 120; i++) {
          final img = engine.renderFrame(
            logicalSize: size1080p,
            devicePixelRatio: 1.0,
            deformer: const SlugDeformer.flat(),
            layout: pageLayout,
            contentOffset: const Offset(220, 140),
            meshCacheKey: 'perf_1080p_flat',
            telemetry: telemetry,
          );
          expect(img, isNotNull);
          img!.dispose();
        }
        final flatSummary = telemetry.summarize();
        final flatLatest = telemetry.latest!;

        // Benchmark 2: 120 steady-state 1080p curvedPanel + animated cascade frames.
        for (var i = 0; i < 4; i++) {
          final img = engine.renderFrame(
            logicalSize: size1080p,
            devicePixelRatio: 1.0,
            deformer: const SlugDeformer.curvedPanel(
              radius: 520.0,
              arcRadians: 0.90,
              verticalCurvature: 0.14,
            ),
            layout: pageLayout,
            contentOffset: const Offset(220, 140),
            motion: const SlugGlyphMotionModifier.cascade(progress: 0.5),
            meshCacheKey: 'perf_1080p_curved',
          );
          img?.dispose();
        }
        telemetry
          ..reset()
          ..startCapture();
        for (var i = 0; i < 120; i++) {
          final img = engine.renderFrame(
            logicalSize: size1080p,
            devicePixelRatio: 1.0,
            deformer: const SlugDeformer.curvedPanel(
              radius: 520.0,
              arcRadians: 0.90,
              verticalCurvature: 0.14,
            ),
            layout: pageLayout,
            contentOffset: const Offset(220, 140),
            motion: SlugGlyphMotionModifier.cascade(
              progress: (i % 100) / 100.0,
              stagger: 0.02,
            ),
            meshCacheKey: 'perf_1080p_curved',
            telemetry: telemetry,
          );
          expect(img, isNotNull);
          img!.dispose();
        }
        final curvedSummary = telemetry.summarize();
        final curvedLatest = telemetry.latest!;

        debugPrint(
          '[Step 5 1080p Flat Gate (${engine.backend.name})] '
          'glyphs=${flatLatest.glyphCount} tris=${flatLatest.triangleCount} '
          'draws=${flatLatest.drawCallCount} '
          'cpuEncode=${flatSummary.cpuEncode} '
          'gpuTime=${flatSummary.gpuTime} '
          'meshBuild=${flatSummary.meshBuild}',
        );
        debugPrint(
          '[Step 5 1080p Curved+Cascade Gate (${engine.backend.name})] '
          'glyphs=${curvedLatest.glyphCount} tris=${curvedLatest.triangleCount} '
          'draws=${curvedLatest.drawCallCount} '
          'cpuEncode=${curvedSummary.cpuEncode} '
          'gpuTime=${curvedSummary.gpuTime} '
          'meshBuild=${curvedSummary.meshBuild}',
        );

        // Zero mesh rebuilds during steady-state frames (including animated motion).
        expect(flatSummary.meshBuild.p99Ms, equals(0.0));
        expect(curvedSummary.meshBuild.p99Ms, equals(0.0));

        // Hardware target is cpuEncode.p50Ms <= 0.50ms; enforce CI-safe ceilings
        // so Mesa Lavapipe software Vulkan and headless Chrome Wasm do not flake
        // while exact hardware percentiles are printed above and logged in STATUS.md.
        const ciSafeCpuP50CeilingMs = _isWeb ? 25.0 : 5.0;
        expect(
          flatSummary.cpuEncode.p50Ms,
          lessThanOrEqualTo(ciSafeCpuP50CeilingMs),
        );
        expect(
          curvedSummary.cpuEncode.p50Ms,
          lessThanOrEqualTo(ciSafeCpuP50CeilingMs),
        );

        expect(engine.colorRingTextureCount, lessThanOrEqualTo(4));
        expect(engine.stencilTextureCount, lessThanOrEqualTo(1));
        expect(engine.cachedMeshCount, lessThanOrEqualTo(24));
        expect(engine.retainedSnapshotCount, equals(0));
      },
    );
  });
}
