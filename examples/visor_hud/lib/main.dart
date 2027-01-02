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

/// Top-level showcase app for the *Elite Dangerous*-style 3D cockpit HUD.
final class VisorHudApp extends StatelessWidget {
  const VisorHudApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Visor HUD — flutter_slug',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: const Color(0xFF04060B),
        colorScheme: const ColorScheme.dark(
          primary: kEliteAmber,
          secondary: kEliteCyan,
          surface: Color(0xFF120A04),
        ),
      ),
      home: const VisorHudScreen(),
    );
  }
}

final class _SpaceTarget {
  _SpaceTarget({
    required this.callsign,
    required this.baseNorm,
    required this.phase,
    required this.radius,
    required this.hullPct,
    required this.rangeKm,
  });

  final String callsign;
  final Offset baseNorm;
  final double phase;
  final double radius;
  int hullPct;
  double rangeKm;

  Offset screenPos(Size stage, double t, Offset headLook) {
    final dx = math.sin(t * 0.65 + phase) * 0.08;
    final dy = math.cos(t * 0.52 + phase * 1.4) * 0.055;
    return Offset(
      stage.width * (baseNorm.dx + dx) - headLook.dx * 16.0,
      stage.height * (baseNorm.dy + dy) - headLook.dy * 12.0,
    );
  }
}

final class _LaserTracer {
  const _LaserTracer({
    required this.targetPos,
    required this.spawnTime,
    required this.isCrit,
  });

  final Offset targetPos;
  final Duration spawnTime;
  final bool isCrit;
}

