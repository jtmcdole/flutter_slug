import 'package:flutter/foundation.dart' show LicenseRegistry;
import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gallery_bench/main.dart';
import 'package:gallery_bench/src/studio_assets.dart';
import 'package:gallery_bench/src/studio_licenses.dart';
import 'package:gallery_bench/src/tabs/card_tabletop_tab.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slug_font/slug_font.dart';

Future<void> _waitForStudioBootstrap(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      break;
    }
  }
  await tester.pump();
}

Future<void> _tapKey(WidgetTester tester, String keyName) async {
  final finder = find.byKey(Key(keyName));
  expect(finder, findsOneWidget, reason: 'Expected widget with key "$keyName"');
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

void main() {
  testWidgets(
    'GalleryBenchApp mounts all 4 tabs, toggles overlays/policies, interacts '
    'with controls, and completes benchmark sweep when GPU is enabled',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(const GalleryBenchApp(benchmarkFrameCount: 24));
      await _waitForStudioBootstrap(tester);

      expect(find.byType(GalleryBenchApp), findsOneWidget);
      expect(find.byKey(const Key('studio_tab_0')), findsOneWidget);
      expect(find.byKey(const Key('studio_tab_1')), findsOneWidget);
      expect(find.byKey(const Key('studio_tab_2')), findsOneWidget);
      expect(find.byKey(const Key('studio_tab_3')), findsOneWidget);

      final hasLiveGpu =
          find.text('Impeller flutter_gpu').evaluate().isNotEmpty ||
          find.text('WebGL2 OffscreenCanvas').evaluate().isNotEmpty;

      // Tab 1: Book & Sticker Curl controls + 1x/3x/6x horizon zoom.
      await _tapKey(tester, 'book_zoom_3x');
      await _tapKey(tester, 'book_zoom_6x');
      await _tapKey(tester, 'book_zoom_1x');
      await _tapKey(tester, 'book_mode_sticker');
      await _tapKey(tester, 'book_mode_reader');

      // Cycle global debug overlays & render policies from the toolbar.
      for (final mode in SlugDebugOverlayMode.values) {
        await _tapKey(tester, 'toolbar_overlay_${mode.name}');
      }
      await _tapKey(tester, 'toolbar_overlay_none');

      for (final policy in SlugRenderPolicy.values) {
        await _tapKey(tester, 'toolbar_policy_${policy.name}');
      }
      await _tapKey(tester, 'toolbar_policy_autoRetained');

      await _tapKey(tester, 'toolbar_stem_boost');
      await _tapKey(tester, 'toolbar_stem_boost');

      // Tab 2: 3D Perspective Card Tabletop + .cacheStatus toggle + tilt.
      await _tapKey(tester, 'studio_tab_1');
      expect(find.byKey(const Key('tabletop_card_serif')), findsOneWidget);
      await _tapKey(tester, 'tabletop_cache_status_toggle');
      await tester
          .pump(); // Second frame promotes resting cards to retainedCache.
      await _tapKey(tester, 'tabletop_demo_tilt_toggle');
      await _tapKey(tester, 'tabletop_demo_tilt_toggle');
      await _tapKey(tester, 'tabletop_cache_status_toggle');

      // Tab 3: Kinetic Motion, Curved XR HUD & Ligature Playground.
      await _tapKey(tester, 'studio_tab_2');
      for (final surface in const ['flat', 'planar3D', 'wave', 'curvedPanel']) {
        await _tapKey(tester, 'hud_surface_$surface');
      }
      await _tapKey(tester, 'hud_corpus_code');
      await _tapKey(tester, 'hud_slice_neq_two_thirds');
      await _tapKey(tester, 'hud_caret_right');
      await _tapKey(tester, 'hud_motion_wordPop');
      await _tapKey(tester, 'hud_motion_cascade');

      // Tab 4: Runtime Font Loader & OpenType Feature Lab.
      await _tapKey(tester, 'studio_tab_3');
      expect(find.byKey(const Key('font_lab_sample_input')), findsOneWidget);
      await _tapKey(tester, 'font_preset_eb_garamond');
      await _tapKey(tester, 'font_feat_smcp');
      await _tapKey(tester, 'font_feat_zero');
      await _tapKey(tester, 'font_feat_ss01');
      await _tapKey(tester, 'font_liga_none');
      await _tapKey(tester, 'font_liga_contextualAndStandard');

      // Open global diagnostic drawer and run the automated benchmark sweep
      // when live GPU rendering is active.
      await _tapKey(tester, 'toolbar_open_drawer_btn');
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byKey(const Key('drawer_run_benchmark_btn')), findsOneWidget);

      if (hasLiveGpu) {
        await _tapKey(tester, 'drawer_run_benchmark_btn');
        for (var tick = 0; tick < 25; tick++) {
          await tester.pump(const Duration(milliseconds: 16));
          if (find
              .byKey(const Key('benchmark_report_header'))
              .evaluate()
              .isNotEmpty) {
            break;
          }
        }
        expect(
          find.byKey(const Key('benchmark_report_header')),
          findsOneWidget,
        );
        expect(find.textContaining('24 frames'), findsOneWidget);
        expect(find.text('cpuEncodeMs'), findsOneWidget);
        expect(find.text('gpuTimeMs'), findsOneWidget);
        expect(find.text('meshBuildMs'), findsOneWidget);
      }

      // Unmount cleanly without exceptions or leaks.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'StudioFontBundle shapes MalteseFalconCorpus and color emoji fallbacks cleanly',
    (tester) async {
      final bundle = await tester.runAsync(StudioFontBundle.load);
      expect(bundle, isNotNull);
      addTearDown(bundle!.dispose);

      expect(MalteseFalconCorpus.pages.length, greaterThanOrEqualTo(4));
      final page0 = MalteseFalconCorpus.pages.first;
      final layout = SlugTextLayout.layout(
        text: page0.frontText,
        fontChain: bundle.serifEmojiChain,
        fontSize: 20.0,
        maxWidth: 420.0,
      );
      expect(layout.glyphs.length, greaterThan(100));
      expect(
        layout.clusters.any((c) => c.ligatureComponentCount >= 2),
        isTrue,
        reason: 'Expected serif ffi/fi ligatures in Maltese Falcon excerpt',
      );
      expect(
        layout.glyphs.any((g) => g.face.faceId == bundle.notoColrV1.faceId),
        isTrue,
        reason: 'Expected inline COLRv1 emoji fallback glyphs in book excerpt',
      );
    },
  );

  testWidgets(
    'registerStudioLicenses registers full verbatim font and HarfBuzz licenses',
    (tester) async {
      registerStudioLicenses();
      final entries = await tester.runAsync(
        () => LicenseRegistry.licenses.toList(),
      );
      expect(entries, isNotNull);

      final textByPackage = <String, StringBuffer>{};
      for (final entry in entries!) {
        final joined = [for (final p in entry.paragraphs) p.text].join('\n');
        for (final pkg in entry.packages) {
          (textByPackage[pkg] ??= StringBuffer())
            ..writeln(joined)
            ..writeln();
        }
      }

      for (final oflPkg in const [
        'EB Garamond',
        'Fira Code',
        'Noto Color Emoji',
      ]) {
        final text = textByPackage[oflPkg]?.toString() ?? '';
        expect(
          text,
          contains('SIL OPEN FONT LICENSE Version 1.1'),
          reason: 'Missing verbatim OFL 1.1 license for $oflPkg',
        );
      }

      final twemojiText = textByPackage['Twemoji Mozilla']?.toString() ?? '';
      expect(twemojiText, contains('Apache License'));
      expect(twemojiText, contains('Version 2.0, January 2004'));
      expect(
        twemojiText,
        contains(
          'Creative Commons Attribution 4.0 International Public License',
        ),
      );

      final harfbuzzText =
          textByPackage['HarfBuzz (harfbuzz.wasm)']?.toString() ?? '';
      expect(harfbuzzText, contains('The harfbuzzjs project authors'));
      expect(
        harfbuzzText,
        contains('HarfBuzz is licensed under the so-called "Old MIT" license'),
      );
    },
  );

  testWidgets(
    'GalleryBenchApp renders Tabs 1-4 at native physical resolution via '
    'SlugCamera without FittedBox/Transform.scale bitmap upscaling',
    (tester) async {
      // Simulate a HiDPI 2.0x monitor (1280x820 logical => 2560x1640 physical).
      tester.view.physicalSize = const Size(2560, 1640);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(const GalleryBenchApp(benchmarkFrameCount: 16));
      await _waitForStudioBootstrap(tester);

      // Verify startup defaults match maltese_reader: autoRetained + StemBoost.
      final autoPolicyChip = tester.widget<ChoiceChip>(
        find.byKey(const Key('toolbar_policy_autoRetained')),
      );
      expect(autoPolicyChip.selected, isTrue);
      final stemBoostChip = tester.widget<FilterChip>(
        find.byKey(const Key('toolbar_stem_boost')),
      );
      expect(stemBoostChip.selected, isTrue);

      final hasLiveGpu =
          find.text('Impeller flutter_gpu').evaluate().isNotEmpty ||
          find.text('WebGL2 OffscreenCanvas').evaluate().isNotEmpty;

      if (hasLiveGpu) {
        // Tab 1: BookCurlTab SlugScene must size directly to the LayoutBuilder
        // stage viewport with zero FittedBox or Transform ancestors, and drive
        // 1x/3x/6x Horizon Zoom purely via SlugCamera without shrinking or
        // resizing the backing viewport or inflating sheetRect.
        final sceneFinder = find.byKey(const Key('book_curl_slug_scene'));
        expect(sceneFinder, findsOneWidget);
        expect(
          find.ancestor(of: sceneFinder, matching: find.byType(FittedBox)),
          findsNothing,
        );

        final stageSize = tester.getSize(sceneFinder);
        expect(stageSize.width, greaterThan(800.0));
        expect(stageSize.height, greaterThan(550.0));

        final scene1x = tester.widget<SlugScene>(sceneFinder);
        final sheet1x = scene1x.layers.last.sheetRect;
        expect(sheet1x, isNotNull);

        // Verify physical framebuffer size reported in toolbar readout matches
        // native HiDPI 2.0x stage physical pixels (no low-res upscaling!).
        await tester.pump();
        final readout1x = tester
            .widget<Text>(find.byKey(const Key('toolbar_telemetry_readout')))
            .data!;
        final expectedW = (stageSize.width * 2.0).round();
        final expectedH = (stageSize.height * 2.0).round();
        expect(readout1x, contains('fb=${expectedW}x$expectedH'));
        expect(readout1x, isNot(contains('meshes=24')));

        // Switch to 3x and 6x Horizon Zoom: SlugCamera.zoom scales 3x / 6x
        // while sheetRect and stage viewport stay identical (zero reflow!).
        await _tapKey(tester, 'book_zoom_3x');
        final scene3x = tester.widget<SlugScene>(sceneFinder);
        expect(scene3x.camera.zoom, closeTo(scene1x.camera.zoom * 3.0, 1e-4));
        expect(scene3x.layers.last.sheetRect, equals(sheet1x));
        expect(tester.getSize(sceneFinder), equals(stageSize));

        await _tapKey(tester, 'book_zoom_6x');
        final scene6x = tester.widget<SlugScene>(sceneFinder);
        expect(scene6x.camera.zoom, closeTo(scene1x.camera.zoom * 6.0, 1e-4));
        expect(scene6x.layers.last.sheetRect, equals(sheet1x));
        expect(tester.getSize(sceneFinder), equals(stageSize));

        // Tab 2: CardTabletopTab projects canonical cards via SlugCamera inside
        // full-resolution LayoutBuilder SlugScenes with zero FittedBox wrappers.
        await _tapKey(tester, 'studio_tab_1');
        final cardSceneFinder = find.byKey(
          const Key('tabletop_slug_scene_serif'),
        );
        expect(cardSceneFinder, findsOneWidget);
        expect(
          find.ancestor(of: cardSceneFinder, matching: find.byType(FittedBox)),
          findsNothing,
        );
        final cardScene = tester.widget<SlugScene>(cardSceneFinder);
        expect(cardScene.camera.zoom, greaterThan(0.5));
        expect(tester.getSize(cardSceneFinder).width, greaterThan(300.0));

        // Tab 3: KineticHudTab SlugText renders at full stage dimensions.
        await _tapKey(tester, 'studio_tab_2');
        final hudFinder = find.byKey(const Key('hud_interactive_slug_text'));
        expect(hudFinder, findsOneWidget);
        expect(
          find.ancestor(of: hudFinder, matching: find.byType(FittedBox)),
          findsNothing,
        );
        expect(tester.getSize(hudFinder).width, greaterThan(800.0));

        // Tab 4: FontLabTab SlugText renders without FittedBox scaling.
        await _tapKey(tester, 'studio_tab_3');
        final labFinder = find.byKey(const Key('font_lab_slug_preview'));
        expect(labFinder, findsOneWidget);
        expect(
          find.ancestor(of: labFinder, matching: find.byType(FittedBox)),
          findsNothing,
        );
      }

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'CardTabletopTab MULTI-FACE CHAIN shapes skin-tone & ZWJ clusters into '
    'single fused COLRv1 glyphs and genuinely hits all 4 chained faces',
    (tester) async {
      final bundle = await tester.runAsync(StudioFontBundle.load);
      expect(bundle, isNotNull);
      addTearDown(bundle!.dispose);

      final ebBold = bundle.ebGaramond.withVariations(const [
        SlugFontVariation.weight(700),
      ]);
      addTearDown(ebBold.dispose);

      for (final (:serif, :code, :label) in [
        (serif: bundle.ebGaramond, code: bundle.firaCode, label: 'wght 400'),
        (serif: ebBold, code: bundle.firaCodeBold, label: 'wght 700'),
      ]) {
        final chain = CardTabletopTab.buildMultiFaceChain(
          serif: serif,
          code: code,
          colrV1: bundle.notoColrV1,
          colrV0: bundle.twemojiV0,
          cbdt: bundle.notoCbdt,
        );

        // Verify each skin-tone / ZWJ showcase cluster shapes to 1 fused COLRv1
        // glyph (never .notdef, never decomposed pieces like [👩🏽, 💻]).
        for (final grapheme in const [
          '\u{1F9D1}\u{1F3FE}', // 🧑🏾
          '\u{1F469}\u{1F3FD}\u{200D}\u{1F4BB}', // 👩🏽‍💻
          '\u{1F91D}\u{1F3FF}', // 🤝🏿
        ]) {
          final runs = chain.itemize(grapheme);
          expect(runs, hasLength(1), reason: '$label run count for $grapheme');
          expect(runs.single.face.faceId, equals(bundle.notoColrV1.faceId));

          final shaped = runs.single.face.shape(grapheme);
          expect(
            shaped,
            hasLength(1),
            reason: '$label must fuse $grapheme into 1 glyph, got $shaped',
          );
          expect(shaped.single.glyphId, isNot(equals(0)));
          expect(
            bundle.notoColrV1.colorGlyphFormat(shaped.single.glyphId),
            equals(SlugColorGlyphFormat.colrV1PaintGraph),
          );
        }

        // Verify the crimson heart ('♥️') falls through EBGaramond, FiraCode,
        // and Noto COLRv1 into Twemoji COLRv0 as 1 flat-vector color glyph.
        const v0Heart = '\u{2665}\u{FE0F}';
        final heartRuns = chain.itemize(v0Heart);
        expect(heartRuns, hasLength(1));
        expect(heartRuns.single.face.faceId, equals(bundle.twemojiV0.faceId));
        final heartShaped = heartRuns.single.face.shape(v0Heart);
        expect(heartShaped, hasLength(1));
        expect(heartShaped.single.glyphId, isNot(equals(0)));
        expect(
          bundle.twemojiV0.colorGlyphFormat(heartShaped.single.glyphId),
          equals(SlugColorGlyphFormat.colrV0Layers),
        );

        // Verify the full MULTI-FACE CHAIN card layout fits cleanly inside the
        // 380x260 card with zero wrapping, zero .notdef, serif ffi/ffl
        // ligatures, FiraCode fallback symbols, COLRv1, and COLRv0 faces.
        final layout = SlugTextLayout.layout(
          text: CardTabletopTab.multiFaceCardText,
          fontChain: chain,
          fontSize: CardTabletopTab.multiFaceCardFontSize,
          maxWidth: CardTabletopTab.canonicalTextWidth,
          lineHeight: CardTabletopTab.cardLineHeight,
        );

        expect(
          layout.glyphs.every((g) => g.glyphId != 0),
          isTrue,
          reason: '$label had .notdef glyph in MULTI-FACE CHAIN card',
        );
        expect(
          layout.lines,
          hasLength(5),
          reason:
              '$label wrapped unexpectedly inside 316px card width '
              '(lines=${layout.lines.length})',
        );
        for (final line in layout.lines) {
          expect(
            line.width,
            lessThanOrEqualTo(CardTabletopTab.canonicalTextWidth),
            reason: '$label line ${line.lineIndex} overflowed card width',
          );
        }
        expect(
          layout.height,
          lessThan(CardTabletopTab.canonicalCardHeight - 54.0),
          reason: '$label overflowed vertical card bounds',
        );

        final usedFaceIds = {for (final g in layout.glyphs) g.face.faceId};
        expect(
          usedFaceIds,
          containsAll([
            serif.faceId,
            code.faceId,
            bundle.notoColrV1.faceId,
            bundle.twemojiV0.faceId,
          ]),
          reason: '$label must exercise all 4 faces in MULTI-FACE CHAIN',
        );

        // Confirm 'office' ('ffi') and 'waffle' ('ffl') both ligate in serif.
        final serifTriLigatures = [
          for (final c in layout.clusters)
            if (c.ligatureComponentCount == 3)
              CardTabletopTab.multiFaceCardText.substring(
                c.utf16Start,
                c.utf16End,
              ),
        ];
        expect(serifTriLigatures, containsAll(['ffi', 'ffl']));

        // Confirm '≢', '⟹', and '✓' genuinely fall back to FiraCode.
        final firaGlyphClusters = {
          for (final g in layout.glyphs)
            if (g.face.faceId == code.faceId)
              CardTabletopTab.multiFaceCardText.substring(
                layout.clusters[g.clusterIndex].utf16Start,
                layout.clusters[g.clusterIndex].utf16End,
              ),
        };
        expect(
          firaGlyphClusters,
          containsAll(['\u{2262}', '\u{27F9}', '\u{2713}']),
        );
      }
    },
  );
}
