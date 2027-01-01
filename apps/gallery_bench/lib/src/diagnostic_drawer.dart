import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_slug/flutter_slug.dart';
import 'package:material_ui/material_ui.dart';

import 'benchmark_runner.dart';
import 'studio_assets.dart';
import 'studio_widgets.dart';

/// Collapsible diagnostic and 600-frame Perfetto benchmark drawer shared
/// across all showcase tabs.
final class StudioDiagnosticDrawer extends StatelessWidget {
  /// Creates the studio diagnostic and benchmark drawer.
  const StudioDiagnosticDrawer({
    required this.engine,
    required this.fonts,
    required this.tuning,
    required this.latestSampleListenable,
    required this.benchmarkProgress,
    required this.benchmarkReport,
    required this.benchmarkFrameCount,
    required this.isBenchmarkRunning,
    required this.onTuningChanged,
    required this.onStartBenchmark,
    required this.onCancelBenchmark,
    super.key,
  });

  /// Active shared GPU engine, or `null` if unavailable.
  final SlugEngine? engine;

  /// Loaded studio font bundle for GPU-rendered headers and readouts.
  final StudioFontBundle? fonts;

  /// Current global rendering tuning.
  final SlugTuning tuning;

  /// Live listenable emitting the most recent telemetry sample without
  /// triggering full-studio rebuilds.
  final ValueListenable<SlugFrameSample?> latestSampleListenable;

  /// Active sweep progress while benchmarking, or `null` when idle.
  final BenchmarkSweepProgress? benchmarkProgress;

  /// Most recent completed benchmark report, or `null` before first run.
  final GalleryBenchmarkReport? benchmarkReport;

  /// Frame count displayed on the benchmark trigger button (default `600`).
  final int benchmarkFrameCount;

  /// Whether a benchmark sweep is currently executing.
  final bool isBenchmarkRunning;

  /// Callback updating the studio's global [SlugTuning].
  final ValueChanged<SlugTuning> onTuningChanged;

  /// Starts the automated multi-deformer benchmark sweep.
  final VoidCallback onStartBenchmark;

  /// Cancels an active benchmark sweep.
  final VoidCallback onCancelBenchmark;

