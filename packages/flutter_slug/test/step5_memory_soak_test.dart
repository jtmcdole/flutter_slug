@Tags(['local-gpu'])
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slug_font/slug_font.dart';

import 'test_font_loader.dart';

void main() {
  group('Step 5 Memory Soak Gate', () {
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
            reason:
                'Color ring exceeded ${tuning.colorRingSlots} on frame $frame',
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
  });
}
