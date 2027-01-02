import 'dart:io';
import 'dart:typed_data';

import 'package:codelab_steps/font_loader.dart';
import 'package:codelab_steps/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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

void main() {
  testWidgets('CodelabApp steps through Steps 1..4 offline with zero errors', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const CodelabApp(fontLoader: _offlineRepoFontLoader),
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

    // Step 1: Plain static autoRetained text.
    expect(find.byKey(const Key('step1_present_frame_btn')), findsOneWidget);
    expect(find.byKey(const Key('codelab_telemetry_bar')), findsOneWidget);
    await tester.tap(find.byKey(const Key('step1_present_frame_btn')));
    await tester.pump(const Duration(milliseconds: 32));
    await tester.tap(find.byKey(const Key('step1_cache_overlay_toggle')));
    await tester.pump(const Duration(milliseconds: 32));

    // Step 2: Kinetic cascade + replay.
    await tester.tap(find.byKey(const Key('codelab_step_1')));
    await tester.pump(const Duration(milliseconds: 64));
    expect(find.byKey(const Key('step2_replay_btn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('step2_replay_btn')));
    await tester.pump(const Duration(milliseconds: 120));

    // Step 3: Wave deformer + ligature hit-testing.
    await tester.tap(find.byKey(const Key('codelab_step_2')));
    await tester.pump(const Duration(milliseconds: 64));
    expect(find.byKey(const Key('step3_hit_readout')), findsOneWidget);
    final waveSlug = find.byKey(const Key('step3_slug_text'));
    if (waveSlug.evaluate().isNotEmpty) {
      await tester.tap(waveSlug);
      await tester.pump(const Duration(milliseconds: 32));
    }
    await tester.tap(find.byKey(const Key('step3_font_serif')));
    await tester.pump(const Duration(milliseconds: 32));

    // Step 4: 2-layer stenciled page curl + SlugCamera zoom.
    await tester.tap(find.byKey(const Key('codelab_step_3')));
    await tester.pump(const Duration(milliseconds: 64));
    expect(find.byKey(const Key('step4_curl_slider')), findsOneWidget);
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
  });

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