  @override
  Widget build(BuildContext context) {
    final activeEngine = engine;
    final hasGpu = activeEngine != null && !activeEngine.isDisposed;
    final report = benchmarkReport;
    final progress = benchmarkProgress;

    return Drawer(
      width: 410,
      backgroundColor: const Color(0xFF111622),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: SlugLabel(
                      'Diagnostics & Benchmark',
                      engine: activeEngine,
                      fontChain: fonts?.codeEmojiChain,
                      fontSize: 16.0,
                      color: const Color(0xFFF8FAFC),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close diagnostics',
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              StudioControlCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SlugLabel(
                      'Perfetto Sweep Benchmark',
                      engine: activeEngine,
                      fontChain: fonts?.codeEmojiChain,
                      fontSize: 13.5,
                      color: const Color(0xFFFBBF24),
                    ),
                    const SizedBox(height: 8),
                    if (!isBenchmarkRunning)
                      FilledButton.icon(
                        key: const Key('drawer_run_benchmark_btn'),
                        onPressed: hasGpu ? onStartBenchmark : null,
                        icon: const Icon(Icons.speed, size: 18),
                        label: Text(
                          'Run $benchmarkFrameCount-Frame Bench',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      )
                    else
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          LinearProgressIndicator(
                            value: progress?.fraction,
                            minHeight: 6,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            progress == null
                                ? 'Warming up pipelines...'
                                : '${progress.completedFrames}/${progress.totalFrames} · ${progress.phaseLabel}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFF94A3B8),
                            ),
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: onCancelBenchmark,
                            icon: const Icon(Icons.stop, size: 16),
                            label: const Text('Cancel Sweep'),
                          ),
                        ],
                      ),
                    if (report != null) ...[
                      const SizedBox(height: 12),
                      const Divider(height: 1, color: Color(0xFF28354D)),
                      const SizedBox(height: 10),
                      Text(
                        key: const Key('benchmark_report_header'),
                        '${report.totalFrames} frames · ${report.effectiveFps.toStringAsFixed(1)} FPS '
                        '(${report.framebufferWidth}x${report.framebufferHeight})',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF34D399),
                        ),
                      ),
                      const SizedBox(height: 8),
                      _PercentileTable(report: report),
                      const SizedBox(height: 8),
                      _MetricRow(
                        label: 'drawCallCount (avg / last)',
                        value:
                            '${report.avgDrawCallCount.toStringAsFixed(2)} / ${report.lastDrawCallCount}',
                      ),
                      _MetricRow(
                        label: 'colorRingTextureCount',
                        value: '${report.colorRingTextureCount}',
                      ),
                      _MetricRow(
                        label: 'retainedSnapshotCount',
                        value: '${report.retainedSnapshotCount}',
                      ),
                      _MetricRow(
                        label: 'cachedMeshCount',
                        value: '${report.cachedMeshCount}',
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              StudioControlCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Debug Overlay (SlugDebugOverlayMode)',
                      style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final mode in SlugDebugOverlayMode.values)
                          ChoiceChip(
                            key: Key('drawer_overlay_${mode.name}'),
                            label: Text(
                              '.${mode.name}',
                              style: const TextStyle(fontSize: 11),
                            ),
                            selected: tuning.debugOverlay == mode,
                            onSelected: (_) => onTuningChanged(
                              tuning.copyWith(debugOverlay: mode),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Render Policy (SlugRenderPolicy)',
                      style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final policy in SlugRenderPolicy.values)
                          ChoiceChip(
                            key: Key('drawer_policy_${policy.name}'),
                            label: Text(
                              '.${policy.name}',
                              style: const TextStyle(fontSize: 11),
                            ),
                            selected: tuning.renderPolicy == policy,
                            onSelected: (_) => onTuningChanged(
                              tuning.copyWith(renderPolicy: policy),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      key: const Key('drawer_optical_stem_boost'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text(
                        'Optical Stem Boost',
                        style: TextStyle(fontSize: 13),
                      ),
                      subtitle: const Text(
                        'Subtle stem weight compensation at small sizes',
                        style: TextStyle(
                          fontSize: 11,
                          color: Color(0xFF94A3B8),
                        ),
                      ),
                      value: tuning.opticalStemBoost,
                      onChanged: (v) =>
                          onTuningChanged(tuning.copyWith(opticalStemBoost: v)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              StudioControlCard(
                child: RepaintBoundary(
                  child: ValueListenableBuilder<SlugFrameSample?>(
                    valueListenable: latestSampleListenable,
                    builder: (context, sample, _) {
                      final liveLine = sample == null
                          ? 'Live: awaiting GPU frame...'
                          : 'enc=${sample.cpuEncodeMs.toStringAsFixed(2)}ms · '
                                'gpu=${sample.gpuTimeMs.toStringAsFixed(2)}ms · '
                                'draws=${sample.drawCallCount} · '
                                '${sample.framebufferWidth}x${sample.framebufferHeight} · '
                                '${sample.renderPath.name}';
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SlugLabel(
                            'Live Engine Telemetry',
                            engine: activeEngine,
                            fontChain: fonts?.codeEmojiChain,
                            fontSize: 13.5,
                            color: const Color(0xFF7DD3FC),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            liveLine,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontFamily: 'Consolas',
                              color: Color(0xFFE2E8F0),
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(height: 10),
                          _MetricRow(
                            label: 'GPU Backend',
                            value: hasGpu
                                ? activeEngine.backend.name
                                : 'Unavailable',
                          ),
                          _MetricRow(
                            label: 'Color Ring',
                            value: hasGpu
                                ? '${activeEngine.colorRingTextureCount} / ${tuning.colorRingSlots}'
                                : '-',
                          ),
                          _MetricRow(
                            label: 'Retained Snapshots',
                            value: hasGpu
                                ? '${activeEngine.retainedSnapshotCount}'
                                : '-',
                          ),
                          _MetricRow(
                            label: 'Cached Meshes (LRU)',
                            value: hasGpu
                                ? '${activeEngine.cachedMeshCount} / ${tuning.maxCachedMeshes}'
                                : '-',
                          ),
                          _MetricRow(
                            label: 'Stencil Buffers',
                            value: hasGpu
                                ? '${activeEngine.stencilTextureCount} / 1'
                                : '-',
                          ),
                          _MetricRow(
                            label: 'Atlas Uploads (full/delta)',
                            value: hasGpu
                                ? '${activeEngine.fullAtlasUploadCount} / ${activeEngine.deltaAtlasUploadCount}'
                                : '-',
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const Key('drawer_licenses_btn'),
                onPressed: () {
                  showLicensePage(
                    context: context,
                    applicationName: 'flutter_slug Gallery & Bench',
                    applicationVersion: '0.1.0',
                  );
                },
                icon: const Icon(Icons.description_outlined, size: 18),
                label: const Text('Open-Source & Font Licenses'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _PercentileTable extends StatelessWidget {
  const _PercentileTable({required this.report});

  final GalleryBenchmarkReport report;

  @override
  Widget build(BuildContext context) {
    final s = report.summary;
    return Table(
      columnWidths: const {
        0: FlexColumnWidth(1.5),
        1: FlexColumnWidth(1),
        2: FlexColumnWidth(1),
        3: FlexColumnWidth(1),
      },
      children: [
        const TableRow(
          children: [
            _Cell('Metric (ms)', bold: true, muted: true),
            _Cell('p50', bold: true, muted: true, right: true),
            _Cell('p95', bold: true, muted: true, right: true),
            _Cell('p99', bold: true, muted: true, right: true),
          ],
        ),
        _row('cpuEncodeMs', s.cpuEncode),
        _row('gpuTimeMs', s.gpuTime),
        _row('meshBuildMs', s.meshBuild),
      ],
    );
  }

  TableRow _row(String label, SlugLatencyPercentiles p) {
    return TableRow(
      children: [
        _Cell(label),
        _Cell(p.p50Ms.toStringAsFixed(3), right: true),
        _Cell(p.p95Ms.toStringAsFixed(3), right: true),
        _Cell(p.p99Ms.toStringAsFixed(3), right: true),
      ],
    );
  }
}

final class _Cell extends StatelessWidget {
  const _Cell(
    this.text, {
    this.bold = false,
    this.muted = false,
    this.right = false,
  });

  final String text;
  final bool bold;
  final bool muted;
  final bool right;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Text(
        text,
        textAlign: right ? TextAlign.right : TextAlign.left,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
          color: muted ? const Color(0xFF94A3B8) : const Color(0xFFE2E8F0),
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

final class _MetricRow extends StatelessWidget {
  const _MetricRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8)),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: const TextStyle(
              fontSize: 11.5,
              color: Color(0xFFE2E8F0),
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
