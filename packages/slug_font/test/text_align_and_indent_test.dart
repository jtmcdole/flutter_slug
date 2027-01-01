import 'package:slug_font/slug_font.dart';
import 'package:test/test.dart';

import 'test_font_loader.dart';

void main() {
  group('SlugTextAlign, firstLineIndent, sliceLines, and compose', () {
    test(
      'justifies wrapped lines evenly across inter-word spaces while keeping '
      'final paragraph lines and single-word lines start-aligned',
      () async {
        final ebBytes = await loadTestFontBytes('EBGaramond.ttf');
        final eb = await SlugFontFace.loadFromBytes(ebBytes);
        addTearDown(eb.dispose);

        final chain = SlugFontChain.single(eb);
        const text =
            'Samuel Spade sat in his office with fine coffee and warm '
            'waffles while rain tapped against the glass.\n'
            'Short final paragraph.';
        const maxWidth = 220.0;
        const indent = 24.0;

        final layout = SlugTextLayout.layout(
          text: text,
          fontChain: chain,
          fontSize: 16.0,
          maxWidth: maxWidth,
          textAlign: .justify,
          firstLineIndent: indent,
        );

        expect(layout.textAlign, equals(SlugTextAlign.justify));
        expect(layout.firstLineIndent, equals(indent));
        expect(layout.lines.length, greaterThanOrEqualTo(4));

        // Line 0 of paragraph 1: indented at x == indent and justified flush to maxWidth.
        final line0 = layout.lines[0];
        expect(line0.left, closeTo(indent, 1e-6));
        expect(line0.left + line0.width, closeTo(maxWidth, 1e-4));

        // Verify NO synthetic space characters were inserted: cluster 0 starts at UTF-16 offset 0 ('S').
        final firstCluster = layout.clusters[line0.clusterStart];
        expect(firstCluster.utf16Start, equals(0));
        expect(firstCluster.utf16End, equals(1));
        expect(firstCluster.minX, closeTo(indent, 1e-6));

        // Continuation wrapped line 1 starts at x == 0.0 and justifies flush to maxWidth.
        final line1 = layout.lines[1];
        expect(line1.left, closeTo(0.0, 1e-6));
        expect(line1.left + line1.width, closeTo(maxWidth, 1e-4));

        // All inter-word space clusters on justified line 0 share equal expanded width.
        final spaceWidths = <double>[];
        for (var i = line0.clusterStart; i < line0.clusterEnd; i++) {
          final c = layout.clusters[i];
          final slice = text.substring(c.utf16Start, c.utf16End);
          if (slice == ' ' && c.width > 0.0) {
            spaceWidths.add(c.width);
          }
        }
        expect(spaceWidths.length, greaterThanOrEqualTo(2));
        for (final w in spaceWidths) {
          expect(w, closeTo(spaceWidths.first, 1e-4));
        }

        // Last line of the second hard paragraph is indented (single-line para)
        // and NOT stretched to maxWidth.
        final lastLine = layout.lines.last;
        expect(lastLine.left, closeTo(indent, 1e-6));
        expect(lastLine.left + lastLine.width, lessThan(maxWidth - 10.0));

        // Exact caret, hitTest, and ligature selection on justified + indented lines.
        final caret0 = layout.caretForOffset(0);
        expect(caret0.x, closeTo(indent, 1e-6));
        expect(caret0.topY, closeTo(line0.topY, 1e-6));

        // Click inside the left indent gutter snaps cleanly to UTF-16 offset 0.
        final gutterHit = layout.hitTest(
          indent * 0.4,
          0.5 * (line0.topY + line0.bottomY),
        );
        expect(gutterHit.isInsideGlyphBounds, isFalse);
        expect(gutterHit.caret.utf16Offset, equals(0));
        expect(gutterHit.caret.x, closeTo(indent, 1e-6));

        // Find the "ffi" ligature inside "office" and verify fractional caret + selection.
        final officeIdx = text.indexOf('office');
        expect(officeIdx, greaterThan(0));
        final ffiStart = officeIdx + 1;
        final cA = layout.caretForOffset(ffiStart);
        final cB = layout.caretForOffset(ffiStart + 1);
        final cC = layout.caretForOffset(ffiStart + 2);
        final cD = layout.caretForOffset(ffiStart + 3);
        final ligW = cD.x - cA.x;
        expect(ligW, greaterThan(0.0));
        expect(cB.x, closeTo(cA.x + ligW / 3.0, 1e-4));
        expect(cC.x, closeTo(cA.x + ligW * 2.0 / 3.0, 1e-4));

        final midFBox = layout.selectionBoxesForRange(ffiStart + 1, ffiStart + 2);
        expect(midFBox, hasLength(1));
        expect(midFBox.first.left, closeTo(cB.x, 1e-4));
        expect(midFBox.first.right, closeTo(cC.x, 1e-4));

        final midHit = layout.hitTest(
          cB.x + (cC.x - cB.x) * 0.25,
          0.5 * (cB.topY + cB.bottomY),
        );
        expect(midHit.isInsideGlyphBounds, isTrue);
        expect(midHit.ligatureComponentIndex, equals(1));
        expect(midHit.caret.utf16Offset, equals(ffiStart + 1));

        // Selection spanning words on a justified line merges cleanly into 1 box
        // covering expanded inter-word spaces without holes.
        final wordRangeBox = layout.selectionBoxesForRange(0, 12);
        expect(wordRangeBox, hasLength(1));
        expect(wordRangeBox.first.left, closeTo(indent, 1e-5));
        expect(
          wordRangeBox.first.right,
          closeTo(layout.caretForOffset(12).x, 1e-4),
        );
      },
    );

    test(
      'supports center, end, single-word justify, and RTL alignment accurately',
      () async {
        final firaBytes = await loadTestFontBytes(
          'FiraCode-VariableFont_wght.ttf',
        );
        final fira = await SlugFontFace.loadFromBytes(firaBytes);
        addTearDown(fira.dispose);

        final chain = SlugFontChain.single(fira);
        const maxWidth = 200.0;

        // Center alignment: 4 monospace chars ("SLUG") of 12px each = 48px -> left = (200 - 48) / 2 = 76px.
        final centered = SlugTextLayout.layout(
          text: 'SLUG',
          fontChain: chain,
          fontSize: 20.0,
          maxWidth: maxWidth,
          textAlign: .center,
        );
        final lineC = centered.lines.single;
        expect(lineC.left, closeTo((maxWidth - lineC.width) * 0.5, 1e-4));
        expect(centered.caretForOffset(0).x, closeTo(lineC.left, 1e-5));
        expect(
          centered.caretForOffset(4).x,
          closeTo(lineC.left + lineC.width, 1e-5),
        );
        final hitC = centered.hitTest(
          lineC.left + lineC.width * 0.3,
          0.5 * lineC.bottomY,
        );
        expect(hitC.isInsideGlyphBounds, isTrue);

        // End alignment (LTR): flush right against maxWidth.
        final ended = SlugTextLayout.layout(
          text: 'END',
          fontChain: chain,
          fontSize: 20.0,
          maxWidth: maxWidth,
          textAlign: .end,
        );
        final lineE = ended.lines.single;
        expect(lineE.left + lineE.width, closeTo(maxWidth, 1e-4));
        expect(ended.caretForOffset(3).x, closeTo(maxWidth, 1e-4));

        // Single-word wrapped line under justify stays start-aligned (no divide by zero).
        final singleWordWrap = SlugTextLayout.layout(
          text: 'Supercalifragilistic next',
          fontChain: chain,
          fontSize: 16.0,
          maxWidth: 160.0,
          textAlign: .justify,
        );
        expect(singleWordWrap.lines, hasLength(2));
        expect(singleWordWrap.lines[0].left, closeTo(0.0, 1e-6));

        // RTL with justify: final line aligns to right reading start (minus indent).
        final rtlJustify = SlugTextLayout.layout(
          text: 'abc def',
          fontChain: chain,
          fontSize: 16.0,
          maxWidth: maxWidth,
          options: const SlugShapingOptions(direction: .rtl),
          textAlign: .justify,
          firstLineIndent: 16.0,
        );
        final rtlLine = rtlJustify.lines.single;
        expect(rtlLine.left + rtlLine.width, closeTo(maxWidth - 16.0, 1e-4));

        // RTL with end aligns to left edge (0.0).
        final rtlEnd = SlugTextLayout.layout(
          text: 'abc',
          fontChain: chain,
          fontSize: 16.0,
          maxWidth: maxWidth,
          options: const SlugShapingOptions(direction: .rtl),
          textAlign: .end,
        );
        expect(rtlEnd.lines.single.left, closeTo(0.0, 1e-5));

        // Validation errors for firstLineIndent.
        expect(
          () => SlugTextLayout.layout(
            text: 'a',
            fontChain: chain,
            fontSize: 16.0,
            firstLineIndent: -4.0,
          ),
          throwsArgumentError,
        );
        expect(
          () => SlugTextLayout.layout(
            text: 'a',
            fontChain: chain,
            fontSize: 16.0,
            firstLineIndent: double.infinity,
          ),
          throwsArgumentError,
        );
      },
    );

    test(
      'sliceLines and compose preserve mixed font sizes, justification, '
      'and hit-testing across composed book blocks',
      () async {
        final ebBytes = await loadTestFontBytes('EBGaramond.ttf');
        final eb = await SlugFontFace.loadFromBytes(ebBytes);
        addTearDown(eb.dispose);

        final chain = SlugFontChain.single(eb);
        final header = SlugTextLayout.layout(
          text: 'THE MALTESE FALCON',
          fontChain: chain,
          fontSize: 10.5,
          maxWidth: 432.0,
          textAlign: .center,
        );
        final title = SlugTextLayout.layout(
          text: 'SPADE & ARCHER',
          fontChain: chain,
          fontSize: 20.0,
          maxWidth: 432.0,
          textAlign: .center,
        );
        final body = SlugTextLayout.layout(
          text:
              'Samuel Spade\'s jaw was long and bony, his chin a jutting v '
              'under the more flexible v of his mouth. His nostrils curved '
              'back to make another, smaller, v. His yellow-grey eyes were '
              'horizontal. The v motif was picked up again by thickish brows.',
          fontChain: chain,
          fontSize: 15.5,
          maxWidth: 432.0,
          textAlign: .justify,
          firstLineIndent: 25.0,
        );
        expect(body.lines.length, greaterThanOrEqualTo(3));

        // Split body paragraph cleanly across a page break.
        final topSlice = body.sliceLines(0, 2);
        final bottomSlice = body.sliceLines(2);
        expect(topSlice.lines, hasLength(2));
        expect(topSlice.lines[0].topY, closeTo(0.0, 1e-6));
        expect(topSlice.lines[0].left, closeTo(25.0, 1e-6));
        expect(topSlice.lines[0].left + topSlice.lines[0].width, closeTo(432.0, 1e-3));
        expect(bottomSlice.lines[0].topY, closeTo(0.0, 1e-6));
        expect(bottomSlice.lines[0].left, closeTo(0.0, 1e-6));

        // Compose into one multi-size page layout.
        final page = SlugParagraphLayout.compose(
          [
            SlugLayoutBlock(layout: header, offsetX: 54.0, offsetY: 28.0),
            SlugLayoutBlock(layout: title, offsetX: 54.0, offsetY: 72.0),
            SlugLayoutBlock(layout: topSlice, offsetX: 54.0, offsetY: 120.0),
          ],
          width: 540.0,
          height: 740.0,
        );

        expect(page.width, equals(540.0));
        expect(page.height, equals(740.0));
        expect(
          page.glyphs.length,
          equals(header.glyphs.length + title.glyphs.length + topSlice.glyphs.length),
        );

        // Per-glyph fontSize is preserved across all composed blocks.
        final distinctSizes = {for (final g in page.glyphs) g.fontSize};
        expect(distinctSizes, containsAll([10.5, 20.0, 15.5]));

        // Hit-testing lands accurately on the shifted title block.
        final titleLine = page.lines[1];
        final hitTitle = page.hitTest(
          titleLine.left + titleLine.width * 0.5,
          0.5 * (titleLine.topY + titleLine.bottomY),
        );
        expect(hitTitle.isInsideGlyphBounds, isTrue);

        // Range validation.
        expect(() => body.sliceLines(-1, 1), throwsRangeError);
        expect(() => body.sliceLines(2, 1), throwsRangeError);
        expect(
          () => SlugParagraphLayout.compose(const [], width: -1.0),
          throwsArgumentError,
        );
      },
    );
  });
}
