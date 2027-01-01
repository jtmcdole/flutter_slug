import 'dart:async';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:slug_font/slug_font.dart';

/// Minimal pure-GPU vector typography application demonstrating [SlugEngine],
/// curved-panel [SlugText], and stenciled multi-layer [SlugScene] page turns.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SlugExampleApp());
}

/// Root widget for the `flutter_slug` package example.
final class SlugExampleApp extends StatelessWidget {
  /// Creates the example application root.
  const SlugExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return WidgetsApp(
      color: const Color(0xFF0C1018),
      debugShowCheckedModeBanner: false,
      builder: (context, _) => const _SlugExampleScreen(),
    );
  }
}

final class _SlugExampleScreen extends StatefulWidget {
  const _SlugExampleScreen();

  @override
  State<_SlugExampleScreen> createState() => _SlugExampleScreenState();
}

final class _SlugExampleScreenState extends State<_SlugExampleScreen> {
  SlugEngine? _engine;
  SlugFontFace? _font;
  SlugFontChain? _fontChain;
  SlugParagraphLayout? _frontPage;
  SlugParagraphLayout? _nextPage;

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    final engine = await SlugEngine.create(tuning: .autoRetained);
    final fontData = await rootBundle.load('assets/fonts/EBGaramond.ttf');
    final bytes = fontData.buffer.asUint8List(
      fontData.offsetInBytes,
      fontData.lengthInBytes,
    );
    final font = await SlugFontFace.loadFromBytes(bytes);
    final chain = SlugFontChain.single(font);

    final frontPage = SlugTextLayout.layout(
      text:
          'Chapter I — Spade & Archer\n'
          'GPU quadratic Bezier evaluation keeps every serif razor-sharp '
          'across curved cylindrical folds.',
      fontChain: chain,
      fontSize: 18.0,
      maxWidth: 320.0,
      textAlign: .justify,
    );
    final nextPage = SlugTextLayout.layout(
      text:
          'Page 2 — Hardware Stencil Occlusion\n'
          'Opaque sheets mask occluded background glyphs so fragment curve '
          'loops skip covered pixels.',
      fontChain: chain,
      fontSize: 18.0,
      maxWidth: 320.0,
      textAlign: .justify,
    );

    if (!mounted) {
      engine.dispose();
      font.dispose();
      return;
    }

    setState(() {
      _engine = engine;
      _font = font;
      _fontChain = chain;
      _frontPage = frontPage;
      _nextPage = nextPage;
    });
  }

  @override
  void dispose() {
    _engine?.dispose();
    _font?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final engine = _engine;
    final chain = _fontChain;
    final frontPage = _frontPage;
    final nextPage = _nextPage;

    if (engine == null ||
        chain == null ||
        frontPage == null ||
        nextPage == null) {
      return const ColoredBox(color: Color(0xFF0C1018));
    }

    const pageRect = Rect.fromLTWH(24.0, 16.0, 368.0, 220.0);

    return ColoredBox(
      color: const Color(0xFF0C1018),
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 120.0,
              child: SlugText(
                'flutter_slug — Pure-GPU Vector Typography',
                engine: engine,
                deformer: const SlugDeformer.curvedPanel(
                  radius: 360.0,
                  arcRadians: 0.75,
                  verticalCurvature: 0.12,
                ),
                motion: const SlugGlyphMotionModifier.cascade(
                  progress: 0.90,
                  stagger: 0.025,
                  entryOffset: Offset(0.0, 14.0),
                  startScale: 0.85,
                ),
                tuning: .autoRetained,
                style: SlugTextStyle(
                  fontChain: chain,
                  fontSize: 28.0,
                  color: const Color(0xFFF8FAFC),
                ),
              ),
            ),
            const SizedBox(height: 16.0),
            Expanded(
              child: SlugScene(
                engine: engine,
                backgroundColor: const Color(0xFF1A1714),
                layers: [
                  SlugLayer(
                    deformer: const SlugDeformer.flat(),
                    layout: nextPage,
                    contentOffset: const Offset(48.0, 44.0),
                    sheetColor: const Color(0xFFFAF6EE),
                    sheetRect: pageRect,
                  ),
                  SlugLayer(
                    deformer: SlugDeformer.pageTurn(
                      progress: 0.35,
                      radius: 48.0,
                      tiltDegrees: 12.0,
                    ),
                    layout: frontPage,
                    contentOffset: const Offset(48.0, 44.0),
                    sheetColor: const Color(0xFFFAF6EE),
                    backSheetColor: const Color(0xFFF1E8DA),
                    sheetRect: pageRect,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
