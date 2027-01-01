import 'package:flutter/foundation.dart' show LicenseRegistry;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maltese_reader/main.dart';
import 'package:maltese_reader/src/corpus/corpus_loader.dart';
import 'package:maltese_reader/src/reader/book_paginator.dart';
import 'package:maltese_reader/src/reader/page_turn_queue.dart';
import 'package:maltese_reader/src/reader/reader_licenses.dart';
import 'package:maltese_reader/src/reader/spread_geometry.dart';
import 'package:slug_font/slug_font.dart';
import 'package:slug_test_fonts/slug_test_fonts.dart';

void main() {
  group('CorpusLoader & Full-Novel Slug Pagination', () {
    testWidgets(
      'parses full Maltese Falcon HTML cleanly and paginates all ~253 pages '
      'through SlugTextLayout.layout with justify, indent, and chapter index',
      (tester) async {
        final doc = await tester.runAsync(CorpusLoader.loadBundledAsset);
        expect(doc, isNotNull);
        expect(doc!.title, equals('THE MALTESE FALCON'));
        expect(doc.author, equals('DASHIELL HAMMETT'));
        expect(
          doc.sourceLabel,
          equals('Dashiell Hammett (1930, US Public Domain)'),
        );
        expect(doc.blocks.length, greaterThan(1500));
        expect(doc.totalCharacters, greaterThan(300000));

        var chapterNums = 0;
        var chapterTitles = 0;
        for (final b in doc.blocks) {
          if (b.kind == .chapterNumber && b.text.startsWith('CHAPTER ')) {
            chapterNums++;
          } else if (b.kind == .chapterTitle) {
            chapterTitles++;
          }
        }
        expect(chapterNums, equals(20));
        expect(chapterTitles, equals(20));
        expect(doc.blocks.first.text, equals('CHAPTER 1'));
        expect(doc.blocks[1].text, equals('SPADE & ARCHER'));
        expect(doc.blocks[2].text, contains('Samuel Spade'));
        expect(doc.blocks[2].text, contains('\u2014'));
        expect(doc.blocks[2].text, isNot(contains('&amp;')));
        expect(doc.blocks.last.text, equals('THE END'));

        final fontData = await tester.runAsync(
          () => rootBundle.load(
            SlugTestFonts.assetPath(SlugTestFonts.ebGaramond),
          ),
        );
        final eb = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(
            fontData!.buffer.asUint8List(
              fontData.offsetInBytes,
              fontData.lengthInBytes,
            ),
          ),
        );
        addTearDown(() => eb?.dispose());

        final novel = BookPaginator.paginate(doc, SlugFontChain.single(eb!));

        // Log full-novel pagination performance metrics for verification.
        debugPrint(
          '[maltese_reader] Full-novel pagination: '
          'pages=${novel.pages.length}, '
          'chapters=${novel.chapters.length}, '
          'chars=${novel.totalCharacters}, '
          'glyphs=${novel.totalGlyphs}, '
          'uniqueGlyphs=${novel.uniqueGlyphKeys.length}, '
          'totalMs=${novel.layoutDurationMs.toStringAsFixed(1)}ms '
          '(${novel.avgPerPageLayoutMs.toStringAsFixed(2)}ms/pg)',
        );

        expect(novel.pages.length, greaterThanOrEqualTo(200));
        expect(novel.chapters, hasLength(20));
        expect(novel.totalCharacters, greaterThan(300000));
        expect(novel.uniqueGlyphKeys.length, greaterThan(60));

        // Verify page 0 contains mixed font sizes (header, chapter number, title, body, folio).
        final page0 = novel.pages.first;
        final distinctSizes = {for (final g in page0.layout.glyphs) g.fontSize};
        expect(
          distinctSizes,
          containsAll([
            novel.config.runningHeaderFontSize,
            novel.config.chapterNumberFontSize,
            novel.config.chapterTitleFontSize,
            novel.config.bodyFontSize,
          ]),
        );

        // Verify SpreadIndexing & ReaderSceneBuilder for 1-up and 2-up modes.
        expect(SpreadIndexing.maxSpreadIndex(5), equals(2));
        expect(SpreadIndexing.spreadPages(0, 5), equals((null, 0)));
        expect(SpreadIndexing.spreadPages(1, 5), equals((1, 2)));
        expect(SpreadIndexing.spreadPages(2, 4), equals((3, null)));
        expect(SpreadIndexing.spreadForPage(3, 10), equals(2));

        // Resting flat 2-up spread emits only SlugFlatDeformer layers (eligible for autoRetained).
        final flatSpread = ReaderSceneBuilder.build(
          novel: novel,
          viewportSize: const Size(1280, 720),
          state: const ReaderViewState(
            twoPageSpread: true,
            currentPage: 0,
            spreadIndex: 1,
            turningBackward: false,
            curlProgress: 0.0,
            curlAngleDeg: 12.0,
            curlRadius: 58.0,
            zoom: 1.0,
            zoomPan: Offset.zero,
            showVersoText: true,
            paperGrainIntensity: 1.0,
          ),
        );
        expect(flatSpread.layers, hasLength(2));
        expect(
          flatSpread.layers.every((l) => l.deformer is SlugFlatDeformer),
          isTrue,
        );

        // Active curling 2-up spread emits 3 back-to-front layers (4 stencil sub-passes).
        final curlSpread = ReaderSceneBuilder.build(
          novel: novel,
          viewportSize: const Size(1280, 720),
          state: const ReaderViewState(
            twoPageSpread: true,
            currentPage: 0,
            spreadIndex: 1,
            turningBackward: false,
            curlProgress: 0.45,
            curlAngleDeg: 12.0,
            curlRadius: 58.0,
            zoom: 1.0,
            zoomPan: Offset.zero,
            showVersoText: true,
            paperGrainIntensity: 1.0,
          ),
        );
        expect(curlSpread.layers, hasLength(3));
        expect(
          curlSpread.layers.last.deformer,
          isA<SlugCylinderFoldDeformer>(),
        );
        final fold =
            curlSpread.layers.last.deformer as SlugCylinderFoldDeformer;
        expect(fold.spineAnchored, isTrue);
      },
    );
  });

  group('PageTurnQueue Rapid Turn Chaining', () {
    test(
      'queues up to 4 turns ahead, ramps stiffness 280 -> 3000, and reverses cleanly',
      () {
        final q = PageTurnQueue(maxQueuedTurns: 4, rapidWindowMs: 600);

        final a1 = q.requestTurn(
          backward: false,
          currentIndex: 0,
          maxIndex: 100,
          isAnimating: false,
          activeCompletingTurn: false,
          activeBackward: false,
          nowMs: 1000,
        );
        expect(a1, equals(TurnRequestAction.startNew));
        expect(q.currentProfile.stiffness, equals(280.0));

        for (var i = 0; i < 6; i++) {
          final act = q.requestTurn(
            backward: false,
            currentIndex: 0,
            maxIndex: 100,
            isAnimating: true,
            activeCompletingTurn: true,
            activeBackward: false,
            nowMs: 1080 + i * 40,
          );
          expect(act, equals(TurnRequestAction.accelerateCurrent));
        }
        expect(q.queuedDelta, equals(4));
        expect(q.speedLevel, equals(4));
        expect(q.currentProfile.stiffness, equals(3000.0));

        // Opposite input pops from queue first, then reverses active turn once empty.
        for (var i = 0; i < 4; i++) {
          expect(
            q.requestTurn(
              backward: true,
              currentIndex: 0,
              maxIndex: 100,
              isAnimating: true,
              activeCompletingTurn: true,
              activeBackward: false,
              nowMs: 1400 + i * 20,
            ),
            equals(TurnRequestAction.decrementedQueue),
          );
        }
        expect(q.queuedDelta, equals(0));
        expect(
          q.requestTurn(
            backward: true,
            currentIndex: 0,
            maxIndex: 100,
            isAnimating: true,
            activeCompletingTurn: true,
            activeBackward: false,
            nowMs: 1500,
          ),
          equals(TurnRequestAction.reverseCurrentToZero),
        );
      },
    );
  });

  group('MalteseReaderApp Widget, Idle Retained Sleep, Licenses & Sweep', () {
    testWidgets(
      'boots full novel reader, toggles 1-up/2-up/zoom/overlays, verifies '
      'autoRetained 0-draw idle sleep and benchmark sweep under GPU',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          const MalteseReaderApp(
            benchmarkFrameCount: 24,
            initialCurlProgress: 0.0,
          ),
        );

        // Wait for chunked full-novel pagination and GPU initialization.
        for (var i = 0; i < 60; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 16));
          if (find
              .byKey(const Key('reader_telemetry_hud'))
              .evaluate()
              .isNotEmpty) {
            break;
          }
        }

        expect(find.byKey(const Key('reader_telemetry_hud')), findsOneWidget);
        expect(find.byKey(const Key('reader_page_indicator')), findsOneWidget);

        // Verify verbatim license registration (OFL-1.1, HarfBuzz MIT, 1930 US Public Domain).
        registerReaderLicenses();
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
            'HarfBuzz (harfbuzz.wasm)',
            'The Maltese Falcon (1930 US Public Domain)',
          ]),
        );

        // Under Impeller GPU (--enable-flutter-gpu), verify autoRetained idle
        // sleep reaches 0 GPU draws on a resting flat page!
        final hasLiveGpu = find
            .byKey(const Key('reader_slug_scene'))
            .evaluate()
            .isNotEmpty;
        if (hasLiveGpu) {
          // Pump extra frames so SlugScene promotes frame 1 -> retainedCache (0 draws).
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 16));
          await tester.pump(const Duration(milliseconds: 16));
          expect(
            find.textContaining('retainedCache (0 GPU draws)'),
            findsOneWidget,
          );
        }

        // Toggle 2-up -> 1-up -> 2-up.
        await tester.tap(find.text('1-Up'));
        await tester.pump();
        expect(find.textContaining('Page 1 / '), findsOneWidget);

        await tester.tap(find.text('2-Up'));
        await tester.pump();
        expect(find.textContaining('Page 1 / '), findsOneWidget);

        // Exercise 6x zoom inspector and Pan Lens chip appearance.
        await tester.tap(find.text('6x'));
        await tester.pump();
        expect(find.byKey(const Key('reader_pan_lens_chip')), findsOneWidget);

        await tester.tap(find.text('1x'));
        await tester.pump();

        // Exercise next-page animated turn button (PageTurnQueue + spring).
        await tester.tap(find.byKey(const Key('reader_next_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();
        expect(find.textContaining('Pages 2–3 / '), findsOneWidget);

        // Exercise GPU multi-page benchmark sweep when live GPU engine is active.
        if (hasLiveGpu) {
          await tester.tap(find.byKey(const Key('reader_benchmark_button')));
          await tester.pump();
          for (var i = 0; i < 40; i++) {
            await tester.pump(const Duration(milliseconds: 16));
            if (find
                .byKey(const Key('reader_benchmark_report_text'))
                .evaluate()
                .isNotEmpty) {
              break;
            }
          }
          expect(
            find.byKey(const Key('reader_benchmark_report_text')),
            findsOneWidget,
          );
          final reportWidget = tester.widget<Text>(
            find.byKey(const Key('reader_benchmark_report_text')),
          );
          debugPrint('[maltese_reader] Sweep HUD:\n${reportWidget.data}');
          expect(reportWidget.data, contains('24-FRAME SWEEP'));
        }
      },
    );
  });
}
