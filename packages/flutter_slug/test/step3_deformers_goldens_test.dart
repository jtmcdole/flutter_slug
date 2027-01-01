@Tags(['local-gpu'])
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slug_font/slug_font.dart';

import 'test_font_loader.dart';

/// Lightweight scene presenter painting [SlugEngine.renderLayers] directly and
/// immediately disposing transient `ui.Image` handles after `drawImageRect`
/// (Hardware Invariant #3).
final class _SlugLayersSurface extends StatelessWidget {
  const _SlugLayersSurface({
    required this.engine,
    required this.layers,
    required this.backgroundColor,
    required this.size,
  });

  final SlugEngine engine;
  final List<SlugLayer> layers;
  final Color backgroundColor;
  final Size size;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    return SizedBox(
      width: size.width,
      height: size.height,
      child: CustomPaint(
        painter: _SlugLayersPainter(
          engine: engine,
          layers: layers,
          backgroundColor: backgroundColor,
          devicePixelRatio: dpr,
        ),
      ),
    );
  }
}

final class _SlugLayersPainter extends CustomPainter {
  const _SlugLayersPainter({
    required this.engine,
    required this.layers,
    required this.backgroundColor,
    required this.devicePixelRatio,
  });

  final SlugEngine engine;
  final List<SlugLayer> layers;
  final Color backgroundColor;
  final double devicePixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    final image = engine.renderLayers(
      logicalSize: size,
      devicePixelRatio: devicePixelRatio,
      layers: layers,
      backgroundColor: backgroundColor,
    );
    if (image == null) return;
    try {
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        Offset.zero & size,
        Paint()..filterQuality = FilterQuality.none,
      );
    } finally {
      image.dispose();
    }
  }

  @override
  bool shouldRepaint(covariant _SlugLayersPainter oldDelegate) => true;
}

