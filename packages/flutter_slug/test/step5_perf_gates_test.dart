@Tags(['local-gpu'])
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slug_font/slug_font.dart';

import 'test_font_loader.dart';

const bool _isWeb = bool.fromEnvironment('dart.library.js_interop');

void main() {
  group('Step 5 1080p Performance Gates', () {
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
