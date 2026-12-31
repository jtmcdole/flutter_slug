import 'package:flutter/foundation.dart';

/// Rendering path taken for a single frame.
enum SlugRenderPath {
  /// Curves evaluated live on the GPU per screen pixel.
  liveVector,

  /// Presented from a retained GPU texture cache.
  retainedCache,
}

/// Active GPU backend executing Slug shaders.
enum SlugGpuBackend {
  /// Native `flutter_gpu` over Impeller (Vulkan, Metal, or GLES/ANGLE).
  flutterGpuImpeller,

  /// Browser WebGL2 `OffscreenCanvas` bridge (Skwasm or CanvasKit).
  webGl2Offscreen,
}

/// Strongly-typed telemetry record captured for a single rendered frame.
@immutable
final class SlugFrameSample {
  /// Creates a frame telemetry sample.
  const SlugFrameSample({
    required this.frameIndex,
    required this.timestamp,
    required this.cpuEncodeMs,
    required this.gpuTimeMs,
    required this.meshBuildMs,
    required this.glyphCount,
    required this.triangleCount,
    required this.drawCallCount,
    required this.framebufferWidth,
    required this.framebufferHeight,
    required this.renderPath,
    required this.backend,
  }) : assert(frameIndex >= 0, 'frameIndex must be non-negative.'),
       assert(cpuEncodeMs >= 0.0, 'cpuEncodeMs must be non-negative.'),
       assert(gpuTimeMs >= 0.0, 'gpuTimeMs must be non-negative.'),
       assert(meshBuildMs >= 0.0, 'meshBuildMs must be non-negative.'),
       assert(glyphCount >= 0, 'glyphCount must be non-negative.'),
       assert(triangleCount >= 0, 'triangleCount must be non-negative.'),
       assert(drawCallCount >= 0, 'drawCallCount must be non-negative.'),
       assert(framebufferWidth >= 0, 'framebufferWidth must be non-negative.'),
       assert(
         framebufferHeight >= 0,
         'framebufferHeight must be non-negative.',
       );

  /// Monotonically increasing rendered frame index.
  final int frameIndex;

  /// Elapsed capture timestamp for this frame.
  final Duration timestamp;

  /// Host CPU command-encoding duration in milliseconds.
  final double cpuEncodeMs;

  /// GPU completion or timer-query duration in milliseconds (`0` when unmeasured).
  final double gpuTimeMs;

  /// Glyph mesh rebuild and upload duration in milliseconds (`0` on cache hit).
  final double meshBuildMs;

  /// Total glyphs submitted in this frame.
  final int glyphCount;

  /// Total triangles submitted in this frame.
  final int triangleCount;

  /// Total GPU draw calls recorded in this frame.
  final int drawCallCount;

  /// Physical framebuffer width in pixels.
  final int framebufferWidth;

  /// Physical framebuffer height in pixels.
  final int framebufferHeight;

  /// Whether this frame used live vector evaluation or a retained cache.
  final SlugRenderPath renderPath;

  /// Active GPU backend for this frame.
  final SlugGpuBackend backend;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugFrameSample &&
            other.frameIndex == frameIndex &&
            other.timestamp == timestamp &&
            other.cpuEncodeMs == cpuEncodeMs &&
            other.gpuTimeMs == gpuTimeMs &&
            other.meshBuildMs == meshBuildMs &&
            other.glyphCount == glyphCount &&
            other.triangleCount == triangleCount &&
            other.drawCallCount == drawCallCount &&
            other.framebufferWidth == framebufferWidth &&
            other.framebufferHeight == framebufferHeight &&
            other.renderPath == renderPath &&
            other.backend == backend);
  }

  @override
  int get hashCode => Object.hash(
    frameIndex,
    timestamp,
    cpuEncodeMs,
    gpuTimeMs,
    meshBuildMs,
    glyphCount,
    triangleCount,
    drawCallCount,
    framebufferWidth,
    framebufferHeight,
    renderPath,
    backend,
  );
}

/// Summary percentiles (`p50`, `p95`, `p99`) in milliseconds for one metric.
@immutable
final class SlugLatencyPercentiles {
  /// Creates latency percentiles in milliseconds.
  const SlugLatencyPercentiles({
    required this.p50Ms,
    required this.p95Ms,
    required this.p99Ms,
  });

  /// Zeroed percentiles returned when no samples have been recorded.
  static const SlugLatencyPercentiles zero = SlugLatencyPercentiles(
    p50Ms: 0.0,
    p95Ms: 0.0,
    p99Ms: 0.0,
  );

  /// Median (50th percentile) duration in milliseconds.
  final double p50Ms;

  /// 95th percentile duration in milliseconds.
  final double p95Ms;

  /// 99th percentile duration in milliseconds.
  final double p99Ms;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugLatencyPercentiles &&
            other.p50Ms == p50Ms &&
            other.p95Ms == p95Ms &&
            other.p99Ms == p99Ms);
  }

  @override
  int get hashCode => Object.hash(p50Ms, p95Ms, p99Ms);

  @override
  String toString() =>
      'SlugLatencyPercentiles(p50: ${p50Ms.toStringAsFixed(3)}ms, '
      'p95: ${p95Ms.toStringAsFixed(3)}ms, '
      'p99: ${p99Ms.toStringAsFixed(3)}ms)';
}

