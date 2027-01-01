import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart'
    show PointerScrollEvent, PointerSignalEvent;
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey, rootBundle;
import 'package:flutter_slug/flutter_slug.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slug_font/slug_font.dart';
import 'package:slug_test_fonts/slug_test_fonts.dart';

import 'src/corpus/corpus_loader.dart';
import 'src/reader/book_paginator.dart';
import 'src/reader/page_turn_queue.dart';
import 'src/reader/reader_benchmark.dart';
import 'src/reader/reader_licenses.dart';
import 'src/reader/spread_geometry.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  registerReaderLicenses();
  runApp(const MalteseReaderApp());
}

/// Real-world 253-page GPU vector book reader for Dashiell Hammett's
/// *The Maltese Falcon* built 100% on `slug_font` and `flutter_slug`.
final class MalteseReaderApp extends StatelessWidget {
  /// Creates the reader application root.
  ///
  /// [benchmarkFrameCount] defaults to `600` for production sweeps and can be
  /// lowered in automated widget tests.
  const MalteseReaderApp({
    this.benchmarkFrameCount = 600,
    this.initialCurlProgress = 0.28,
    this.initialTwoPageSpread = true,
    super.key,
  });

  /// Number of frames executed by the automated multi-page benchmark sweep.
  final int benchmarkFrameCount;

  /// Initial curl progress shown on startup (`0.28` demonstrates live 3D curl).
  final double initialCurlProgress;

  /// Initial spread layout (`true` = 2-up book spread, `false` = 1-up single page).
  final bool initialTwoPageSpread;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'The Maltese Falcon — flutter_slug GPU Reader',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFD4A559),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF1A1714),
      ),
      home: MalteseReaderScreen(
        benchmarkFrameCount: benchmarkFrameCount,
        initialCurlProgress: initialCurlProgress,
        initialTwoPageSpread: initialTwoPageSpread,
      ),
    );
  }
}

/// Cold-start font, pagination, and atlas bake metrics displayed in the HUD.
final class ReaderColdStats {
  /// Creates a cold-start pipeline metric snapshot.
  const ReaderColdStats({
    required this.fontLoadMs,
    required this.paginationMs,
    required this.atlasBakeMs,
    required this.pageCount,
    required this.chapterCount,
    required this.totalCharacters,
    required this.uniqueGlyphCount,
    required this.totalCurves,
    required this.curveTexWidth,
    required this.curveTexHeight,
    required this.bandTexWidth,
    required this.bandTexHeight,
  });

  /// Time to load bundled `.ttf` faces into HarfBuzz FFI/Wasm.
  final double fontLoadMs;

  /// Full-novel (~253 pages / 359k chars) pagination time via `SlugTextLayout`.
  final double paginationMs;

  /// Time to bake unique book glyphs into the GPU Slug atlas.
  final double atlasBakeMs;

  /// Total paginated pages.
  final int pageCount;

  /// Number of chapters indexed.
  final int chapterCount;

  /// Total characters paginated across all pages.
  final int totalCharacters;

  /// Unique glyphs baked in the Slug atlas.
  final int uniqueGlyphCount;

  /// Total quadratic Bezier curves packed into `u_curveTex`.
  final int totalCurves;

  /// Curve texture width (`4096`).
  final int curveTexWidth;

  /// Curve texture height (rows).
  final int curveTexHeight;

  /// Band texture width (`4096`).
  final int bandTexWidth;

  /// Band texture height (rows).
  final int bandTexHeight;

  /// Mean pagination duration per page in milliseconds.
  double get avgPerPageMs => pageCount > 0 ? paginationMs / pageCount : 0.0;
}

/// Interactive 253-page GPU vector reader screen.
final class MalteseReaderScreen extends StatefulWidget {
  /// Creates the reader screen.
  const MalteseReaderScreen({
    this.benchmarkFrameCount = 600,
    this.initialCurlProgress = 0.28,
    this.initialTwoPageSpread = true,
    super.key,
  });

  /// Frame count for the benchmark sweep button.
  final int benchmarkFrameCount;

  /// Startup fold progress (`0.0..1.0`).
  final double initialCurlProgress;

  /// Startup 2-up spread mode.
  final bool initialTwoPageSpread;

  @override
  State<MalteseReaderScreen> createState() => _MalteseReaderScreenState();
}

