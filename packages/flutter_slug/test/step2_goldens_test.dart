@Tags(['local-gpu'])
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slug_font/slug_font.dart';

import 'test_font_loader.dart';

void main() {
  group('Step 2 Cross-GPU Goldens (Impeller + Chrome Wasm)', () {
    testWidgets(
      'step2_flat_serif_ligatures: EBGaramond 1x and 4x magnification',
      (tester) async {
        tester.view.physicalSize = const Size(640, 280);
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

        const surfaceKey = Key('step2_flat_serif_ligatures');
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: RepaintBoundary(
              key: surfaceKey,
              child: ColoredBox(
                color: const Color(0xFFFAF6EE),
                child: SizedBox(
                  width: 640,
                  height: 280,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SlugText(
                          'The Maltese Falcon — office waffle',
                          engine: engine,
                          style: SlugTextStyle(
                            font: eb,
                            fontSize: 32.0,
                            color: const Color(0xFF1E1A16),
                          ),
                        ),
                        const SizedBox(height: 18),
                        // 4x magnified ligatures & em-dash (128px = 4 * 32px)
                        SlugText(
                          'ffi — ffl',
                          engine: engine,
                          style: SlugTextStyle(
                            font: eb,
                            fontSize: 128.0,
                            color: const Color(0xFF1E1A16),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        await expectLater(
          find.byKey(surfaceKey),
          matchesGoldenFile('goldens/step2_flat_serif_ligatures.png'),
        );
      },
    );

    testWidgets(
      'step2_code_and_variations: FiraCode Light & Bold siblings in shared '
      'SlugEngine with incremental uploadAtlasDelta',
      (tester) async {
        tester.view.physicalSize = const Size(560, 200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final firaBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('FiraCode-VariableFont_wght.ttf'),
        );
        final light = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(
            firaBytes!,
            variations: const [SlugFontVariation.weight(300)],
          ),
        );
        final bold = light!.withVariations(const [
          SlugFontVariation.weight(700),
        ]);
        final engine = await tester.runAsync(() => SlugEngine.create());
        addTearDown(() {
          engine!.dispose();
          light.dispose();
          bold.dispose();
        });

        // Explicitly exercise shared SlugAtlasAccumulator + incremental uploadAtlasDelta.
        final acc = SlugAtlasAccumulator();
        final lightShaped = light.shape('a !== b => c');
        final boldShaped = bold.shape('a !== b => c');

        acc.append(light, [for (final g in lightShaped) g.glyphId]);
        engine!.uploadAtlas(acc.snapshot());
        final deltaBold = acc.append(bold, [
          for (final g in boldShaped) g.glyphId,
        ]);
        expect(deltaBold.isEmpty, isFalse);
        engine.uploadAtlasDelta(acc.snapshot(), deltaBold);
        expect(engine.deltaAtlasUploadCount, greaterThanOrEqualTo(1));

        const surfaceKey = Key('step2_code_and_variations');
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: RepaintBoundary(
              key: surfaceKey,
              child: ColoredBox(
                color: const Color(0xFF1A1D24),
                child: SizedBox(
                  width: 560,
                  height: 200,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 32,
                      vertical: 28,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SlugText(
                          'a !== b => c',
                          engine: engine,
                          style: SlugTextStyle(
                            font: light,
                            fontSize: 46.0,
                            color: const Color(0xFFD8DEE9),
                          ),
                        ),
                        const SizedBox(height: 18),
                        SlugText(
                          'a !== b => c',
                          engine: engine,
                          style: SlugTextStyle(
                            font: bold,
                            fontSize: 46.0,
                            color: const Color(0xFF88C0D0),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        await expectLater(
          find.byKey(surfaceKey),
          matchesGoldenFile('goldens/step2_code_and_variations.png'),
        );
      },
    );

    testWidgets(
      'step2_color_emojis_mixed: EBGaramond + COLRv0 + COLRv1 gradients & '
      'composite + CBDT PNG + zoomed vector inspection',
      (tester) async {
        tester.view.physicalSize = const Size(680, 340);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final ebBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('EBGaramond.ttf'),
        );
        final twBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('TwemojiMozilla-COLRv0-subset.ttf'),
        );
        final notoV1Bytes = await tester.runAsync(
          () => loadSlugTestFontBytes('NotoColorEmoji-COLRv1-subset.ttf'),
        );
        final cbdtBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('NotoColorEmoji-CBDT-subset.ttf'),
        );

        final eb = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(ebBytes!),
        );
        final tw = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(twBytes!),
        );
        final notoV1 = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(notoV1Bytes!),
        );
        final cbdt = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(cbdtBytes!),
        );
        final engine = await tester.runAsync(() => SlugEngine.create());
        addTearDown(() {
          engine!.dispose();
          eb!.dispose();
          tw!.dispose();
          notoV1!.dispose();
          cbdt!.dispose();
        });

        final chainV0 = SlugFontChain(primary: eb!, fallbacks: [tw!]);
        final chainV1 = SlugFontChain(primary: eb, fallbacks: [notoV1!]);
        final chainCbdt = SlugFontChain(primary: eb, fallbacks: [cbdt!]);

        const surfaceKey = Key('step2_color_emojis_mixed');
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: RepaintBoundary(
              key: surfaceKey,
              child: ColoredBox(
                color: const Color(0xFFFAF6EE),
                child: SizedBox(
                  width: 680,
                  height: 340,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 18, 24, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SlugText(
                          'COLRv0 Twemoji: Fire 🔥 & Heart ❤️',
                          engine: engine,
                          style: SlugTextStyle(
                            fontChain: chainV0,
                            fontSize: 32.0,
                            color: const Color(0xFF1E1A16),
                          ),
                        ),
                        const SizedBox(height: 10),
                        SlugText(
                          'COLRv1 Noto: Fire 🔥 Rocket 🚀 Ticket 🎫',
                          engine: engine,
                          style: SlugTextStyle(
                            fontChain: chainV1,
                            fontSize: 32.0,
                            color: const Color(0xFF1E1A16),
                          ),
                        ),
                        const SizedBox(height: 10),
                        SlugText(
                          'CBDT PNG Strike: Fire 🔥 & Rocket 🚀',
                          engine: engine,
                          style: SlugTextStyle(
                            fontChain: chainCbdt,
                            fontSize: 32.0,
                            color: const Color(0xFF1E1A16),
                          ),
                        ),
                        const SizedBox(height: 18),
                        // Zoomed pure-vector emoji inspection (96px):
                        // Twemoji COLRv0 🔥 + Noto COLRv1 🔥 🚀 🎫
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            SlugText(
                              '🔥❤️',
                              engine: engine,
                              style: SlugTextStyle(font: tw, fontSize: 96.0),
                            ),
                            const SizedBox(width: 24),
                            SlugText(
                              '🔥🚀🎫',
                              engine: engine,
                              style: SlugTextStyle(
                                font: notoV1,
                                fontSize: 96.0,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        await expectLater(
          find.byKey(surfaceKey),
          matchesGoldenFile('goldens/step2_color_emojis_mixed.png'),
        );
      },
    );

    testWidgets(
      'step2_planar3d_card: perspective-tilted 3D card with serif, monospace '
      'ligatures, and vector color emojis',
      (tester) async {
        tester.view.physicalSize = const Size(640, 360);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final ebBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('EBGaramond.ttf'),
        );
        final firaBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('FiraCode-VariableFont_wght.ttf'),
        );
        final notoV1Bytes = await tester.runAsync(
          () => loadSlugTestFontBytes('NotoColorEmoji-COLRv1-subset.ttf'),
        );

        final eb = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(ebBytes!),
        );
        final fira = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(
            firaBytes!,
            variations: const [SlugFontVariation.weight(600)],
          ),
        );
        final notoV1 = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(notoV1Bytes!),
        );
        final engine = await tester.runAsync(() => SlugEngine.create());
        addTearDown(() {
          engine!.dispose();
          eb!.dispose();
          fira!.dispose();
          notoV1!.dispose();
        });

        const surfaceSize = Size(640, 360);
        final cx = surfaceSize.width * 0.5;
        final cy = surfaceSize.height * 0.5;
        final cardMatrix = Matrix4.identity()
          ..translateByDouble(cx, cy, 0.0, 1.0)
          ..setEntry(3, 2, 0.0012)
          ..rotateY(0.38)
          ..rotateX(-0.14)
          ..translateByDouble(-cx, -cy, 0.0, 1.0);

        final deformer = SlugDeformer.planar3D(
          transform: cardMatrix,
          specularIntensity: 0.32,
        );

        final titleChain = SlugFontChain(primary: eb!, fallbacks: [notoV1!]);
        final codeChain = SlugFontChain(primary: fira!, fallbacks: [notoV1]);

        const surfaceKey = Key('step2_planar3d_card');
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: RepaintBoundary(
              key: surfaceKey,
              child: ColoredBox(
                color: const Color(0xFF1B1816),
                child: SizedBox(
                  width: surfaceSize.width,
                  height: surfaceSize.height,
                  child: Stack(
                    children: [
                      // Matching perspective-tilted parchment card backing.
                      Transform(
                        transform: cardMatrix,
                        child: Center(
                          child: Container(
                            width: 520,
                            height: 260,
                            decoration: BoxDecoration(
                              color: const Color(0xFFFAF6EE),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: const Color(0xFFD6C7AE),
                                width: 2.0,
                              ),
                            ),
                          ),
                        ),
                      ),
                      // Pure-GPU Planar3D Slug vector serif title + emojis.
                      Positioned.fill(
                        child: SlugText(
                          'The Maltese Falcon 🔥🚀',
                          engine: engine,
                          deformer: deformer,
                          contentOffset: const Offset(92, 82),
                          style: SlugTextStyle(
                            fontChain: titleChain,
                            fontSize: 38.0,
                            color: const Color(0xFF1E1A16),
                          ),
                        ),
                      ),
                      // Pure-GPU Planar3D monospace coding ligatures + COLRv1 🎫.
                      Positioned.fill(
                        child: SlugText(
                          'a !== b => c  🎫',
                          engine: engine,
                          deformer: deformer,
                          contentOffset: const Offset(92, 162),
                          style: SlugTextStyle(
                            fontChain: codeChain,
                            fontSize: 32.0,
                            color: const Color(0xFF2E4057),
                          ),
                        ),
                      ),
                      // Pure-GPU Planar3D serif subtitle with ligatures.
                      Positioned.fill(
                        child: SlugText(
                          'office waffle — GPU Bezier precision',
                          engine: engine,
                          deformer: deformer,
                          contentOffset: const Offset(92, 224),
                          style: SlugTextStyle(
                            font: eb,
                            fontSize: 26.0,
                            color: const Color(0xFF5A4E44),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        await expectLater(
          find.byKey(surfaceKey),
          matchesGoldenFile('goldens/step2_planar3d_card.png'),
        );
      },
    );
  });
}
