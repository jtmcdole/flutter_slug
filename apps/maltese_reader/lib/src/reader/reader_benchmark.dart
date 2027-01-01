import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter_slug/flutter_slug.dart';

import 'book_paginator.dart';
import 'spread_geometry.dart';

/// Immutable timing and resource report from the multi-page curl sweep.
final class ReaderBenchmarkReport {
  /// Creates a reader benchmark report.
  const ReaderBenchmarkReport({
    required this.totalFrames,
    required this.pagesSwept,
    required this.twoPageSpread,
    required this.elapsedMs,
    required this.effectiveFps,
    required this.summary,
    required this.avgDrawCallCount,
    required this.lastTriangleCount,
    required this.colorRingTextureCount,
    required this.stencilTextureCount,
    required this.cachedMeshCount,
    required this.retainedSnapshotCount,
    required this.framebufferWidth,
    required this.framebufferHeight,
    required this.backend,
  });

  /// Total swept frames (default `600`).
  final int totalFrames;

  /// Number of consecutive turns swept.
  final int pagesSwept;

  /// Whether the sweep exercised 2-up spreads or 1-up single pages.
  final bool twoPageSpread;

  /// Total wall-clock elapsed milliseconds.
  final double elapsedMs;

  /// Achieved frames per second across the sweep.
  final double effectiveFps;

  /// Aggregated `flutter_slug` telemetry percentiles (`cpuEncode`, `gpuTime`, `meshBuild`).
  final SlugTelemetrySummary summary;

  /// Mean GPU draw calls per frame across the sweep.
  final double avgDrawCallCount;

  /// Triangles rendered on the final frame.
  final int lastTriangleCount;

  /// Native color ring textures (`<= 4`) or WebGL2 canvas (`1`).
  final int colorRingTextureCount;

  /// Active hardware depth-stencil buffers (`<= 1`).
  final int stencilTextureCount;

  /// Resident GPU meshes (`<= tuning.maxCachedMeshes`).
  final int cachedMeshCount;

  /// Live retained snapshots held by widgets.
  final int retainedSnapshotCount;

  /// Physical framebuffer width in pixels.
  final int framebufferWidth;

  /// Physical framebuffer height in pixels.
  final int framebufferHeight;

  /// Active GPU backend.
  final SlugGpuBackend backend;
}

/// Automated 600-frame multi-page curl benchmark sweep driving real
/// [SlugEngine.renderLayers] frames across consecutive spreads of *The Maltese
/// Falcon* and recording percentiles through [SlugTelemetryController].
final class ReaderBenchmarkRunner {
  /// Creates a reader benchmark runner.
  ReaderBenchmarkRunner({
    required this.engine,
    required this.novel,
    required this.telemetry,
    required this.tuningProvider,
    required this.twoPageSpread,
    required this.showVersoText,
    required this.paperGrainIntensity,
    required this.logicalSize,
    required this.devicePixelRatio,
    required this.onProgress,
    required this.onComplete,
    this.totalFrames = 600,
    this.pagesToSweep = 4,
  });

  /// Shared GPU engine benchmarked by this sweep.
  final SlugEngine engine;

  /// Full paginated novel.
  final PaginatedNovel novel;

  /// Shared telemetry controller recording every frame sample.
  final SlugTelemetryController telemetry;

  /// Active tuning callback.
  final SlugTuning Function() tuningProvider;

  /// Whether to sweep 2-up book spreads (`true`) or 1-up pages (`false`).
  final bool twoPageSpread;

  /// Whether verso text renders on overturned leaves.
  final bool showVersoText;

  /// Procedural paper tooth intensity (`0.0..1.0`).
  final double paperGrainIntensity;

  /// Viewport logical dimensions.
  final ui.Size logicalSize;

  /// Device pixel ratio for physical framebuffer sizing.
  final double devicePixelRatio;

  /// Periodic step callback (`completedFrames`, `totalFrames`, `turnOffset`,
  /// `progress`, `angleDeg`).
  final void Function(
    int completedFrames,
    int totalFrames,
    int turnOffset,
    double progress,
    double angleDeg,
  )
  onProgress;

  /// Final report callback when all [totalFrames] finish.
  final void Function(ReaderBenchmarkReport report) onComplete;

  /// Total GPU frames to render (default `600`).
  final int totalFrames;

  /// Number of consecutive turns cycled during the sweep.
  final int pagesToSweep;

  Ticker? _ticker;
  bool _running = false;
  int _frameIndex = 0;
  int _drawCallSum = 0;
  final Stopwatch _wallClock = Stopwatch();

  /// Whether the sweep is actively running.
  bool get isRunning => _running;

