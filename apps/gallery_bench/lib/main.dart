import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:material_ui/material_ui.dart';

import 'src/benchmark_runner.dart';
import 'src/diagnostic_drawer.dart';
import 'src/studio_assets.dart';
import 'src/studio_licenses.dart';
import 'src/studio_widgets.dart';
import 'src/tabs/book_curl_tab.dart';
import 'src/tabs/card_tabletop_tab.dart';
import 'src/tabs/font_lab_tab.dart';
import 'src/tabs/kinetic_hud_tab.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  registerStudioLicenses();
  runApp(const GalleryBenchApp());
}

/// Interactive showcase studio and Perfetto benchmark suite for `flutter_slug`.
///
/// Shares a single [SlugEngine] and [SlugTelemetryController] across four
/// interactive GPU typography scenes:
/// 1. 3D Book Page Turn & Diagonal Sticker Peel (`cylinderFold`)
/// 2. 3D Perspective Card Tabletop (`planar3D` + `autoRetained` caching)
/// 3. Kinetic Motion, Curved XR HUD & Ligature Selection Playground
/// 4. Runtime `.ttf`/`.otf` Font Loader & OpenType Feature Lab
final class GalleryBenchApp extends StatelessWidget {
  /// Creates the gallery and benchmark application root.
  ///
  /// Set [benchmarkFrameCount] to a smaller value in widget tests (default
  /// `600` for interactive production sweeps).
  const GalleryBenchApp({this.benchmarkFrameCount = 600, super.key});

  /// Frame count executed by the automated benchmark sweep button.
  final int benchmarkFrameCount;

  @override
  Widget build(BuildContext context) {
    final baseTheme = ThemeData.dark(useMaterial3: true);
    return MaterialApp(
      title: 'flutter_slug Gallery & Bench',
      debugShowCheckedModeBanner: false,
      theme: baseTheme.copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF38BDF8),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0C1018),
      ),
      home: GalleryStudioScreen(benchmarkFrameCount: benchmarkFrameCount),
    );
  }
}

/// Multi-scene showcase shell owning the shared [SlugEngine], bundled fonts,
/// live [SlugTelemetryController], and global diagnostic/benchmark controls.
final class GalleryStudioScreen extends StatefulWidget {
  /// Creates the main studio screen.
  const GalleryStudioScreen({this.benchmarkFrameCount = 600, super.key});

  /// Frame count executed by the automated benchmark sweep.
  final int benchmarkFrameCount;

  @override
  State<GalleryStudioScreen> createState() => _GalleryStudioScreenState();
}

