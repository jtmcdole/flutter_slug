import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:slug_font/slug_font.dart';
import 'package:vector_math/vector_math_64.dart' show Matrix4;

import 'studio_assets.dart';

/// Aggregated results from a multi-deformer `gallery_bench` GPU benchmark sweep.
final class GalleryBenchmarkReport {
  /// Creates an immutable benchmark summary.
  const GalleryBenchmarkReport({
    required this.totalFrames,
    required this.elapsedMs,
    required this.effectiveFps,
    required this.summary,
    required this.avgDrawCallCount,
    required this.lastDrawCallCount,
    required this.lastTriangleCount,
    required this.colorRingTextureCount,
    required this.retainedSnapshotCount,
    required this.cachedMeshCount,
    required this.stencilTextureCount,
    required this.backend,
    required this.framebufferWidth,
    required this.framebufferHeight,
  });

  /// Number of GPU frames swept.
  final int totalFrames;

  /// Total wall-clock duration of the sweep in milliseconds.
  final double elapsedMs;

  /// Achieved frames per second during the sweep.
  final double effectiveFps;

  /// Percentile telemetry summary (`cpuEncode`, `gpuTime`, `meshBuild`).
  final SlugTelemetrySummary summary;

  /// Mean draw calls recorded per frame across the sweep.
  final double avgDrawCallCount;

  /// Draw calls recorded on the final swept frame.
  final int lastDrawCallCount;

  /// Triangles submitted on the final swept frame.
  final int lastTriangleCount;

  /// Active native color ring textures (`<= 4`) or WebGL2 canvas (`1`).
  final int colorRingTextureCount;

  /// Active ring-isolated retained surface snapshots held by widgets.
  final int retainedSnapshotCount;

  /// Resident cached GPU meshes (`<= tuning.maxCachedMeshes`).
  final int cachedMeshCount;

  /// Active hardware depth-stencil buffers (`<= 1`).
  final int stencilTextureCount;

  /// GPU backend that executed the sweep.
  final SlugGpuBackend backend;

  /// Physical framebuffer width in pixels used during the sweep.
  final int framebufferWidth;

  /// Physical framebuffer height in pixels used during the sweep.
  final int framebufferHeight;
}

/// Live progress snapshot emitted while a benchmark sweep is executing.
final class BenchmarkSweepProgress {
  /// Creates a sweep progress payload.
  const BenchmarkSweepProgress({
    required this.completedFrames,
    required this.totalFrames,
    required this.phaseLabel,
  });

  /// Completed frame count (`0..totalFrames`).
  final int completedFrames;

  /// Total frames scheduled for this sweep.
  final int totalFrames;

  /// Active deformer phase name.
  final String phaseLabel;

  /// Completion fraction in `0.0..1.0`.
  double get fraction =>
      totalFrames > 0 ? (completedFrames / totalFrames).clamp(0.0, 1.0) : 0.0;
}

/// Drives an automated multi-deformer GPU benchmark sweep (default 600 frames)
/// through [SlugEngine] and [SlugTelemetryController] with Perfetto
/// `SlugTimelineSpans` traces.
final class GalleryBenchmarkRunner {
  /// Creates a benchmark runner bound to a shared [engine], [fonts], and
  /// [telemetry] controller.
  GalleryBenchmarkRunner({
    required this.engine,
    required this.fonts,
    required this.telemetry,
    required this.tuningProvider,
    required this.onProgress,
    required this.onComplete,
    this.totalFrames = 600,
    this.logicalSize = const ui.Size(960, 540),
    this.devicePixelRatio = 1.0,
  });

  /// Shared GPU engine benchmarked by this sweep.
  final SlugEngine engine;

  /// Loaded showcase font bundle.
  final StudioFontBundle fonts;

  /// Telemetry controller receiving every frame sample.
  final SlugTelemetryController telemetry;

  /// Callback returning the active [SlugTuning].
  final SlugTuning Function() tuningProvider;

  /// Invoked periodically with updated [BenchmarkSweepProgress].
  final void Function(BenchmarkSweepProgress progress) onProgress;

  /// Invoked when the sweep completes with a [GalleryBenchmarkReport].
  final void Function(GalleryBenchmarkReport report) onComplete;

  /// Total frames to render in this sweep (default `600`).
  final int totalFrames;

  /// Logical viewport size rendered per sweep frame.
  final ui.Size logicalSize;

  /// Device pixel ratio used for physical framebuffer sizing.
  final double devicePixelRatio;

