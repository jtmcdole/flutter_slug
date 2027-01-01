import 'package:flutter/foundation.dart' show LicenseRegistry;
import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gallery_bench/main.dart';
import 'package:gallery_bench/src/studio_assets.dart';
import 'package:gallery_bench/src/studio_licenses.dart';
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
}