final class _GalleryStudioScreenState extends State<GalleryStudioScreen>
    with TickerProviderStateMixin {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final SlugTelemetryController _telemetry = SlugTelemetryController(
    capacity: 2048,
  );

  SlugEngine? _engine;
  StudioFontBundle? _fonts;
  GalleryBenchmarkRunner? _benchmarkRunner;

  SlugTuning _tuning = SlugTuning.autoRetained;
  int _activeTab = 0;
  bool _loading = true;
  String? _gpuNotice;

  final ValueNotifier<SlugFrameSample?> _latestSampleNotifier =
      ValueNotifier<SlugFrameSample?>(null);
  bool _telemetryRefreshScheduled = false;
  BenchmarkSweepProgress? _benchmarkProgress;
  GalleryBenchmarkReport? _benchmarkReport;

  static const List<({String label, IconData icon, Key key})> _tabs = [
    (
      label: 'Book & Sticker Curl',
      icon: Icons.auto_stories,
      key: Key('studio_tab_0'),
    ),
    (
      label: '3D Card Tabletop',
      icon: Icons.view_carousel,
      key: Key('studio_tab_1'),
    ),
    (
      label: 'Kinetic HUD & Ligatures',
      icon: Icons.waves,
      key: Key('studio_tab_2'),
    ),
    (
      label: 'Font & Feature Lab',
      icon: Icons.font_download,
      key: Key('studio_tab_3'),
    ),
  ];

  @override
  void initState() {
    super.initState();
    registerStudioLicenses();
    _telemetry
      ..startCapture()
      ..addListener(_onTelemetryUpdated);
    unawaited(_bootstrapStudio());
  }

  @override
  void dispose() {
    _benchmarkRunner?.dispose();
    _telemetry
      ..removeListener(_onTelemetryUpdated)
      ..dispose();
    _latestSampleNotifier.dispose();
    _engine?.dispose();
    _fonts?.dispose();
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
      if (latest != _latestSampleNotifier.value) {
        _latestSampleNotifier.value = latest;
      }
    });
  }

  Future<void> _bootstrapStudio() async {
    StudioFontBundle? loadedFonts;
    SlugEngine? createdEngine;
    String? notice;

    try {
      loadedFonts = await StudioFontBundle.load();
    } on Object catch (e) {
      notice = 'Font initialization error: $e';
    }

    try {
      createdEngine = await SlugEngine.create(tuning: _tuning);
    } on Object catch (e) {
      notice =
          'Native GPU unavailable ($e). Launch with --enable-impeller '
          '--enable-flutter-gpu (or Web Wasm) for live Slug GPU rendering.';
    }

    if (!mounted) {
      createdEngine?.dispose();
      loadedFonts?.dispose();
      return;
    }

    setState(() {
      _fonts = loadedFonts;
      _engine = createdEngine;
      _gpuNotice = notice;
      _loading = false;
    });
  }

  void _updateTuning(SlugTuning next) {
    if (_tuning == next) return;
    setState(() => _tuning = next);
  }

  void _toggleCacheStatusOverlay() {
    final nextMode = _tuning.debugOverlay == .cacheStatus
        ? SlugDebugOverlayMode.none
        : SlugDebugOverlayMode.cacheStatus;
    _updateTuning(_tuning.copyWith(debugOverlay: nextMode));
  }

  void _startBenchmarkSweep() {
    final engine = _engine;
    final fonts = _fonts;
    if (engine == null || engine.isDisposed || fonts == null) return;
    if (_benchmarkRunner?.isRunning ?? false) return;

    _benchmarkRunner?.dispose();
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    final runner = GalleryBenchmarkRunner(
      engine: engine,
      fonts: fonts,
      telemetry: _telemetry,
      tuningProvider: () => _tuning,
      totalFrames: widget.benchmarkFrameCount,
      devicePixelRatio: dpr,
      onProgress: (progress) {
        if (!mounted) return;
        setState(() => _benchmarkProgress = progress);
      },
      onComplete: (report) {
        if (!mounted) return;
        _latestSampleNotifier.value = _telemetry.latest;
        setState(() {
          _benchmarkProgress = null;
          _benchmarkReport = report;
        });
      },
    );
    _benchmarkRunner = runner;
    setState(() {
      _benchmarkProgress = BenchmarkSweepProgress(
        completedFrames: 0,
        totalFrames: widget.benchmarkFrameCount,
        phaseLabel: 'Warming up GPU pipelines...',
      );
    });
    runner.start(this);
  }

  void _cancelBenchmarkSweep() {
    _benchmarkRunner?.cancel();
    setState(() {
      _benchmarkProgress = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final engine = _engine;
    final fonts = _fonts;
    final isBenchRunning = _benchmarkRunner?.isRunning ?? false;

    return Scaffold(
      key: _scaffoldKey,
      endDrawer: StudioDiagnosticDrawer(
        engine: engine,
        fonts: fonts,
        tuning: _tuning,
        latestSampleListenable: _latestSampleNotifier,
        benchmarkProgress: _benchmarkProgress,
        benchmarkReport: _benchmarkReport,
        benchmarkFrameCount: widget.benchmarkFrameCount,
        isBenchmarkRunning: isBenchRunning,
        onTuningChanged: _updateTuning,
        onStartBenchmark: _startBenchmarkSweep,
        onCancelBenchmark: _cancelBenchmarkSweep,
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildTopBar(engine, fonts, isBenchRunning),
            _buildDiagnosticToolbar(engine),
            if (_gpuNotice != null)
              Container(
                color: const Color(0xFF2D1F12),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
                child: Text(
                  _gpuNotice!,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: Color(0xFFFDE68A),
                  ),
                ),
              ),
            if (_benchmarkProgress != null)
              LinearProgressIndicator(
                value: _benchmarkProgress!.fraction,
                minHeight: 3,
              ),
            Expanded(
              child: _loading || fonts == null
                  ? const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(),
                          SizedBox(height: 12),
                          Text('Loading HarfBuzz fonts & GPU shaders...'),
                        ],
                      ),
                    )
                  : switch (_activeTab) {
                      0 => BookCurlTab(
                        engine: engine,
                        fonts: fonts,
                        tuning: _tuning,
                        telemetry: _telemetry,
                      ),
                      1 => CardTabletopTab(
                        engine: engine,
                        fonts: fonts,
                        tuning: _tuning,
                        telemetry: _telemetry,
                        onToggleCacheOverlay: _toggleCacheStatusOverlay,
                      ),
                      2 => KineticHudTab(
                        engine: engine,
                        fonts: fonts,
                        tuning: _tuning,
                        telemetry: _telemetry,
                      ),
                      _ => FontLabTab(
                        engine: engine,
                        fonts: fonts,
                        tuning: _tuning,
                        telemetry: _telemetry,
                      ),
                    },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(
    SlugEngine? engine,
    StudioFontBundle? fonts,
    bool isBenchRunning,
  ) {
    final hasGpu = engine != null && !engine.isDisposed;
    final backendBadge = hasGpu
        ? (engine.backend == .flutterGpuImpeller
              ? 'Impeller flutter_gpu'
              : 'WebGL2 OffscreenCanvas')
        : 'CPU Layout Mode';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: const BoxDecoration(
        color: Color(0xFF121826),
        border: Border(bottom: BorderSide(color: Color(0xFF232E42))),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SlugLabel(
                'flutter_slug Studio ✨',
                engine: engine,
                fontChain: fonts?.serifEmojiChain,
                fontSize: 20.0,
                color: const Color(0xFFF8FAFC),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: hasGpu
                      ? const Color(0xFF0E2F29)
                      : const Color(0xFF332615),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: hasGpu
                        ? const Color(0xFF10B981)
                        : const Color(0xFFF59E0B),
                  ),
                ),
                child: Text(
                  backendBadge,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: hasGpu
                        ? const Color(0xFF6EE7B7)
                        : const Color(0xFFFDE68A),
                  ),
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var i = 0; i < _tabs.length; i++)
                ChoiceChip(
                  key: _tabs[i].key,
                  avatar: Icon(_tabs[i].icon, size: 16),
                  label: Text(
                    _tabs[i].label,
                    style: const TextStyle(fontSize: 12),
                  ),
                  selected: _activeTab == i,
                  onSelected: (_) => setState(() => _activeTab = i),
                ),
            ],
          ),
          FilledButton.tonalIcon(
            key: const Key('toolbar_run_benchmark_btn'),
            onPressed: hasGpu && !isBenchRunning
                ? () {
                    _scaffoldKey.currentState?.openEndDrawer();
                    _startBenchmarkSweep();
                  }
                : null,
            icon: Icon(
              isBenchRunning ? Icons.hourglass_top : Icons.speed,
              size: 16,
            ),
            label: Text(
              isBenchRunning
                  ? 'Sweeping ${_benchmarkProgress?.completedFrames ?? 0}/${widget.benchmarkFrameCount}...'
                  : 'Run ${widget.benchmarkFrameCount}-Frame Bench',
              style: const TextStyle(fontSize: 12),
            ),
          ),
          OutlinedButton.icon(
            key: const Key('toolbar_open_drawer_btn'),
            onPressed: () => _scaffoldKey.currentState?.openEndDrawer(),
            icon: const Icon(Icons.tune, size: 16),
            label: const Text('Diagnostics', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _buildDiagnosticToolbar(SlugEngine? engine) {
    final hasGpu = engine != null && !engine.isDisposed;
    final report = _benchmarkReport;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: const BoxDecoration(
        color: Color(0xFF0F1420),
        border: Border(bottom: BorderSide(color: Color(0xFF1F293B))),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            const Text(
              'Overlay:',
              style: TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8)),
            ),
            const SizedBox(width: 6),
            for (final mode in SlugDebugOverlayMode.values) ...[
              ChoiceChip(
                key: Key('toolbar_overlay_${mode.name}'),
                visualDensity: VisualDensity.compact,
                label: Text(mode.name, style: const TextStyle(fontSize: 11)),
                selected: _tuning.debugOverlay == mode,
                onSelected: (_) =>
                    _updateTuning(_tuning.copyWith(debugOverlay: mode)),
              ),
              const SizedBox(width: 4),
            ],
            const SizedBox(width: 10),
            const Text(
              'Policy:',
              style: TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8)),
            ),
            const SizedBox(width: 6),
            for (final policy in SlugRenderPolicy.values) ...[
              ChoiceChip(
                key: Key('toolbar_policy_${policy.name}'),
                visualDensity: VisualDensity.compact,
                label: Text(policy.name, style: const TextStyle(fontSize: 11)),
                selected: _tuning.renderPolicy == policy,
                onSelected: (_) =>
                    _updateTuning(_tuning.copyWith(renderPolicy: policy)),
              ),
              const SizedBox(width: 4),
            ],
            const SizedBox(width: 10),
            FilterChip(
              key: const Key('toolbar_stem_boost'),
              visualDensity: VisualDensity.compact,
              label: const Text('StemBoost', style: TextStyle(fontSize: 11)),
              selected: _tuning.opticalStemBoost,
              onSelected: (v) =>
                  _updateTuning(_tuning.copyWith(opticalStemBoost: v)),
            ),
            const SizedBox(width: 14),
            RepaintBoundary(
              child: ValueListenableBuilder<SlugFrameSample?>(
                valueListenable: _latestSampleNotifier,
                builder: (context, sample, _) {
                  final readout = report != null
                      ? 'Bench p50/p95/p99: '
                            '${report.summary.cpuEncode.p50Ms.toStringAsFixed(2)}/'
                            '${report.summary.cpuEncode.p95Ms.toStringAsFixed(2)}/'
                            '${report.summary.cpuEncode.p99Ms.toStringAsFixed(2)}ms · '
                            'ring=${report.colorRingTextureCount} · '
                            'retained=${report.retainedSnapshotCount} · '
                            'meshes=${report.cachedMeshCount}'
                      : (sample != null && hasGpu
                            ? 'enc=${sample.cpuEncodeMs.toStringAsFixed(2)}ms · '
                                  'draws=${sample.drawCallCount} · '
                                  'fb=${sample.framebufferWidth}x${sample.framebufferHeight} · '
                                  'ring=${engine.colorRingTextureCount} · '
                                  'retained=${engine.retainedSnapshotCount} · '
                                  'meshes=${engine.cachedMeshCount}'
                            : 'ring=0 · retained=0 · meshes=0');
                  return Text(
                    readout,
                    key: const Key('toolbar_telemetry_readout'),
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontFamily: 'Consolas',
                      color: Color(0xFF93C5FD),
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
