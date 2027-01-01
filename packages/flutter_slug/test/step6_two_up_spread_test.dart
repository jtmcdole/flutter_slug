import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_slug/src/slug_render_plan.dart';
import 'package:flutter_slug/src/slug_uniforms.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slug_font/slug_font.dart';

import 'test_font_loader.dart';

void main() {
  group('Step 6 2-Up Book Spread Geometry, Camera, and Render Plan', () {
    test(
      'spineAnchored cylinderFold lands flush on opposite half at t=1 for '
      'both forward and reverse turns',
      () {
        const pageW = 540.0;
        const pageH = 740.0;
        const spineX = 540.0;
        const rightRect = ui.Rect.fromLTWH(spineX, 0.0, pageW, pageH);
        const leftRect = ui.Rect.fromLTWH(0.0, 0.0, pageW, pageH);

        // Forward turn: right leaf flips onto left slot [0..540].
        final fwd = SlugUniformPacking.resolveCylinderFold(
          SlugDeformer.pageTurn(
                progress: 1.0,
                radius: 58.0,
                tiltDegrees: 18.0,
                reverseDirection: false,
                spineAnchored: true,
              )
              as SlugCylinderFoldDeformer,
          rightRect,
        );
        expect(fwd.isActive, isTrue);
        expect(fwd.landingBlend, closeTo(1.0, 1e-6));
        expect(fwd.dirX, closeTo(1.0, 1e-6));
        expect(fwd.dirY, closeTo(0.0, 1e-6));
        expect(fwd.radius, closeTo(1.0, 1e-6));

        for (final localOffset in [0.0, 54.0, pageW * 0.5, pageW - 10.0]) {
          final x = spineX + localOffset;
          final s = (x - fwd.foldOriginX) * fwd.dirX;
          final landedX = x - (2.0 * s - math.pi * fwd.radius) * fwd.dirX;
          expect(landedX, closeTo(spineX - localOffset, 1e-4));
        }

        // Reverse turn: left leaf flips onto right slot [540..1080].
        final rev = SlugUniformPacking.resolveCylinderFold(
          SlugDeformer.pageTurn(
                progress: 1.0,
                radius: 58.0,
                tiltDegrees: -16.0,
                reverseDirection: true,
                spineAnchored: true,
              )
              as SlugCylinderFoldDeformer,
          leftRect,
        );
        expect(rev.isActive, isTrue);
        expect(rev.landingBlend, closeTo(1.0, 1e-6));
        expect(rev.dirX, closeTo(-1.0, 1e-6));
        expect(rev.dirY, closeTo(0.0, 1e-6));
        expect(rev.radius, closeTo(1.0, 1e-6));

        // Mirrored verso glyph at rawPageX -> localX = pageW - rawPageX lands at spineX + rawPageX.
        for (final rawPageX in [0.0, 54.0, pageW * 0.5, pageW - 10.0]) {
          final localX = pageW - rawPageX;
          final s = (localX - rev.foldOriginX) * rev.dirX;
          final landedX = localX - (2.0 * s - math.pi * rev.radius) * rev.dirX;
          expect(landedX, closeTo(spineX + rawPageX, 1e-4));
        }
      },
    );

    test(
      'SlugRenderPlan routes 4-bit front-to-back stencils and cross-spine '
      'flap drop shadow onto opposite spread page',
      () {
        const size = ui.Size(1280, 720);
        const leftRect = ui.Rect.fromLTWH(100, 20, 540, 680);
        const rightRect = ui.Rect.fromLTWH(640, 20, 540, 680);

        final plan = SlugRenderPlan.build(
          logicalSize: size,
          layers: [
            // Static left page (opposite side of spine from turning right page).
            const SlugLayer(
              deformer: SlugDeformer.flat(),
              sheetColor: ui.Color(0xFFFAF6EE),
              sheetRect: leftRect,
              spreadSide: .left,
              gutterShadowStrength: 1.0,
              paperGrainIntensity: 0.85,
            ),
            // Revealed right page (same side as turning right page).
            const SlugLayer(
              deformer: SlugDeformer.flat(),
              sheetColor: ui.Color(0xFFFAF6EE),
              sheetRect: rightRect,
              spreadSide: .right,
              gutterShadowStrength: 1.0,
              paperGrainIntensity: 0.85,
            ),
            // Turning right page with spine-anchored fold.
            SlugLayer(
              deformer: SlugDeformer.pageTurn(
                progress: 0.45,
                radius: 56.0,
                tiltDegrees: 12.0,
                spineAnchored: true,
              ),
              sheetColor: const ui.Color(0xFFFAF6EE),
              backSheetColor: const ui.Color(0xFFF3ECE0),
              sheetRect: rightRect,
              spreadSide: .right,
              gutterShadowStrength: 1.0,
              paperGrainIntensity: 0.85,
            ),
          ],
        );

        expect(plan.usesStencil, isTrue);
        expect(plan.subPasses, hasLength(4));

        // 0: Layer 3 flap (bit 0x01)
        expect(plan.subPasses[0].layerMode, equals(2.0));
        expect(plan.subPasses[0].sheetStencil.reference, equals(0x01));
        expect(plan.subPasses[0].spineX, equals(rightRect.left));
        expect(plan.subPasses[0].gutterShadowStrength, equals(1.0));
        expect(plan.subPasses[0].paperGrainIntensity, equals(0.85));

        // 1: Layer 2 curling front (bit 0x02)
        expect(plan.subPasses[1].layerMode, equals(1.0));
        expect(plan.subPasses[1].sheetStencil.reference, equals(0x02));
        expect(plan.subPasses[1].sheetStencil.readMask, equals(0x01));

        // 2: Layer 1 revealed right background (bit 0x04, under-cylinder shadow layerMode 0.0)
        expect(plan.subPasses[2].layerMode, equals(0.0));
        expect(plan.subPasses[2].curlActive, equals(0.0));
        expect(plan.subPasses[2].curlShadow, isNotNull);
        expect(plan.subPasses[2].sheetStencil.reference, equals(0x04));
        expect(plan.subPasses[2].sheetStencil.readMask, equals(0x03));

        // 3: Layer 0 static left page (bit 0x08, cross-spine flap shadow layerMode 1.0)
        expect(plan.subPasses[3].layerMode, equals(1.0));
        expect(plan.subPasses[3].curlActive, equals(0.0));
        expect(plan.subPasses[3].curlShadow, isNotNull);
        expect(plan.subPasses[3].spineX, equals(leftRect.right));
        expect(plan.subPasses[3].sheetStencil.reference, equals(0x08));
        expect(plan.subPasses[3].sheetStencil.readMask, equals(0x07));
      },
    );

    test(
      'SlugCamera projects and unprojects accurately at 2.5x and 6x zoom',
      () {
        const size = ui.Size(800, 600);
        const cam = SlugCamera(zoom: 6.0, center: ui.Offset(540.0, 370.0));
        const p = ui.Offset(560.0, 355.0);

        final projected = SlugSurfaceHitMapper.projectToWidget(
          localPos: p,
          logicalSize: size,
          deformer: const SlugDeformer.flat(),
          camera: cam,
        );
        expect(projected.dx, closeTo(400.0 + 20.0 * 6.0, 1e-6));
        expect(projected.dy, closeTo(300.0 - 15.0 * 6.0, 1e-6));

        final unprojected = SlugSurfaceHitMapper.unprojectToLayout(
          pointerLocal: projected,
          logicalSize: size,
          deformer: const SlugDeformer.flat(),
          camera: cam,
        );
        expect(unprojected.dx, closeTo(p.dx, 1e-6));
        expect(unprojected.dy, closeTo(p.dy, 1e-6));

        expect(cam.copyWith(zoom: 2.5).zoom, equals(2.5));
        expect(cam.copyWith(clearCenter: true).center, isNull);
        expect(cam.toString(), contains('SlugCamera'));
      },
    );
  });

  group('Step 6 2-Up Book Spread & Paper Grain Golden (Impeller + Chrome Wasm)', () {
    testWidgets(
      'step6_two_up_book_spread: open 2-up spread with justified book typography, '
      'gutter AO, procedural paper grain, and spine-anchored page curl',
      (tester) async {
        const surfaceSize = Size(720, 460);
        tester.view.physicalSize = surfaceSize;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final ebBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('EBGaramond.ttf'),
        );
        final eb = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(ebBytes!),
        );
        final engine = await tester.runAsync(() => SlugEngine.create());
        addTearDown(() {
          engine!.dispose();
          eb!.dispose();
        });

        final chain = SlugFontChain.single(eb!);
        const pageW = 320.0;
        const pageH = 420.0;
        const marginX = 28.0;
        const contentW = pageW - marginX * 2.0;

        SlugParagraphLayout buildBookPage({
          required String header,
          required String folio,
          String? chapterNum,
          String? chapterTitle,
          required List<(String, bool)> paragraphs,
        }) {
          final blocks = <SlugLayoutBlock>[
            SlugLayoutBlock(
              layout: SlugTextLayout.layout(
                text: header,
                fontChain: chain,
                fontSize: 9.0,
                maxWidth: contentW,
                textAlign: .center,
              ),
              offsetX: marginX,
              offsetY: 16.0,
            ),
          ];
          var y = 44.0;
          if (chapterNum != null) {
            final numLayout = SlugTextLayout.layout(
              text: chapterNum,
              fontChain: chain,
              fontSize: 10.5,
              maxWidth: contentW,
              textAlign: .center,
            );
            blocks.add(
              SlugLayoutBlock(layout: numLayout, offsetX: marginX, offsetY: y),
            );
            y += numLayout.height + 6.0;
          }
          if (chapterTitle != null) {
            final titleLayout = SlugTextLayout.layout(
              text: chapterTitle,
              fontChain: chain,
              fontSize: 16.0,
              maxWidth: contentW,
              textAlign: .center,
            );
            blocks.add(
              SlugLayoutBlock(
                layout: titleLayout,
                offsetX: marginX,
                offsetY: y,
              ),
            );
            y += titleLayout.height + 10.0;
          }
          for (final (para, indent) in paragraphs) {
            final pLayout = SlugTextLayout.layout(
              text: para,
              fontChain: chain,
              fontSize: 12.0,
              maxWidth: contentW,
              lineHeight: 1.40,
              textAlign: .justify,
              firstLineIndent: indent ? 18.0 : 0.0,
            );
            blocks.add(
              SlugLayoutBlock(layout: pLayout, offsetX: marginX, offsetY: y),
            );
            y += pLayout.height + 5.0;
          }
          blocks.add(
            SlugLayoutBlock(
              layout: SlugTextLayout.layout(
                text: folio,
                fontChain: chain,
                fontSize: 9.0,
                maxWidth: contentW,
                textAlign: .center,
              ),
              offsetX: marginX,
              offsetY: pageH - 26.0,
            ),
          );
          return SlugParagraphLayout.compose(
            blocks,
            width: pageW,
            height: pageH,
          );
        }

        final leftPage = buildBookPage(
          header: 'DASHIELL HAMMETT',
          folio: '2',
          paragraphs: const [
            (
              'Samuel Spade\'s jaw was long and bony, his chin a jutting v '
              'under the more flexible v of his mouth. His nostrils curved '
              'back to make another, smaller, v. His yellow-grey eyes were '
              'horizontal. The v motif was picked up again by thickish brows.',
              true,
            ),
            (
              'He looked rather pleasantly like a blond satan. He said to '
              'Effie Perine: "Yes, sweetheart?"',
              true,
            ),
            (
              'She was a lanky sunburned girl whose tan dress of thin woolen '
              'stuff clung to her with an effect of dampness. Her eyes were '
              'brown and playful in a shiny boyish face.',
              true,
            ),
          ],
        );

        final rightFrontPage = buildBookPage(
          header: 'THE MALTESE FALCON',
          folio: '3',
          chapterNum: 'CHAPTER 1',
          chapterTitle: 'SPADE & ARCHER',
          paragraphs: const [
            (
              'She finished shutting the door behind her, leaned against it, '
              'and said: "There\'s a girl wants to see you. Her name\'s '
              'Wonderly."',
              false,
            ),
            (
              '"A customer?" "I guess so. You\'ll want to see her anyway: '
              'she\'s a knockout." "Shoo her in, darling," said Spade.',
              true,
            ),
            (
              'Across the polished mahogany desk, difficult ffi and ffl '
              'ligatures curved cleanly over the cylinder horizon.',
              true,
            ),
          ],
        );

        final versoPage = buildBookPage(
          header: 'DASHIELL HAMMETT',
          folio: '4',
          paragraphs: const [
            (
              'Miss Wonderly was tall and pliantly slender, without '
              'angularity anywhere. Cobalt-blue eyes were shyly wide under '
              'a small dark hat that framed her red-brown curls.',
              true,
            ),
            (
              'Spade rose bowing and indicating with a thick-fingered hand '
              'the oaken armchair beside his desk. She sat down on the very '
              'edge of the chair and looked past him toward the fog-gray '
              'window overlooking Sutter Street.',
              true,
            ),
            (
              'Her voice dropped to a careful murmur as she spoke of her '
              'missing sister and a tall dark man named Floyd Thursby who '
              'had left San Francisco on a midnight ferry across the bay.',
              true,
            ),
            (
              'Difficult ffi and ffl ligatures wrap smoothly across the '
              'outer cylinder crest with zero bitmap blur and crisp optical '
              'serif contrast right up to the grazing horizon.',
              true,
            ),
          ],
        );

        final revealedRightPage = buildBookPage(
          header: 'THE MALTESE FALCON',
          folio: '5',
          paragraphs: const [
            (
              'Miles Archer came in from the outer office, a man of medium '
              'height, solidly built, wide in the shoulders, thick in the '
              'neck, with a jovial heavy-jawed red face.',
              true,
            ),
            (
              'He closed the door softly and waited beside the window while '
              'fog drifted up from San Francisco Bay. Spade introduced him '
              'briefly and asked him to take the evening watch outside the '
              'St. Mark Hotel.',
              true,
            ),
            (
              'Down below in the canyon of Market Street, cable car bells '
              'rang faintly through the cool Pacific dusk as two detectives '
              'split a hundred-dollar retainer across the oak blotter.',
              true,
            ),
          ],
        );

        engine!.ensureLayoutBaked(leftPage);
        engine.ensureLayoutBaked(rightFrontPage);
        engine.ensureLayoutBaked(versoPage);
        engine.ensureLayoutBaked(revealedRightPage);

        const leftRect = ui.Rect.fromLTWH(0.0, 0.0, pageW, pageH);
        const rightRect = ui.Rect.fromLTWH(pageW, 0.0, pageW, pageH);
        const camera = SlugCamera(
          zoom: 0.92,
          center: ui.Offset(pageW, pageH * 0.5),
        );

        final layers = [
          // Static left page (receives overturned flap drop shadow across spine).
          SlugLayer(
            deformer: const SlugDeformer.flat(),
            layout: leftPage,
            inkColor: const Color(0xFF1E1A16),
            contentOffset: leftRect.topLeft,
            sheetColor: const Color(0xFFFAF6EE),
            sheetRect: leftRect,
            spreadSide: .left,
            gutterShadowStrength: 1.0,
            paperGrainIntensity: 1.0,
          ),
          // Revealed right page underneath turning right leaf.
          SlugLayer(
            deformer: const SlugDeformer.flat(),
            layout: revealedRightPage,
            inkColor: const Color(0xFF1E1A16),
            contentOffset: rightRect.topLeft,
            sheetColor: const Color(0xFFFAF6EE),
            sheetRect: rightRect,
            spreadSide: .right,
            gutterShadowStrength: 1.0,
            paperGrainIntensity: 1.0,
          ),
          // Spine-anchored curling right leaf with overturned verso text.
          SlugLayer(
            deformer: SlugDeformer.pageTurn(
              progress: 0.58,
              radius: 42.0,
              tiltDegrees: 10.0,
              spineAnchored: true,
            ),
            layout: rightFrontPage,
            versoLayout: versoPage,
            inkColor: const Color(0xFF1E1A16),
            versoInkColor: const Color(0xFF1E1A16),
            contentOffset: rightRect.topLeft,
            sheetColor: const Color(0xFFFAF6EE),
            backSheetColor: const Color(0xFFF3ECE0),
            sheetRect: rightRect,
            spreadSide: .right,
            gutterShadowStrength: 1.0,
            paperGrainIntensity: 1.0,
          ),
        ];

        const surfaceKey = Key('step6_two_up_book_spread');
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: RepaintBoundary(
              key: surfaceKey,
              child: SizedBox(
                width: surfaceSize.width,
                height: surfaceSize.height,
                child: SlugScene(
                  engine: engine,
                  layers: layers,
                  camera: camera,
                  backgroundColor: const Color(0xFF231F1C),
                  tuning: .alwaysLiveVector,
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        await expectLater(
          find.byKey(surfaceKey),
          matchesGoldenFile('goldens/step6_two_up_book_spread.png'),
        );
      },
      tags: const ['local-gpu'],
    );
  });
}
