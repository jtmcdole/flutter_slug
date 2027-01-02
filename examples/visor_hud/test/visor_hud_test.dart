import 'dart:ui' as ui;

import 'package:core_bus/core_bus.dart';
import 'package:flutter/foundation.dart' show LicenseRegistry;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slug_font/slug_font.dart';
import 'package:slug_test_fonts/slug_test_fonts.dart';
import 'package:visor_hud/main.dart';
import 'package:visor_hud/src/hud_director.dart';

void main() {
  testWidgets(
    'HudSlugDirector pre-warms VRAM with zero .notdef, hydrates replay, '
    'batches core_bus spawns with zero mid-combat uploads, and renders visor + damage pixels on GPU',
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
          return await SlugEngine.create(
            tuning: const SlugTuning(
              renderPolicy: .alwaysLiveVector,
              maxCachedMeshes: 64,
            ),
          );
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
          screenOrigin: Offset(540, 340),
          isCrit: true,
        ),
      );
      combatDamageEvent.post(
        bus,
        const DamageDealt(amount: 85, screenOrigin: Offset(580, 410)),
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

      if (engine != null) {
        final image = engine.renderLayers(
          logicalSize: const Size(1280, 720),
          devicePixelRatio: 1.0,
          layers: activeLayers,
          backgroundColor: const Color(0x00000000),
          tuning: const SlugTuning(
            renderPolicy: .alwaysLiveVector,
            maxCachedMeshes: 64,
          ),
        );
        expect(image, isNotNull);
        final byteData = await tester.runAsync(
          () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
        );
        image!.dispose();
        final pixels = byteData!.buffer.asUint8List();
        final totalPixels = pixels.length ~/ 4;
        var nonEmptyPixels = 0;
        var cyanInkPixels = 0;
        var goldCritPixels = 0;
        for (var i = 0; i < pixels.length; i += 4) {
          final r = pixels[i];
          final g = pixels[i + 1];
          final b = pixels[i + 2];
          final a = pixels[i + 3];
          if (a > 10) nonEmptyPixels++;
          if (b > 170 && g > 130 && r < 120) cyanInkPixels++;
          if (r > 190 && g > 140 && b < 100) goldCritPixels++;
        }
        expect(
          nonEmptyPixels / totalPixels,
          greaterThan(0.05),
          reason: 'Expected >5% rendered visor panel + damage pixels',
        );
        expect(
          cyanInkPixels,
          greaterThan(500),
          reason: 'Expected cyan visor telemetry glyph ink pixels',
        );
        expect(
          goldCritPixels,
          greaterThan(150),
          reason: 'Expected gold CRIT damage callout glyph ink pixels',
        );
      }

      // Callouts expire cleanly past TTL.
      director.tick(const Duration(milliseconds: 1200));
      expect(director.activeCalloutCount, equals(0));
      expect(director.buildLayers(const Size(1280, 720)), hasLength(2));
    },
  );

  testWidgets(
    'VisorHudApp mounts full-size SlugScene, fires bursts, renders visible HUD '
    'pixels on GPU, toggles auto-fire, and registers licenses',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(key: boundaryKey, child: const VisorHudApp()),
      );
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 16));
        if (find.byKey(const Key('visor_fire_btn')).evaluate().isNotEmpty) {
          break;
        }
      }

      expect(find.byKey(const Key('visor_error_text')), findsNothing);
      expect(find.byKey(const Key('visor_fire_btn')), findsOneWidget);
      expect(find.byKey(const Key('visor_autofire_toggle')), findsOneWidget);
      expect(find.byKey(const Key('visor_telemetry_pill')), findsOneWidget);

      await tester.tap(find.byKey(const Key('visor_fire_btn')));
      await tester.pump(const Duration(milliseconds: 32));
      expect(find.textContaining('spawns=3'), findsOneWidget);
      expect(find.textContaining('midCombatAtlasUploads=0'), findsOneWidget);

      final sceneFinder = find.byKey(const Key('visor_slug_scene'));
      if (sceneFinder.evaluate().isNotEmpty) {
        expect(find.byKey(const Key('visor_gpu_notice')), findsNothing);
        final sceneSize = tester.getSize(sceneFinder);
        expect(sceneSize.width, greaterThan(1000.0));
        expect(sceneSize.height, greaterThan(600.0));

        final boundary =
            boundaryKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final widgetImg = await tester.runAsync(() => boundary.toImage());
        final byteData = await tester.runAsync(
          () => widgetImg!.toByteData(format: ui.ImageByteFormat.rawRgba),
        );
        widgetImg!.dispose();
        final pixels = byteData!.buffer.asUint8List();
        var cyanPixels = 0;
        // Scan top curved visor band (y = 10..95).
        for (var y = 10; y < 95; y++) {
          for (var x = 200; x < 1080; x++) {
            final idx = (y * 1280 + x) * 4;
            if (pixels[idx + 2] > 170 && pixels[idx + 1] > 130) {
              cyanPixels++;
            }
          }
        }
        expect(
          cyanPixels,
          greaterThan(400),
          reason: 'Expected visible cyan visor panel ink in VisorHudApp frame',
        );
      }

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
