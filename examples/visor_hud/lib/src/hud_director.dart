import 'dart:math' as math;

import 'package:core_bus/core_bus.dart';
import 'package:flutter/foundation.dart'
    show ChangeNotifier, LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart' show Color, Offset, Rect, Size;
import 'package:flutter_slug/flutter_slug.dart';
import 'package:slug_font/slug_font.dart';
import 'package:slug_test_fonts/slug_test_fonts.dart';
import 'package:vector_math/vector_math_64.dart' show Matrix4;

/// High-frequency combat damage event emitted on [combatDamageEvent].
final class DamageDealt {
  const DamageDealt({
    required this.amount,
    required this.screenOrigin,
    this.velocity = Offset.zero,
    this.isCrit = false,
  });

  final int amount;
  final Offset screenOrigin;
  final Offset velocity;
  final bool isCrit;
}

/// Stateful cockpit ship & target telemetry replayed to late subscribers.
final class VisorTelemetry {
  const VisorTelemetry({
    required this.ammo,
    required this.shieldPct,
    required this.fuelPct,
    required this.sysPips,
    required this.engPips,
    required this.wepPips,
    required this.targetName,
    required this.targetHullPct,
    required this.targetRangeKm,
    required this.targetStatus,
    required this.headingDeg,
    required this.pitchDeg,
  });

  final int ammo;
  final int shieldPct;
  final int fuelPct;
  final int sysPips;
  final int engPips;
  final int wepPips;
  final String targetName;
  final int targetHullPct;
  final double targetRangeKm;
  final String targetStatus;
  final int headingDeg;
  final int pitchDeg;
}

const combatDamageEvent = Event<DamageDealt>.broadcast(name: 'hud.damage');
const visorStateEvent = Event<VisorTelemetry>.replay(name: 'hud.visor');
const commsLogEvent = Event<String>.replays(name: 'hud.comms', limit: 3);

const _hudOptions = SlugShapingOptions(
  features: SlugFontFeatures(numericFigure: .liningTabular, slashedZero: true),
);

const Color kEliteAmber = Color(0xFFFF7A00);
const Color kEliteCyan = Color(0xFF38BDF8);
const Color kObsidianGlass = Color(0xBF120A04);

final class _ActiveCallout {
  _ActiveCallout({
    required this.layout,
    required this.origin,
    required this.velocity,
    required this.isCrit,
    required this.spawnTime,
  });

  final SlugParagraphLayout layout;
  final Offset origin;
  final Offset velocity;
  final bool isCrit;
  final Duration spawnTime;
}

/// *Elite Dangerous*-style 3D holographic cockpit batcher driven by `core_bus`
/// and pre-warmed into VRAM at boot (`0` mid-combat atlas uploads).
final class HudSlugDirector extends ChangeNotifier {
  HudSlugDirector({
    required this.bus,
    required this.engine,
    required this.hudChain,
  }) {
    prewarm();
    combatDamageEvent.addListener(bus, _onDamage);
    visorStateEvent.addListener(bus, _onVisorState);
    commsLogEvent.addListener(bus, _onCommsLine);
    _rebuildInfoLayout(draws: 0, meshMs: 0.0);
  }

  static const int calloutTtlUs = 1250000;
  static const int _maxCallouts = 28;
  static const Rect _wingRect = Rect.fromLTWH(0.0, 0.0, 292.0, 124.0);

  final EventBus bus;
  final SlugEngine? engine;
  final SlugFontChain hudChain;

  final List<_ActiveCallout> _callouts = [];
  final List<String> _commsLines = [];
  SlugParagraphLayout? _composedSwarm;
  SlugParagraphLayout? _commsLayout;
  SlugParagraphLayout? _infoLayout;
  SlugParagraphLayout? _targetLayout;
  SlugParagraphLayout? _systemsLayout;
  SlugParagraphLayout? _canopyLayout;

  int _swarmGen = 0;
  int _commsGen = 0;
  int _infoGen = 0;
  int _shipGen = 0;
  int _warmupAtlasEpoch = 0;
  int _totalSpawns = 0;
  int _lastDraws = -1;
  int _lastInfoEpoch = -1;
  bool _swarmDirty = false;
  Duration _now = Duration.zero;
  Offset _headLook = Offset.zero;

  int get activeCalloutCount => _callouts.length;
  int get totalSpawns => _totalSpawns;
  int get warmupAtlasEpoch => _warmupAtlasEpoch;
  int get midCombatAtlasUploads =>
      engine == null ? 0 : engine!.atlasEpoch - _warmupAtlasEpoch;
  bool get zeroMidCombatUploads => midCombatAtlasUploads == 0;
  List<Offset> get activeCalloutOrigins => [
    for (final c in _callouts) c.origin,
  ];

