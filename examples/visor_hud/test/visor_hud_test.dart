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
import 'package:vector_math/vector_math_64.dart' show Vector4;
import 'package:visor_hud/main.dart';
import 'package:visor_hud/src/hud_director.dart';

({Offset tl, Offset tr, Offset br, Offset bl}) _projectSheetCorners(
  SlugLayer layer,
) {
  final m = (layer.deformer as SlugPlanar3DDeformer).transform;
  final r = layer.sheetRect!;
  Offset proj(double x, double y) {
    final v = m.transform(Vector4(x, y, 0.0, 1.0));
    return Offset(v.x / v.w, v.y / v.w);
  }

  return (
    tl: proj(r.left, r.top),
    tr: proj(r.right, r.top),
    br: proj(r.right, r.bottom),
    bl: proj(r.left, r.bottom),
  );
}

void main() {
  testWidgets(
    'HudSlugDirector pre-warms VRAM with zero .notdef, builds 4 angled 3D '
    'cockpit panels + canopy arc, keeps zero mid-combat uploads and zero mesh '
    'rebuilds under head-look parallax, and renders amber + cyan pixels on GPU',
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
        const VisorTelemetry(
          ammo: 114,
          shieldPct: 96,
          fuelPct: 88,
          sysPips: 2,
          engPips: 3,
          wepPips: 4,
          targetName: 'COBRA MK-III',
          targetHullPct: 84,
          targetRangeKm: 1.42,
          targetStatus: 'HOSTILE',
          headingDeg: 274,
          pitchDeg: 4,
        ),
      );
      commsLogEvent.post(bus, '[SYS] CANOPY HUD ONLINE');
      commsLogEvent.post(bus, '[NAV] 4 CONTACTS IN SECTOR');
      commsLogEvent.post(bus, '[WEP] PULSE LASERS ARMED');

      final director = HudSlugDirector(
        bus: bus,
        engine: engine,
        hudChain: SlugFontChain(primary: fira!, fallbacks: [emoji!]),
      );
      addTearDown(director.dispose);

      // 1 canopy curvedPanel + 4 angled planar3D cockpit wing panels.
      final cockpitLayers = director.buildLayers(const Size(1280, 720));
      expect(cockpitLayers, hasLength(5));
      expect(cockpitLayers.first.deformer, isA<SlugCurvedSurfaceDeformer>());
      for (var i = 1; i < 5; i++) {
        expect(cockpitLayers[i].deformer, isA<SlugPlanar3DDeformer>());
      }
      for (final layer in cockpitLayers) {
        expect(layer.layout!.glyphs.every((g) => g.glyphId != 0), isTrue);
      }

      // Verify concave pilot-facing geometry for all 4 wing panels:
      // - Outer vertical edge is taller/closer than inner vertical edge.
      // - Top overhead canopy panels are wider/closer along their top edge.
      // - Bottom dashboard panels are wider/closer along their bottom edge.
      final topLeft = _projectSheetCorners(cockpitLayers[1]);
      final topRight = _projectSheetCorners(cockpitLayers[2]);
      final botLeft = _projectSheetCorners(cockpitLayers[3]);
      final botRight = _projectSheetCorners(cockpitLayers[4]);

      expect(
        topLeft.bl.dy - topLeft.tl.dy,
        greaterThan(topLeft.br.dy - topLeft.tr.dy),
        reason: 'Top-Left COMMS outer-left edge must be taller than inner edge',
      );
      expect(
        topLeft.tr.dx - topLeft.tl.dx,
        greaterThan(topLeft.br.dx - topLeft.bl.dx),
        reason: 'Top-Left COMMS overhead top edge must be wider than bottom',
      );
      expect(
        topRight.br.dy - topRight.tr.dy,
        greaterThan(topRight.bl.dy - topRight.tl.dy),
        reason:
            'Top-Right INFO outer-right edge must be taller than inner edge',
      );
      expect(
        topRight.tr.dx - topRight.tl.dx,
        greaterThan(topRight.br.dx - topRight.bl.dx),
        reason: 'Top-Right INFO overhead top edge must be wider than bottom',
      );
      expect(
        botLeft.bl.dy - botLeft.tl.dy,
        greaterThan(botLeft.br.dy - botLeft.tr.dy),
        reason: 'Bottom-Left TARGET outer-left edge must be taller than inner',
      );
      expect(
        botLeft.br.dx - botLeft.bl.dx,
        greaterThan(botLeft.tr.dx - botLeft.tl.dx),
        reason: 'Bottom-Left TARGET console bottom edge must be wider than top',
      );
      expect(
        botRight.br.dy - botRight.tr.dy,
        greaterThan(botRight.bl.dy - botRight.tl.dy),
        reason: 'Bottom-Right SYS outer-right edge must be taller than inner',
      );
      expect(
        botRight.br.dx - botRight.bl.dx,
        greaterThan(botRight.tr.dx - botRight.tl.dx),
        reason: 'Bottom-Right SYS console bottom edge must be wider than top',
      );

      combatDamageEvent.post(
        bus,
        const DamageDealt(
          amount: 420,
          screenOrigin: Offset(520, 320),
          velocity: Offset(-35, -24),
          isCrit: true,
        ),
      );
      combatDamageEvent.post(
        bus,
        const DamageDealt(
          amount: 85,
          screenOrigin: Offset(690, 390),
          velocity: Offset(42, -18),
        ),
      );
      director.tick(const Duration(milliseconds: 120));

      expect(director.activeCalloutCount, equals(2));
      expect(director.zeroMidCombatUploads, isTrue);
      final origins = director.activeCalloutOrigins;
      expect(
        (origins[0] - origins[1]).distance,
        greaterThan(80.0),
        reason: 'Active combat callouts must stay spatially separated',
      );

      final activeLayers = director.buildLayers(const Size(1280, 720));
      expect(activeLayers, hasLength(6));
      expect(
        activeLayers.last.layout!.glyphs.every((g) => g.glyphId != 0),
        isTrue,
      );

      if (engine != null) {
        final telemetry = SlugTelemetryController()..startCapture();
        addTearDown(telemetry.dispose);

        // Warm mesh cache on Frame 1.
        final img1 = engine.renderLayers(
          logicalSize: const Size(1280, 720),
          devicePixelRatio: 1.0,
          layers: activeLayers,
          backgroundColor: const Color(0x00000000),
          tuning: const SlugTuning(
            renderPolicy: .alwaysLiveVector,
            maxCachedMeshes: 64,
          ),
          telemetry: telemetry,
        );
        img1?.dispose();

        // Pointer head-look parallax must produce 0.0 ms mesh rebuilds!
        director.setHeadLook(const Offset(0.65, -0.45));
        final parallaxLayers = director.buildLayers(const Size(1280, 720));
        final img2 = engine.renderLayers(
          logicalSize: const Size(1280, 720),
          devicePixelRatio: 1.0,
          layers: parallaxLayers,
          backgroundColor: const Color(0x00000000),
          tuning: const SlugTuning(
            renderPolicy: .alwaysLiveVector,
            maxCachedMeshes: 64,
          ),
          telemetry: telemetry,
        );
        expect(img2, isNotNull);
        expect(telemetry.latest!.meshBuildMs, equals(0.0));

        final byteData = await tester.runAsync(
          () => img2!.toByteData(format: ui.ImageByteFormat.rawRgba),
        );
        img2!.dispose();
        final pixels = byteData!.buffer.asUint8List();
        final totalPixels = pixels.length ~/ 4;
        var nonEmpty = 0;
        var amberPixels = 0;
        var cyanPixels = 0;
        for (var i = 0; i < pixels.length; i += 4) {
          final r = pixels[i];
          final g = pixels[i + 1];
          final b = pixels[i + 2];
          final a = pixels[i + 3];
          if (a > 10) nonEmpty++;
          if (r > 180 && g > 70 && g < 185 && b < 70) amberPixels++;
          if (b > 170 && g > 130 && r < 110) cyanPixels++;
        }
        expect(
          nonEmpty / totalPixels,
          greaterThan(0.10),
          reason: 'Expected >10% cockpit wing + canopy + swarm pixels',
        );
        expect(
          amberPixels,
          greaterThan(1500),
          reason: 'Expected Elite amber (0xFFFF7A00) wing borders & ink pixels',
        );
        expect(
          cyanPixels,
          greaterThan(1500),
          reason: 'Expected shield-cyan (0xFF38BDF8) wing borders & ink pixels',
        );
      }

      // Callouts expire cleanly past 1.25s TTL.
      director.tick(const Duration(milliseconds: 1400));
      expect(director.activeCalloutCount, equals(0));
      expect(director.buildLayers(const Size(1280, 720)), hasLength(5));
    },
  );

  testWidgets(
    'VisorHudApp staggers burst shots across targets with separated callouts, '
    'renders amber + cyan cockpit on GPU, and keeps zero mid-combat uploads',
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

      // Fire staggered 3-shot burst across distinct targets (0ms, 135ms, 270ms).
      await tester.tap(find.byKey(const Key('visor_fire_btn')));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 32));
      expect(find.textContaining('spawns=3'), findsOneWidget);
      expect(find.textContaining('midCombatAtlasUploads=0'), findsOneWidget);

      final sceneFinder = find.byKey(const Key('visor_slug_scene'));
      if (sceneFinder.evaluate().isNotEmpty) {
        expect(find.byKey(const Key('visor_gpu_notice')), findsNothing);
        final size = tester.getSize(sceneFinder);
        expect(size.width, greaterThan(1000.0));
        expect(size.height, greaterThan(600.0));

        // Verify the composed damage swarm spans across separated targets.
        final sceneWidget = tester.widget<SlugScene>(sceneFinder);
        expect(sceneWidget.layers, hasLength(6));
        final swarmLayout = sceneWidget.layers.last.layout!;
        expect(
          swarmLayout.width,
          greaterThan(140.0),
          reason: 'Staggered burst callouts must fan across distinct targets',
        );

        final boundary =
            boundaryKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final widgetImg = await tester.runAsync(() => boundary.toImage());
        final byteData = await tester.runAsync(
          () => widgetImg!.toByteData(format: ui.ImageByteFormat.rawRgba),
        );
        widgetImg!.dispose();
        final pixels = byteData!.buffer.asUint8List();
        var amber = 0;
        var cyan = 0;
        for (var i = 0; i < pixels.length; i += 4) {
          final r = pixels[i];
          final g = pixels[i + 1];
          final b = pixels[i + 2];
          if (r > 180 && g > 70 && g < 185 && b < 70) amber++;
          if (b > 170 && g > 130 && r < 110) cyan++;
        }
        expect(amber, greaterThan(1500));
        expect(cyan, greaterThan(1500));
      }

      // Toggle auto-fire and verify licenses.
      await tester.tap(find.byKey(const Key('visor_autofire_toggle')));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));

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
