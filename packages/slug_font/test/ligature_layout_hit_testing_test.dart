import 'package:slug_font/slug_font.dart';
import 'package:slug_font/src/harfbuzz_common.dart';
import 'package:test/test.dart';

import 'test_font_loader.dart';

/// Synthetic font face returning non-uniform `GDEF` ligature carets to verify
/// the `hb_ot_layout_get_ligature_carets` path independently of font tables.
final class _GdefCaretFace implements SlugLigatureCaretFace {
  _GdefCaretFace(this.faceId, {required this.caretsEm});

  @override
  final int faceId;

  final List<double> caretsEm;

  @override
  SlugFontMetrics get metrics => const SlugFontMetrics(
    upem: 1000,
    ascender: 0.8,
    descender: -0.2,
    lineGap: 0.0,
  );

  @override
  List<SlugFontVariation> get variations => const [];

  @override
  bool hasGlyph(int rune, {int? variationSelector}) => true;

  @override
  List<SlugShapedGlyph> shape(
    String text, {
    SlugShapingOptions options = const SlugShapingOptions(),
  }) {
    if (text == 'ffi') {
      return const [
        SlugShapedGlyph(
          glyphId: 99,
          cluster: 0,
          xAdvance: 1.0,
          yAdvance: 0.0,
          xOffset: 0.0,
          yOffset: 0.0,
        ),
      ];
    }
    return [
      for (var i = 0; i < text.length; i++)
        SlugShapedGlyph(
          glyphId: text.codeUnitAt(i),
          cluster: i,
          xAdvance: 0.5,
          yAdvance: 0.0,
          xOffset: 0.0,
          yOffset: 0.0,
        ),
    ];
  }

  @override
  List<double> ligatureCarets(
    int glyphId, {
    required SlugTextDirection direction,
  }) => glyphId == 99 ? caretsEm : const [];

  @override
  SlugGlyphOutline extractOutline(int glyphId) =>
      SlugGlyphOutline.empty(glyphId);

  @override
  SlugColorGlyphFormat colorGlyphFormat(int glyphId) => .monochromeOutline;

  @override
  SlugColorGlyph? extractColorGlyph(int glyphId, {int paletteIndex = 0}) =>
      null;

  @override
  SlugFontFace withVariations(List<SlugFontVariation> variations) => this;

  @override
  void dispose() {}
}

