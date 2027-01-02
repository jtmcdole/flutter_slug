import 'package:core_bus/core_bus.dart';
import 'package:flutter/foundation.dart'
    show ChangeNotifier, LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart' show Color, Offset, Rect, Size;
import 'package:flutter_slug/flutter_slug.dart';
import 'package:slug_font/slug_font.dart';
import 'package:slug_test_fonts/slug_test_fonts.dart';

/// Ephemeral combat hit emitted at high frequency on [combatDamageEvent].
final class DamageDealt {
  const DamageDealt({
    required this.amount,
    required this.screenOrigin,
    this.isCrit = false,
  });

  final int amount;
  final Offset screenOrigin;
  final bool isCrit;
}

/// Stateful visor chrome telemetry replayed to late subscribers.
final class VisorTelemetry {
  const VisorTelemetry({
    required this.ammo,
    required this.shieldPct,
    required this.wave,
  });

  final int ammo;
  final int shieldPct;
  final int wave;
}

const combatDamageEvent = Event<DamageDealt>.broadcast(name: 'hud.damage');
const visorStateEvent = Event<VisorTelemetry>.replay(name: 'hud.visor');

const _hudOptions = SlugShapingOptions(
  features: SlugFontFeatures(numericFigure: .liningTabular, slashedZero: true),
);

final class _ActiveCallout {
  _ActiveCallout({
    required this.layout,
    required this.origin,
    required this.isCrit,
    required this.spawnTime,
  });

  final SlugParagraphLayout layout;
  final Offset origin;
  final bool isCrit;
  final Duration spawnTime;
}

/// Two-tier HUD batcher driven by `core_bus` and pre-warmed into VRAM at boot.
final class HudSlugDirector extends ChangeNotifier {
  HudSlugDirector({
    required this.bus,
    required this.engine,
    required this.hudChain,
  }) {
    prewarm();
    combatDamageEvent.addListener(bus, _onDamage);
    visorStateEvent.addListener(bus, _onVisorState);
  }

  static const int _ttlUs = 950000;
  static const int _maxActiveCallouts = 36;

  final EventBus bus;
  final SlugEngine? engine;
  final SlugFontChain hudChain;

  final List<_ActiveCallout> _callouts = [];
  SlugParagraphLayout? _composedSwarm;
  SlugParagraphLayout? _topVisorLayout;
  SlugParagraphLayout? _bottomVisorLayout;
  int _swarmGeneration = 0;
  int _visorGeneration = 0;
  int _warmupAtlasEpoch = 0;
  int _totalSpawns = 0;
  bool _swarmStructureDirty = false;
  Duration _now = Duration.zero;

  int get activeCalloutCount => _callouts.length;
  int get totalSpawns => _totalSpawns;
  int get warmupAtlasEpoch => _warmupAtlasEpoch;
  int get midCombatAtlasUploads =>
      engine == null ? 0 : engine!.atlasEpoch - _warmupAtlasEpoch;
  bool get zeroMidCombatUploads => midCombatAtlasUploads == 0;

  /// Shapes and bakes all HUD digits, letters, symbols, and emojis into VRAM
  /// once at boot so mid-combat spawns trigger zero atlas uploads.
  void prewarm() {
    const warmupAlphabet =
        '0123456789+-x%|.:!/[]() '
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz'
        '🔥✨🚀';
    final warmup = SlugTextLayout.layout(
      text: warmupAlphabet,
      fontChain: hudChain,
      fontSize: 24.0,
      options: _hudOptions,
    );
    engine?.ensureLayoutBaked(warmup);
    _warmupAtlasEpoch = engine?.atlasEpoch ?? 0;
  }

  void _onDamage(DamageDealt event) {
    final label = event.isCrit
        ? '-${event.amount} CRIT 🔥'
        : '-${event.amount}';
    final layout = SlugTextLayout.layout(
      text: label,
      fontChain: hudChain,
      fontSize: event.isCrit ? 28.0 : 20.0,
      options: _hudOptions,
    );
    engine?.ensureLayoutBaked(layout);
    if (_callouts.length >= _maxActiveCallouts) {
      _callouts.removeAt(0);
    }
    _callouts.add(
      _ActiveCallout(
        layout: layout,
        origin: event.screenOrigin,
        isCrit: event.isCrit,
        spawnTime: _now,
      ),
    );
    _totalSpawns++;
    _swarmStructureDirty = true;
  }