  Ticker? _ticker;
  bool _running = false;
  int _frameIndex = 0;
  int _drawCallSum = 0;
  final Stopwatch _wallClock = Stopwatch();

  late final SlugParagraphLayout _bookFront;
  late final SlugParagraphLayout _bookVerso;
  late final SlugParagraphLayout _bookBack;
  late final SlugParagraphLayout _hudLayout;
  late final SlugParagraphLayout _waveLayout;
  bool _layoutsPrepared = false;

  /// Whether a sweep is currently running.
  bool get isRunning => _running;

  void _prepareLayouts() {
    if (_layoutsPrepared) return;
    _layoutsPrepared = true;
    final page0 = MalteseFalconCorpus.pages[0];
    final page1 = MalteseFalconCorpus.pages[1];
    _bookFront = SlugTextLayout.layout(
      text: page0.frontText,
      fontChain: fonts.serifEmojiChain,
      fontSize: 20.0,
      maxWidth: 440.0,
      lineHeight: 1.38,
    );
    _bookVerso = SlugTextLayout.layout(
      text: page0.versoText,
      fontChain: fonts.serifEmojiChain,
      fontSize: 19.0,
      maxWidth: 440.0,
      lineHeight: 1.40,
    );
    _bookBack = SlugTextLayout.layout(
      text: page1.frontText,
      fontChain: fonts.serifEmojiChain,
      fontSize: 20.0,
      maxWidth: 440.0,
      lineHeight: 1.38,
    );
    _hudLayout = SlugTextLayout.layout(
      text:
          'XR TELEMETRY HUD // SLUG GPU 🚀\n'
          'encode  <= 0.25ms   frame !== drop\n'
          'arc     == 1.05rad  R => 340px 🔥\n'
          'status  -> NOMINAL  pass 🎫 120Hz',
      fontChain: fonts.codeEmojiChain,
      fontSize: 26.0,
      maxWidth: 680.0,
      lineHeight: 1.48,
    );
    _waveLayout = SlugTextLayout.layout(
      text:
          'Flutter Slug Wave Ribbon 🔥🚀\n'
          'Analytic Jacobians — office waffle ffi\n'
          'a !== b => c · LOD1 4x2 Bezier Grid',
      fontChain: fonts.serifEmojiChain,
      fontSize: 30.0,
      maxWidth: 700.0,
      lineHeight: 1.42,
    );

    engine.ensureLayoutBaked(_bookFront);
    engine.ensureLayoutBaked(_bookVerso);
    engine.ensureLayoutBaked(_bookBack);
    engine.ensureLayoutBaked(_hudLayout);
    engine.ensureLayoutBaked(_waveLayout);
  }

  /// Starts the automated sweep, running up to [framesPerTick] frames per
  /// vsync tick so 600 frames finish responsively while preserving real GPU
  /// submissions and Perfetto spans.
  void start(TickerProvider vsync, {int framesPerTick = 4}) {
    if (_running || engine.isDisposed) return;
    _prepareLayouts();

    final baseTuning = tuningProvider();
    // Warm up every sweep phase once before recording steady-state latencies.
    _renderSweepStep(0, baseTuning, recordTelemetry: false);
    _renderSweepStep(totalFrames ~/ 4, baseTuning, recordTelemetry: false);
    _renderSweepStep(totalFrames ~/ 2, baseTuning, recordTelemetry: false);
    _renderSweepStep(
      (totalFrames * 3) ~/ 4,
      baseTuning,
      recordTelemetry: false,
    );

    telemetry
      ..reset()
      ..startCapture();

    _running = true;
    _frameIndex = 0;
    _drawCallSum = 0;
    _wallClock
      ..reset()
      ..start();

    final batch = math.max(1, framesPerTick);
    _ticker = vsync.createTicker((_) {
      if (!_running || engine.isDisposed) {
        cancel();
        return;
      }
      final activeTuning = tuningProvider();
      var phaseLabel = 'Cylinder Page Turn';
      for (var i = 0; i < batch && _frameIndex < totalFrames; i++) {
        phaseLabel = _renderSweepStep(
          _frameIndex,
          activeTuning,
          recordTelemetry: true,
        );
        _drawCallSum += telemetry.latest?.drawCallCount ?? 0;
        _frameIndex++;
      }

      onProgress(
        BenchmarkSweepProgress(
          completedFrames: _frameIndex,
          totalFrames: totalFrames,
          phaseLabel: phaseLabel,
        ),
      );

      if (_frameIndex >= totalFrames) {
        _finish();
      }
    })..start();
  }