  /// Sets normalized pointer head-look in `(-1..1, -1..1)` with `0` mesh rebuilds.
  void setHeadLook(Offset normalized) {
    final clamped = Offset(
      normalized.dx.clamp(-1.0, 1.0),
      normalized.dy.clamp(-1.0, 1.0),
    );
    if ((clamped - _headLook).distanceSquared < 1e-6) return;
    _headLook = clamped;
    notifyListeners();
  }

  /// Shapes and bakes every cockpit glyph once at boot so mid-combat spawns
  /// perform zero HarfBuzz outline extractions and zero VRAM atlas uploads.
  void prewarm() {
    const alphabet =
        '0123456789+-x%|.:!/[]()<>_#* '
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz'
        '🔥✨🚀';
    final warmup = SlugTextLayout.layout(
      text: alphabet,
      fontChain: hudChain,
      fontSize: 22.0,
      options: _hudOptions,
    );
    engine?.ensureLayoutBaked(warmup);
    _warmupAtlasEpoch = engine?.atlasEpoch ?? 0;
  }

  void updateEngineTelemetry({required int draws, required double meshMs}) {
    final epoch = engine?.atlasEpoch ?? 0;
    if (draws == _lastDraws && epoch == _lastInfoEpoch) return;
    _lastDraws = draws;
    _lastInfoEpoch = epoch;
    _rebuildInfoLayout(draws: draws, meshMs: meshMs);
  }

  void _onDamage(DamageDealt event) {
    final label = event.isCrit
        ? '-${event.amount} CRIT 🔥'
        : '-${event.amount}';
    final layout = SlugTextLayout.layout(
      text: label,
      fontChain: hudChain,
      fontSize: event.isCrit ? 24.0 : 18.0,
      options: _hudOptions,
    );
    engine?.ensureLayoutBaked(layout);
    if (_callouts.length >= _maxCallouts) _callouts.removeAt(0);
    _callouts.add(
      _ActiveCallout(
        layout: layout,
        origin: event.screenOrigin,
        velocity: event.velocity,
        isCrit: event.isCrit,
        spawnTime: _now,
      ),
    );
    _totalSpawns++;
    _swarmDirty = true;
  }

  void _onCommsLine(String line) {
    _commsLines.add(line);
    if (_commsLines.length > 3) _commsLines.removeAt(0);
    _commsLayout = _composePanel(
      header: 'COMMS // TACTICAL',
      body: _commsLines.join('\n'),
    );
    engine?.ensureLayoutBaked(_commsLayout!);
    _commsGen++;
  }

  void _rebuildInfoLayout({required int draws, required double meshMs}) {
    final up = midCombatAtlasUploads.toString().padLeft(2, '0');
    final ep = (engine?.atlasEpoch ?? 0).toString().padLeft(2, '0');
    final dr = draws.toString().padLeft(2, '0');
    _infoLayout = _composePanel(
      header: 'INFO // SLUG VRAM ✨',
      body:
          'UPLOADS $up  |  EPOCH $ep\n'
          'DRAWS $dr    |  MESH ${meshMs.toStringAsFixed(2)}ms\n'
          'BEZIER GPU EVAL ONLINE',
    );
    engine?.ensureLayoutBaked(_infoLayout!);
    _infoGen++;
  }

  void _onVisorState(VisorTelemetry s) {
    final hullBar = _bar(s.targetHullPct, 100, 8);
    final hullStr = s.targetHullPct.toString().padLeft(3, '0');
    final rngStr = s.targetRangeKm.toStringAsFixed(2);
    _targetLayout = _composePanel(
      header: 'TARGET // ${s.targetName}',
      body:
          'HULL $hullBar $hullStr%\n'
          'RNG  $rngStr km\n'
          'STAT ${s.targetStatus}',
    );
    _systemsLayout = _composePanel(
      header: 'SYS | ENG | WEP',
      body:
          'SYS ${_pips(s.sysPips)}  ENG ${_pips(s.engPips)}  WEP ${_pips(s.wepPips)}\n'
          'SHD ${s.shieldPct.toString().padLeft(3, '0')}%  '
          'AMMO ${s.ammo.toString().padLeft(3, '0')}\n'
          'FUEL ${s.fuelPct.toString().padLeft(3, '0')}%  HARDPOINTS HOT',
    );
    final hdg = s.headingDeg.toString().padLeft(3, '0');
    final pit = s.pitchDeg >= 0
        ? '+${s.pitchDeg.toString().padLeft(2, '0')}'
        : '-${(-s.pitchDeg).toString().padLeft(2, '0')}';
    _canopyLayout = SlugTextLayout.layout(
      text: 'HDG $hdg  |  PITCH $pit  |  LOCK ${s.targetName} 🚀',
      fontChain: hudChain,
      fontSize: 15.0,
      options: _hudOptions,
    );
    engine?.ensureLayoutBaked(_targetLayout!);
    engine?.ensureLayoutBaked(_systemsLayout!);
    engine?.ensureLayoutBaked(_canopyLayout!);
    _shipGen++;
  }