  /// Starts the sweep, warming up every touched page mesh first so steady-state
  /// timed frames measure pure GPU curl encoding and rasterization.
  void start(TickerProvider vsync, {int framesPerTick = 4}) {
    if (_running || engine.isDisposed || novel.pages.isEmpty) return;

    final pageCount = novel.pages.length;
    final maxTurns = twoPageSpread
        ? SpreadIndexing.maxSpreadIndex(pageCount)
        : math.max(0, pageCount - 1);
    final turns = math.min(pagesToSweep, math.max(1, maxTurns));

    final baseTuning = tuningProvider();
    // Warm up each turn's flat & curled meshes + color ring before timed capture.
    for (var turn = 0; turn < turns; turn++) {
      _renderStep(
        turnOffset: turn,
        progress: 0.35,
        angleDeg: 12.0,
        activeTuning: baseTuning,
        recordTelemetry: false,
      );
    }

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
      var lastTurn = 0;
      var lastT = 0.0;
      var lastAngle = 0.0;
      final framesPerTurn = totalFrames / turns;

      for (var i = 0; i < batch && _frameIndex < totalFrames; i++) {
        final turnIdx = (_frameIndex ~/ framesPerTurn).clamp(0, turns - 1);
        final localT = ((_frameIndex - turnIdx * framesPerTurn) / framesPerTurn)
            .clamp(0.0, 1.0);
        final smoothT = 0.5 - 0.5 * math.cos(math.pi * localT);
        final curlT = 0.04 + 0.92 * smoothT;
        final angleDeg =
            14.0 * math.sin(2.0 * math.pi * localT + turnIdx * 0.9);

        _renderStep(
          turnOffset: turnIdx,
          progress: curlT,
          angleDeg: angleDeg,
          activeTuning: activeTuning,
          recordTelemetry: true,
        );
        _drawCallSum += telemetry.latest?.drawCallCount ?? 0;
        _frameIndex++;
        lastTurn = turnIdx;
        lastT = curlT;
        lastAngle = angleDeg;
      }

      onProgress(_frameIndex, totalFrames, lastTurn, lastT, lastAngle);

      if (_frameIndex >= totalFrames) {
        _finish(turns);
      }
    })..start();
  }

  void _renderStep({
    required int turnOffset,
    required double progress,
    required double angleDeg,
    required SlugTuning activeTuning,
    required bool recordTelemetry,
  }) {
    final view = ReaderViewState(
      twoPageSpread: twoPageSpread,
      currentPage: turnOffset,
      spreadIndex: turnOffset,
      turningBackward: false,
      curlProgress: progress,
      curlAngleDeg: angleDeg,
      curlRadius: 56.0,
      zoom: 1.0,
      zoomPan: ui.Offset.zero,
      showVersoText: showVersoText,
      paperGrainIntensity: paperGrainIntensity,
    );

    final built = ReaderSceneBuilder.build(
      novel: novel,
      state: view,
      viewportSize: logicalSize,
    );
    for (final pageIdx in built.referencedPages) {
      engine.ensureLayoutBaked(novel.pages[pageIdx].layout);
    }

    final img = engine.renderLayers(
      logicalSize: logicalSize,
      devicePixelRatio: devicePixelRatio,
      layers: built.layers,
      camera: built.camera,
      backgroundColor: ReaderSceneBuilder.deskBackgroundColor,
      tuning: activeTuning.copyWith(renderPolicy: .alwaysLiveVector),
      telemetry: recordTelemetry ? telemetry : null,
    );
    // Hardware Invariant #3: dispose transient ui.Image immediately.
    img?.dispose();
  }

  /// Cancels an active sweep.
  void cancel() {
    if (!_running) return;
    _running = false;
    _ticker?.stop();
    _ticker?.dispose();
    _ticker = null;
    _wallClock.stop();
  }

  /// Releases ticker resources.
  void dispose() => cancel();

  void _finish(int turns) {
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
      ReaderBenchmarkReport(
        totalFrames: _frameIndex,
        pagesSwept: turns,
        twoPageSpread: twoPageSpread,
        elapsedMs: elapsedMs,
        effectiveFps: effectiveFps,
        summary: summary,
        avgDrawCallCount: _frameIndex > 0 ? _drawCallSum / _frameIndex : 0.0,
        lastTriangleCount: latest?.triangleCount ?? 0,
        colorRingTextureCount: engine.colorRingTextureCount,
        stencilTextureCount: engine.stencilTextureCount,
        cachedMeshCount: engine.cachedMeshCount,
        retainedSnapshotCount: engine.retainedSnapshotCount,
        framebufferWidth: engine.framebufferWidth,
        framebufferHeight: engine.framebufferHeight,
        backend: engine.backend,
      ),
    );
  }
}