  void _onVisorState(VisorTelemetry state) {
    final ammo = state.ammo.toString().padLeft(3, '0');
    final shield = state.shieldPct.toString().padLeft(3, '0');
    final wave = state.wave.toString().padLeft(2, '0');
    _topVisorLayout = SlugTextLayout.layout(
      text: 'AMMO $ammo  |  SHIELD $shield%  |  WAVE $wave 🚀',
      fontChain: hudChain,
      fontSize: 19.0,
      options: _hudOptions,
    );
    _bottomVisorLayout = SlugTextLayout.layout(
      text: 'SLUG VISOR ONLINE  |  PRE-WARMED VRAM  |  0 UPLOADS ✨',
      fontChain: hudChain,
      fontSize: 15.0,
      options: _hudOptions,
    );
    engine?.ensureLayoutBaked(_topVisorLayout!);
    engine?.ensureLayoutBaked(_bottomVisorLayout!);
    _visorGeneration++;
  }

  void tick(Duration elapsed) {
    _now = elapsed;
    final before = _callouts.length;
    _callouts.removeWhere(
      (c) => (elapsed - c.spawnTime).inMicroseconds >= _ttlUs,
    );
    if (_callouts.length != before) {
      _swarmStructureDirty = true;
    }
    if (_swarmStructureDirty) {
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
      _swarmGeneration++;
      _swarmStructureDirty = false;
    }
    notifyListeners();
  }

  /// Builds the two-tier `SlugScene` layer stack: curved visor telemetry
  /// panels plus a single composed floating damage swarm.
  List<SlugLayer> buildLayers(Size stageSize) {
    final transforms = <SlugClusterTransform>[];
    for (final c in _callouts) {
      final t = ((_now - c.spawnTime).inMicroseconds / _ttlUs).clamp(0.0, 1.0);
      final transform = SlugClusterTransform(
        translation: Offset(0.0, -56.0 * t),
        scale: c.isCrit ? (1.36 - 0.36 * t) : (1.06 - 0.08 * t),
        opacity: (1.0 - t * t).clamp(0.0, 1.0),
        tintOverride: c.isCrit ? const Color(0xFFFBBF24) : null,
      );
      for (var i = 0; i < c.layout.clusters.length; i++) {
        transforms.add(transform);
      }
    }

    final topW = (stageSize.width * 0.62).clamp(320.0, 680.0);
    final topRect = Rect.fromLTWH(
      (stageSize.width - topW) * 0.5,
      20.0,
      topW,
      54.0,
    );
    final botW = (stageSize.width * 0.58).clamp(320.0, 640.0);
    final botRect = Rect.fromLTWH(
      (stageSize.width - botW) * 0.5,
      (stageSize.height - 122.0).clamp(100.0, stageSize.height),
      botW,
      46.0,
    );

    return [
      if (_topVisorLayout case final top?)
        SlugLayer(
          deformer: const SlugDeformer.curvedPanel(
            radius: 560.0,
            arcRadians: 0.44,
            verticalCurvature: 0.06,
          ),
          layout: top,
          inkColor: const Color(0xFF38BDF8),
          sheetColor: const Color(0xCC0D1829),
          sheetRect: topRect,
          sheetCornerRadius: 12.0,
          sheetBorderWidth: 1.5,
          sheetBorderColor: const Color(0x8838BDF8),
          contentOffset: topRect.topLeft + const Offset(20.0, 14.0),
          meshCacheKey: ('visor_top', _visorGeneration),
        ),
      if (_bottomVisorLayout case final bot?)
        SlugLayer(
          deformer: const SlugDeformer.curvedPanel(
            radius: 560.0,
            arcRadians: -0.36,
            verticalCurvature: -0.05,
          ),
          layout: bot,
          inkColor: const Color(0xFF94E2D5),
          sheetColor: const Color(0xB80B1524),
          sheetRect: botRect,
          sheetCornerRadius: 10.0,
          sheetBorderWidth: 1.2,
          sheetBorderColor: const Color(0x6694E2D5),
          contentOffset: botRect.topLeft + const Offset(18.0, 12.0),
          meshCacheKey: ('visor_bot', _visorGeneration),
        ),
      if (_composedSwarm case final swarm?)
        SlugLayer(
          deformer: const SlugDeformer.flat(),
          layout: swarm,
          inkColor: const Color(0xFFF8FAFC),
          motion: SlugGlyphMotionModifier.clusters(transforms),
          meshCacheKey: ('swarm', _swarmGeneration),
        ),
    ];
  }

  @override
  void dispose() {
    combatDamageEvent.removeListener(bus, _onDamage);
    visorStateEvent.removeListener(bus, _onVisorState);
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
