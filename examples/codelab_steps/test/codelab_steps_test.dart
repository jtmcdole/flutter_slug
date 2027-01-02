import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:codelab_steps/font_loader.dart';
import 'package:codelab_steps/main.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';

/// Loads canonical `.ttf` fixtures directly from the monorepo checkout so CI
/// smoke tests run 100% offline with zero network dependency.
Future<Uint8List> _offlineRepoFontLoader(Uri uri) async {
  final fileName = uri.pathSegments.last;
  final file = File('../../packages/slug_test_fonts/lib/fonts/$fileName');
  if (!file.existsSync()) {
    throw StateError('Missing local test font fixture: ${file.path}');
  }
  return file.readAsBytes();
}

Future<int> _countBrightStagePixels(
  WidgetTester tester,
  GlobalKey boundaryKey, {
  int startY = 160,
}) async {
  final boundary =
      boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await tester.runAsync(() => boundary.toImage());
  final data = await tester.runAsync(
    () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
  );
  image!.dispose();
  final pixels = data!.buffer.asUint8List();
  var bright = 0;
  for (var y = startY; y < 740; y++) {
    for (var x = 60; x < 1220; x++) {
      final i = (y * 1280 + x) * 4;
      if (pixels[i] > 160 || pixels[i + 1] > 160 || pixels[i + 2] > 160) {
        bright++;
      }
    }
  }
  return bright;
}

void main() {
  testWidgets(
    'CodelabApp steps through Steps 1..4 offline with full-size surfaces and '
    'visible GPU pixels when Impeller is enabled',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundaryKey,
          child: const CodelabApp(fontLoader: _offlineRepoFontLoader),
        ),
      );
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 16));
        if (find
            .byKey(const Key('step1_present_frame_btn'))
            .evaluate()
            .isNotEmpty) {
          break;
        }
      }

      expect(find.byKey(const Key('codelab_error_text')), findsNothing);

      // Step 1: Plain static autoRetained text.
      expect(find.byKey(const Key('step1_present_frame_btn')), findsOneWidget);
      expect(find.byKey(const Key('codelab_telemetry_bar')), findsOneWidget);
      final hasGpu = find
          .byKey(const Key('step1_slug_text'))
          .evaluate()
          .isNotEmpty;
      if (hasGpu) {
        final s1 = tester.getSize(find.byKey(const Key('step1_slug_text')));
        expect(s1.width, greaterThan(800.0));
        expect(s1.height, greaterThan(400.0));
        expect(
          await _countBrightStagePixels(tester, boundaryKey),
          greaterThan(1000),
          reason: 'Step 1 must paint visible GPU vector glyphs',
        );
      }
      await tester.tap(find.byKey(const Key('step1_present_frame_btn')));
      await tester.pump(const Duration(milliseconds: 32));
      await tester.tap(find.byKey(const Key('step1_cache_overlay_toggle')));
      await tester.pump(const Duration(milliseconds: 32));

      // Step 2: Kinetic cascade + replay.
      await tester.tap(find.byKey(const Key('codelab_step_1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));
      expect(find.byKey(const Key('step2_replay_btn')), findsOneWidget);
      if (hasGpu) {
        final s2 = tester.getSize(find.byKey(const Key('step2_slug_text')));
        expect(s2.width, greaterThan(800.0));
        expect(s2.height, greaterThan(400.0));
        expect(
          await _countBrightStagePixels(tester, boundaryKey),
          greaterThan(800),
          reason: 'Step 2 must paint visible animated cascade glyphs',
        );
      }
      await tester.tap(find.byKey(const Key('step2_replay_btn')));
      await tester.pump(const Duration(milliseconds: 120));

      // Step 3: Wave deformer + ligature hit-testing.
      await tester.tap(find.byKey(const Key('codelab_step_2')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 64));
      expect(find.byKey(const Key('step3_hit_readout')), findsOneWidget);
      if (hasGpu) {
        final waveSlug = find.byKey(const Key('step3_slug_text'));
        final s3 = tester.getSize(waveSlug);
        expect(s3.width, greaterThan(800.0));
        expect(s3.height, greaterThan(400.0));
        expect(
          await _countBrightStagePixels(tester, boundaryKey),
          greaterThan(500),
          reason: 'Step 3 must paint visible deformed wave glyphs',
        );
        await tester.tap(waveSlug);
        await tester.pump(const Duration(milliseconds: 32));
      }
      await tester.tap(find.byKey(const Key('step3_font_serif')));
      await tester.pump(const Duration(milliseconds: 32));

      // Step 4: 2-layer stenciled page curl + SlugCamera zoom.
      await tester.tap(find.byKey(const Key('codelab_step_3')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 64));
      expect(find.byKey(const Key('step4_curl_slider')), findsOneWidget);
      if (hasGpu) {
        final s4 = tester.getSize(find.byKey(const Key('step4_slug_scene')));
        expect(s4.width, greaterThan(800.0));
        expect(s4.height, greaterThan(400.0));
        expect(
          await _countBrightStagePixels(tester, boundaryKey),
          greaterThan(25000),
          reason: 'Step 4 must paint visible cream stenciled book pages',
        );
      }
      await tester.drag(
        find.byKey(const Key('step4_curl_slider')),
        const Offset(60.0, 0.0),
      );
      await tester.pump(const Duration(milliseconds: 32));
      await tester.drag(
        find.byKey(const Key('step4_zoom_slider')),
        const Offset(80.0, 0.0),
      );
      await tester.pump(const Duration(milliseconds: 32));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  test('CodelabFontUrls point to canonical jsDelivr slug_test_fonts paths', () {
    expect(
      CodelabFontUrls.ebGaramond.toString(),
      contains(
        'jtmcdole/flutter_slug@main/packages/slug_test_fonts/lib/fonts/',
      ),
    );
    expect(
      CodelabFontUrls.firaCode.pathSegments.last,
      equals('FiraCode-VariableFont_wght.ttf'),
    );
    expect(
      CodelabFontUrls.notoColrV1.pathSegments.last,
      equals('NotoColorEmoji-COLRv1-subset.ttf'),
    );
  });
}
