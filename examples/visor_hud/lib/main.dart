import 'dart:async';
import 'dart:math' as math;

import 'package:core_bus/core_bus.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_slug/flutter_slug.dart';
import 'package:slug_font/slug_font.dart';
import 'package:slug_test_fonts/slug_test_fonts.dart';

import 'src/hud_director.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  registerVisorLicenses();
  runApp(const VisorHudApp());
}

/// Top-level showcase app for the pre-warmed curved visor HUD example.
final class VisorHudApp extends StatelessWidget {
  const VisorHudApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Visor HUD — flutter_slug',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: const Color(0xFF070B14),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF38BDF8),
          secondary: Color(0xFFFBBF24),
          surface: Color(0xFF0D1829),
        ),
      ),
      home: const VisorHudScreen(),
    );
  }
}

/// Interactive combat HUD stage with curved visor panels and damage swarm.
final class VisorHudScreen extends StatefulWidget {
  const VisorHudScreen({super.key});

  @override
  State<VisorHudScreen> createState() => _VisorHudScreenState();
}

final class _VisorHudScreenState extends State<VisorHudScreen>
    with SingleTickerProviderStateMixin {
  static const _hudTuning = SlugTuning(
    renderPolicy: .alwaysLiveVector,
    maxCachedMeshes: 64,
  );

  final EventBus _bus = EventBus();
  final SlugTelemetryController _telemetry = SlugTelemetryController()
    ..startCapture();
  final math.Random _rng = math.Random(42);
  late final Ticker _ticker;

  SlugEngine? _engine;
  SlugFontFace? _firaFace;
  SlugFontFace? _emojiFace;
  HudSlugDirector? _director;
  Object? _gpuError;
  Object? _loadError;

  bool _autoFire = false;
  int _ammo = 120;
  int _shieldPct = 100;
  int _wave = 1;
  Duration _lastAutoFire = Duration.zero;
  Size _stageSize = const Size(1280.0, 720.0);

  @override
  void initState() {
    super.initState();
    registerVisorLicenses();
    _ticker = createTicker(_onTick)..start();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    SlugEngine? engine;
    Object? gpuError;
    try {
      engine = await SlugEngine.create(tuning: _hudTuning);
    } on Object catch (error, stackTrace) {
      gpuError = error;
      debugPrint('[visor_hud] SlugEngine.create failed: $error\n$stackTrace');
    }

    try {
      final firaData = await rootBundle.load(
        SlugTestFonts.assetPath(SlugTestFonts.firaCode),
      );
      final emojiData = await rootBundle.load(
        SlugTestFonts.assetPath(SlugTestFonts.notoColrV1),
      );
      final fira = await SlugFontFace.loadFromBytes(
        firaData.buffer.asUint8List(
          firaData.offsetInBytes,
          firaData.lengthInBytes,
        ),
      );
      final emoji = await SlugFontFace.loadFromBytes(
        emojiData.buffer.asUint8List(
          emojiData.offsetInBytes,
          emojiData.lengthInBytes,
        ),
      );

      if (!mounted) {
        engine?.dispose();
        fira.dispose();
        emoji.dispose();
        return;
      }

      // Seed replay before director mounts to verify instant hydration.
      visorStateEvent.post(
        _bus,
        VisorTelemetry(ammo: _ammo, shieldPct: _shieldPct, wave: _wave),
      );
      final director = HudSlugDirector(
        bus: _bus,
        engine: engine,
        hudChain: SlugFontChain(primary: fira, fallbacks: [emoji]),
      );

      setState(() {
        _engine = engine;
        _gpuError = gpuError;
        _firaFace = fira;
        _emojiFace = emoji;
        _director = director;
      });
    } on Object catch (error, stackTrace) {
      engine?.dispose();
      debugPrint('[visor_hud] Initialization failed: $error\n$stackTrace');
      if (mounted) {
        setState(() => _loadError = error);
      }
    }
  }

  void _onTick(Duration elapsed) {
    final director = _director;
    if (director == null) return;
    if (_autoFire && (elapsed - _lastAutoFire).inMilliseconds >= 220) {
      _lastAutoFire = elapsed;
      final cx = _stageSize.width * (0.28 + _rng.nextDouble() * 0.44);
      final cy = _stageSize.height * (0.28 + _rng.nextDouble() * 0.36);
      _fireBurst(Offset(cx, cy));
    }
    director.tick(elapsed);
  }

  void _fireBurst(Offset origin) {
    if (_director == null) return;
    for (var i = 0; i < 3; i++) {
      final isCrit = _rng.nextDouble() < 0.34;
      final amount = isCrit ? 280 + _rng.nextInt(540) : 45 + _rng.nextInt(140);
      final jitter = Offset(
        (_rng.nextDouble() - 0.5) * 90.0,
        (_rng.nextDouble() - 0.5) * 44.0,
      );
      combatDamageEvent.post(
        _bus,
        DamageDealt(
          amount: amount,
          screenOrigin: origin + jitter,
          isCrit: isCrit,
        ),
      );
    }
    _ammo = _ammo <= 3 ? 120 : _ammo - 3;
    _shieldPct = _shieldPct <= 18
        ? 100
        : _shieldPct - (_rng.nextBool() ? 2 : 0);
    if (_ammo == 120) _wave++;
    visorStateEvent.post(
      _bus,
      VisorTelemetry(ammo: _ammo, shieldPct: _shieldPct, wave: _wave),
    );
  }

  @override
  void dispose() {
    _ticker.dispose();
    _director?.dispose();
    _engine?.dispose();
    _firaFace?.dispose();
    _emojiFace?.dispose();
    _telemetry.dispose();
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
              'Failed to initialize visor_hud: $err',
              key: const Key('visor_error_text'),
              style: const TextStyle(color: Color(0xFFFCA5A5)),
            ),
          ),
        ),
      );
    }

    final engine = _engine;
    final director = _director;
    if (director == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) {
          _stageSize = constraints.biggest;
          return Stack(
            fit: StackFit.expand,
            children: [
              const CustomPaint(painter: _StarfieldReticlePainter()),
              GestureDetector(
                key: const Key('visor_stage_tap'),
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => _fireBurst(d.localPosition),
                child: SizedBox.expand(
                  child: engine != null
                      ? AnimatedBuilder(
                          animation: director,
                          builder: (context, _) => SizedBox.expand(
                            child: SlugScene(
                              key: const Key('visor_slug_scene'),
                              engine: engine,
                              tuning: _hudTuning,
                              telemetry: _telemetry,
                              layers: director.buildLayers(_stageSize),
                            ),
                          ),
                        )
                      : Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24.0),
                            child: Text(
                              'SlugEngine unavailable: $_gpuError\n'
                              'Run with --enable-impeller --enable-flutter-gpu (native) or --wasm (web).',
                              key: const Key('visor_gpu_notice'),
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Color(0xFFFCD34D)),
                            ),
                          ),
                        ),
                ),
              ),
              Positioned(
                left: 16.0,
                right: 16.0,
                bottom: 14.0,
                child: AnimatedBuilder(
                  animation: director,
                  builder: (context, _) {
                    final sample = _telemetry.latest;
                    final draws = sample?.drawCallCount ?? 0;
                    final meshMs =
                        sample?.meshBuildMs.toStringAsFixed(2) ?? '0.00';
                    final uploads = director.midCombatAtlasUploads;
                    return Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12.0,
                      runSpacing: 8.0,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FilledButton.icon(
                              key: const Key('visor_fire_btn'),
                              onPressed: () => _fireBurst(
                                Offset(
                                  _stageSize.width * 0.5,
                                  _stageSize.height * 0.48,
                                ),
                              ),
                              icon: const Icon(Icons.bolt, size: 18.0),
                              label: const Text('Fire Burst'),
                            ),
                            const SizedBox(width: 10.0),
                            FilterChip(
                              key: const Key('visor_autofire_toggle'),
                              selected: _autoFire,
                              label: const Text('Auto-Fire'),
                              onSelected: (v) => setState(() => _autoFire = v),
                            ),
                          ],
                        ),
                        Container(
                          key: const Key('visor_telemetry_pill'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12.0,
                            vertical: 6.0,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xCC0D1829),
                            borderRadius: BorderRadius.circular(8.0),
                            border: Border.all(color: const Color(0x5538BDF8)),
                          ),
                          child: Text(
                            'active=${director.activeCalloutCount}  '
                            'spawns=${director.totalSpawns}  '
                            'draws=$draws  mesh=${meshMs}ms  '
                            'midCombatAtlasUploads=$uploads  '
                            '(tap anywhere to fire)',
                            style: const TextStyle(
                              fontSize: 12.0,
                              color: Color(0xFFCBD5E1),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

final class _StarfieldReticlePainter extends CustomPainter {
  const _StarfieldReticlePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()
      ..shader = const RadialGradient(
        colors: [Color(0xFF0E1B33), Color(0xFF070B14)],
        radius: 0.95,
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, bg);

    final starPaint = Paint();
    for (var i = 0; i < 84; i++) {
      final fx = ((i * 73 + 19) % 97) / 97.0;
      final fy = ((i * 41 + 11) % 89) / 89.0;
      final r = (i % 4 == 0) ? 1.8 : 1.0;
      starPaint.color = Color.fromARGB(90 + (i % 5) * 32, 186, 230, 253);
      canvas.drawCircle(
        Offset(fx * size.width, fy * size.height),
        r,
        starPaint,
      );
    }

    final center = size.center(Offset.zero);
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..color = const Color(0x4438BDF8);
    canvas.drawCircle(center, 74.0, ringPaint);
    canvas.drawCircle(center, 26.0, ringPaint);
    canvas.drawLine(
      center + const Offset(-104.0, 0.0),
      center + const Offset(-34.0, 0.0),
      ringPaint,
    );
    canvas.drawLine(
      center + const Offset(34.0, 0.0),
      center + const Offset(104.0, 0.0),
      ringPaint,
    );
    canvas.drawLine(
      center + const Offset(0.0, -48.0),
      center + const Offset(0.0, -30.0),
      ringPaint,
    );
    canvas.drawLine(
      center + const Offset(0.0, 30.0),
      center + const Offset(0.0, 48.0),
      ringPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _StarfieldReticlePainter oldDelegate) => false;
}
