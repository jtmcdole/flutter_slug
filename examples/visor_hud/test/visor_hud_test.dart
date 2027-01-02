import 'package:core_bus/core_bus.dart';
import 'package:flutter/foundation.dart' show LicenseRegistry;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slug_font/slug_font.dart';
import 'package:slug_test_fonts/slug_test_fonts.dart';
import 'package:visor_hud/main.dart';
import 'package:visor_hud/src/hud_director.dart';

void main() {
  testWidgets(
    'HudSlugDirector pre-warms VRAM with zero .notdef, hydrates replay(1), '
    'and batches core_bus damage spawns with zero mid-combat atlas uploads',
    (tester) async {
      final firaData = await tester.runAsync(
        () => rootBundle.load(SlugTestFonts.assetPath(SlugTestFonts.firaCode)),
      );
      final emojiData = await tester.runAsync(
        () =>
            rootBundle.load(SlugTestFonts.assetPath(SlugTestFonts.notoColrV1)),
      );
      final fira = await tester.runAsync(
        () => SlugFontFace.loadFromBytes(
          firaData!.buffer.asUint8List(
            firaData.offsetInBytes,
            firaData.lengthInBytes,
          ),
        ),
      );
      final emoji = await tester.runAsync(
        () => SlugFontFace.loadFromBytes(
          emojiData!.buffer.asUint8List(
            emojiData.offsetInBytes,
            emojiData.lengthInBytes,
          ),
        ),
      );
      final engine = await tester.runAsync<SlugEngine?>(() async {
        try {
          return await SlugEngine.create();
        } on Object {
          return null;
        }
      });
      addTearDown(() {
        engine?.dispose();
        fira?.dispose();
        emoji?.dispose();
      });

      final bus = EventBus();
      visorStateEvent.post(
        bus,
        const VisorTelemetry(ammo: 99, shieldPct: 88, wave: 2),
      );

      final director = HudSlugDirector(
        bus: bus,
        engine: engine,
        hudChain: SlugFontChain(primary: fira!, fallbacks: [emoji!]),
      );
      addTearDown(director.dispose);

      // Replay hydrated top + bottom visor panels immediately without new uploads.
      final initialLayers = director.buildLayers(const Size(1280, 720));
      expect(initialLayers, hasLength(2));
      for (final layer in initialLayers) {
        expect(layer.layout!.glyphs.every((g) => g.glyphId != 0), isTrue);
      }

      combatDamageEvent.post(
        bus,
        const DamageDealt(
          amount: 420,
          screenOrigin: Offset(640, 360),
          isCrit: true,
        ),
      );
      combatDamageEvent.post(
        bus,
        const DamageDealt(amount: 85, screenOrigin: Offset(580, 390)),
      );
      director.tick(const Duration(milliseconds: 100));

      expect(director.activeCalloutCount, equals(2));
      expect(director.totalSpawns, equals(2));
      expect(
        director.zeroMidCombatUploads,
        isTrue,
        reason: 'Boot prewarm must eliminate mid-combat atlas uploads',
      );

      final activeLayers = director.buildLayers(const Size(1280, 720));
      expect(activeLayers, hasLength(3));
      expect(
        activeLayers.last.layout!.glyphs.every((g) => g.glyphId != 0),
        isTrue,
      );

      // Callouts expire cleanly past TTL.
      director.tick(const Duration(milliseconds: 1200));
      expect(director.activeCalloutCount, equals(0));
      expect(director.buildLayers(const Size(1280, 720)), hasLength(2));
    },
  );

  testWidgets(
    'VisorHudApp mounts, fires bursts, toggles auto-fire, and registers licenses',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(const VisorHudApp());
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 16));
        if (find.byKey(const Key('visor_fire_btn')).evaluate().isNotEmpty) {
          break;
        }
      }

      expect(find.byKey(const Key('visor_fire_btn')), findsOneWidget);
      expect(find.byKey(const Key('visor_autofire_toggle')), findsOneWidget);
      expect(find.byKey(const Key('visor_telemetry_pill')), findsOneWidget);

      await tester.tap(find.byKey(const Key('visor_fire_btn')));
      await tester.pump(const Duration(milliseconds: 32));
      expect(find.textContaining('spawns=3'), findsOneWidget);
      expect(find.textContaining('midCombatAtlasUploads=0'), findsOneWidget);

      await tester.tap(find.byKey(const Key('visor_autofire_toggle')));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 250));

      final entries = await tester.runAsync(
        () => LicenseRegistry.licenses.toList(),
      );
      final packages = {for (final e in entries!) ...e.packages};
      expect(
        packages,
        containsAll([
          'Fira Code',
          'Noto Color Emoji',
          'HarfBuzz (harfbuzz.wasm)',
        ]),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}