  SlugParagraphLayout _composePanel({
    required String header,
    required String body,
  }) {
    final head = SlugTextLayout.layout(
      text: header,
      fontChain: hudChain,
      fontSize: 14.0,
      maxWidth: 264.0,
      options: _hudOptions,
    );
    final content = SlugTextLayout.layout(
      text: body,
      fontChain: hudChain,
      fontSize: 12.5,
      maxWidth: 264.0,
      lineHeight: 1.38,
      options: _hudOptions,
    );
    return SlugParagraphLayout.compose([
      SlugLayoutBlock(layout: head, offsetX: 0.0, offsetY: 0.0),
      SlugLayoutBlock(layout: content, offsetX: 0.0, offsetY: 26.0),
    ]);
  }

  static String _pips(int count) =>
      '[${'|' * count.clamp(0, 4)}${'.' * (4 - count.clamp(0, 4))}]';

  static String _bar(int value, int max, int slots) {
    final filled = ((value / max) * slots).round().clamp(0, slots);
    return '[${'#' * filled}${'.' * (slots - filled)}]';
  }

  void tick(Duration elapsed) {
    _now = elapsed;
    final before = _callouts.length;
    _callouts.removeWhere(
      (c) => (elapsed - c.spawnTime).inMicroseconds >= calloutTtlUs,
    );
    if (_callouts.length != before) _swarmDirty = true;
    if (_swarmDirty) {
      _composedSwarm = _callouts.isEmpty
          ? null
          : SlugParagraphLayout.compose([
              for (final c in _callouts)
                SlugLayoutBlock(
                  layout: c.layout,
                  offsetX: c.origin.dx,
                  offsetY: c.origin.dy,
                ),
            ]);
      _swarmGen++;
      _swarmDirty = false;
    }
    notifyListeners();
  }

  Matrix4 _wingTransform({
    required Offset center,
    required double rotYDeg,
    required double rotXDeg,
    required double rotZDeg,
  }) {
    final px = center.dx - _headLook.dx * 12.0;
    final py = center.dy - _headLook.dy * 12.0;
    // Physically accurate head-look: looking right (+dx) squares up the right
    // panels (reducing +rotY toward 0) and turns left panels more obliquely;
    // looking down (+dy) squares up the bottom dashboard panels.
    final ry = (rotYDeg - _headLook.dx * 4.0) * (math.pi / 180.0);
    final rx = (rotXDeg + _headLook.dy * 4.0) * (math.pi / 180.0);
    final rz = rotZDeg * (math.pi / 180.0);
    final perspective = Matrix4.identity()..setEntry(3, 2, 0.0012);
    final local = Matrix4.identity()
      ..rotateZ(rz)
      ..rotateY(ry)
      ..rotateX(rx)
      ..translateByDouble(
        -_wingRect.width * 0.5,
        -_wingRect.height * 0.5,
        0.0,
        1.0,
      );
    return Matrix4.translationValues(px, py, 0.0)
      ..multiply(perspective)
      ..multiply(local);
  }

