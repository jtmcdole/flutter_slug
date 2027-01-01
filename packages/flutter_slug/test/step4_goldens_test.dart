@Tags(['local-gpu'])
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slug_font/slug_font.dart';

import 'test_font_loader.dart';

void main() {
  group('Step 4 Cross-GPU Goldens (Impeller + Chrome Wasm)', () {
    testWidgets(
      'step4_motion_on_deformed_surface: orthogonal cascade reveal on curved '
      'panel + explicit word/COLRv1/CBDT cluster pop, rotation & tint on wave',
      (tester) async {
        const surfaceSize = Size(680, 420);
        tester.view.physicalSize = surfaceSize;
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
        final cbdtBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('NotoColorEmoji-CBDT-subset.ttf'),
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
        final cbdt = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(cbdtBytes!),
        );
        final engine = await tester.runAsync(() => SlugEngine.create());
        addTearDown(() {
          engine!.dispose();
          eb!.dispose();
          fira!.dispose();
          notoV1!.dispose();
          cbdt!.dispose();
        });

        final hudChain = SlugFontChain(primary: fira!, fallbacks: [notoV1!]);
        final waveChain = SlugFontChain(
          primary: eb!,
          fallbacks: [notoV1, cbdt!],
        );

        final cascadeLayout = SlugTextLayout.layout(
          text:
              'CASCADE 0.62 🔥🚀\n'
              'a !== b => curved HUD',
          fontChain: hudChain,
          fontSize: 28.0,
          maxWidth: 560.0,
          lineHeight: 1.48,
        );

        const waveText = 'Office waffle — WAVE 🔥 pop 🎫';
        final waveLayout = SlugTextLayout.layout(
          text: waveText,
          fontChain: waveChain,
          fontSize: 34.0,
          maxWidth: 590.0,
        );

        // Emphasize "WAVE" (indices 16..20) and "🔥" (21..23) with pop,
        // rotation, scale boost, and tint override orthogonally before wave.
        final waveTransforms = List<SlugClusterTransform>.generate(
          waveLayout.clusters.length,
          (i) {
            final c = waveLayout.clusters[i];
            if (c.utf16Start >= 16 && c.utf16End <= 20) {
              final k = c.utf16Start - 16;
              return SlugClusterTransform(
                translation: Offset(0.0, -10.0 - (k.isEven ? 3.0 : 0.0)),
                scale: 1.24,
                rotationRadians: k.isEven ? -0.14 : 0.14,
                opacity: 1.0,
                tintOverride: const Color(0xFFFBBF24),
              );
            }
            if (c.utf16Start >= 21 && c.utf16Start < 23) {
              return const SlugClusterTransform(
                translation: Offset(0.0, -12.0),
                scale: 1.32,
                rotationRadians: 0.18,
                opacity: 1.0,
                tintOverride: Color(0xFFFFD8A8),
              );
            }
            if (c.utf16Start >= 24 && c.utf16End <= 27) {
              return const SlugClusterTransform(
                translation: Offset(0.0, 5.0),
                scale: 1.12,
                rotationRadians: -0.08,
                opacity: 0.95,
                tintOverride: Color(0xFF38BDF8),
              );
            }
            return SlugClusterTransform.identity;
          },
        );

        const surfaceKey = Key('step4_motion_on_deformed_surface');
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
                  backgroundColor: const Color(0xFF0F172A),
                  tuning: SlugTuning.alwaysLiveVector,
                  layers: [
                    // Top curved XR panel with staggered cascade reveal.
                    SlugLayer(
                      deformer: const SlugDeformer.curvedPanel(
                        radius: 340.0,
                        arcRadians: 0.92,
                        verticalCurvature: 0.14,
                      ),
                      layout: cascadeLayout,
                      inkColor: const Color(0xFFE0F2FE),
                      contentOffset: const Offset(78, 56),
                      sheetColor: const Color(0xFF172554),
                      sheetRect: const Rect.fromLTWH(44, 24, 592, 162),
                      sheetCornerRadius: 18.0,
                      sheetBorderWidth: 2.0,
                      sheetBorderColor: const Color(0xFF38BDF8),
                      motion: const SlugGlyphMotionModifier.cascade(
                        progress: 0.62,
                        stagger: 0.03,
                        entryOffset: Offset(0, 24),
                        startScale: 0.66,
                      ),
                    ),
                    // Bottom wave ribbon with explicit cluster pop/rotate/tint.
                    SlugLayer(
                      deformer: const SlugDeformer.wave(
                        amplitude: 14.0,
                        wavelength: 250.0,
                        phase: 0.65,
                        angleRadians: 0.12,
                      ),
                      layout: waveLayout,
                      inkColor: const Color(0xFFF8FAFC),
                      contentOffset: const Offset(70, 274),
                      sheetColor: const Color(0xFF1E293B),
                      sheetRect: const Rect.fromLTWH(44, 224, 592, 152),
                      sheetCornerRadius: 18.0,
                      sheetBorderWidth: 2.0,
                      sheetBorderColor: const Color(0xFFF59E0B),
                      motion: SlugGlyphMotionModifier.clusters(waveTransforms),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        await expectLater(
          find.byKey(surfaceKey),
          matchesGoldenFile('goldens/step4_motion_on_deformed_surface.png'),
        );
      },
    );

    testWidgets(
      'step4_ligature_selection_and_caret: fractional 1/3 and 2/3 ligature '
      'selection highlights & carets inside ffi/ffl and !==/=> on flat, '
      'planar3D, and wave surfaces',
      (tester) async {
        const surfaceSize = Size(680, 420);
        tester.view.physicalSize = surfaceSize;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final ebBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('EBGaramond.ttf'),
        );
        final firaBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('FiraCode-VariableFont_wght.ttf'),
        );

        final eb = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(ebBytes!),
        );
        final fira = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(
            firaBytes!,
            variations: const [SlugFontVariation.weight(500)],
          ),
        );
        final engine = await tester.runAsync(() => SlugEngine.create());
        addTearDown(() {
          engine!.dispose();
          eb!.dispose();
          fira!.dispose();
        });

        final flatSerifLayout = SlugTextLayout.layout(
          text: 'office waffle',
          fontChain: SlugFontChain.single(eb!),
          fontSize: 44.0,
        );
        final flatCodeLayout = SlugTextLayout.layout(
          text: 'a !== b => c',
          fontChain: SlugFontChain.single(fira!),
          fontSize: 38.0,
        );

        final cardSerifLayout = SlugTextLayout.layout(
          text: 'office waffle',
          fontChain: SlugFontChain.single(eb),
          fontSize: 34.0,
        );
        final waveCodeLayout = SlugTextLayout.layout(
          text: 'a !== b => c',
          fontChain: SlugFontChain.single(fira),
          fontSize: 32.0,
        );

        // Planar3D tilt centered around bottom-left card (x=180, y=306).
        final tiltMatrix = Matrix4.identity()
          ..translateByDouble(180.0, 306.0, 0.0, 1.0)
          ..setEntry(3, 2, 0.0014)
          ..rotateY(0.36)
          ..rotateX(-0.14)
          ..translateByDouble(-180.0, -306.0, 0.0, 1.0);

        const surfaceKey = Key('step4_ligature_selection_and_caret');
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
                  backgroundColor: const Color(0xFF141B29),
                  tuning: SlugTuning.alwaysLiveVector,
                  layers: [
                    // Top-left flat serif card: selects 1/3 inside 'ffi' -> 2/3 inside 'ffl'.
                    SlugLayer(
                      deformer: const SlugDeformer.flat(),
                      layout: flatSerifLayout,
                      inkColor: const Color(0xFF1E1A16),
                      contentOffset: const Offset(48, 52),
                      sheetColor: const Color(0xFFFAF6EE),
                      sheetRect: const Rect.fromLTWH(24, 24, 308, 152),
                      sheetCornerRadius: 14.0,
                      sheetBorderWidth: 1.5,
                      sheetBorderColor: const Color(0xFFCBD5E1),
                      // "office waffle": index 2 = 1/3 into 'ffi', 11 = 2/3 into 'ffl'.
                      selection: const TextRange(start: 2, end: 11),
                      selectionColor: const Color(0x662563EB),
                      caretOffset: 2,
                      caretColor: const Color(0xFFE11D48),
                      caretWidth: 2.5,
                    ),
                    // Top-right flat FiraCode card: selects 1/3 into '!==' -> 1/2 into '=>'.
                    SlugLayer(
                      deformer: const SlugDeformer.flat(),
                      layout: flatCodeLayout,
                      inkColor: const Color(0xFFE2E8F0),
                      contentOffset: const Offset(374, 58),
                      sheetColor: const Color(0xFF1E293B),
                      sheetRect: const Rect.fromLTWH(348, 24, 308, 152),
                      sheetCornerRadius: 14.0,
                      sheetBorderWidth: 1.5,
                      sheetBorderColor: const Color(0xFF38BDF8),
                      // "a !== b => c": index 3 = 1/3 into '!==', 9 = 1/2 into '=>'.
                      selection: const TextRange(start: 3, end: 9),
                      selectionColor: const Color(0x7010B981),
                      caretOffset: 4, // 2/3 inside '!=='
                      caretColor: const Color(0xFFF59E0B),
                      caretWidth: 2.5,
                    ),
                    // Bottom-left planar3D card: 2/3 of 'ffi' selected + foreshortened caret.
                    SlugLayer(
                      deformer: SlugDeformer.planar3D(
                        transform: tiltMatrix,
                        specularIntensity: 0.25,
                      ),
                      layout: cardSerifLayout,
                      inkColor: const Color(0xFF1E1A16),
                      contentOffset: const Offset(62, 274),
                      sheetColor: const Color(0xFFFAF6EE),
                      sheetRect: const Rect.fromLTWH(32, 224, 296, 160),
                      sheetCornerRadius: 14.0,
                      sheetBorderWidth: 2.0,
                      sheetBorderColor: const Color(0xFFD97706),
                      // Select 2/3 of 'ffi' (indices 1..3), caret at 2/3 split (3).
                      selection: const TextRange(start: 1, end: 3),
                      selectionColor: const Color(0x662563EB),
                      caretOffset: 3,
                      caretColor: const Color(0xFFE11D48),
                      caretWidth: 2.5,
                    ),
                    // Bottom-right wave ribbon: curved selection + caret inside '!==' and '=>'.
                    SlugLayer(
                      deformer: const SlugDeformer.wave(
                        amplitude: 12.0,
                        wavelength: 210.0,
                        phase: 0.85,
                        angleRadians: 0.14,
                      ),
                      layout: waveCodeLayout,
                      inkColor: const Color(0xFFF8FAFC),
                      contentOffset: const Offset(374, 276),
                      sheetColor: const Color(0xFF1E3A5F),
                      sheetRect: const Rect.fromLTWH(348, 224, 308, 160),
                      sheetCornerRadius: 14.0,
                      sheetBorderWidth: 2.0,
                      sheetBorderColor: const Color(0xFF38BDF8),
                      // Select 2/3 of '!==' (indices 2..4) and caret at 2/3 split (4).
                      selection: const TextRange(start: 2, end: 4),
                      selectionColor: const Color(0x88F59E0B),
                      caretOffset: 4,
                      caretColor: const Color(0xFF38BDF8),
                      caretWidth: 2.5,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        await expectLater(
          find.byKey(surfaceKey),
          matchesGoldenFile('goldens/step4_ligature_selection_and_caret.png'),
        );
      },
    );

    testWidgets(
      'step4_debug_overlays: 2x2 diagnostic grid showing bandHeatmap, '
      'wireframe (LOD0 1x1 vs LOD1 4x2), overdraw (single glyph vs multi-layer '
      'COLR emoji), and cacheStatus (liveVector amber vs retainedCache emerald)',
      (tester) async {
        const surfaceSize = Size(680, 440);
        tester.view.physicalSize = surfaceSize;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final ebBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('EBGaramond.ttf'),
        );
        final firaBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('FiraCode-VariableFont_wght.ttf'),
        );
        final twBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('TwemojiMozilla-COLRv0-subset.ttf'),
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
        final tw = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(twBytes!),
        );
        final notoV1 = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(notoV1Bytes!),
        );
        final engine = await tester.runAsync(() => SlugEngine.create());
        final telemetry = SlugTelemetryController(capacity: 32)..startCapture();
        addTearDown(() {
          telemetry.dispose();
          engine!.dispose();
          eb!.dispose();
          fira!.dispose();
          tw!.dispose();
          notoV1!.dispose();
        });

        final mixedChain = SlugFontChain(
          primary: eb!,
          fallbacks: [notoV1!, tw!, fira!],
        );
        final codeEmojiChain = SlugFontChain(
          primary: fira,
          fallbacks: [notoV1, tw],
        );

        const surfaceKey = Key('step4_debug_overlays');

        Widget tile({required Widget child}) {
          return Container(
            width: 340,
            height: 220,
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A),
              border: Border.all(color: const Color(0xFF334155), width: 1.0),
            ),
            padding: const EdgeInsets.all(14),
            child: child,
          );
        }

        Widget buildGrid() {
          return Directionality(
            textDirection: TextDirection.ltr,
            child: RepaintBoundary(
              key: surfaceKey,
              child: SizedBox(
                width: surfaceSize.width,
                height: surfaceSize.height,
                child: Column(
                  children: [
                    Row(
                      children: [
                        // Top-Left: .bandHeatmap
                        tile(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              SlugText(
                                'office 🔥',
                                engine: engine,
                                tuning: const SlugTuning(
                                  renderPolicy: .alwaysLiveVector,
                                  debugOverlay: .bandHeatmap,
                                ),
                                style: SlugTextStyle(
                                  fontChain: mixedChain,
                                  fontSize: 54.0,
                                  color: const Color(0xFFF8FAFC),
                                ),
                              ),
                              const SizedBox(height: 14),
                              SlugText(
                                'a !== b 🚀',
                                engine: engine,
                                tuning: const SlugTuning(
                                  renderPolicy: .alwaysLiveVector,
                                  debugOverlay: .bandHeatmap,
                                ),
                                style: SlugTextStyle(
                                  fontChain: codeEmojiChain,
                                  fontSize: 42.0,
                                  color: const Color(0xFFF8FAFC),
                                ),
                              ),
                            ],
                          ),
                        ),
                        // Top-Right: .wireframe (LOD0 1x1 flat over LOD1 4x2 wave)
                        tile(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              SlugText(
                                'ffi 1x1 🔥',
                                engine: engine,
                                deformer: const SlugDeformer.flat(),
                                tuning: const SlugTuning(
                                  renderPolicy: .alwaysLiveVector,
                                  debugOverlay: .wireframe,
                                ),
                                style: SlugTextStyle(
                                  fontChain: mixedChain,
                                  fontSize: 46.0,
                                  color: const Color(0xFFE2E8F0),
                                ),
                              ),
                              const SizedBox(height: 16),
                              SizedBox(
                                width: 310,
                                height: 86,
                                child: SlugText(
                                  'wave 4x2 🚀',
                                  engine: engine,
                                  deformer: const SlugDeformer.wave(
                                    amplitude: 9.0,
                                    wavelength: 180.0,
                                    phase: 0.6,
                                  ),
                                  contentOffset: const Offset(4, 16),
                                  tuning: const SlugTuning(
                                    renderPolicy: .alwaysLiveVector,
                                    debugOverlay: .wireframe,
                                  ),
                                  style: SlugTextStyle(
                                    fontChain: mixedChain,
                                    fontSize: 42.0,
                                    color: const Color(0xFFE2E8F0),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        // Bottom-Left: .overdraw (single glyph vs COLRv0/COLRv1 layers)
                        tile(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              SlugText(
                                'office 🔥🚀',
                                engine: engine,
                                tuning: const SlugTuning(
                                  renderPolicy: .alwaysLiveVector,
                                  debugOverlay: .overdraw,
                                ),
                                style: SlugTextStyle(
                                  fontChain: mixedChain,
                                  fontSize: 52.0,
                                  color: const Color(0xFFF8FAFC),
                                ),
                              ),
                              const SizedBox(height: 14),
                              SlugText(
                                '!== ❤️ 🎫',
                                engine: engine,
                                tuning: const SlugTuning(
                                  renderPolicy: .alwaysLiveVector,
                                  debugOverlay: .overdraw,
                                ),
                                style: SlugTextStyle(
                                  fontChain: codeEmojiChain,
                                  fontSize: 46.0,
                                  color: const Color(0xFFF8FAFC),
                                ),
                              ),
                            ],
                          ),
                        ),
                        // Bottom-Right: .cacheStatus (liveVector amber vs retainedCache emerald)
                        tile(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              SizedBox(
                                height: 82,
                                child: SlugText(
                                  'Live 🔥 ffi',
                                  engine: engine,
                                  contentOffset: const Offset(10, 14),
                                  tuning: const SlugTuning(
                                    renderPolicy: .alwaysLiveVector,
                                    debugOverlay: .cacheStatus,
                                  ),
                                  style: SlugTextStyle(
                                    fontChain: mixedChain,
                                    fontSize: 40.0,
                                    color: const Color(0xFFF8FAFC),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 14),
                              SizedBox(
                                height: 82,
                                child: SlugText(
                                  'Cached 🚀 !==',
                                  engine: engine,
                                  contentOffset: const Offset(10, 14),
                                  tuning: const SlugTuning(
                                    renderPolicy: .autoRetained,
                                    debugOverlay: .cacheStatus,
                                  ),
                                  telemetry: telemetry,
                                  style: SlugTextStyle(
                                    fontChain: codeEmojiChain,
                                    fontSize: 34.0,
                                    color: const Color(0xFFF8FAFC),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        // Frame 1: builds and promotes the bottom-right autoRetained widget.
        await tester.pumpWidget(buildGrid());
        expect(telemetry.latest!.renderPath, equals(SlugRenderPath.liveVector));
        // Frame 2: bottom-right autoRetained widget serves retainedCache (emerald)
        // while top-right/alwaysLiveVector widget renders liveVector (amber)!
        await tester.pumpWidget(buildGrid());
        expect(
          telemetry.latest!.renderPath,
          equals(SlugRenderPath.retainedCache),
        );

        await expectLater(
          find.byKey(surfaceKey),
          matchesGoldenFile('goldens/step4_debug_overlays.png'),
        );
      },
    );
  });
}
