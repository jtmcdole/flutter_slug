import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_slug/src/slug_render_plan.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slug_font/slug_font.dart';

import 'test_font_loader.dart';

ui.Color _cardColor(int backToFrontIndex) {
  final r = 30 + backToFrontIndex * 18;
  final g = 230 - backToFrontIndex * 18;
  final b = backToFrontIndex.isEven ? 60 : 200;
  return ui.Color.fromARGB(255, r, g, b);
}

void main() {
  group('SlugRenderPlan Monotonic 8-Bit Stencil IDs (255 Layers)', () {
    test('assigns strictly decreasing IDs 255..244 across 12 overlapping '
        'opaque sheets so Card 10 never overwrites Card 9', () {
      const size = ui.Size(760, 220);
      final layers = [
        for (var i = 0; i < 12; i++)
          SlugLayer(
            deformer: const SlugDeformer.flat(),
            sheetColor: _cardColor(i),
            sheetRect: ui.Rect.fromLTWH(20.0 + i * 40.0, 20.0, 140.0, 180.0),
          ),
      ];

      final plan = SlugRenderPlan.build(logicalSize: size, layers: layers);
      expect(plan.usesStencil, isTrue);
      expect(plan.subPasses, hasLength(12));

      // Front-to-back sub-passes: subPasses[0] is topmost (layers[11], ID 255),
      // subPasses[8] is 9th from top (ID 247), subPasses[9] is 10th (ID 246),
      // subPasses[11] is bottommost (layers[0], ID 244).
      for (var k = 0; k < 12; k++) {
        final expectedId = 255 - k;
        final sp = plan.subPasses[k];
        expect(sp.sheetStencil.mode, equals(SlugStencilMode.stampOpaqueSheet));
        expect(sp.sheetStencil.reference, equals(expectedId));
        expect(sp.sheetStencil.readMask, equals(0xFF));
        expect(sp.sheetStencil.writeMask, equals(0xFF));

        expect(sp.inkStencil.mode, equals(SlugStencilMode.matchSheetId));
        expect(sp.inkStencil.reference, equals(expectedId));
        expect(sp.inkStencil.readMask, equals(0xFF));
        expect(sp.inkStencil.writeMask, equals(0x00));
      }

      // Explicitly verify the old 8-bit bitmask boundary (Cards 9..12).
      expect(plan.subPasses[8].sheetStencil.reference, equals(247));
      expect(plan.subPasses[9].sheetStencil.reference, equals(246));
      expect(plan.subPasses[10].sheetStencil.reference, equals(245));
      expect(plan.subPasses[11].sheetStencil.reference, equals(244));
    });

    test('computes exact rejectHigherOpaque ID thresholds for interleaved '
        'non-opaque layers across 12 opaque sheets', () {
      const size = ui.Size(760, 220);
      final layers = <SlugLayer>[
        // Bottom 3 opaque cards (10th, 11th, 12th from top -> IDs 246, 245, 244).
        for (var i = 0; i < 3; i++)
          SlugLayer(
            deformer: const SlugDeformer.flat(),
            sheetColor: _cardColor(i),
            sheetRect: ui.Rect.fromLTWH(20.0 + i * 40.0, 20.0, 140.0, 180.0),
          ),
        // Non-opaque band sandwiched below top 9 opaque cards (IDs 255..247).
        const SlugLayer(
          deformer: SlugDeformer.flat(),
          sheetColor: ui.Color(0x8000FFFF),
          sheetRect: ui.Rect.fromLTWH(20.0, 90.0, 600.0, 40.0),
        ),
        // Top 9 opaque cards (IDs 255..247).
        for (var i = 3; i < 12; i++)
          SlugLayer(
            deformer: const SlugDeformer.flat(),
            sheetColor: _cardColor(i),
            sheetRect: ui.Rect.fromLTWH(20.0 + i * 40.0, 20.0, 140.0, 180.0),
          ),
        // Topmost non-opaque overlay (0 opaque cards above it).
        const SlugLayer(
          deformer: SlugDeformer.flat(),
          sheetColor: ui.Color(0x40FFFFFF),
          sheetRect: ui.Rect.fromLTWH(20.0, 20.0, 600.0, 180.0),
        ),
      ];

      final plan = SlugRenderPlan.build(logicalSize: size, layers: layers);
      expect(plan.usesStencil, isTrue);
      // 12 opaque front-to-back sub-passes + 2 non-opaque back-to-front sub-passes.
      expect(plan.subPasses, hasLength(14));

      // Sandwiched translucent band: 9 opaque layers above (IDs 255..247),
      // so maxAllowedId = 255 - 9 = 246 (allows background 0 and bottom cards
      // 244..246, rejects top cards 247..255).
      final sandwiched = plan.subPasses[12];
      expect(sandwiched.sheetOpaque, isFalse);
      expect(
        sandwiched.sheetStencil.mode,
        equals(SlugStencilMode.rejectHigherOpaque),
      );
      expect(sandwiched.sheetStencil.reference, equals(246));
      expect(sandwiched.sheetStencil.readMask, equals(0xFF));
      expect(sandwiched.sheetStencil.writeMask, equals(0x00));
      expect(sandwiched.inkStencil.mode, equals(sandwiched.sheetStencil.mode));
      expect(sandwiched.inkStencil.reference, equals(246));

      // Topmost translucent overlay: 0 opaque layers above -> stencil disabled.
      final topmostOverlay = plan.subPasses[13];
      expect(topmostOverlay.sheetOpaque, isFalse);
      expect(topmostOverlay.sheetStencil.mode, equals(SlugStencilMode.none));
      expect(topmostOverlay.inkStencil.mode, equals(SlugStencilMode.none));
    });

    test('supports full 255 unique monotonic IDs (255 -> 1) and safely falls '
        'back to rejectHigherOpaque(0) for layers 256+', () {
      const size = ui.Size(400, 400);
      final layers = [
        for (var i = 0; i < 257; i++)
          const SlugLayer(
            deformer: SlugDeformer.flat(),
            sheetColor: ui.Color(0xFFFAF6EE),
            sheetRect: ui.Rect.fromLTWH(10, 10, 200, 200),
          ),
      ];

      final plan = SlugRenderPlan.build(logicalSize: size, layers: layers);
      expect(plan.usesStencil, isTrue);
      expect(plan.subPasses, hasLength(257));

      // Topmost (k = 0) gets 255; 255th (k = 254) gets 1.
      expect(
        plan.subPasses[0].sheetStencil.mode,
        equals(SlugStencilMode.stampOpaqueSheet),
      );
      expect(plan.subPasses[0].sheetStencil.reference, equals(255));
      expect(
        plan.subPasses[254].sheetStencil.mode,
        equals(SlugStencilMode.stampOpaqueSheet),
      );
      expect(plan.subPasses[254].sheetStencil.reference, equals(1));
      expect(
        plan.subPasses[254].inkStencil.mode,
        equals(SlugStencilMode.matchSheetId),
      );
      expect(plan.subPasses[254].inkStencil.reference, equals(1));

      // 256th & 257th (k = 255, 256) fall back to rejectHigherOpaque(ref: 0).
      for (final k in const [255, 256]) {
        final overflow = plan.subPasses[k];
        expect(
          overflow.sheetStencil.mode,
          equals(SlugStencilMode.rejectHigherOpaque),
        );
        expect(overflow.sheetStencil.reference, equals(0));
        expect(overflow.sheetStencil.readMask, equals(0xFF));
        expect(overflow.sheetStencil.writeMask, equals(0x00));
        expect(
          overflow.inkStencil.mode,
          equals(SlugStencilMode.rejectHigherOpaque),
        );
        expect(overflow.inkStencil.reference, equals(0));
      }
    });
  });

  group('Hardware GPU 12-Card Balatro Stack Stencil Verification', () {
    testWidgets(
      '12 overlapping opaque fanned cards preserve exact front-to-back '
      'occlusion and glyph culling (Card 10 never bleeds over Card 9)',
      tags: 'local-gpu',
      (tester) async {
        final fontBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('FiraCode-VariableFont_wght.ttf'),
        );
        final face = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(fontBytes!),
        );
        final engine = await tester.runAsync(
          () => SlugEngine.create(tuning: SlugTuning.alwaysLiveVector),
        );
        final chain = SlugFontChain.single(face!);

        // 12 fanned cards (layers[0] = Card 12 bottommost -> layers[11] = Card 1
        // topmost). Each card is 140x180 shifted +40px right per layer so every
        // card overlaps its neighbor by 100px and exposes a 40px strip on the
        // left (and Card 1 is fully exposed on the right).
        //
        // Crucially, layers[2] (Card 10, ID 246) sits directly beneath
        // layers[3] (Card 9, ID 247) across x=[140..240]. Under the old 8-bit
        // bitmask, Card 10 overwrote Card 9; with monotonic IDs 255->1, Card 9
        // cleanly occludes Card 10's sheet AND Card 10's occluded ink.
        const canvasSize = Size(760, 220);
        const cardRanks = [
          '2',
          '3',
          '4',
          '5',
          '6',
          '7',
          '8',
          '9',
          'T',
          'J',
          'Q',
          'K',
        ];
        final layers = <SlugLayer>[];
        for (var i = 0; i < 12; i++) {
          final left = 20.0 + i * 40.0;
          final rect = ui.Rect.fromLTWH(left, 20.0, 140.0, 180.0);
          // Place a visible rank glyph on the left strip AND heavy 'MMMM' ink
          // on the lower-right half of Card 10 (i == 2) that must be fully
          // hardware-culled beneath Card 9 (i == 3).
          final rankLayout = SlugTextLayout.layout(
            text: cardRanks[i],
            fontChain: chain,
            fontSize: 28.0,
          );
          final SlugParagraphLayout cardLayout;
          if (i == 2) {
            final occludedInk = SlugTextLayout.layout(
              text: 'MMMM',
              fontChain: chain,
              fontSize: 32.0,
            );
            cardLayout = SlugParagraphLayout.compose([
              SlugLayoutBlock(layout: rankLayout, offsetX: 8.0, offsetY: 12.0),
              SlugLayoutBlock(
                layout: occludedInk,
                offsetX: 46.0,
                offsetY: 112.0,
              ),
            ]);
          } else {
            cardLayout = SlugParagraphLayout.compose([
              SlugLayoutBlock(layout: rankLayout, offsetX: 8.0, offsetY: 12.0),
            ]);
          }
          engine!.ensureLayoutBaked(cardLayout);
          layers.add(
            SlugLayer(
              deformer: const SlugDeformer.flat(),
              layout: cardLayout,
              inkColor: const ui.Color(0xFF000000),
              contentOffset: rect.topLeft,
              sheetColor: _cardColor(i),
              sheetRect: rect,
              meshCacheKey: ('balatro_card', i),
            ),
          );
        }

        final img = engine!.renderLayers(
          logicalSize: canvasSize,
          devicePixelRatio: 1.0,
          backgroundColor: const ui.Color(0xFF000000),
          layers: layers,
        );
        expect(img, isNotNull);
        expect(engine.stencilTextureCount, equals(1));

        final rgba = await tester.runAsync(
          () => img!.toByteData(format: ui.ImageByteFormat.rawRgba),
        );
        img!.dispose();
        expect(rgba, isNotNull);

        int px(int x, int y) => (y * 760 + x) * 4;
        void expectPixelColor(int x, int y, ui.Color expected, String label) {
          final off = px(x, y);
          final r = rgba!.getUint8(off + 0);
          final g = rgba.getUint8(off + 1);
          final b = rgba.getUint8(off + 2);
          final a = rgba.getUint8(off + 3);
          expect(
            r,
            closeTo((expected.r * 255.0).round(), 3),
            reason: '$label R mismatch at ($x, $y)',
          );
          expect(
            g,
            closeTo((expected.g * 255.0).round(), 3),
            reason: '$label G mismatch at ($x, $y)',
          );
          expect(
            b,
            closeTo((expected.b * 255.0).round(), 3),
            reason: '$label B mismatch at ($x, $y)',
          );
          expect(a, greaterThan(250), reason: '$label alpha at ($x, $y)');
        }

        // 1. Verify EVERY single card's unoccluded lower strip displays its own
        //    sheetColor (including Card 12..Card 9 at i = 0..3 and Card 1 at i = 11).
        for (var i = 0; i < 12; i++) {
          final sampleX = i < 11 ? (20 + i * 40 + 20) : (20 + 11 * 40 + 70);
          expectPixelColor(sampleX, 165, _cardColor(i), 'Card backToFront[$i]');
        }

        // 2. Verify Card 10's visible rank glyph ('4' at i = 2, x=[108..134],
        //    y=[32..62]) actually rendered dark ink pixels (matchSheetId == 246).
        var card10InkPixels = 0;
        for (var y = 32; y < 66; y++) {
          for (var x = 104; x < 138; x++) {
            final off = px(x, y);
            if (rgba!.getUint8(off + 0) < 25 &&
                rgba.getUint8(off + 1) < 25 &&
                rgba.getUint8(off + 2) < 25) {
              card10InkPixels++;
            }
          }
        }
        expect(
          card10InkPixels,
          greaterThan(20),
          reason: 'Card 10 visible rank glyph should render via matchSheetId',
        );

        // 3. Verify Card 10's heavy 'MMMM' ink underneath Card 9 (x=[146..176],
        //    y=[132..168]) is 100% culled by Card 9's stencil ID 247 (zero dark
        //    bleed; every pixel matches Card 9's solid sheet color).
        final card9Color = _cardColor(3);
        for (var y = 132; y < 168; y += 2) {
          for (var x = 146; x < 176; x += 2) {
            expectPixelColor(x, y, card9Color, 'Card 9 occluding Card 10 ink');
          }
        }

        // 4. Verify sandwiched translucent layer between Card 10 (i = 2, ID 246)
        //    and Card 9 (i = 3, ID 247) draws over Card 10 & background, and is
        //    strictly culled behind Card 9..Card 1.
        final layersWithSandwich = <SlugLayer>[
          ...layers.sublist(0, 3),
          const SlugLayer(
            deformer: SlugDeformer.flat(),
            sheetColor: ui.Color(0x8000FFFF),
            sheetRect: ui.Rect.fromLTWH(20.0, 90.0, 700.0, 40.0),
          ),
          ...layers.sublist(3),
        ];

        final sandwichImg = engine.renderLayers(
          logicalSize: canvasSize,
          devicePixelRatio: 1.0,
          backgroundColor: const ui.Color(0xFF000000),
          layers: layersWithSandwich,
        );
        expect(sandwichImg, isNotNull);
        final sRgba = await tester.runAsync(
          () => sandwichImg!.toByteData(format: ui.ImageByteFormat.rawRgba),
        );
        sandwichImg!.dispose();
        expect(sRgba, isNotNull);

        // Over Card 9 (x = 160, y = 110): must be pure Card 9 (culled).
        final c9Off = px(160, 110);
        expect(
          sRgba!.getUint8(c9Off + 0),
          closeTo((card9Color.r * 255.0).round(), 3),
        );
        expect(
          sRgba.getUint8(c9Off + 1),
          closeTo((card9Color.g * 255.0).round(), 3),
        );
        expect(
          sRgba.getUint8(c9Off + 2),
          closeTo((card9Color.b * 255.0).round(), 3),
        );

        // Over Card 10 (x = 120, y = 110): 50% cyan (0, 255, 255) blended over
        // Card 10 (66, 194, 60) -> B channel jumps from 60 to ~158.
        final c10Off = px(120, 110);
        expect(sRgba.getUint8(c10Off + 2), greaterThan(135));
        expect(sRgba.getUint8(c10Off + 0), lessThan(45));

        // Over empty black background (x = 700, y = 110): 50% cyan over black.
        final bgOff = px(700, 110);
        expect(sRgba.getUint8(bgOff + 0), lessThan(10));
        expect(sRgba.getUint8(bgOff + 1), inInclusiveRange(115, 140));
        expect(sRgba.getUint8(bgOff + 2), inInclusiveRange(115, 140));

        engine.dispose();
        face.dispose();
        expect(engine.stencilTextureCount, equals(0));
      },
    );
  });
}
