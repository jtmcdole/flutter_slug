import 'package:flutter/widgets.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slug_font/slug_font.dart';

import 'test_font_loader.dart';

void main() {
  group('SlugScene & SlugText default layout sizing', () {
    testWidgets(
      'SlugScene inside Column -> Expanded (default CrossAxisAlignment.center, '
      'no SizedBox.expand) expands to full parent width and height',
      (tester) async {
        final engine = await tester.runAsync(SlugEngine.create);
        final fontBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('EBGaramond.ttf'),
        );
        final face = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(fontBytes!),
        );
        addTearDown(() {
          engine?.dispose();
          face?.dispose();
        });

        final layout = SlugTextLayout.layout(
          text: 'Expanded SlugScene',
          fontChain: SlugFontChain.single(face!),
          fontSize: 24.0,
        );

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: SizedBox(
                width: 800.0,
                height: 600.0,
                child: Column(
                  children: [
                    const SizedBox(height: 60.0),
                    Expanded(
                      child: SlugScene(
                        key: const Key('expanded_slug_scene'),
                        engine: engine,
                        layers: [
                          SlugLayer(
                            deformer: const SlugDeformer.flat(),
                            layout: layout,
                            sheetColor: const Color(0xFFFAF6EE),
                            sheetRect: const Rect.fromLTWH(20, 20, 300, 200),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final size = tester.getSize(
          find.byKey(const Key('expanded_slug_scene')),
        );
        expect(size.width, equals(800.0));
        expect(size.height, equals(540.0));
      },
    );

    testWidgets(
      'SlugScene inside SingleChildScrollView and UnconstrainedBox never '
      'throws infinite-size layout errors and falls back to finite layer bounds',
      (tester) async {
        final engine = await tester.runAsync(SlugEngine.create);
        addTearDown(() => engine?.dispose());

        // 1. Bounded width, unbounded height (SingleChildScrollView).
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: SizedBox(
                width: 640.0,
                height: 400.0,
                child: SingleChildScrollView(
                  child: SlugScene(
                    key: const Key('scroll_slug_scene'),
                    engine: engine,
                    layers: const [
                      SlugLayer(
                        deformer: SlugDeformer.flat(),
                        sheetColor: Color(0xFFFAF6EE),
                        sheetRect: Rect.fromLTWH(0.0, 0.0, 420.0, 260.0),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        final scrollSize = tester.getSize(
          find.byKey(const Key('scroll_slug_scene')),
        );
        expect(scrollSize.width, equals(640.0));
        expect(scrollSize.height, equals(260.0));

        // 2. Both axes unbounded (UnconstrainedBox) with explicit sheet bounds.
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: UnconstrainedBox(
              child: SlugScene(
                key: const Key('unconstrained_slug_scene'),
                engine: engine,
                layers: const [
                  SlugLayer(
                    deformer: SlugDeformer.flat(),
                    sheetColor: Color(0xFFFAF6EE),
                    sheetRect: Rect.fromLTWH(10.0, 20.0, 300.0, 180.0),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        final uncSize = tester.getSize(
          find.byKey(const Key('unconstrained_slug_scene')),
        );
        expect(uncSize.width, equals(310.0));
        expect(uncSize.height, equals(200.0));

        // 3. Both axes unbounded with empty layers resolves safely to 0x0.
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: UnconstrainedBox(
              child: SlugScene(
                key: const Key('empty_unconstrained_scene'),
                engine: engine,
                layers: const [],
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(
          tester.getSize(find.byKey(const Key('empty_unconstrained_scene'))),
          equals(Size.zero),
        );
      },
    );

    testWidgets(
      'SlugText preserves intrinsic paragraph sizing under loose parent '
      'constraints rather than expanding greedily',
      (tester) async {
        final engine = await tester.runAsync(SlugEngine.create);
        final fontBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('EBGaramond.ttf'),
        );
        final face = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(fontBytes!),
        );
        addTearDown(() {
          engine?.dispose();
          face?.dispose();
        });

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: SizedBox(
                width: 800.0,
                height: 600.0,
                child: Column(
                  children: [
                    SlugText(
                      'Hello',
                      key: const Key('intrinsic_slug_text'),
                      engine: engine,
                      style: SlugTextStyle(font: face!, fontSize: 24.0),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final textSize = tester.getSize(
          find.byKey(const Key('intrinsic_slug_text')),
        );
        expect(textSize.width, greaterThan(20.0));
        expect(textSize.width, lessThan(200.0));
        expect(textSize.height, greaterThan(15.0));
        expect(textSize.height, lessThan(80.0));
      },
    );
  });
}