/// Interactive 3D holographic space cockpit stage with shootable targets.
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
  final ValueNotifier<double> _timeSec = ValueNotifier<double>(0.0);
  late final Ticker _ticker;

  final List<_SpaceTarget> _targets = [
    _SpaceTarget(
      callsign: 'COBRA MK-III',
      baseNorm: const Offset(0.42, 0.44),
      phase: 0.3,
      radius: 26.0,
      hullPct: 94,
      rangeKm: 1.42,
    ),
    _SpaceTarget(
      callsign: 'VIPER-04',
      baseNorm: const Offset(0.61, 0.39),
      phase: 2.1,
      radius: 22.0,
      hullPct: 86,
      rangeKm: 1.88,
    ),
    _SpaceTarget(
      callsign: 'ASP-SCOUT',
      baseNorm: const Offset(0.51, 0.56),
      phase: 4.0,
      radius: 28.0,
      hullPct: 100,
      rangeKm: 2.15,
    ),
    _SpaceTarget(
      callsign: 'ROCK-7B',
      baseNorm: const Offset(0.35, 0.58),
      phase: 5.2,
      radius: 20.0,
      hullPct: 78,
      rangeKm: 0.96,
    ),
  ];
  final List<_LaserTracer> _lasers = [];
  final List<({Duration fireAt, int targetIndex, Offset? manualPos})>
  _shotQueue = [];

  SlugEngine? _engine;
  SlugFontFace? _firaFace;
  SlugFontFace? _emojiFace;
  HudSlugDirector? _director;
  Object? _gpuError;
  Object? _loadError;

  bool _autoFire = false;
  int _lockedIndex = 0;
  int _ammo = 120;
  int _shieldPct = 98;
  final int _fuelPct = 88;
  Duration _now = Duration.zero;
  Duration _lastAutoShot = Duration.zero;
  Offset _headLook = Offset.zero;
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

      _postShipState();
      commsLogEvent.post(_bus, '[SYS] CANOPY HUD ONLINE');
      commsLogEvent.post(_bus, '[NAV] 4 CONTACTS IN SECTOR');
      commsLogEvent.post(_bus, '[WEP] PULSE LASERS ARMED');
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
      if (mounted) setState(() => _loadError = error);
    }
  }

  void _postShipState() {
    final target = _targets[_lockedIndex];
    visorStateEvent.post(
      _bus,
      VisorTelemetry(
        ammo: _ammo,
        shieldPct: _shieldPct,
        fuelPct: _fuelPct,
        sysPips: 2,
        engPips: 3,
        wepPips: 4,
        targetName: target.callsign,
        targetHullPct: target.hullPct,
        targetRangeKm: target.rangeKm,
        targetStatus: target.hullPct > 30 ? 'HOSTILE' : 'CRITICAL',
        headingDeg: (270 + (_headLook.dx * 24).round()) % 360,
        pitchDeg: (-_headLook.dy * 18).round(),
      ),
    );
  }

  void _enqueueBurst({Offset? manualPos}) {
    for (var i = 0; i < 3; i++) {
      final targetIdx = (_lockedIndex + i) % _targets.length;
      _shotQueue.add((
        fireAt: _now + Duration(milliseconds: i * 135),
        targetIndex: targetIdx,
        manualPos: i == 0 ? manualPos : null,
      ));
    }
  }

  void _executeShot(int targetIndex, Offset? manualPos) {
    final target = _targets[targetIndex];
    _lockedIndex = targetIndex;
    final pos =
        manualPos ?? target.screenPos(_stageSize, _timeSec.value, _headLook);
    final isCrit = _rng.nextDouble() < 0.35;
    final dmg = isCrit ? 240 + _rng.nextInt(380) : 55 + _rng.nextInt(125);
    final angle = -math.pi * 0.85 + _rng.nextDouble() * math.pi * 0.7;
    final jitter = Offset(
      (_rng.nextDouble() - 0.5) * 44.0,
      (_rng.nextDouble() - 0.5) * 44.0,
    );
    final vel = Offset(math.cos(angle) * 58.0, math.sin(angle) * 34.0);

    _lasers.add(_LaserTracer(targetPos: pos, spawnTime: _now, isCrit: isCrit));
    target.hullPct = target.hullPct <= 14
        ? 100
        : target.hullPct - (isCrit ? 18 : 9);
    _ammo = _ammo <= 1 ? 120 : _ammo - 1;
    _shieldPct = _shieldPct <= 24
        ? 100
        : _shieldPct - (_rng.nextBool() ? 1 : 0);

    combatDamageEvent.post(
      _bus,
      DamageDealt(
        amount: dmg,
        screenOrigin: pos + jitter,
        velocity: vel,
        isCrit: isCrit,
      ),
    );
    if (isCrit) {
      commsLogEvent.post(_bus, '[HIT] ${target.callsign} -$dmg CRIT');
    }
    _postShipState();
  }

  void _onTick(Duration elapsed) {
    _now = elapsed;
    _timeSec.value = elapsed.inMicroseconds / 1e6;
    final director = _director;
    if (director == null) return;

    if (_autoFire && (elapsed - _lastAutoShot).inMilliseconds >= 145) {
      _lastAutoShot = elapsed;
      _executeShot((_lockedIndex + 1) % _targets.length, null);
    }
    while (_shotQueue.isNotEmpty && _shotQueue.first.fireAt <= elapsed) {
      final shot = _shotQueue.removeAt(0);
      _executeShot(shot.targetIndex, shot.manualPos);
    }
    _lasers.removeWhere((l) => (elapsed - l.spawnTime).inMilliseconds >= 190);
    if (_telemetry.latest case final sample?) {
      director.updateEngineTelemetry(
        draws: sample.drawCallCount,
        meshMs: sample.meshBuildMs,
      );
    }
    director.tick(elapsed);
  }

  void _onTapStage(Offset pos) {
    var nearest = _lockedIndex;
    var bestDist = double.infinity;
    for (var i = 0; i < _targets.length; i++) {
      final d =
          (pos - _targets[i].screenPos(_stageSize, _timeSec.value, _headLook))
              .distance;
      if (d < bestDist) {
        bestDist = d;
        nearest = i;
      }
    }
    _lockedIndex = nearest;
    _executeShot(nearest, bestDist < 68.0 ? null : pos);
  }

  void _onHover(Offset localPos) {
    final nx = ((localPos.dx / _stageSize.width) * 2.0 - 1.0).clamp(-1.0, 1.0);
    final ny = ((localPos.dy / _stageSize.height) * 2.0 - 1.0).clamp(-1.0, 1.0);
    _headLook = Offset(nx, ny);
    _director?.setHeadLook(_headLook);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _timeSec.dispose();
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
          child: Text(
            'Failed to initialize visor_hud: $err',
            key: const Key('visor_error_text'),
            style: const TextStyle(color: Color(0xFFFCA5A5)),
          ),
        ),
      );
    }
    final director = _director;
    if (director == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) {
          _stageSize = constraints.biggest;
          return MouseRegion(
            onHover: (e) => _onHover(e.localPosition),
            onExit: (_) {
              _headLook = Offset.zero;
              director.setHeadLook(Offset.zero);
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                ValueListenableBuilder<double>(
                  valueListenable: _timeSec,
                  builder: (context, t, _) => CustomPaint(
                    painter: _CockpitSpacePainter(
                      timeSec: t,
                      now: _now,
                      headLook: _headLook,
                      targets: _targets,
                      lockedIndex: _lockedIndex,
                      lasers: _lasers,
                    ),
                  ),
                ),
                GestureDetector(
                  key: const Key('visor_stage_tap'),
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => _onTapStage(d.localPosition),
                  child: _engine != null
                      ? AnimatedBuilder(
                          animation: director,
                          builder: (context, _) => SlugScene(
                            key: const Key('visor_slug_scene'),
                            engine: _engine,
                            tuning: _hudTuning,
                            telemetry: _telemetry,
                            layers: director.buildLayers(_stageSize),
                          ),
                        )
                      : Center(
                          child: Text(
                            'SlugEngine unavailable: $_gpuError',
                            key: const Key('visor_gpu_notice'),
                            style: const TextStyle(color: Color(0xFFFCD34D)),
                          ),
                        ),
                ),
                Positioned(
                  left: 16.0,
                  right: 16.0,
                  bottom: 12.0,
                  child: AnimatedBuilder(
                    animation: director,
                    builder: (context, _) {
                      final s = _telemetry.latest;
                      return Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          FilledButton.icon(
                            key: const Key('visor_fire_btn'),
                            onPressed: _enqueueBurst,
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
                          const SizedBox(width: 14.0),
                          Container(
                            key: const Key('visor_telemetry_pill'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10.0,
                              vertical: 5.0,
                            ),
                            decoration: BoxDecoration(
                              color: kObsidianGlass,
                              borderRadius: BorderRadius.circular(8.0),
                              border: Border.all(
                                color: const Color(0x66FF7A00),
                              ),
                            ),
                            child: Text(
                              'active=${director.activeCalloutCount}  '
                              'spawns=${director.totalSpawns}  '
                              'draws=${s?.drawCallCount ?? 0}  '
                              'mesh=${(s?.meshBuildMs ?? 0.0).toStringAsFixed(2)}ms  '
                              'midCombatAtlasUploads=${director.midCombatAtlasUploads}',
                              style: const TextStyle(
                                fontSize: 12.0,
                                color: Color(0xFFFED7AA),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

final class _CockpitSpacePainter extends CustomPainter {
  const _CockpitSpacePainter({
    required this.timeSec,
    required this.now,
    required this.headLook,
    required this.targets,
    required this.lockedIndex,
    required this.lasers,
  });

  final double timeSec;
  final Duration now;
  final Offset headLook;
  final List<_SpaceTarget> targets;
  final int lockedIndex;
  final List<_LaserTracer> lasers;

  @override
  void paint(Canvas canvas, Size size) {
    final vp = Offset(
      size.width * 0.5 - headLook.dx * 24.0,
      size.height * 0.48 - headLook.dy * 18.0,
    );
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0xFF0E1422), Color(0xFF04060B)],
          radius: 0.9,
        ).createShader(Offset.zero & size),
    );

    // Radial streaming warp stars.
    final starPaint = Paint()..strokeCap = StrokeCap.round;
    final maxR = math.max(size.width, size.height) * 0.72;
    for (var i = 0; i < 110; i++) {
      final angle = (i * 2.399963) % (math.pi * 2.0);
      final depth = ((i / 110.0) + timeSec * 0.22) % 1.0;
      final r0 = depth * depth * maxR;
      final r1 = math.min(maxR, r0 + 4.0 + depth * 26.0);
      starPaint
        ..strokeWidth = 0.8 + depth * 1.4
        ..color = Color.fromARGB((45 + depth * 185).round(), 210, 232, 255);
      canvas.drawLine(
        vp + Offset(math.cos(angle) * r0, math.sin(angle) * r0),
        vp + Offset(math.cos(angle) * r1, math.sin(angle) * r1),
        starPaint,
      );
    }

    // Center canopy reticle & subtle cockpit struts.
    final hudPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..color = const Color(0x55FF7A00);
    canvas.drawCircle(vp, 56.0, hudPaint);
    canvas.drawCircle(vp, 18.0, hudPaint);
    canvas.drawLine(
      vp + const Offset(-78, 0),
      vp + const Offset(-26, 0),
      hudPaint,
    );
    canvas.drawLine(
      vp + const Offset(26, 0),
      vp + const Offset(78, 0),
      hudPaint,
    );

    // Drifting 3D wireframe octahedron targets + amber target-lock diamond.
    for (var i = 0; i < targets.length; i++) {
      final target = targets[i];
      final c = target.screenPos(size, timeSec, headLook);
      final locked = i == lockedIndex;
      _drawWireframeShip(
        canvas,
        c,
        target.radius,
        timeSec + target.phase,
        locked,
      );
      if (locked) {
        final d = target.radius + 12.0;
        final lockPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..color = kEliteAmber;
        final path = Path()
          ..moveTo(c.dx, c.dy - d)
          ..lineTo(c.dx + d, c.dy)
          ..lineTo(c.dx, c.dy + d)
          ..lineTo(c.dx - d, c.dy)
          ..close();
        canvas.drawPath(path, lockPaint);
      }
    }

    // Twin hardpoint laser streaks converging on hit target.
    final leftGun = Offset(size.width * 0.18, size.height * 0.96);
    final rightGun = Offset(size.width * 0.82, size.height * 0.96);
    for (final laser in lasers) {
      final age = ((now - laser.spawnTime).inMilliseconds / 190.0).clamp(
        0.0,
        1.0,
      );
      final alpha = ((1.0 - age) * 230).round().clamp(0, 255);
      final beamColor = laser.isCrit
          ? Color.fromARGB(alpha, 255, 191, 36)
          : Color.fromARGB(alpha, 255, 122, 0);
      final beam = Paint()
        ..strokeWidth = laser.isCrit ? 3.0 : 2.0
        ..color = beamColor;
      canvas.drawLine(leftGun, laser.targetPos, beam);
      canvas.drawLine(rightGun, laser.targetPos, beam);
      canvas.drawCircle(
        laser.targetPos,
        6.0 + age * 18.0,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = beamColor,
      );
    }
  }

  void _drawWireframeShip(
    Canvas canvas,
    Offset center,
    double r,
    double spin,
    bool locked,
  ) {
    final cosY = math.cos(spin * 0.9);
    final sinY = math.sin(spin * 0.9);
    final cosX = math.cos(spin * 0.5);
    final sinX = math.sin(spin * 0.5);
    const rawVerts = [
      (0.0, 0.0, 1.2),
      (-1.0, 0.0, -0.4),
      (1.0, 0.0, -0.4),
      (0.0, -0.45, -0.3),
      (0.0, 0.45, -0.3),
    ];
    final pts = <Offset>[
      for (final (vx, vy, vz) in rawVerts)
        () {
          final x1 = vx * cosY - vz * sinY;
          final z1 = vx * sinY + vz * cosY;
          final y2 = vy * cosX - z1 * sinX;
          final z2 = vy * sinX + z1 * cosX;
          final s = r * (2.6 / (3.2 - z2));
          return center + Offset(x1 * s, y2 * s);
        }(),
    ];
    const edges = [
      (0, 1),
      (0, 2),
      (0, 3),
      (0, 4),
      (1, 3),
      (3, 2),
      (2, 4),
      (4, 1),
      (1, 2),
    ];
    final p = Paint()
      ..strokeWidth = locked ? 1.5 : 1.0
      ..color = locked ? const Color(0xDDFF9A3C) : const Color(0x8838BDF8);
    for (final (a, b) in edges) {
      canvas.drawLine(pts[a], pts[b], p);
    }
  }

  @override
  bool shouldRepaint(covariant _CockpitSpacePainter oldDelegate) => true;
}