final class _MalteseReaderScreenState extends State<MalteseReaderScreen>
    with TickerProviderStateMixin {
  final SlugTelemetryController _telemetry = SlugTelemetryController(
    capacity: 2048,
  );
  final ValueNotifier<SlugFrameSample?> _latestSampleNotifier =
      ValueNotifier<SlugFrameSample?>(null);
  final ValueNotifier<(int, int)> _benchmarkProgressNotifier =
      ValueNotifier<(int, int)>((0, 0));

  SlugEngine? _engine;
  SlugFontFace? _serifFace;
  SlugFontFace? _monoFace;
  SlugFontFace? _emojiFace;
  SlugFontChain? _hudChain;

  BookDocument? _document;
  PaginatedNovel? _novel;
  ReaderColdStats? _coldStats;
  ReaderBenchmarkRunner? _benchmarkRunner;
  ReaderBenchmarkReport? _benchmarkReport;

  bool _loading = true;
  double _loadProgress = 0.0;
  String? _gpuNotice;
  String? _fatalError;

  late bool _twoPageSpread;
  int _currentPage = 0;
  int _spreadIndex = 0;
  late double _curlProgress;
  double _curlAngleDeg = 12.0;
  double _curlRadius = 58.0;
  double _zoom = 1.0;
  Offset _zoomPan = Offset.zero;
  bool _panLensMode = false;
  bool _showVersoText = true;
  bool _showHud = true;
  double _paperGrainIntensity = 1.0;

  SlugTuning _tuning = const SlugTuning(
    renderPolicy: .autoRetained,
    opticalStemBoost: true,
    debugOverlay: .none,
  );

  // Bidirectional drag state.
  bool _turningBackward = false;
  bool _dragDirectionLocked = false;
  double _dragAccumDx = 0.0;

  // Viewport tracking for benchmark sweeps.
  Size _lastViewportSize = const Size(1280, 720);
  double _lastDpr = 1.0;
  bool _telemetryRefreshScheduled = false;
  int _lastWheelMs = 0;

  // Critically damped spring settle animation + rapid turn chaining queue.
  late final AnimationController _settleController;
  final PageTurnQueue _turnQueue = PageTurnQueue();
  final Stopwatch _clock = Stopwatch()..start();
  double _settleStart = 0.0;
  double _settleTarget = 0.0;
  bool _settleCompletesTurn = false;

  @override
  void initState() {
    super.initState();
    registerReaderLicenses();
    _twoPageSpread = widget.initialTwoPageSpread;
    _curlProgress = widget.initialCurlProgress.clamp(0.0, 1.0);
    _settleController = AnimationController.unbounded(vsync: this)
      ..addListener(_onSettleTick);
    _telemetry
      ..startCapture()
      ..addListener(_onTelemetryUpdated);
    unawaited(_initializeReader());
  }

  @override
  void dispose() {
    _benchmarkRunner?.dispose();
    _settleController.dispose();
    _telemetry
      ..removeListener(_onTelemetryUpdated)
      ..dispose();
    _latestSampleNotifier.dispose();
    _benchmarkProgressNotifier.dispose();
    _engine?.dispose();
    _serifFace?.dispose();
    _monoFace?.dispose();
    _emojiFace?.dispose();
    super.dispose();
  }

  void _onTelemetryUpdated() {
    if (!mounted || (_benchmarkRunner?.isRunning ?? false)) return;
    if (_telemetryRefreshScheduled) return;
    _telemetryRefreshScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _telemetryRefreshScheduled = false;
      if (!mounted) return;
      final latest = _telemetry.latest;
      if (_latestSampleNotifier.value != latest) {
        _latestSampleNotifier.value = latest;
      }
    });
  }

  Future<void> _initializeReader() async {
    SlugFontFace? serif;
    SlugFontFace? mono;
    SlugFontFace? emoji;
    SlugEngine? engine;

    try {
      final fontSw = Stopwatch()..start();
      final serifData = await rootBundle.load(
        SlugTestFonts.assetPath(SlugTestFonts.ebGaramond),
      );
      final monoData = await rootBundle.load(
        SlugTestFonts.assetPath(SlugTestFonts.firaCode),
      );
      final emojiData = await rootBundle.load(
        SlugTestFonts.assetPath(SlugTestFonts.notoColrV1),
      );
      final serifBytes = serifData.buffer.asUint8List(
        serifData.offsetInBytes,
        serifData.lengthInBytes,
      );
      final monoBytes = monoData.buffer.asUint8List(
        monoData.offsetInBytes,
        monoData.lengthInBytes,
      );
      final emojiBytes = emojiData.buffer.asUint8List(
        emojiData.offsetInBytes,
        emojiData.lengthInBytes,
      );

      serif = await SlugFontFace.loadFromBytes(serifBytes);
      mono = await SlugFontFace.loadFromBytes(monoBytes);
      emoji = await SlugFontFace.loadFromBytes(emojiBytes);
      fontSw.stop();

      final bookChain = SlugFontChain.single(serif);
      final hudChain = SlugFontChain(primary: mono, fallbacks: [emoji]);

      final doc = await CorpusLoader.loadBundledAsset();
      final novel = await BookPaginator.paginateChunked(
        doc,
        bookChain,
        onProgress: (p) {
          if (mounted) {
            setState(() => _loadProgress = p);
          }
        },
      );

      String? gpuNotice;
      final bakeSw = Stopwatch()..start();
      try {
        engine = await SlugEngine.create(tuning: _tuning);
        // Incrementally bake all unique glyphs across the novel through
        // SlugEngine.ensureLayoutBaked so flipping any of the ~253 pages
        // never stalls on mid-turn atlas uploads while keeping the engine's
        // internal accumulator live for dynamic HUD/emoji glyphs.
        for (final page in novel.pages) {
          engine.ensureLayoutBaked(page.layout);
        }
      } on Object catch (err) {
        engine?.dispose();
        engine = null;
        gpuNotice =
            'GPU backend unavailable ($err). Running in headless fallback mode.';
      }
      bakeSw.stop();

      if (!mounted) {
        engine?.dispose();
        serif.dispose();
        mono.dispose();
        emoji.dispose();
        return;
      }

      final atlas = engine?.currentAtlas;
      final stats = ReaderColdStats(
        fontLoadMs: fontSw.elapsedMicroseconds / 1000.0,
        paginationMs: novel.layoutDurationMs,
        atlasBakeMs: bakeSw.elapsedMicroseconds / 1000.0,
        pageCount: novel.pages.length,
        chapterCount: novel.chapters.length,
        totalCharacters: novel.totalCharacters,
        uniqueGlyphCount: atlas?.glyphCount ?? novel.uniqueGlyphKeys.length,
        totalCurves: atlas?.totalCurves ?? 0,
        curveTexWidth: atlas?.curveTexWidth ?? 4096,
        curveTexHeight: atlas?.curveTexHeight ?? 0,
        bandTexWidth: atlas?.bandTexWidth ?? 4096,
        bandTexHeight: atlas?.bandTexHeight ?? 0,
      );

      setState(() {
        _serifFace = serif;
        _monoFace = mono;
        _emojiFace = emoji;
        _hudChain = hudChain;
        _engine = engine;
        _document = doc;
        _novel = novel;
        _coldStats = stats;
        _gpuNotice = gpuNotice;
        _loading = false;
      });
    } on Object catch (err, stack) {
      debugPrint('maltese_reader init error: $err\n$stack');
      engine?.dispose();
      serif?.dispose();
      mono?.dispose();
      emoji?.dispose();
      if (!mounted) return;
      setState(() {
        _fatalError = err.toString();
        _loading = false;
      });
    }
  }

  int get _pageCount => _novel?.pages.length ?? 0;

  int get _activePosition => _twoPageSpread ? _spreadIndex : _currentPage;

  int _maxPosition(int pageCount) => _twoPageSpread
      ? SpreadIndexing.maxSpreadIndex(pageCount)
      : math.max(0, pageCount - 1);

  bool _canTurnForward(int pageCount) =>
      pageCount > 1 && _activePosition < _maxPosition(pageCount);

  bool _canTurnBackward(int pageCount) =>
      pageCount > 1 && _activePosition > 0;

  bool _canIssueTurn({required bool backward, required int pageCount}) {
    if (pageCount <= 1) return false;
    final projected = _turnQueue.projectedIndex(
      currentIndex: _activePosition,
      activeCompletingTurn:
          _settleController.isAnimating && _settleCompletesTurn,
      activeBackward: _turningBackward,
    );
    return backward ? projected > 0 : projected < _maxPosition(pageCount);
  }

  void _commitActivePositionStep({
    required bool backward,
    required int pageCount,
  }) {
    if (_twoPageSpread) {
      final maxSpread = SpreadIndexing.maxSpreadIndex(pageCount);
      _spreadIndex = (_spreadIndex + (backward ? -1 : 1)).clamp(0, maxSpread);
    } else {
      _currentPage = (_currentPage + (backward ? -1 : 1)).clamp(
        0,
        math.max(0, pageCount - 1),
      );
    }
  }

  void _commitInFlightTurnIfCompleting(int pageCount) {
    if (!_settleController.isAnimating || !_settleCompletesTurn) return;
    _settleController.stop();
    _commitActivePositionStep(backward: _turningBackward, pageCount: pageCount);
    _settleCompletesTurn = false;
    _turningBackward = false;
    _dragDirectionLocked = false;
    _curlProgress = 0.0;
    _turnQueue.clearQueue();
    setState(() {});
  }

  void _triggerAnimatedTurn({required bool backward}) {
    if (_loading || (_benchmarkRunner?.isRunning ?? false)) return;
    final pageCount = _pageCount;
    final action = _turnQueue.requestTurn(
      backward: backward,
      currentIndex: _activePosition,
      maxIndex: _maxPosition(pageCount),
      isAnimating: _settleController.isAnimating,
      activeCompletingTurn: _settleCompletesTurn,
      activeBackward: _turningBackward,
      nowMs: _clock.elapsedMilliseconds,
    );

    switch (action) {
      case .ignored:
        return;
      case .startNew:
        final continuePartial =
            !_settleController.isAnimating &&
            _turningBackward == backward &&
            _curlProgress > 0.02;
        _settleController.stop();
        _turningBackward = backward;
        _dragDirectionLocked = false;
        if (!continuePartial) {
          _curlProgress = 0.02;
          _curlAngleDeg = 10.0;
        }
        final profile = _turnQueue.currentProfile;
        _animateSettleTo(
          1.0,
          completesTurn: true,
          velocity: profile.minVelocity,
          stiffness: profile.stiffness,
          dampingRatio: profile.dampingRatio,
        );
      case .accelerateCurrent:
        final profile = _turnQueue.currentProfile;
        final boostedVelocity = math.max(
          _settleController.velocity,
          profile.minVelocity,
        );
        _animateSettleTo(
          1.0,
          completesTurn: true,
          velocity: boostedVelocity,
          stiffness: profile.stiffness,
          dampingRatio: profile.dampingRatio,
        );
      case .reverseCurrentToZero:
        _animateSettleTo(
          0.0,
          completesTurn: false,
          velocity: math.min(_settleController.velocity, -3.5),
          stiffness: 520.0,
          dampingRatio: 1.0,
        );
      case .decrementedQueue:
        break;
    }
    setState(() {});
  }

  void _setTwoPageSpread(bool twoUp) {
    if (_twoPageSpread == twoUp) return;
    final pageCount = _pageCount;
    _commitInFlightTurnIfCompleting(pageCount);
    _settleController.stop();
    _settleCompletesTurn = false;
    _turnQueue.reset();
    setState(() {
      _twoPageSpread = twoUp;
      if (twoUp) {
        _spreadIndex = SpreadIndexing.spreadForPage(_currentPage, pageCount);
      } else {
        final (left, right) = SpreadIndexing.spreadPages(
          _spreadIndex,
          pageCount,
        );
        _currentPage = left ?? right ?? 0;
      }
      _turningBackward = false;
      _dragDirectionLocked = false;
      _curlProgress = 0.0;
    });
  }

  void _jumpToPage(int pageIndex) {
    final pageCount = _pageCount;
    if (pageCount <= 0) return;
    final clamped = pageIndex.clamp(0, pageCount - 1);
    _settleController.stop();
    _settleCompletesTurn = false;
    _turnQueue.reset();
    setState(() {
      _currentPage = clamped;
      _spreadIndex = SpreadIndexing.spreadForPage(clamped, pageCount);
      _turningBackward = false;
      _dragDirectionLocked = false;
      _curlProgress = 0.0;
    });
  }

  void _onSettleTick() {
    if (!mounted) return;
    final rawVal = _settleController.value;
    final val = rawVal.clamp(0.0, 1.0);

    final finished = _settleCompletesTurn
        ? (rawVal >= 0.992 ||
              ((val - _settleTarget).abs() < 0.005 &&
                  _settleController.velocity.abs() < 0.08))
        : (rawVal <= 0.008 ||
              ((val - _settleTarget).abs() < 0.005 &&
                  _settleController.velocity.abs() < 0.08));

    if (!finished) {
      setState(() => _curlProgress = val);
      return;
    }

    _settleController.stop();
    final pageCount = math.max(1, _pageCount);
    final completed = _settleCompletesTurn;
    final completedBackward = _turningBackward;

    if (completed) {
      _commitActivePositionStep(
        backward: completedBackward,
        pageCount: pageCount,
      );
    }

    final nextQueuedBackward = _turnQueue.dequeueNext(
      currentIndex: _activePosition,
      maxIndex: _maxPosition(pageCount),
    );
    if (nextQueuedBackward != null) {
      _turningBackward = nextQueuedBackward;
      _dragDirectionLocked = false;
      _curlProgress = 0.02;
      _curlAngleDeg = 10.0;
      final profile = _turnQueue.currentProfile;
      _animateSettleTo(
        1.0,
        completesTurn: true,
        velocity: profile.minVelocity,
        stiffness: profile.stiffness,
        dampingRatio: profile.dampingRatio,
      );
      setState(() {});
      return;
    }

    setState(() {
      _settleCompletesTurn = false;
      _turningBackward = false;
      _dragDirectionLocked = false;
      _curlProgress = 0.0;
    });
  }

  void _animateSettleTo(
    double target, {
    required bool completesTurn,
    double velocity = 0.0,
    double stiffness = 280.0,
    double dampingRatio = 1.0,
  }) {
    _settleStart = _curlProgress;
    _settleTarget = target;
    _settleCompletesTurn = completesTurn;

    final spring = SpringDescription.withDampingRatio(
      mass: 1.0,
      stiffness: stiffness,
      ratio: dampingRatio,
    );
    final sim = SpringSimulation(spring, _settleStart, _settleTarget, velocity);
    _settleController.animateWith(sim);
  }

  void _onDragStart(DragStartDetails details) {
    if (_benchmarkRunner?.isRunning ?? false) return;
    if (_zoom > 1.05 && _panLensMode) return;

    final pageCount = _pageCount;
    if (_settleController.isAnimating && _settleCompletesTurn) {
      _commitInFlightTurnIfCompleting(pageCount);
    } else {
      _settleController.stop();
      _settleCompletesTurn = false;
      _turnQueue.clearQueue();
    }

    _dragAccumDx = 0.0;
    _dragDirectionLocked = _curlProgress > 0.02;
  }

  void _onDragUpdate(DragUpdateDetails details, Size viewportSize) {
    if (_benchmarkRunner?.isRunning ?? false) return;
    if (_zoom > 1.05 && _panLensMode) {
      setState(() {
        _zoomPan -= details.delta / _zoom;
      });
      return;
    }

    final pageCount = _pageCount;
    final dx = details.delta.dx;

    if (!_dragDirectionLocked) {
      _dragAccumDx += dx;
      if (_dragAccumDx.abs() < 2.0) return;
      if (_dragAccumDx < 0.0) {
        if (!_canTurnForward(pageCount)) return;
        _turningBackward = false;
      } else {
        if (!_canTurnBackward(pageCount)) return;
        _turningBackward = true;
      }
      _dragDirectionLocked = true;
    }

    final dragSpan = math.max(
      viewportSize.width * (_twoPageSpread ? 0.52 : 0.58),
      160.0,
    );
    final deltaProgress = _turningBackward ? (dx / dragSpan) : (-dx / dragSpan);
    final rawNext = _curlProgress + deltaProgress;

    var nextProgress = rawNext;
    if (rawNext < 0.0) {
      final canFlip = _turningBackward
          ? _canTurnForward(pageCount)
          : _canTurnBackward(pageCount);
      if (canFlip) {
        _turningBackward = !_turningBackward;
        nextProgress = (-rawNext).clamp(0.0, 1.0);
      } else {
        nextProgress = 0.0;
      }
    } else {
      nextProgress = rawNext.clamp(0.0, 1.0);
    }

    final normY =
        (details.localPosition.dy / math.max(viewportSize.height, 1.0)).clamp(
          0.0,
          1.0,
        );
    final targetAngle = ((normY - 0.5) * 44.0).clamp(-25.0, 25.0);
    setState(() {
      _curlProgress = nextProgress;
      _curlAngleDeg = _curlAngleDeg * 0.8 + targetAngle * 0.2;
    });
  }

  void _onDragCancel() {
    if (_benchmarkRunner?.isRunning ?? false) return;
    if (_zoom > 1.05 && _panLensMode) return;
    if (!_dragDirectionLocked) return;
    _dragDirectionLocked = false;
    _animateSettleTo(0.0, completesTurn: false);
  }

  void _onDragEnd(DragEndDetails details, Size viewportSize) {
    if (_benchmarkRunner?.isRunning ?? false) return;
    if (_zoom > 1.05 && _panLensMode) return;
    if (!_dragDirectionLocked) return;

    final pageCount = _pageCount;
    final vx = details.velocity.pixelsPerSecond.dx;
    final dragSpan = math.max(
      viewportSize.width * (_twoPageSpread ? 0.52 : 0.58),
      160.0,
    );
    final signedVx = _turningBackward ? vx : -vx;
    final velocityInT = (signedVx / dragSpan).clamp(-6.0, 6.0);
    final canComplete = _turningBackward
        ? _canTurnBackward(pageCount)
        : _canTurnForward(pageCount);
    final completeTurn =
        canComplete &&
        (signedVx > 280.0 || (_curlProgress > 0.34 && signedVx > -260.0));

    if (completeTurn) {
      _turnQueue.noteSwipeCompletion(
        backward: _turningBackward,
        nowMs: _clock.elapsedMilliseconds,
      );
      final profile = _turnQueue.currentProfile;
      _animateSettleTo(
        1.0,
        completesTurn: true,
        velocity: math.max(velocityInT, profile.minVelocity),
        stiffness: profile.stiffness,
        dampingRatio: profile.dampingRatio,
      );
    } else {
      _animateSettleTo(
        0.0,
        completesTurn: false,
        velocity: velocityInT,
        stiffness: 340.0,
        dampingRatio: 1.0,
      );
    }
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final now = _clock.elapsedMilliseconds;
    if (now - _lastWheelMs < 80) return;
    if (event.scrollDelta.dy.abs() < 4.0) return;
    _lastWheelMs = now;
    _triggerAnimatedTurn(backward: event.scrollDelta.dy < 0.0);
  }

  void _toggleBenchmark() {
    if (_loading) return;
    final active = _benchmarkRunner;
    if (active != null && active.isRunning) {
      active.cancel();
      setState(() => _benchmarkRunner = null);
      return;
    }

    final engine = _engine;
    final novel = _novel;
    if (engine == null || engine.isDisposed || novel == null) return;

    _settleController.stop();
    _settleCompletesTurn = false;
    _turnQueue.reset();
    _turningBackward = false;
    _dragDirectionLocked = false;

    final totalFrames = widget.benchmarkFrameCount;
    _benchmarkProgressNotifier.value = (0, totalFrames);

    final runner = ReaderBenchmarkRunner(
      engine: engine,
      novel: novel,
      telemetry: _telemetry,
      tuningProvider: () => _tuning,
      twoPageSpread: _twoPageSpread,
      showVersoText: _showVersoText,
      paperGrainIntensity: _paperGrainIntensity,
      logicalSize: _lastViewportSize,
      devicePixelRatio: _lastDpr,
      totalFrames: totalFrames,
      onProgress: (completed, total, turnOffset, progress, angleDeg) {
        if (!mounted) return;
        _benchmarkProgressNotifier.value = (completed, total);
      },
      onComplete: (report) {
        if (!mounted) return;
        setState(() {
          _benchmarkReport = report;
          _benchmarkRunner = null;
          _curlProgress = 0.0;
          _curlAngleDeg = 12.0;
        });
      },
    );

    setState(() {
      _benchmarkReport = null;
      _showHud = true;
      _benchmarkRunner = runner;
    });
    runner.start(this);
  }

  int _activePageForScrubber(int pageCount) {
    if (pageCount <= 0) return 0;
    if (!_twoPageSpread) return _currentPage.clamp(0, pageCount - 1);
    final (left, right) = SpreadIndexing.spreadPages(_spreadIndex, pageCount);
    return (left ?? right ?? 0).clamp(0, pageCount - 1);
  }

  String _formatPageIndicator(int pageCount) {
    if (pageCount <= 0) return 'Page —';
    if (!_twoPageSpread) {
      return 'Page ${_currentPage + 1} / $pageCount';
    }
    final (left, right) = SpreadIndexing.spreadPages(_spreadIndex, pageCount);
    if (left != null && right != null) {
      return 'Pages ${left + 1}–${right + 1} / $pageCount';
    }
    final single = right ?? left ?? 0;
    return 'Page ${single + 1} / $pageCount';
  }

  @override
  Widget build(BuildContext context) {
    final pageCount = _pageCount;
    final benchmarkRunning = _benchmarkRunner?.isRunning ?? false;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _triggerAnimatedTurn(backward: false),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _triggerAnimatedTurn(backward: true),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: SafeArea(
            child: Column(
              children: [
                _buildTopBar(pageCount, benchmarkRunning),
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(child: _buildViewport()),
                      if (_showHud && _coldStats != null)
                        Positioned(
                          top: 12,
                          right: 12,
                          child: _ReaderTelemetryHud(
                            stats: _coldStats!,
                            sourceLabel: _document?.sourceLabel ?? '',
                            engine: _engine,
                            tuning: _tuning,
                            gpuNotice: _gpuNotice,
                            benchmarkRunning: benchmarkRunning,
                            benchmarkProgressListenable:
                                _benchmarkProgressNotifier,
                            benchmarkReport: _benchmarkReport,
                            latestSampleListenable: _latestSampleNotifier,
                          ),
                        ),
                    ],
                  ),
                ),
                _buildControlDock(pageCount, benchmarkRunning),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(int pageCount, bool benchmarkRunning) {
    final novel = _novel;
    final activePageIdx = _activePageForScrubber(pageCount);
    ChapterEntry? activeChapter;
    if (novel != null && novel.chapters.isNotEmpty) {
      activeChapter = novel.chapters.first;
      for (final ch in novel.chapters) {
        if (ch.pageIndex <= activePageIdx) {
          activeChapter = ch;
        } else {
          break;
        }
      }
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: const BoxDecoration(
        color: Color(0xFF14110F),
        border: Border(bottom: BorderSide(color: Color(0xFF2D2620))),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (_engine != null && !_engine!.isDisposed && _hudChain != null)
            SlugText(
              'maltese_reader',
              engine: _engine,
              tuning: SlugTuning.autoRetained,
              style: SlugTextStyle(
                fontChain: _hudChain,
                fontSize: 14.5,
                color: const Color(0xFFEBD9B7),
              ),
            )
          else
            const Text(
              'maltese_reader',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 14.5,
                color: Color(0xFFEBD9B7),
                letterSpacing: 0.4,
              ),
            ),
          const Text(
            kIsWeb
                ? 'flutter_slug · WebGL2 + HarfBuzz Wasm'
                : 'flutter_slug · Impeller GPU + HarfBuzz FFI',
            style: TextStyle(fontSize: 11.5, color: Color(0xFF9C9082)),
          ),
          SegmentedButton<bool>(
            key: const Key('reader_spread_toggle'),
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              textStyle: const TextStyle(fontSize: 12),
            ),
            segments: const [
              ButtonSegment(value: false, label: Text('1-Up')),
              ButtonSegment(value: true, label: Text('2-Up')),
            ],
            selected: {_twoPageSpread},
            onSelectionChanged: benchmarkRunning
                ? null
                : (s) => _setTwoPageSpread(s.first),
          ),
          SegmentedButton<double>(
            key: const Key('reader_zoom_toggle'),
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              textStyle: const TextStyle(fontSize: 12),
            ),
            segments: const [
              ButtonSegment(value: 1.0, label: Text('1x')),
              ButtonSegment(value: 2.5, label: Text('2.5x')),
              ButtonSegment(value: 6.0, label: Text('6x')),
            ],
            selected: {_zoom},
            onSelectionChanged: (s) {
              final z = s.first;
              setState(() {
                _zoom = z;
                if (z <= 1.05) {
                  _zoomPan = Offset.zero;
                  _panLensMode = false;
                }
              });
            },
          ),
          if (_zoom > 1.05)
            FilterChip(
              key: const Key('reader_pan_lens_chip'),
              label: Text(_panLensMode ? 'Drag: Pan Lens' : 'Drag: Curl Page'),
              selected: _panLensMode,
              visualDensity: VisualDensity.compact,
              onSelected: (v) => setState(() => _panLensMode = v),
            ),
          if (novel != null && novel.chapters.isNotEmpty)
            PopupMenuButton<int>(
              key: const Key('reader_chapter_menu'),
              enabled: !benchmarkRunning,
              tooltip: 'Jump to Chapter',
              onSelected: _jumpToPage,
              itemBuilder: (_) => [
                for (final ch in novel.chapters)
                  PopupMenuItem<int>(
                    value: ch.pageIndex,
                    child: Text(
                      '${ch.chapterLabel}: ${ch.title} (p. ${ch.pageIndex + 1})',
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
              ],
              child: Chip(
                visualDensity: VisualDensity.compact,
                avatar: const Icon(Icons.menu_book_outlined, size: 15),
                label: Text(
                  activeChapter != null
                      ? activeChapter.chapterLabel
                      : 'Chapters',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
          PopupMenuButton<SlugDebugOverlayMode>(
            key: const Key('reader_overlay_menu'),
            tooltip: 'GPU Debug Overlay',
            onSelected: (mode) => setState(() {
              _tuning = _tuning.copyWith(debugOverlay: mode);
            }),
            itemBuilder: (_) => [
              for (final mode in SlugDebugOverlayMode.values)
                PopupMenuItem<SlugDebugOverlayMode>(
                  value: mode,
                  child: Text(
                    _overlayLabel(mode),
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
            ],
            child: Chip(
              visualDensity: VisualDensity.compact,
              avatar: const Icon(Icons.layers_outlined, size: 15),
              label: Text(
                'Overlay: ${_overlayLabel(_tuning.debugOverlay)}',
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ),
          FilterChip(
            key: const Key('reader_verso_chip'),
            label: Text(_showVersoText ? 'Verso: Leaf Text' : 'Verso: Bleed'),
            selected: _showVersoText,
            visualDensity: VisualDensity.compact,
            onSelected: (v) => setState(() => _showVersoText = v),
          ),
          FilterChip(
            key: const Key('reader_grain_chip'),
            label: const Text('Paper Grain'),
            selected: _paperGrainIntensity > 0.01,
            visualDensity: VisualDensity.compact,
            onSelected: (v) =>
                setState(() => _paperGrainIntensity = v ? 1.0 : 0.0),
          ),
          FilterChip(
            key: const Key('reader_retained_chip'),
            label: Text(
              _tuning.renderPolicy == .autoRetained
                  ? 'Idle: Retained'
                  : 'Idle: Live GPU',
            ),
            selected: _tuning.renderPolicy == .autoRetained,
            visualDensity: VisualDensity.compact,
            onSelected: (v) => setState(() {
              _tuning = _tuning.copyWith(
                renderPolicy: v ? .autoRetained : .alwaysLiveVector,
              );
            }),
          ),
          FilterChip(
            key: const Key('reader_hud_chip'),
            label: const Text('HUD'),
            selected: _showHud,
            visualDensity: VisualDensity.compact,
            onSelected: (v) => setState(() => _showHud = v),
          ),
          FilledButton.tonalIcon(
            key: const Key('reader_benchmark_button'),
            onPressed: (_loading || _engine == null) ? null : _toggleBenchmark,
            icon: Icon(benchmarkRunning ? Icons.stop : Icons.speed, size: 16),
            label: Text(
              benchmarkRunning
                  ? 'Stop Sweep'
                  : '${widget.benchmarkFrameCount}-Frame Sweep',
            ),
          ),
          IconButton(
            key: const Key('reader_licenses_button'),
            tooltip: 'Open-Source & Font Licenses',
            icon: const Icon(Icons.gavel_outlined, size: 18),
            onPressed: () => showLicensePage(
              context: context,
              applicationName: 'The Maltese Falcon (flutter_slug)',
              applicationVersion: '0.1.0',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildViewport() {
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 240,
              child: LinearProgressIndicator(
                value: _loadProgress > 0.0 ? _loadProgress : null,
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'Paginating The Maltese Falcon (359k chars) & baking Slug GPU atlas...',
            ),
          ],
        ),
      );
    }

    if (_fatalError != null || _novel == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Reader initialization failed:\n${_fatalError ?? "Unknown error"}',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFFFFB4A9)),
          ),
        ),
      );
    }

    final novel = _novel!;
    final engine = _engine;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    _lastDpr = dpr;

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        _lastViewportSize = size;

        final viewState = ReaderViewState(
          twoPageSpread: _twoPageSpread,
          currentPage: _currentPage,
          spreadIndex: _spreadIndex,
          turningBackward: _turningBackward,
          curlProgress: _curlProgress,
          curlAngleDeg: _curlAngleDeg,
          curlRadius: _curlRadius,
          zoom: _zoom,
          zoomPan: _zoomPan,
          showVersoText: _showVersoText,
          paperGrainIntensity: _paperGrainIntensity,
        );

        final built = ReaderSceneBuilder.build(
          novel: novel,
          state: viewState,
          viewportSize: size,
        );

        return Listener(
          onPointerSignal: _onPointerSignal,
          child: GestureDetector(
            key: const Key('reader_gesture_surface'),
            behavior: HitTestBehavior.opaque,
            onPanStart: _onDragStart,
            onPanUpdate: (d) => _onDragUpdate(d, size),
            onPanEnd: (d) => _onDragEnd(d, size),
            onPanCancel: _onDragCancel,
            child: (engine != null && !engine.isDisposed)
                ? SlugScene(
                    key: const Key('reader_slug_scene'),
                    engine: engine,
                    layers: built.layers,
                    camera: built.camera,
                    backgroundColor: ReaderSceneBuilder.deskBackgroundColor,
                    tuning: _tuning,
                    telemetry: _telemetry,
                  )
                : _buildHeadlessFallback(novel),
          ),
        );
      },
    );
  }

  Widget _buildHeadlessFallback(PaginatedNovel novel) {
    final idx = _activePageForScrubber(novel.pages.length);
    final page = novel.pages[idx];
    return ColoredBox(
      color: ReaderSceneBuilder.deskBackgroundColor,
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 560),
          margin: const EdgeInsets.all(24),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: ReaderSceneBuilder.frontPaperColor,
            borderRadius: BorderRadius.circular(4),
          ),
          child: SingleChildScrollView(
            child: Text(
              page.layout.text,
              style: const TextStyle(
                color: ReaderSceneBuilder.inkColor,
                fontSize: 13,
                height: 1.4,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildControlDock(int pageCount, bool benchmarkRunning) {
    final activePage = _activePageForScrubber(pageCount);
    final maxPageIndex = math.max(1, pageCount - 1);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: const BoxDecoration(
        color: Color(0xFF14110F),
        border: Border(top: BorderSide(color: Color(0xFF2D2620))),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              IconButton(
                key: const Key('reader_prev_button'),
                tooltip: _twoPageSpread ? 'Previous Spread' : 'Previous Page',
                onPressed:
                    (!benchmarkRunning &&
                        _canIssueTurn(backward: true, pageCount: pageCount))
                    ? () => _triggerAnimatedTurn(backward: true)
                    : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Text(
                _formatPageIndicator(pageCount),
                key: const Key('reader_page_indicator'),
                style: const TextStyle(
                  fontFeatures: [FontFeature.tabularFigures()],
                  fontSize: 12.5,
                ),
              ),
              IconButton(
                key: const Key('reader_next_button'),
                tooltip: _twoPageSpread ? 'Next Spread' : 'Next Page',
                onPressed:
                    (!benchmarkRunning &&
                        _canIssueTurn(backward: false, pageCount: pageCount))
                    ? () => _triggerAnimatedTurn(backward: false)
                    : null,
                icon: const Icon(Icons.chevron_right),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: _LabeledSlider(
                  sliderKey: const Key('reader_scrubber_slider'),
                  label: 'Page',
                  valueLabel: '${activePage + 1}',
                  value: activePage.toDouble(),
                  min: 0.0,
                  max: maxPageIndex.toDouble(),
                  onChanged: (benchmarkRunning || pageCount <= 1)
                      ? null
                      : (v) => _jumpToPage(v.round()),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 3,
                child: _LabeledSlider(
                  sliderKey: const Key('reader_curl_slider'),
                  label: 'Curl t',
                  valueLabel: _curlProgress.toStringAsFixed(2),
                  value: _curlProgress,
                  min: 0.0,
                  max: 1.0,
                  onChanged: benchmarkRunning
                      ? null
                      : (v) {
                          _settleController.stop();
                          _settleCompletesTurn = false;
                          _turnQueue.reset();
                          if (!_canTurnForward(pageCount) &&
                              _canTurnBackward(pageCount)) {
                            _turningBackward = true;
                          } else if (!_canTurnBackward(pageCount)) {
                            _turningBackward = false;
                          }
                          setState(() => _curlProgress = v);
                        },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: _LabeledSlider(
                  sliderKey: const Key('reader_angle_slider'),
                  label: 'Angle',
                  valueLabel: '${_curlAngleDeg.toStringAsFixed(0)}°',
                  value: _curlAngleDeg,
                  min: -25.0,
                  max: 25.0,
                  onChanged: benchmarkRunning
                      ? null
                      : (v) => setState(() => _curlAngleDeg = v),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: _LabeledSlider(
                  sliderKey: const Key('reader_radius_slider'),
                  label: 'Radius',
                  valueLabel: '${_curlRadius.toStringAsFixed(0)}px',
                  value: _curlRadius,
                  min: 20.0,
                  max: 120.0,
                  onChanged: benchmarkRunning
                      ? null
                      : (v) => setState(() => _curlRadius = v),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _overlayLabel(SlugDebugOverlayMode mode) => switch (mode) {
    .none => 'Off',
    .wireframe => 'Wireframe',
    .bandHeatmap => 'Band Heatmap',
    .overdraw => 'Overdraw',
    .cacheStatus => 'Cache Status',
  };
}

final class _LabeledSlider extends StatelessWidget {
  const _LabeledSlider({
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.sliderKey,
  });

  final String label;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double>? onChanged;
  final Key? sliderKey;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          '$label ',
          style: const TextStyle(fontSize: 11.5, color: Color(0xFFB7A99A)),
        ),
        SizedBox(
          width: 38,
          child: Text(
            valueLabel,
            style: const TextStyle(
              fontSize: 11.5,
              fontFeatures: [FontFeature.tabularFigures()],
              color: Color(0xFFEBD9B7),
            ),
          ),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 2.5,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            ),
            child: Slider(
              key: sliderKey,
              value: value.clamp(min, max),
              min: min,
              max: max,
              onChanged: onChanged,
            ),
          ),
        ),
      ],
    );
  }
}

final class _ReaderTelemetryHud extends StatelessWidget {
  const _ReaderTelemetryHud({
    required this.stats,
    required this.sourceLabel,
    required this.engine,
    required this.tuning,
    required this.gpuNotice,
    required this.benchmarkRunning,
    required this.benchmarkProgressListenable,
    required this.benchmarkReport,
    required this.latestSampleListenable,
  });

  final ReaderColdStats stats;
  final String sourceLabel;
  final SlugEngine? engine;
  final SlugTuning tuning;
  final String? gpuNotice;
  final bool benchmarkRunning;
  final ValueNotifier<(int, int)> benchmarkProgressListenable;
  final ReaderBenchmarkReport? benchmarkReport;
  final ValueNotifier<SlugFrameSample?> latestSampleListenable;

  @override
  Widget build(BuildContext context) {
    const mono = TextStyle(
      fontSize: 11.0,
      height: 1.38,
      fontFamily: 'Consolas',
      color: Color(0xFFE7DFD5),
      fontFeatures: [FontFeature.tabularFigures()],
    );

    return IgnorePointer(
      child: ListenableBuilder(
        listenable: Listenable.merge([
          benchmarkProgressListenable,
          latestSampleListenable,
        ]),
        builder: (context, _) {
          final sample = latestSampleListenable.value;
          final (done, total) = benchmarkProgressListenable.value;
          final eng = engine;
          final backendLabel = eng == null
              ? 'Headless'
              : (eng.backend == .webGl2Offscreen
                    ? 'WebGL2 OffscreenCanvas'
                    : 'Impeller flutter_gpu');
          final pathLabel = sample == null
              ? '—'
              : (sample.renderPath == .retainedCache
                    ? 'retainedCache (0 GPU draws)'
                    : 'liveVector (${sample.drawCallCount} draws, '
                          '${sample.triangleCount} tris)');

          return Container(
            key: const Key('reader_telemetry_hud'),
            width: 344,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xCC12100E),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFF3A3129)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'FLUTTER_SLUG READER TELEMETRY',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    color: Color(0xFFD4A559),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Corpus   : $sourceLabel\n'
                  'Backend  : $backendLabel\n'
                  'Novel    : ${stats.pageCount} pgs · ${stats.chapterCount} ch · '
                  '${stats.totalCharacters} chars\n'
                  'Layout   : ${stats.paginationMs.toStringAsFixed(1)} ms '
                  '(${stats.avgPerPageMs.toStringAsFixed(2)} ms/pg)\n'
                  'Atlas    : ${stats.uniqueGlyphCount} glyphs, ${stats.totalCurves} curves '
                  '(${stats.atlasBakeMs.toStringAsFixed(1)} ms)\n'
                  'Textures : Curve ${stats.curveTexWidth}x${stats.curveTexHeight} · '
                  'Band ${stats.bandTexWidth}x${stats.bandTexHeight}\n'
                  'Path     : $pathLabel\n'
                  'VRAM     : ring=${eng?.colorRingTextureCount ?? 0}/${tuning.colorRingSlots} '
                  'meshes=${eng?.cachedMeshCount ?? 0}/${tuning.maxCachedMeshes} '
                  'retained=${eng?.retainedSnapshotCount ?? 0}',
                  style: mono,
                ),
                if (gpuNotice != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    gpuNotice!,
                    style: mono.copyWith(color: const Color(0xFFFFCC80)),
                  ),
                ],
                if (benchmarkRunning) ...[
                  const Divider(height: 12, color: Color(0xFF3A3129)),
                  Text(
                    'SWEEP RUNNING: $done / $total frames...',
                    style: mono.copyWith(color: const Color(0xFFFFD180)),
                  ),
                ] else if (benchmarkReport != null) ...[
                  const Divider(height: 12, color: Color(0xFF3A3129)),
                  Text(
                    '${benchmarkReport!.totalFrames}-FRAME SWEEP '
                    '(${benchmarkReport!.pagesSwept} '
                    '${benchmarkReport!.twoPageSpread ? "spreads" : "pages"})\n'
                    'Eff FPS  : ${benchmarkReport!.effectiveFps.toStringAsFixed(1)} fps '
                    '(${benchmarkReport!.framebufferWidth}x${benchmarkReport!.framebufferHeight})\n'
                    'Encode   : p50=${benchmarkReport!.summary.cpuEncode.p50Ms.toStringAsFixed(2)} '
                    'p95=${benchmarkReport!.summary.cpuEncode.p95Ms.toStringAsFixed(2)} '
                    'p99=${benchmarkReport!.summary.cpuEncode.p99Ms.toStringAsFixed(2)} ms\n'
                    'MeshBld  : p99=${benchmarkReport!.summary.meshBuild.p99Ms.toStringAsFixed(3)} ms · '
                    'avgDraws=${benchmarkReport!.avgDrawCallCount.toStringAsFixed(1)}\n'
                    'Bounds   : ring=${benchmarkReport!.colorRingTextureCount} '
                    'stencil=${benchmarkReport!.stencilTextureCount} '
                    'meshes=${benchmarkReport!.cachedMeshCount}',
                    key: const Key('reader_benchmark_report_text'),
                    style: mono.copyWith(color: const Color(0xFFA7E8B5)),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
