import 'dart:math' as math;
import 'dart:typed_data';

import 'package:slug_font/slug_font.dart';
import 'package:slug_font/src/grapheme_clusters.dart';
import 'package:slug_font/src/harfbuzz_common.dart';
import 'package:test/test.dart';

import 'test_font_loader.dart';

void main() {
  group('SlugOutlineBuilder cubic-to-quadratic subdivision', () {
    test('subdivides curved cubic Beziers within 1e-3 em tolerance and drops '
        'degenerate segments', () {
      const upem = 1000.0;
      final builder = SlugOutlineBuilder(1.0 / upem);

      // S-curve cubic with high curvature: P0=(0,0), P1=(0,1000), P2=(1000,-1000), P3=(1000,0).
      builder
        ..moveTo(0, 0)
        ..lineTo(0, 0) // degenerate zero-length line -> dropped
        ..cubicTo(0, 1000, 1000, -1000, 1000, 0)
        ..quadraticTo(
          1000,
          0,
          1000,
          0,
        ) // degenerate zero-length quad -> dropped
        ..closePath();

      final outline = builder.build(7);
      expect(outline.glyphId, equals(7));
      expect(outline.isEmpty, isFalse);
      // Must subdivide S-curve into multiple quadratics plus 1 closing line.
      expect(outline.curves.length, greaterThan(4));

      // Endpoints must connect continuously from (0,0) around back to (0,0).
      for (var i = 0; i < outline.curves.length - 1; i++) {
        final curr = outline.curves[i];
        final next = outline.curves[i + 1];
        expect(curr.x3, closeTo(next.x1, 1e-9));
        expect(curr.y3, closeTo(next.y1, 1e-9));
      }
      expect(outline.curves.first.x1, closeTo(0.0, 1e-9));
      expect(outline.curves.last.x3, closeTo(0.0, 1e-9));
      expect(outline.curves.last.y3, closeTo(0.0, 1e-9));

      // Verify curve points approximate the true cubic within 1e-3 em.
      final cubicQuads = outline.curves.sublist(0, outline.curves.length - 1);
      final segCount = cubicQuads.length;
      for (var s = 0; s < segCount; s++) {
        final q = cubicQuads[s];
        final tMid = (s + 0.5) / segCount;
        final mt = 1.0 - tMid;
        final cx =
            mt * mt * mt * 0.0 +
            3 * mt * mt * tMid * 0.0 +
            3 * mt * tMid * tMid * 1.0 +
            tMid * tMid * tMid * 1.0;
        final cy =
            mt * mt * mt * 0.0 +
            3 * mt * mt * tMid * 1.0 +
            3 * mt * tMid * tMid * -1.0 +
            tMid * tMid * tMid * 0.0;
        final qx = 0.25 * q.x1 + 0.5 * q.x2 + 0.25 * q.x3;
        final qy = 0.25 * q.y1 + 0.5 * q.y2 + 0.25 * q.y3;
        final dist = math.sqrt((cx - qx) * (cx - qx) + (cy - qy) * (cy - qy));
        expect(dist, lessThanOrEqualTo(1e-3));
      }
    });
  });

  group('SlugColrV1PaintCollector', () {
    test('applies affine transform stack, gradients, foreground color, and '
        'composite blending', () {
      final collector = SlugColrV1PaintCollector(
        faceId: 3,
        baseGlyphId: 10,
        invUpem: 1.0 / 1000.0,
      );
      const stops = [
        SlugColorStop(offset: 0.0, color: SlugRgbaColor(255, 0, 0)),
        SlugColorStop(offset: 1.0, color: SlugRgbaColor(0, 0, 255)),
      ];

      collector
        ..pushClipGlyph(11)
        ..pushTransform(2.0, 0.0, 0.0, 2.0, 100.0, 50.0)
        ..paintLinearGradient(
          x0: 0,
          y0: 0,
          x1: 500,
          y1: 0,
          x2: 0,
          y2: 500,
          stops: stops,
          extend: .repeat,
        )
        ..popTransform()
        ..popClip()
        ..pushGroup()
        ..pushClipGlyph(12)
        ..paintSweepGradient(
          x0: 500,
          y0: 500,
          startAngleRadians: 0.0,
          endAngleRadians: math.pi,
          stops: stops,
          extend: .reflect,
        )
        ..paintColor(isForeground: true, hbColor: 0x00000080)
        ..popClip()
        ..popGroup(23); // HB_PAINT_COMPOSITE_MODE_MULTIPLY

      final glyph = collector.build();
      expect(glyph, isNotNull);
      expect(glyph!.paints, hasLength(1));

      final comp = glyph.paints.single as SlugColrV1CompositePaint;
      expect(comp.mode, equals(SlugCompositeMode.multiply));

      final lin = comp.backdrop as SlugColrV1LinearGradientPaint;
      expect(lin.glyphKey, equals(const SlugGlyphKey.raw(3, 11)));
      expect(lin.x0, closeTo(0.1, 1e-6));
      expect(lin.y0, closeTo(0.05, 1e-6));
      expect(lin.x1, closeTo(1.1, 1e-6));
      expect(lin.extend, equals(SlugGradientExtend.repeat));

      final srcComp = comp.source as SlugColrV1CompositePaint;
      expect(srcComp.mode, equals(SlugCompositeMode.srcOver));
      final sweep = srcComp.backdrop as SlugColrV1SweepGradientPaint;
      expect(sweep.centerX, closeTo(0.5, 1e-6));
      expect(sweep.centerY, closeTo(0.5, 1e-6));
      expect(sweep.extend, equals(SlugGradientExtend.reflect));

      final fg = srcComp.source as SlugColrV1SolidPaint;
      expect(fg.useForegroundColor, isTrue);
      expect(fg.color, isNull);
      expect(fg.alpha, closeTo(0x80 / 255.0, 1e-6));
    });

    test('maps HarfBuzz enums and PNG headers cleanly', () {
      expect(gradientExtendFromHbInt(0), equals(SlugGradientExtend.pad));
      expect(gradientExtendFromHbInt(1), equals(SlugGradientExtend.repeat));
      expect(gradientExtendFromHbInt(2), equals(SlugGradientExtend.reflect));
      expect(compositeModeFromHbInt(3), equals(SlugCompositeMode.srcOver));
      expect(compositeModeFromHbInt(4), equals(SlugCompositeMode.destOver));
      expect(compositeModeFromHbInt(5), equals(SlugCompositeMode.srcIn));
      expect(compositeModeFromHbInt(7), equals(SlugCompositeMode.srcOut));
      expect(compositeModeFromHbInt(9), equals(SlugCompositeMode.srcAtop));
      expect(compositeModeFromHbInt(12), equals(SlugCompositeMode.plus));
      expect(compositeModeFromHbInt(13), equals(SlugCompositeMode.screen));
      expect(compositeModeFromHbInt(14), equals(SlugCompositeMode.overlay));
      expect(compositeModeFromHbInt(15), equals(SlugCompositeMode.darken));
      expect(compositeModeFromHbInt(16), equals(SlugCompositeMode.lighten));
      expect(compositeModeFromHbInt(23), equals(SlugCompositeMode.multiply));
      expect(compositeModeFromHbInt(999), equals(SlugCompositeMode.srcOver));
      expect(parsePngDimensions(Uint8List(8)), isNull);
    });
  });

  group('UTF-8/UTF-16 cluster encoding and grapheme segmentation', () {
    test(
      'maps ASCII, 2-byte, 3-byte, surrogate pairs, and unpaired surrogates',
      () {
        // 'A' (1B), 'é' (2B), '—' (3B), '🔥' (4B, 2 UTF-16), unpaired high surrogate (3B, 1 UTF-16).
        final text = 'Aé—🔥${String.fromCharCode(0xD800)}Z';
        final enc = encodeUtf8WithClusterMaps(text);

        expect(enc.utf8Bytes.length, equals(1 + 2 + 3 + 4 + 3 + 1));
        expect(mapUtf8ClusterToUtf16(0, enc.utf8ToUtf16), equals(0)); // 'A'
        expect(mapUtf8ClusterToUtf16(1, enc.utf8ToUtf16), equals(1)); // 'é'
        expect(mapUtf8ClusterToUtf16(3, enc.utf8ToUtf16), equals(2)); // '—'
        expect(mapUtf8ClusterToUtf16(6, enc.utf8ToUtf16), equals(3)); // '🔥'
        expect(
          mapUtf8ClusterToUtf16(10, enc.utf8ToUtf16),
          equals(5),
        ); // unpaired
        expect(mapUtf8ClusterToUtf16(13, enc.utf8ToUtf16), equals(6)); // 'Z'
        expect(
          mapFeatureBoundaryToUtf8(
            SlugOpenTypeFeature.globalEnd,
            enc.utf16ToUtf8,
          ),
          equals(SlugOpenTypeFeature.globalEnd),
        );
        expect(mapFeatureBoundaryToUtf8(6, enc.utf16ToUtf8), equals(13));
      },
    );

    test('segments CRLF, combining marks, flag pairs, skin tones, and ZWJ', () {
      const text = 'a\r\ne\u0301🇺🇸🇬🇧👍🏽👨‍👩‍👧';
      final spans = segmentGraphemeClusters(text);
      final slices = [
        for (final s in spans) text.substring(s.utf16Start, s.utf16End),
      ];
      expect(
        slices,
        equals(['a', '\r\n', 'e\u0301', '🇺🇸', '🇬🇧', '👍🏽', '👨‍👩‍👧']),
      );
      expect(segmentGraphemeClusters(''), isEmpty);
    });
  });

  group('SlugParagraphLayout edge cases and RTL', () {
    test('handles empty text, explicit newlines, and RTL hit-testing', () async {
      final ebBytes = await loadTestFontBytes('EBGaramond.ttf');
      final eb = await SlugFontFace.loadFromBytes(ebBytes);
      addTearDown(eb.dispose);

      final chain = SlugFontChain.single(eb);

      // Empty text layout.
      final empty = SlugTextLayout.layout(
        text: '',
        fontChain: chain,
        fontSize: 16.0,
      );
      expect(empty.clusters, isEmpty);
      expect(empty.lines, hasLength(1));
      expect(empty.caretForOffset(0).x, equals(0.0));
      expect(empty.hitTest(5.0, 5.0).isInsideGlyphBounds, isFalse);
      expect(empty.selectionBoxesForRange(0, 0), isEmpty);

      // Explicit newline creates 2 lines including empty second line.
      final multiline = SlugTextLayout.layout(
        text: 'hi\n\nbye',
        fontChain: chain,
        fontSize: 16.0,
      );
      expect(multiline.lines, hasLength(3));
      expect(
        multiline.lines[1].clusterStart,
        equals(multiline.lines[1].clusterEnd),
      );
      expect(multiline.caretForOffset(3).topY, equals(multiline.lines[1].topY));

      // Explicit RTL direction layout and hit-testing.
      final rtl = SlugTextLayout.layout(
        text: 'abc',
        fontChain: chain,
        fontSize: 20.0,
        options: const SlugShapingOptions(direction: .rtl),
      );
      expect(rtl.clusters, hasLength(3));
      expect(rtl.clusters.every((c) => c.isRtl), isTrue);
      // In RTL, logical index 0 is on the RIGHT and logical index 3 is on the LEFT.
      expect(rtl.caretForOffset(0).x, greaterThan(rtl.caretForOffset(3).x));
      final rtlBox = rtl.selectionBoxesForRange(0, 2);
      expect(rtlBox, hasLength(1));
      expect(rtlBox.first.right, greaterThan(rtlBox.first.left));

      final rtlHit = rtl.hitTest(
        0.5 * (rtl.clusters.first.minX + rtl.clusters.first.maxX),
        10.0,
      );
      expect(rtlHit.isInsideGlyphBounds, isTrue);

      // Validation errors.
      expect(
        () => SlugTextLayout.layout(text: 'a', fontChain: chain, fontSize: 0.0),
        throwsArgumentError,
      );
      expect(
        () => SlugTextLayout.layout(
          text: 'a',
          fontChain: chain,
          fontSize: 16.0,
          maxWidth: -1.0,
        ),
        throwsArgumentError,
      );
      expect(
        () => SlugTextLayout.layout(
          text: 'a',
          fontChain: chain,
          fontSize: 16.0,
          lineHeight: 0.0,
        ),
        throwsArgumentError,
      );
      expect(
        () => SlugTextLayout.layout(
          text: 'a',
          fontChain: chain,
          fontSize: 16.0,
          letterSpacing: double.nan,
        ),
        throwsArgumentError,
      );
    });
  });

  group('Value equality, hashCode, and VS15/combining chain fallbacks', () {
    test('exercises value equality and hashCode across pure data types', () {
      const c1 = SlugRgbaColor(10, 20, 30, 40);
      const c2 = SlugRgbaColor(10, 20, 30, 40);
      expect(c1, equals(c2));
      expect(c1.hashCode, equals(c2.hashCode));
      expect(c1.toString(), equals('SlugRgbaColor(10, 20, 30, 40)'));

      const l1 = SlugColorLayer(glyphKey: SlugGlyphKey.raw(1, 2), color: c1);
      const l2 = SlugColorLayer(glyphKey: SlugGlyphKey.raw(1, 2), color: c2);
      expect(l1, equals(l2));
      expect(l1.hashCode, equals(l2.hashCode));

      const s1 = SlugColorStop(offset: 0.5, color: c1);
      const s2 = SlugColorStop(offset: 0.5, color: c2);
      expect(s1, equals(s2));
      expect(s1.hashCode, equals(s2.hashCode));

      const opt1 = SlugShapingOptions(
        direction: .ltr,
        script: .latn,
        language: 'en',
      );
      const opt2 = SlugShapingOptions(
        direction: .ltr,
        script: .latn,
        language: 'en',
      );
      expect(opt1, equals(opt2));
      expect(opt1.hashCode, equals(opt2.hashCode));

      const m1 = SlugFontMetrics(
        upem: 1000,
        ascender: 0.8,
        descender: -0.2,
        lineGap: 0.1,
      );
      const m2 = SlugFontMetrics(
        upem: 1000,
        ascender: 0.8,
        descender: -0.2,
        lineGap: 0.1,
      );
      expect(m1, equals(m2));
      expect(m1.hashCode, equals(m2.hashCode));

      const g1 = SlugShapedGlyph(
        glyphId: 5,
        cluster: 0,
        xAdvance: 0.5,
        yAdvance: 0.0,
        xOffset: 0.0,
        yOffset: 0.0,
      );
      const g2 = SlugShapedGlyph(
        glyphId: 5,
        cluster: 0,
        xAdvance: 0.5,
        yAdvance: 0.0,
        xOffset: 0.0,
        yOffset: 0.0,
      );
      expect(g1, equals(g2));
      expect(g1.hashCode, equals(g2.hashCode));

      const q1 = SlugQuadraticBezier(0, 0, 0.5, 1, 1, 0);
      const q2 = SlugQuadraticBezier(0, 0, 0.5, 1, 1, 0);
      expect(q1, equals(q2));
      expect(q1.hashCode, equals(q2.hashCode));

      const cl1 = SlugTextCluster(
        utf16Start: 0,
        utf16End: 1,
        glyphStart: 0,
        glyphCount: 1,
        minX: 0,
        maxX: 10,
        minY: 0,
        maxY: 16,
      );
      const cl2 = SlugTextCluster(
        utf16Start: 0,
        utf16End: 1,
        glyphStart: 0,
        glyphCount: 1,
        minX: 0,
        maxX: 10,
        minY: 0,
        maxY: 16,
      );
      expect(cl1, equals(cl2));
      expect(cl1.hashCode, equals(cl2.hashCode));

      const cp1 = SlugCaretPosition(
        utf16Offset: 1,
        x: 10,
        topY: 0,
        bottomY: 16,
      );
      const cp2 = SlugCaretPosition(
        utf16Offset: 1,
        x: 10,
        topY: 0,
        bottomY: 16,
      );
      expect(cp1, equals(cp2));
      expect(cp1.hashCode, equals(cp2.hashCode));

      const ht1 = SlugHitTestResult(
        caret: cp1,
        clusterIndex: 0,
        ligatureComponentIndex: 0,
        isInsideGlyphBounds: true,
      );
      const ht2 = SlugHitTestResult(
        caret: cp2,
        clusterIndex: 0,
        ligatureComponentIndex: 0,
        isInsideGlyphBounds: true,
      );
      expect(ht1, equals(ht2));
      expect(ht1.hashCode, equals(ht2.hashCode));
    });

    test('routes VS15 text presentation and combining marks cleanly', () async {
      final eb = await SlugFontFace.loadFromBytes(
        await loadTestFontBytes('EBGaramond.ttf'),
      );
      final tw = await SlugFontFace.loadFromBytes(
        await loadTestFontBytes('TwemojiMozilla-COLRv0-subset.ttf'),
      );
      addTearDown(() {
        eb.dispose();
        tw.dispose();
      });

      final chain = SlugFontChain(primary: tw, fallbacks: [eb]);
      expect(chain.toString(), contains('faceIds:'));
      expect(chain.itemize(''), isEmpty);

      // Combining acute accent e + U+0301 routes to EBGaramond (has both).
      final runs = chain.itemize('e\u0301');
      expect(runs, hasLength(1));
      expect(runs.first.face.faceId, equals(eb.faceId));
      expect(
        runs.first,
        equals(
          SlugTextRun(face: eb, utf16Start: 0, utf16End: 2, text: 'e\u0301'),
        ),
      );
      expect(runs.first.hashCode, isNonZero);
      expect(runs.first.toString(), contains('SlugTextRun'));

      // Text presentation selector U+FE0E on heart routes to monochrome when available,
      // and emoji U+FE0F on Twemoji (no format-14 UVS table) falls back to color glyph check.
      final ebFirst = SlugFontChain(primary: eb, fallbacks: [tw]);
      final vs16Runs = ebFirst.itemize('❤️');
      expect(vs16Runs.single.face.faceId, equals(tw.faceId));

      final vs15Face = ebFirst.resolveFaceForCluster('A\uFE0E');
      expect(vs15Face.faceId, equals(eb.faceId));
    });
  });
}