  /// Cancels an active sweep without emitting a final report.
  void cancel() {
    if (!_running) return;
    _running = false;
    _ticker?.stop();
    _ticker?.dispose();
    _ticker = null;
    _wallClock.stop();
  }

  /// Releases ticker resources.
  void dispose() {
    cancel();
  }

  String _renderSweepStep(
    int step,
    SlugTuning activeTuning, {
    required bool recordTelemetry,
  }) {
    final quarter = math.max(1, totalFrames ~/ 4);
    final phase = (step ~/ quarter).clamp(0, 3);
    final localT = ((step - phase * quarter) / quarter).clamp(0.0, 1.0);
    final smoothT = 0.5 - 0.5 * math.cos(math.pi * localT);
    final liveTuning = activeTuning.copyWith(renderPolicy: .alwaysLiveVector);
    final activeTelemetry = recordTelemetry ? telemetry : null;

    late final String label;
    ui.Image? frame;
    switch (phase) {
      case 0:
        label = '1/4 · Cylinder Page Turn (LOD1 4x1 + Stencil)';
        final pageRect = ui.Rect.fromLTWH(
          logicalSize.width * 0.14,
          logicalSize.height * 0.08,
          logicalSize.width * 0.72,
          logicalSize.height * 0.84,
        );
        final textOffset = ui.Offset(pageRect.left + 40, pageRect.top + 32);
        frame = engine.renderLayers(
          logicalSize: logicalSize,
          devicePixelRatio: devicePixelRatio,
          backgroundColor: const ui.Color(0xFF1A1714),
          tuning: liveTuning,
          telemetry: activeTelemetry,
          layers: [
            SlugLayer(
              deformer: const SlugDeformer.flat(),
              layout: _bookBack,
              inkColor: const ui.Color(0xFF1E1A16),
              contentOffset: textOffset,
              sheetColor: const ui.Color(0xFFFAF6EE),
              sheetRect: pageRect,
              sheetBorderWidth: 1.5,
              meshCacheKey: 'bench_book_back',
            ),
            SlugLayer(
              deformer: SlugDeformer.pageTurn(
                progress: 0.08 + 0.84 * smoothT,
                radius: 48.0,
                tiltDegrees: 14.0 * math.sin(2.0 * math.pi * localT),
              ),
              layout: _bookFront,
              versoLayout: _bookVerso,
              inkColor: const ui.Color(0xFF1E1A16),
              versoInkColor: const ui.Color(0xFF2B241E),
              contentOffset: textOffset,
              sheetColor: const ui.Color(0xFFFAF6EE),
              backSheetColor: const ui.Color(0xFFF2EAE0),
              sheetRect: pageRect,
              sheetBorderWidth: 1.5,
              meshCacheKey: 'bench_book_front',
              versoMeshCacheKey: 'bench_book_verso',
            ),
          ],
        );
      case 1:
        label = '2/4 · Planar3D Perspective Card (LOD0 1x1)';
        final cx = logicalSize.width * 0.5;
        final cy = logicalSize.height * 0.5;
        final tilt = Matrix4.identity()
          ..translateByDouble(cx, cy, 0.0, 1.0)
          ..setEntry(3, 2, 0.0012)
          ..rotateY(0.42 * math.sin(2.0 * math.pi * localT))
          ..rotateX(-0.18 * math.cos(2.0 * math.pi * localT))
          ..translateByDouble(-cx, -cy, 0.0, 1.0);
        frame = engine.renderLayers(
          logicalSize: logicalSize,
          devicePixelRatio: devicePixelRatio,
          backgroundColor: const ui.Color(0xFF0F172A),
          tuning: liveTuning,
          telemetry: activeTelemetry,
          layers: [
            SlugLayer(
              deformer: SlugDeformer.planar3D(
                transform: tilt,
                specularIntensity: 0.32,
              ),
              layout: _hudLayout,
              inkColor: const ui.Color(0xFFE0F2FE),
              contentOffset: ui.Offset(
                logicalSize.width * 0.16,
                logicalSize.height * 0.28,
              ),
              sheetColor: const ui.Color(0xFF1E293B),
              sheetRect: ui.Rect.fromLTWH(
                logicalSize.width * 0.12,
                logicalSize.height * 0.18,
                logicalSize.width * 0.76,
                logicalSize.height * 0.64,
              ),
              sheetCornerRadius: 20.0,
              sheetBorderWidth: 2.0,
              sheetBorderColor: const ui.Color(0xFF38BDF8),
              meshCacheKey: 'bench_planar_hud',
            ),
          ],
        );
      case 2:
        label = '3/4 · Curved XR HUD + Cascade Motion (LOD1 4x1)';
        frame = engine.renderLayers(
          logicalSize: logicalSize,
          devicePixelRatio: devicePixelRatio,
          backgroundColor: const ui.Color(0xFF0A0F1A),
          tuning: liveTuning,
          telemetry: activeTelemetry,
          layers: [
            SlugLayer(
              deformer: SlugDeformer.curvedPanel(
                radius: 360.0,
                arcRadians: 0.65 + 0.45 * smoothT,
                verticalCurvature: 0.16,
              ),
              layout: _hudLayout,
              inkColor: const ui.Color(0xFFE0F2FE),
              contentOffset: ui.Offset(
                logicalSize.width * 0.15,
                logicalSize.height * 0.26,
              ),
              sheetColor: const ui.Color(0xFF132033),
              sheetRect: ui.Rect.fromLTWH(
                logicalSize.width * 0.10,
                logicalSize.height * 0.16,
                logicalSize.width * 0.80,
                logicalSize.height * 0.68,
              ),
              sheetCornerRadius: 20.0,
              sheetBorderWidth: 2.0,
              sheetBorderColor: const ui.Color(0xFF38BDF8),
              meshCacheKey: 'bench_curved_hud',
              motion: SlugGlyphMotionModifier.cascade(
                progress: 0.25 + 0.75 * smoothT,
                stagger: 0.02,
                entryOffset: const ui.Offset(0, 18),
                startScale: 0.76,
              ),
            ),
          ],
        );
      default:
        label = '4/4 · Wave Ribbon + Ligature Selection (LOD1 4x2)';
        frame = engine.renderLayers(
          logicalSize: logicalSize,
          devicePixelRatio: devicePixelRatio,
          backgroundColor: const ui.Color(0xFF111420),
          tuning: liveTuning,
          telemetry: activeTelemetry,
          layers: [
            SlugLayer(
              deformer: SlugDeformer.wave(
                amplitude: 16.0,
                wavelength: 240.0,
                phase: localT * math.pi * 4.0,
                angleRadians: 0.14,
              ),
              layout: _waveLayout,
              inkColor: const ui.Color(0xFFFFFBF2),
              contentOffset: ui.Offset(
                logicalSize.width * 0.13,
                logicalSize.height * 0.30,
              ),
              sheetColor: const ui.Color(0xFF1E3A5F),
              sheetRect: ui.Rect.fromLTWH(
                logicalSize.width * 0.08,
                logicalSize.height * 0.20,
                logicalSize.width * 0.84,
                logicalSize.height * 0.60,
              ),
              sheetCornerRadius: 18.0,
              sheetBorderWidth: 2.0,
              sheetBorderColor: const ui.Color(0xFF7DD3FC),
              meshCacheKey: 'bench_wave_ribbon',
              selection: const ui.TextRange(start: 35, end: 52),
              selectionColor: const ui.Color(0x6638BDF8),
              caretOffset: 42,
              caretColor: const ui.Color(0xFFF59E0B),
            ),
          ],
        );
    }

    // HARDWARE INVARIANT #3: Dispose transient ui.Image immediately.
    frame?.dispose();
    return label;
  }

  void _finish() {
    _running = false;
    _ticker?.stop();
    _ticker?.dispose();
    _ticker = null;
    _wallClock.stop();

    final summary = telemetry.summarize();
    final latest = telemetry.latest;
    final elapsedMs = math.max(1.0, _wallClock.elapsedMicroseconds / 1000.0);
    final effectiveFps = (_frameIndex * 1000.0) / elapsedMs;

    onComplete(
      GalleryBenchmarkReport(
        totalFrames: _frameIndex,
        elapsedMs: elapsedMs,
        effectiveFps: effectiveFps,
        summary: summary,
        avgDrawCallCount: _frameIndex > 0 ? _drawCallSum / _frameIndex : 0.0,
        lastDrawCallCount: latest?.drawCallCount ?? 0,
        lastTriangleCount: latest?.triangleCount ?? 0,
        colorRingTextureCount: engine.colorRingTextureCount,
        retainedSnapshotCount: engine.retainedSnapshotCount,
        cachedMeshCount: engine.cachedMeshCount,
        stencilTextureCount: engine.stencilTextureCount,
        backend: engine.backend,
        framebufferWidth: engine.framebufferWidth,
        framebufferHeight: engine.framebufferHeight,
      ),
    );
  }
}
