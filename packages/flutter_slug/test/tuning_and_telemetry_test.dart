import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_test/flutter_test.dart';

SlugFrameSample _sample(
  int index, {
  required double cpuMs,
  required double gpuMs,
  double meshMs = 0.0,
}) {
  return SlugFrameSample(
    frameIndex: index,
    timestamp: Duration(milliseconds: index * 16),
    cpuEncodeMs: cpuMs,
    gpuTimeMs: gpuMs,
    meshBuildMs: meshMs,
    glyphCount: 2400,
    triangleCount: 4800,
    drawCallCount: 2,
    framebufferWidth: 1920,
    framebufferHeight: 1080,
    renderPath: .liveVector,
    backend: .flutterGpuImpeller,
  );
}

void main() {
  group('SlugTuning', () {
    test('exposes strongly-typed presets and copyWith', () {
      expect(
        SlugTuning.autoRetained.renderPolicy,
        equals(SlugRenderPolicy.autoRetained),
      );
      expect(
        SlugTuning.alwaysLiveVector.renderPolicy,
        equals(SlugRenderPolicy.alwaysLiveVector),
      );
      expect(
        SlugTuning.aggressiveCache.renderPolicy,
        equals(SlugRenderPolicy.aggressiveCache),
      );
      expect(SlugTuning.autoRetained.bandCount, equals(16));
      expect(SlugTuning.autoRetained.colorRingSlots, equals(4));
      expect(
        SlugTuning.autoRetained.debugOverlay,
        equals(SlugDebugOverlayMode.none),
      );

      final debug = SlugTuning.autoRetained.copyWith(
        debugOverlay: .bandHeatmap,
        opticalStemBoost: false,
      );
      expect(debug.debugOverlay, equals(SlugDebugOverlayMode.bandHeatmap));
      expect(debug.opticalStemBoost, isFalse);
      expect(debug.bandCount, equals(16));
    });
  });

  group('SlugTelemetryController', () {
    test('ignores samples when capture is inactive and rolls ring cleanly', () {
      final controller = SlugTelemetryController(capacity: 3);
      addTearDown(controller.dispose);

      expect(controller.isCapturing, isFalse);
      expect(controller.latest, isNull);
      expect(controller.summarize(), equals(SlugTelemetrySummary.empty));

      controller.recordSample(_sample(0, cpuMs: 0.1, gpuMs: 0.5));
      expect(controller.sampleCount, equals(0));

      controller.startCapture();
      controller.recordSample(
        _sample(1, cpuMs: 0.10, gpuMs: 0.40, meshMs: 1.0),
      );
      controller.recordSample(
        _sample(2, cpuMs: 0.20, gpuMs: 0.80, meshMs: 0.0),
      );
      controller.recordSample(
        _sample(3, cpuMs: 0.30, gpuMs: 1.20, meshMs: 0.5),
      );
      controller.recordSample(
        _sample(4, cpuMs: 0.40, gpuMs: 1.60, meshMs: 0.0),
      );

      // Ring capacity 3 retains frames 2, 3, 4 in chronological order.
      expect(controller.sampleCount, equals(3));
      expect(controller.latest?.frameIndex, equals(4));
      final snap = controller.snapshot();
      expect([for (final s in snap) s.frameIndex], equals([2, 3, 4]));

      final summary = controller.summarize();
      expect(summary.sampleCount, equals(3));
      expect(summary.cpuEncode.p50Ms, closeTo(0.30, 1e-9));
      expect(summary.cpuEncode.p99Ms, closeTo(0.40, 1e-9));
      expect(summary.gpuTime.p50Ms, closeTo(1.20, 1e-9));
      expect(summary.meshBuild.p95Ms, closeTo(0.50, 1e-9));

      controller.reset();
      expect(controller.sampleCount, equals(0));
      expect(controller.latest, isNull);
    });

    test('throws StateError when accessed after dispose', () {
      final controller = SlugTelemetryController(capacity: 4);
      controller.dispose();
      expect(() => controller.startCapture(), throwsStateError);
      expect(() => controller.snapshot(), throwsStateError);
    });
  });

  group('SlugTimelineSpans & Step 1 stubs', () {
    test('traceSync returns wrapped callback value', () {
      final result = SlugTimelineSpans.traceSync(
        SlugTimelineSpans.renderFrame,
        () => 42,
      );
      expect(result, equals(42));
    });

    test('SlugEngine.create throws UnimplementedError("Step 1")', () {
      expect(
        () => SlugEngine.create(),
        throwsA(
          isA<UnimplementedError>().having(
            (e) => e.message,
            'message',
            'Step 1',
          ),
        ),
      );
    });
  });
}