void main() {
  group('Step 3 Cross-GPU Deformer Goldens (Impeller + Chrome Wasm)', () {
    testWidgets(
      'step3_cylinder_page_turn: EBGaramond + COLRv1 fire curling mid-turn '
      'over revealed flat background page with stencil occlusion & crease shading',
      (tester) async {
        const surfaceSize = Size(640, 480);
        tester.view.physicalSize = surfaceSize;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final ebBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('EBGaramond.ttf'),
        );
        final notoV1Bytes = await tester.runAsync(
          () => loadSlugTestFontBytes('NotoColorEmoji-COLRv1-subset.ttf'),
        );

        final eb = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(ebBytes!),
        );
        final notoV1 = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(notoV1Bytes!),
        );
        final engine = await tester.runAsync(() => SlugEngine.create());
        addTearDown(() {
          engine!.dispose();
          eb!.dispose();
          notoV1!.dispose();
        });

        final bookChain = SlugFontChain(primary: eb!, fallbacks: [notoV1!]);
        const pageRect = Rect.fromLTWH(56, 76, 528, 368);
        const textMaxWidth = 456.0;
        const textOffset = Offset(92, 102);

        final foregroundLayout = SlugTextLayout.layout(
          text:
              'Chapter I 🔥 — The Maltese Falcon\n'
              'Spade\'s office smelled of fresh coffee and warm '
              'waffles drifting from the corner bakery. Across the '
              'polished mahogany desk, fine filigree glyphs curved '
              'without a hint of jaggedness — every difficult ffi '
              'and ffl ligature evaluated live on the GPU right up '
              'to the grazing horizon of the turning paper leaf. '
              'Soft cylindrical shading and hardware stencil '
              'culling silence occluded pixels behind the fold.',
          fontChain: bookChain,
          fontSize: 22.0,
          maxWidth: textMaxWidth,
          lineHeight: 1.38,
        );

        final versoLayout = SlugTextLayout.layout(
          text:
              'Verso Folio — II 🔥\n'
              'Behind the turning leaf, reversed mirror coordinates '
              'unfold smoothly across the cylinder crest — crisp '
              'office ligatures and warm paper shading casting a '
              'soft crease shadow onto the page below.',
          fontChain: bookChain,
          fontSize: 21.0,
          maxWidth: textMaxWidth,
          lineHeight: 1.42,
        );

        final backgroundLayout = SlugTextLayout.layout(
          text:
              'Chapter II — Revealed Beneath\n'
              'As the foreground sheet rolls smoothly across the '
              'diagonal cylinder axis, the revealed page underneath '
              'emerges razor-sharp from the cast drop shadow.\n'
              'Pure quadratic Bezier evaluation preserves every '
              'delicate serif bracket, italic flourish, office '
              'waffle ligature, and 🔥 color emoji at native '
              'physical resolution — zero bitmap rasterization.',
          fontChain: bookChain,
          fontSize: 22.0,
          maxWidth: textMaxWidth,
          lineHeight: 1.38,
        );

        engine!.ensureLayoutBaked(foregroundLayout);
        engine.ensureLayoutBaked(versoLayout);
        engine.ensureLayoutBaked(backgroundLayout);

        final layers = [
          // Bottom layer: flat revealed background page (receives cast shadow).
          SlugLayer(
            deformer: const SlugDeformer.flat(),
            layout: backgroundLayout,
            inkColor: const Color(0xFF1E1A16),
            contentOffset: textOffset,
            sheetColor: const Color(0xFFFAF6EE),
            sheetRect: pageRect,
            sheetBorderWidth: 1.5,
          ),
          // Top layer: curling foreground page with overturned verso flap.
          SlugLayer(
            deformer: SlugDeformer.pageTurn(
              progress: 0.42,
              radius: 44.0,
              tiltDegrees: 12.0,
            ),
            layout: foregroundLayout,
            versoLayout: versoLayout,
            inkColor: const Color(0xFF1E1A16),
            versoInkColor: const Color(0xFF2B241E),
            contentOffset: textOffset,
            sheetColor: const Color(0xFFFAF6EE),
            backSheetColor: const Color(0xFFF2EAE0),
            sheetRect: pageRect,
            sheetBorderWidth: 1.5,
          ),
        ];

        const surfaceKey = Key('step3_cylinder_page_turn');
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: RepaintBoundary(
              key: surfaceKey,
              child: _SlugLayersSurface(
                engine: engine,
                layers: layers,
                backgroundColor: const Color(0xFF231F1C),
                size: surfaceSize,
              ),
            ),
          ),
        );
        await tester.pump();

        await expectLater(
          find.byKey(surfaceKey),
          matchesGoldenFile('goldens/step3_cylinder_page_turn.png'),
        );
      },
    );

    testWidgets(
      'step3_sticker_peel_emojis: diagonal single-sided sticker peel with '
      'bold FiraCode ligatures and COLRv0/COLRv1 vector emojis',
      (tester) async {
        const surfaceSize = Size(640, 360);
        tester.view.physicalSize = surfaceSize;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final firaBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('FiraCode-VariableFont_wght.ttf'),
        );
        final twBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('TwemojiMozilla-COLRv0-subset.ttf'),
        );
        final notoV1Bytes = await tester.runAsync(
          () => loadSlugTestFontBytes('NotoColorEmoji-COLRv1-subset.ttf'),
        );

        final firaBold = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(
            firaBytes!,
            variations: const [SlugFontVariation.weight(700)],
          ),
        );
        final firaRegular = firaBold!.withVariations(const [
          SlugFontVariation.weight(400),
        ]);
        final tw = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(twBytes!),
        );
        final notoV1 = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(notoV1Bytes!),
        );
        final engine = await tester.runAsync(() => SlugEngine.create());
        addTearDown(() {
          engine!.dispose();
          firaBold.dispose();
          firaRegular.dispose();
          tw!.dispose();
          notoV1!.dispose();
        });

        final stickerChain = SlugFontChain(
          primary: firaBold,
          fallbacks: [notoV1!, tw!],
        );
        final v0Chain = SlugFontChain(primary: firaRegular, fallbacks: [tw]);

        const badgeRect = Rect.fromLTWH(76, 44, 488, 272);

        final underneathLayout = SlugTextLayout.layout(
          text:
              'UNLOCKED UNDERNEATH\n'
              'status === ready -> 🚀\n'
              'stencil: 0x04  depth: 0px\n'
              'REVEALED SURFACE ❤️🔥',
          fontChain: v0Chain,
          fontSize: 28.0,
          maxWidth: 420.0,
          lineHeight: 1.45,
        );

        final stickerLayout = SlugTextLayout.layout(
          text:
              '🚀 SLUG 🎫 BADGE\n'
              'a !== b => ok\n'
              '🎫 fn -> peel\n'
              'R=28px  35° 🔥',
          fontChain: stickerChain,
          fontSize: 31.0,
          maxWidth: 428.0,
          lineHeight: 1.42,
        );

        engine!.ensureLayoutBaked(underneathLayout);
        engine.ensureLayoutBaked(stickerLayout);

        final layers = [
          // Underlying dark card revealed as the sticker peels diagonally.
          SlugLayer(
            deformer: const SlugDeformer.flat(),
            layout: underneathLayout,
            inkColor: const Color(0xFF94A3B8),
            contentOffset: const Offset(108, 76),
            sheetColor: const Color(0xFF1E293B),
            sheetRect: badgeRect,
            sheetCornerRadius: 22.0,
            sheetBorderWidth: 2.0,
            sheetBorderColor: const Color(0xFF38BDF8),
          ),
          // Peeling single-sided sticker badge (doubleSided: false -> blank adhesive back).
          SlugLayer(
            deformer: SlugDeformer.stickerPeel(
              progress: 0.38,
              radius: 28.0,
              peelAngleDegrees: 35.0,
            ),
            layout: stickerLayout,
            inkColor: const Color(0xFF111827),
            contentOffset: const Offset(108, 76),
            sheetColor: const Color(0xFFFFF4D6),
            backSheetColor: const Color(0xFFE6DFD3),
            sheetRect: badgeRect,
            sheetCornerRadius: 22.0,
            sheetBorderWidth: 2.5,
            sheetBorderColor: const Color(0xFFD97706),
          ),
        ];

        const surfaceKey = Key('step3_sticker_peel_emojis');
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: RepaintBoundary(
              key: surfaceKey,
              child: _SlugLayersSurface(
                engine: engine,
                layers: layers,
                backgroundColor: const Color(0xFF111622),
                size: surfaceSize,
              ),
            ),
          ),
        );
        await tester.pump();

        await expectLater(
          find.byKey(surfaceKey),
          matchesGoldenFile('goldens/step3_sticker_peel_emojis.png'),
        );
      },
    );

    testWidgets(
      'step3_curved_xr_panel: concave XR HUD panel with monospace telemetry, '
      'ligatures, and color emojis across curved arc',
      (tester) async {
        const surfaceSize = Size(680, 380);
        tester.view.physicalSize = surfaceSize;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final firaBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('FiraCode-VariableFont_wght.ttf'),
        );
        final notoV1Bytes = await tester.runAsync(
          () => loadSlugTestFontBytes('NotoColorEmoji-COLRv1-subset.ttf'),
        );

        final fira = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(
            firaBytes!,
            variations: const [SlugFontVariation.weight(500)],
          ),
        );
        final notoV1 = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(notoV1Bytes!),
        );
        final engine = await tester.runAsync(() => SlugEngine.create());
        addTearDown(() {
          engine!.dispose();
          fira!.dispose();
          notoV1!.dispose();
        });

        final hudChain = SlugFontChain(primary: fira!, fallbacks: [notoV1!]);
        const panelRect = Rect.fromLTWH(56, 48, 568, 284);

        final hudLayout = SlugTextLayout.layout(
          text:
              'XR TELEMETRY HUD // SLUG GPU 🚀\n'
              'encode  <= 0.22ms   frame !== drop\n'
              'arc     == 1.05rad  R => 340px 🔥\n'
              'vCurv   == 0.18     LOD1 4x1 strip\n'
              'status  -> NOMINAL  pass 🎫 120Hz',
          fontChain: hudChain,
          fontSize: 25.0,
          maxWidth: 520.0,
          lineHeight: 1.52,
        );

        engine!.ensureLayoutBaked(hudLayout);

        final layers = [
          SlugLayer(
            deformer: const SlugDeformer.curvedPanel(
              radius: 340.0,
              arcRadians: 1.05,
              verticalCurvature: 0.18,
            ),
            layout: hudLayout,
            inkColor: const Color(0xFFE0F2FE),
            contentOffset: const Offset(92, 82),
            sheetColor: const Color(0xFF132033),
            sheetRect: panelRect,
            sheetCornerRadius: 20.0,
            sheetBorderWidth: 2.0,
            sheetBorderColor: const Color(0xFF38BDF8),
          ),
        ];

        const surfaceKey = Key('step3_curved_xr_panel');
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: RepaintBoundary(
              key: surfaceKey,
              child: _SlugLayersSurface(
                engine: engine,
                layers: layers,
                backgroundColor: const Color(0xFF0A0F1A),
                size: surfaceSize,
              ),
            ),
          ),
        );
        await tester.pump();

        await expectLater(
          find.byKey(surfaceKey),
          matchesGoldenFile('goldens/step3_curved_xr_panel.png'),
        );
      },
    );

    testWidgets(
      'step3_wave_ribbon: traveling sinusoidal banner exercising LOD1 4x2 '
      'grid subdivision with smooth wave lighting normals',
      (tester) async {
        const surfaceSize = Size(680, 320);
        tester.view.physicalSize = surfaceSize;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final ebBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('EBGaramond.ttf'),
        );
        final notoV1Bytes = await tester.runAsync(
          () => loadSlugTestFontBytes('NotoColorEmoji-COLRv1-subset.ttf'),
        );

        final eb = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(ebBytes!),
        );
        final notoV1 = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(notoV1Bytes!),
        );
        final engine = await tester.runAsync(() => SlugEngine.create());
        addTearDown(() {
          engine!.dispose();
          eb!.dispose();
          notoV1!.dispose();
        });

        final bannerChain = SlugFontChain(primary: eb!, fallbacks: [notoV1!]);
        const ribbonRect = Rect.fromLTWH(44, 62, 592, 196);

        final bannerLayout = SlugTextLayout.layout(
          text:
              'Flutter Slug Wave Ribbon 🔥🚀\n'
              'Analytic Jacobians — office waffle ffi\n'
              'LOD1 4x2 Bezier Grid · Smooth Normals',
          fontChain: bannerChain,
          fontSize: 32.0,
          maxWidth: 536.0,
          lineHeight: 1.42,
        );

        engine!.ensureLayoutBaked(bannerLayout);

        final layers = [
          SlugLayer(
            deformer: const SlugDeformer.wave(
              amplitude: 16.0,
              wavelength: 220.0,
              phase: 0.8,
              angleRadians: 0.15,
            ),
            layout: bannerLayout,
            inkColor: const Color(0xFFFFFBF2),
            contentOffset: const Offset(82, 86),
            sheetColor: const Color(0xFF1E3A5F),
            sheetRect: ribbonRect,
            sheetCornerRadius: 16.0,
            sheetBorderWidth: 2.0,
            sheetBorderColor: const Color(0xFF7DD3FC),
          ),
        ];

        const surfaceKey = Key('step3_wave_ribbon');
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: RepaintBoundary(
              key: surfaceKey,
              child: _SlugLayersSurface(
                engine: engine,
                layers: layers,
                backgroundColor: const Color(0xFF111420),
                size: surfaceSize,
              ),
            ),
          ),
        );
        await tester.pump();

        await expectLater(
          find.byKey(surfaceKey),
          matchesGoldenFile('goldens/step3_wave_ribbon.png'),
        );
      },
    );
  });
}