/// Aggregated latency summary over recorded [SlugFrameSample] entries.
@immutable
final class SlugTelemetrySummary {
  /// Creates a telemetry summary.
  const SlugTelemetrySummary({
    required this.sampleCount,
    required this.cpuEncode,
    required this.gpuTime,
    required this.meshBuild,
  });

  /// Empty summary returned when zero samples are present.
  static const SlugTelemetrySummary empty = SlugTelemetrySummary(
    sampleCount: 0,
    cpuEncode: .zero,
    gpuTime: .zero,
    meshBuild: .zero,
  );

  /// Number of frame samples aggregated.
  final int sampleCount;

  /// Host CPU command-encoding percentiles.
  final SlugLatencyPercentiles cpuEncode;

  /// GPU execution time percentiles.
  final SlugLatencyPercentiles gpuTime;

  /// Mesh rebuild/upload percentiles.
  final SlugLatencyPercentiles meshBuild;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugTelemetrySummary &&
            other.sampleCount == sampleCount &&
            other.cpuEncode == cpuEncode &&
            other.gpuTime == gpuTime &&
            other.meshBuild == meshBuild);
  }

  @override
  int get hashCode => Object.hash(sampleCount, cpuEncode, gpuTime, meshBuild);
}

/// Fixed-capacity ring-buffer controller collecting [SlugFrameSample]s.
///
/// Gating capture via [startCapture] / [stopCapture] keeps interactive frames
/// allocation-free when telemetry overlays or benchmarks are inactive.
final class SlugTelemetryController extends ChangeNotifier {
  /// Creates a telemetry controller retaining up to [capacity] recent samples.
  SlugTelemetryController({this.capacity = 2048})
    : _ring = List<SlugFrameSample?>.filled(capacity, null) {
    if (capacity < 1) {
      throw ArgumentError.value(capacity, 'capacity', 'Must be at least 1.');
    }
  }

  /// Maximum number of samples retained in the ring buffer.
  final int capacity;

  final List<SlugFrameSample?> _ring;
  int _writeIndex = 0;
  int _count = 0;
  bool _capturing = false;
  bool _disposed = false;

  /// Whether incoming [recordSample] calls are recorded.
  bool get isCapturing => _capturing;

  /// Number of recorded samples currently stored (`<= capacity`).
  int get sampleCount => _count;

  /// Most recently recorded frame sample, or `null` if empty.
  SlugFrameSample? get latest {
    _checkNotDisposed();
    if (_count == 0) {
      return null;
    }
    final lastIndex = (_writeIndex - 1 + capacity) % capacity;
    return _ring[lastIndex];
  }

  /// Enables sample collection and notifies listeners if state changed.
  void startCapture() {
    _checkNotDisposed();
    if (_capturing) {
      return;
    }
    _capturing = true;
    notifyListeners();
  }

  /// Disables sample collection and notifies listeners if state changed.
  void stopCapture() {
    _checkNotDisposed();
    if (!_capturing) {
      return;
    }
    _capturing = false;
    notifyListeners();
  }

  /// Clears all stored samples without changing [isCapturing].
  void reset() {
    _checkNotDisposed();
    _ring.fillRange(0, capacity, null);
    _writeIndex = 0;
    _count = 0;
    notifyListeners();
  }

  /// Records [sample] into the ring buffer when [isCapturing] is `true`.
  void recordSample(SlugFrameSample sample) {
    _checkNotDisposed();
    if (!_capturing) {
      return;
    }
    _ring[_writeIndex] = sample;
    _writeIndex = (_writeIndex + 1) % capacity;
    if (_count < capacity) {
      _count++;
    }
    notifyListeners();
  }

  /// Returns an immutable chronological snapshot of all retained samples.
  List<SlugFrameSample> snapshot() {
    _checkNotDisposed();
    if (_count == 0) {
      return const [];
    }
    final start = _count == capacity ? _writeIndex : 0;
    return List<SlugFrameSample>.unmodifiable([
      for (var i = 0; i < _count; i++) _ring[(start + i) % capacity]!,
    ]);
  }

  /// Computes `p50`, `p95`, and `p99` latencies across all retained samples.
  SlugTelemetrySummary summarize() {
    _checkNotDisposed();
    if (_count == 0) {
      return .empty;
    }
    final cpu = Float64List(_count);
    final gpu = Float64List(_count);
    final mesh = Float64List(_count);
    final start = _count == capacity ? _writeIndex : 0;
    for (var i = 0; i < _count; i++) {
      final sample = _ring[(start + i) % capacity]!;
      cpu[i] = sample.cpuEncodeMs;
      gpu[i] = sample.gpuTimeMs;
      mesh[i] = sample.meshBuildMs;
    }
    return SlugTelemetrySummary(
      sampleCount: _count,
      cpuEncode: _percentiles(cpu),
      gpuTime: _percentiles(gpu),
      meshBuild: _percentiles(mesh),
    );
  }

  static SlugLatencyPercentiles _percentiles(Float64List values) {
    values.sort();
    return SlugLatencyPercentiles(
      p50Ms: _quantile(values, 0.50),
      p95Ms: _quantile(values, 0.95),
      p99Ms: _quantile(values, 0.99),
    );
  }

  static double _quantile(Float64List sorted, double q) {
    final index = ((sorted.length - 1) * q).round().clamp(0, sorted.length - 1);
    return sorted[index];
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _ring.fillRange(0, capacity, null);
    super.dispose();
  }

  void _checkNotDisposed() {
    if (_disposed) {
      throw StateError('SlugTelemetryController has already been disposed.');
    }
  }
}
