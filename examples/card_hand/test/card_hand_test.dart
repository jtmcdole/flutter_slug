import 'package:card_hand/main.dart';
import 'package:card_hand/src/card_deck.dart';
import 'package:flutter/foundation.dart' show LicenseRegistry;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slug_font/slug_font.dart';
import 'package:slug_test_fonts/slug_test_fonts.dart';

void main() {
  testWidgets('CardDeckController shapes 24 opaque cards with zero .notdef and '
      'builds 24 planar3D opaque layers for monotonic 8-bit stenciling', (
    tester,
  ) async {
    Future<SlugFontFace> load(String name) async {
      final data = await rootBundle.load(SlugTestFonts.assetPath(name));
      return SlugFontFace.loadFromBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    }

    final serif = await tester.runAsync(() => load(SlugTestFonts.ebGaramond));
    final serifBold = serif!.withVariations(const [
      SlugFontVariation.weight(700),
    ]);
    final code = await tester.runAsync(() => load(SlugTestFonts.firaCode));
    final v1 = await tester.runAsync(() => load(SlugTestFonts.notoColrV1));
    final v0 = await tester.runAsync(() => load(SlugTestFonts.twemojiColrV0));
    addTearDown(() {
      for (final f in [serif, serifBold, code, v1, v0]) {
        f?.dispose();
      }
    });

    final deck = CardDeckController(
      serifRegular: serif,
      serifBold: serifBold,
      codeFace: code!,
      colrV1: v1!,
      colrV0: v0!,
    );
    expect(deck.layouts, hasLength(24));
    for (final layout in deck.layouts) {
      expect(layout.glyphs.every((g) => g.glyphId != 0), isTrue);
    }

    final layers = deck.buildLayers(
      count: 24,
      stageSize: const Size(1280, 720),
      timeSeconds: 0.5,
      activeIndex: 11,
      pointerNorm: Offset.zero,
    );
    expect(layers, hasLength(24));
    expect(layers.every((l) => l.hasOpaqueSheet), isTrue);
    expect(layers.every((l) => l.deformer is SlugPlanar3DDeformer), isTrue);
    expect(layers.last.meshCacheKey, equals(('balatro_card', 11)));
    expect({for (final l in layers) l.meshCacheKey}, hasLength(24));

    // Hit-test center of elevated card returns active index 11.
    final hit = deck.hitTestCard(
      widgetPoint: const Offset(640, 340),
      stageSize: const Size(1280, 720),
      camera: const SlugCamera.identity(),
      count: 24,
      timeSeconds: 0.5,
      activeIndex: 11,
      pointerNorm: Offset.zero,
    );
    expect(hit, equals(11));
  });

  testWidgets(
    'CardHandApp mounts 12-card hand, scrubs count to 24 and zoom to 6x, '
    'toggles overdraw, and registers licenses',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(const CardHandApp());
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 16));
        if (find.byKey(const Key('card_count_slider')).evaluate().isNotEmpty) {
          break;
        }
      }

      expect(find.byKey(const Key('card_count_slider')), findsOneWidget);
      expect(find.textContaining('Cards: 12'), findsOneWidget);

      // Drag card-count slider to maximum (24 cards).
      final countSlider = find.byKey(const Key('card_count_slider'));
      await tester.drag(countSlider, const Offset(200.0, 0.0));
      await tester.pump(const Duration(milliseconds: 32));
      expect(find.textContaining('Cards: 24'), findsOneWidget);
      expect(find.textContaining('255..232'), findsOneWidget);

      // Drag zoom slider and toggle overdraw diagnostic overlay.
      await tester.drag(
        find.byKey(const Key('card_zoom_slider')),
        const Offset(180.0, 0.0),
      );
      await tester.pump(const Duration(milliseconds: 32));
      expect(find.textContaining('Zoom: 6.0x'), findsOneWidget);

      await tester.tap(find.byKey(const Key('card_overdraw_toggle')));
      await tester.pump(const Duration(milliseconds: 32));

      // Tap center stage to elevate/select a card.
      await tester.tapAt(const Offset(640.0, 420.0));
      await tester.pump(const Duration(milliseconds: 32));

      final entries = await tester.runAsync(
        () => LicenseRegistry.licenses.toList(),
      );
      final packages = {for (final e in entries!) ...e.packages};
      expect(
        packages,
        containsAll([
          'EB Garamond',
          'Fira Code',
          'Noto Color Emoji',
          'Twemoji Mozilla',
          'HarfBuzz (harfbuzz.wasm)',
        ]),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}