  /// Builds the 4 angled 3D cockpit wing panels, center canopy arc, and single
  /// composed floating damage swarm in one hardware-stenciled `SlugScene` pass.
  List<SlugLayer> buildLayers(Size stage) {
    final transforms = <SlugClusterTransform>[];
    for (final c in _callouts) {
      final t = ((_now - c.spawnTime).inMicroseconds / calloutTtlUs).clamp(
        0.0,
        1.0,
      );
      final xf = SlugClusterTransform(
        translation: Offset(c.velocity.dx * t, c.velocity.dy * t - 26.0 * t),
        scale: c.isCrit ? (1.30 - 0.30 * t) : (1.04 - 0.08 * t),
        opacity: (1.0 - t * t).clamp(0.0, 1.0),
        tintOverride: c.isCrit ? const Color(0xFFFBBF24) : null,
      );
      for (var i = 0; i < c.layout.clusters.length; i++) {
        transforms.add(xf);
      }
    }

    final marginX = math.max(176.0, stage.width * 0.145);
    const topY = 92.0;
    final botY = math.max(240.0, stage.height - 134.0);
    final arcW = (stage.width * 0.44).clamp(320.0, 560.0);
    final arcRect = Rect.fromLTWH((stage.width - arcW) * 0.5, 16.0, arcW, 40.0);

    SlugLayer wing({
      required SlugParagraphLayout layout,
      required Offset center,
      required double rotY,
      required double rotX,
      required double rotZ,
      required Color accent,
      required Object cacheKey,
    }) => SlugLayer(
      deformer: SlugDeformer.planar3D(
        transform: _wingTransform(
          center: center,
          rotYDeg: rotY,
          rotXDeg: rotX,
          rotZDeg: rotZ,
        ),
        specularIntensity: 0.22,
      ),
      layout: layout,
      inkColor: accent,
      sheetColor: kObsidianGlass,
      sheetRect: _wingRect,
      sheetCornerRadius: 10.0,
      sheetBorderWidth: 1.6,
      sheetBorderColor: accent,
      contentOffset: const Offset(14.0, 12.0),
      meshCacheKey: cacheKey,
    );

    return [
      if (_canopyLayout case final canopy?)
        SlugLayer(
          deformer: SlugDeformer.curvedPanel(
            radius: 620.0,
            arcRadians: 0.36 - _headLook.dx * 0.06,
            verticalCurvature: 0.05 + _headLook.dy * 0.03,
            depthOffset: _headLook.dy * 10.0,
          ),
          layout: canopy,
          inkColor: const Color(0xFFFFA94D),
          sheetColor: const Color(0x66120A04),
          sheetRect: arcRect,
          sheetCornerRadius: 10.0,
          sheetBorderWidth: 1.2,
          sheetBorderColor: const Color(0x88FF7A00),
          contentOffset: arcRect.topLeft + const Offset(18.0, 11.0),
          meshCacheKey: ('canopy_arc', _shipGen),
        ),
      if (_commsLayout case final comms?)
        wing(
          layout: comms,
          center: Offset(marginX, topY),
          rotY: -22.0,
          rotX: 10.0,
          rotZ: -3.0,
          accent: kEliteAmber,
          cacheKey: ('wing_comms', _commsGen),
        ),
      if (_infoLayout case final info?)
        wing(
          layout: info,
          center: Offset(stage.width - marginX, topY),
          rotY: 22.0,
          rotX: 10.0,
          rotZ: 3.0,
          accent: kEliteCyan,
          cacheKey: ('wing_info', _infoGen),
        ),
      if (_targetLayout case final target?)
        wing(
          layout: target,
          center: Offset(marginX, botY),
          rotY: -26.0,
          rotX: -14.0,
          rotZ: 2.0,
          accent: kEliteAmber,
          cacheKey: ('wing_target', _shipGen),
        ),
      if (_systemsLayout case final sys?)
        wing(
          layout: sys,
          center: Offset(stage.width - marginX, botY),
          rotY: 26.0,
          rotX: -14.0,
          rotZ: -2.0,
          accent: kEliteCyan,
          cacheKey: ('wing_sys', _shipGen),
        ),
      if (_composedSwarm case final swarm?)
        SlugLayer(
          deformer: const SlugDeformer.flat(),
          layout: swarm,
          inkColor: const Color(0xFFF8FAFC),
          motion: SlugGlyphMotionModifier.clusters(transforms),
          meshCacheKey: ('swarm', _swarmGen),
        ),
    ];
  }

  @override
  void dispose() {
    combatDamageEvent.removeListener(bus, _onDamage);
    visorStateEvent.removeListener(bus, _onVisorState);
    commsLogEvent.removeListener(bus, _onCommsLine);
    super.dispose();
  }
}

bool _visorLicensesRegistered = false;

/// Registers verbatim OFL 1.1 and HarfBuzz MIT notices with [LicenseRegistry].
void registerVisorLicenses() {
  if (_visorLicensesRegistered) return;
  _visorLicensesRegistered = true;
  LicenseRegistry.addLicense(() async* {
    final ofl = await rootBundle.loadString(
      SlugTestLicenses.assetPath(SlugTestLicenses.ofl11),
    );
    yield LicenseEntryWithLineBreaks(const [
      'Fira Code',
      'Noto Color Emoji',
    ], ofl);
    final hb = await rootBundle.loadString(
      SlugTestLicenses.assetPath(SlugTestLicenses.mitHarfBuzz),
    );
    yield LicenseEntryWithLineBreaks(const ['HarfBuzz (harfbuzz.wasm)'], hb);
  });
}