void main() {
  group('Ligature-aware SlugTextLayout hit-testing and selection', () {
    test(
      'steps carets cleanly at 1/3 and 2/3 inside EBGaramond "ffi" ligature '
      'and slices fractional selection boxes',
      () async {
        final ebBytes = await loadTestFontBytes('EBGaramond.ttf');
        final eb = await SlugFontFace.loadFromBytes(ebBytes);
        addTearDown(eb.dispose);

        const fontSize = 24.0;
        final layout = SlugTextLayout.layout(
          text: 'office',
          fontChain: SlugFontChain.single(eb),
          fontSize: fontSize,
        );

        // Expect 4 clusters: 'o'(0..1), 'ffi'(1..4), 'c'(4..5), 'e'(5..6).
        expect(layout.clusters, hasLength(4));
        final ffi = layout.clusters[1];
        expect(ffi.utf16Start, equals(1));
        expect(ffi.utf16End, equals(4));
        expect(ffi.glyphCount, equals(1));
        expect(ffi.ligatureComponentCount, equals(3));

        final c1 = layout.caretForOffset(1);
        final c2 = layout.caretForOffset(2);
        final c3 = layout.caretForOffset(3);
        final c4 = layout.caretForOffset(4);

        expect(c1.x, closeTo(ffi.minX, 1e-6));
        expect(c2.x, closeTo(ffi.minX + ffi.width / 3.0, 1e-6));
        expect(c3.x, closeTo(ffi.minX + ffi.width * 2.0 / 3.0, 1e-6));
        expect(c4.x, closeTo(ffi.maxX, 1e-6));

        // Selecting a single middle character ('f' at index 2..3) inside 'ffi'.
        final singleBox = layout.selectionBoxesForRange(2, 3);
        expect(singleBox, hasLength(1));
        expect(singleBox.first.left, closeTo(c2.x, 1e-6));
        expect(singleBox.first.right, closeTo(c3.x, 1e-6));
        expect(
          singleBox.first.right - singleBox.first.left,
          closeTo(ffi.width / 3.0, 1e-6),
        );

        // Selecting across the boundary from 'o' into the first 'f' (0..2).
        final crossBox = layout.selectionBoxesForRange(0, 2);
        expect(crossBox, hasLength(1));
        expect(crossBox.first.left, closeTo(0.0, 1e-6));
        expect(crossBox.first.right, closeTo(c2.x, 1e-6));

        // Pointer hit-testing inside each third of the 'ffi' ligature.
        final midY = 0.5 * (ffi.minY + ffi.maxY);
        final hit0 = layout.hitTest(ffi.minX + ffi.width * 0.10, midY);
        expect(hit0.clusterIndex, equals(1));
        expect(hit0.ligatureComponentIndex, equals(0));
        expect(hit0.isInsideGlyphBounds, isTrue);
        expect(hit0.caret.utf16Offset, equals(1));

        final hit1 = layout.hitTest(ffi.minX + ffi.width * 0.45, midY);
        expect(hit1.clusterIndex, equals(1));
        expect(hit1.ligatureComponentIndex, equals(1));
        expect(hit1.isInsideGlyphBounds, isTrue);
        expect(hit1.caret.utf16Offset, equals(2));

        final hit2 = layout.hitTest(ffi.minX + ffi.width * 0.90, midY);
        expect(hit2.clusterIndex, equals(1));
        expect(hit2.ligatureComponentIndex, equals(2));
        expect(hit2.isInsideGlyphBounds, isTrue);
        expect(hit2.caret.utf16Offset, equals(4));
      },
    );

    test(
      'steps carets cleanly across FiraCode "!==" ligature at 1/3 and 2/3 '
      'and selects a single character inside it',
      () async {
        final firaBytes = await loadTestFontBytes(
          'FiraCode-VariableFont_wght.ttf',
        );
        final fira = await SlugFontFace.loadFromBytes(firaBytes);
        addTearDown(fira.dispose);

        const fontSize = 20.0;
        final layout = SlugTextLayout.layout(
          text: 'a !== b',
          fontChain: SlugFontChain.single(fira),
          fontSize: fontSize,
        );

        // 'a'(0), ' '(1), '!'(2), '='(3), '='(4), ' '(5), 'b'(6)
        final c2 = layout.caretForOffset(2);
        final c3 = layout.caretForOffset(3);
        final c4 = layout.caretForOffset(4);
        final c5 = layout.caretForOffset(5);
        final ligWidth = c5.x - c2.x;
        expect(ligWidth, greaterThan(0.0));
        expect(c3.x, closeTo(c2.x + ligWidth / 3.0, 1e-5));
        expect(c4.x, closeTo(c2.x + ligWidth * 2.0 / 3.0, 1e-5));

        final midEqBox = layout.selectionBoxesForRange(3, 4);
        expect(midEqBox, hasLength(1));
        expect(midEqBox.first.left, closeTo(c3.x, 1e-5));
        expect(midEqBox.first.right, closeTo(c4.x, 1e-5));

        final midY = 0.5 * (c3.topY + c3.bottomY);
        final hitMiddle = layout.hitTest(c3.x + (c4.x - c3.x) * 0.25, midY);
        expect(hitMiddle.isInsideGlyphBounds, isTrue);
        expect(hitMiddle.caret.utf16Offset, equals(3));
      },
    );

    test('honors non-uniform GDEF ligature carets when provided by font', () {
      final face = _GdefCaretFace(100, caretsEm: const [0.25, 0.70]);
      final layout = SlugTextLayout.layout(
        text: 'ffi',
        fontChain: SlugFontChain.single(face),
        fontSize: 100.0,
      );

      expect(layout.clusters, hasLength(1));
      expect(layout.clusters.first.ligatureComponentCount, equals(3));
      expect(layout.caretForOffset(0).x, closeTo(0.0, 1e-6));
      expect(layout.caretForOffset(1).x, closeTo(25.0, 1e-6));
      expect(layout.caretForOffset(2).x, closeTo(70.0, 1e-6));
      expect(layout.caretForOffset(3).x, closeTo(100.0, 1e-6));

      final midBox = layout.selectionBoxesForRange(1, 2);
      expect(midBox, hasLength(1));
      expect(midBox.first.left, closeTo(25.0, 1e-6));
      expect(midBox.first.right, closeTo(70.0, 1e-6));
    });

    test(
      'wraps lines with maxWidth and distinguishes upstream vs downstream affinity',
      () async {
        final firaBytes = await loadTestFontBytes(
          'FiraCode-VariableFont_wght.ttf',
        );
        final fira = await SlugFontFace.loadFromBytes(firaBytes);
        addTearDown(fira.dispose);

        // Each FiraCode glyph is 0.6 * 10 = 6.0 wide; 'hello ' = 36, 'world' = 30.
        final layout = SlugTextLayout.layout(
          text: 'hello world',
          fontChain: SlugFontChain.single(fira),
          fontSize: 10.0,
          maxWidth: 42.0,
        );

        expect(layout.lines, hasLength(2));
        expect(layout.lines[0].utf16End, equals(6));
        expect(layout.lines[1].utf16Start, equals(6));

        final upstream = layout.caretForOffset(6, affinity: .upstream);
        final downstream = layout.caretForOffset(6, affinity: .downstream);
        expect(upstream.topY, equals(layout.lines[0].topY));
        expect(downstream.topY, equals(layout.lines[1].topY));
        expect(downstream.x, closeTo(0.0, 1e-6));
        expect(upstream.x, greaterThan(0.0));

        // Multi-line selection spanning across the wrap produces 2 boxes.
        final boxes = layout.selectionBoxesForRange(2, 9);
        expect(boxes, hasLength(2));
        expect(boxes[0].top, equals(layout.lines[0].topY));
        expect(boxes[1].top, equals(layout.lines[1].topY));
      },
    );
  });
}
