import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_slug/flutter_slug.dart';

import 'font_loader.dart';
import 'step1_plain_text.dart';
import 'step2_kinetic_cascade.dart';
import 'step3_wave_ligatures.dart';
import 'step4_stenciled_curl.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const CodelabApp());
}

/// 4-step interactive `flutter_slug` codelab designed for DartPad and Web.
final class CodelabApp extends StatelessWidget {
  const CodelabApp({this.fontLoader, super.key});

  /// Optional `.ttf` byte loader override used by offline widget tests.
  final FontBytesLoader? fontLoader;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'flutter_slug 4-Step Codelab',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: const Color(0xFF0C1018),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF38BDF8),
          secondary: Color(0xFFFBBF24),
          surface: Color(0xFF131A26),
        ),
      ),
      home: _CodelabShell(fontLoader: fontLoader),
    );
  }
}

final class _CodelabShell extends StatefulWidget {
  const _CodelabShell({required this.fontLoader});

  final FontBytesLoader? fontLoader;

  @override
  State<_CodelabShell> createState() => _CodelabShellState();
}

final class _CodelabShellState extends State<_CodelabShell> {
  final SlugTelemetryController _telemetry = SlugTelemetryController()
    ..startCapture();
  final ValueNotifier<SlugFrameSample?> _latestSample =
      ValueNotifier<SlugFrameSample?>(null);

  SlugEngine? _engine;
  CodelabFonts? _fonts;
  Object? _gpuError;
  Object? _loadError;
  int _step = 0;
  bool _postFrameScheduled = false;

  @override
  void initState() {
    super.initState();
    _telemetry.addListener(_onTelemetry);
    unawaited(_bootstrap());
  }

  void _onTelemetry() {
    if (_postFrameScheduled || !mounted) return;
    _postFrameScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _postFrameScheduled = false;
      if (mounted) _latestSample.value = _telemetry.latest;
    });
  }

  Future<void> _bootstrap() async {
    SlugEngine? engine;
    Object? gpuError;
    try {
      engine = await SlugEngine.create(tuning: .autoRetained);
    } on Object catch (error, stackTrace) {
      gpuError = error;
      debugPrint(
        '[codelab_steps] SlugEngine.create failed: $error\n$stackTrace',
      );
    }

    try {
      final fonts = await loadCodelabFonts(fetchBytes: widget.fontLoader);
      if (!mounted) {
        engine?.dispose();
        fonts.dispose();
        return;
      }
      setState(() {
        _engine = engine;
        _gpuError = gpuError;
        _fonts = fonts;
      });
    } on Object catch (error, stackTrace) {
      engine?.dispose();
      debugPrint('[codelab_steps] Initialization failed: $error\n$stackTrace');
      if (mounted) setState(() => _loadError = error);
    }
  }

  @override
  void dispose() {
    _telemetry.removeListener(_onTelemetry);
    _telemetry.dispose();
    _latestSample.dispose();
    _engine?.dispose();
    _fonts?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loadError case final err?) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Text(
              'Failed to initialize codelab: $err',
              key: const Key('codelab_error_text'),
              style: const TextStyle(color: Color(0xFFFCA5A5)),
            ),
          ),
        ),
      );
    }
    final engine = _engine;
    final fonts = _fonts;
    if (fonts == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final body = switch (_step) {
      0 => Step1PlainText(
        engine: engine,
        gpuError: _gpuError,
        fonts: fonts,
        telemetry: _telemetry,
      ),
      1 => Step2KineticCascade(
        engine: engine,
        gpuError: _gpuError,
        fonts: fonts,
        telemetry: _telemetry,
      ),
      2 => Step3WaveLigatures(
        engine: engine,
        gpuError: _gpuError,
        fonts: fonts,
        telemetry: _telemetry,
      ),
      _ => Step4StenciledCurl(
        engine: engine,
        gpuError: _gpuError,
        fonts: fonts,
        telemetry: _telemetry,
      ),
    };

    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(
              horizontal: 16.0,
              vertical: 12.0,
            ),
            color: const Color(0xFF101622),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12.0,
              runSpacing: 8.0,
              children: [
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(
                      value: 0,
                      label: Text('Step 1', key: Key('codelab_step_0')),
                    ),
                    ButtonSegment(
                      value: 1,
                      label: Text('Step 2', key: Key('codelab_step_1')),
                    ),
                    ButtonSegment(
                      value: 2,
                      label: Text('Step 3', key: Key('codelab_step_2')),
                    ),
                    ButtonSegment(
                      value: 3,
                      label: Text('Step 4', key: Key('codelab_step_3')),
                    ),
                  ],
                  selected: {_step},
                  onSelectionChanged: (s) => setState(() => _step = s.first),
                ),
                ValueListenableBuilder<SlugFrameSample?>(
                  valueListenable: _latestSample,
                  builder: (context, sample, _) {
                    final path = sample?.renderPath.name ?? 'idle';
                    final draws = sample?.drawCallCount ?? 0;
                    final meshMs = (sample?.meshBuildMs ?? 0.0).toStringAsFixed(
                      2,
                    );
                    return Container(
                      key: const Key('codelab_telemetry_bar'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12.0,
                        vertical: 6.0,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF182234),
                        borderRadius: BorderRadius.circular(8.0),
                        border: Border.all(color: const Color(0xFF334155)),
                      ),
                      child: Text(
                        'path=$path  draws=$draws  meshBuildMs=${meshMs}ms',
                        style: const TextStyle(
                          fontSize: 12.0,
                          color: Color(0xFFCBD5E1),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          Expanded(child: body),
        ],
      ),
    );
  }
}
