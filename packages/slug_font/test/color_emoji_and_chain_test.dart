import 'package:slug_font/slug_font.dart';
import 'package:test/test.dart';

import 'test_font_loader.dart';

bool _containsPaintOfType<T extends SlugColrV1Paint>(
  List<SlugColrV1Paint> paints,
) {
  for (final p in paints) {
    if (p is T) return true;
    if (p is SlugColrV1CompositePaint) {
      if (_containsPaintOfType<T>([p.backdrop, p.source])) {
        return true;
      }
    }
  }
  return false;
}

void main() {
  group('Color emoji decoding and SlugFontChain fallback routing', () {
    test('routes "Spade — 🔥 🚀 !==" across EBGaramond -> FiraCode -> Emoji '
        'with exact surrogate-pair UTF-16 clusters', () async {
      final ebBytes = await loadTestFontBytes('EBGaramond.ttf');
      final firaBytes = await loadTestFontBytes(
        'FiraCode-VariableFont_wght.ttf',
      );
      final twemojiBytes = await loadTestFontBytes(
        'TwemojiMozilla-COLRv0-subset.ttf',
      );

      final eb = await SlugFontFace.loadFromBytes(ebBytes);
      final fira = await SlugFontFace.loadFromBytes(firaBytes);
      final twemoji = await SlugFontFace.loadFromBytes(twemojiBytes);
      addTearDown(() {
        eb.dispose();
        fira.dispose();
        twemoji.dispose();
      });

      final chain = SlugFontChain(primary: eb, fallbacks: [fira, twemoji]);
      const sample = 'Spade — 🔥 🚀 !==';
      // UTF-16 indices:
      // 'Spade — ' = 0..8
      // '🔥'        = 8..10 (surrogate pair)
      // ' '         = 10..11
      // '🚀'        = 11..13 (surrogate pair)
      // ' !=='      = 13..17
      final runs = chain.itemize(sample);
      expect(runs, hasLength(5));
      expect(runs[0].face.faceId, equals(eb.faceId));
      expect(runs[0].text, equals('Spade — '));
      expect(runs[1].face.faceId, equals(twemoji.faceId));
      expect(runs[1].text, equals('🔥'));
      expect(runs[1].utf16Start, equals(8));
      expect(runs[1].utf16End, equals(10));
      expect(runs[2].face.faceId, equals(eb.faceId));
      expect(runs[2].text, equals(' '));
      expect(runs[3].face.faceId, equals(twemoji.faceId));
      expect(runs[3].text, equals('🚀'));
      expect(runs[3].utf16Start, equals(11));
      expect(runs[3].utf16End, equals(13));
      expect(runs[4].face.faceId, equals(eb.faceId));
      expect(runs[4].text, equals(' !=='));

      final layout = SlugTextLayout.layout(
        text: sample,
        fontChain: chain,
        fontSize: 24.0,
      );

      final fireCluster = layout.clusters.firstWhere((c) => c.utf16Start == 8);
      expect(fireCluster.utf16End, equals(10));
      expect(fireCluster.ligatureComponentCount, equals(1));

      final rocketCluster = layout.clusters.firstWhere(
        (c) => c.utf16Start == 11,
      );
      expect(rocketCluster.utf16End, equals(13));
      expect(rocketCluster.ligatureComponentCount, equals(1));

      // Requesting a caret inside the surrogate pair snaps safely to offset 8.
      final snapped = layout.caretForOffset(9);
      expect(snapped.utf16Offset, equals(8));
      expect(snapped.x, closeTo(fireCluster.minX, 1e-6));

      // Trailing '!==' aligns right after '🚀 ' at UTF-16 offset 14.
      final exclamCluster = layout.clusters.firstWhere(
        (c) => c.utf16Start == 14,
      );
      expect(exclamCluster.utf16End, equals(15));
    });

    test('keeps Variation Selectors, skin-tone modifiers, and ZWJ sequences '
        'intact when routing to color emoji fallback faces', () async {
      final ebBytes = await loadTestFontBytes('EBGaramond.ttf');
      final notoV1Bytes = await loadTestFontBytes(
        'NotoColorEmoji-COLRv1-subset.ttf',
      );

      final eb = await SlugFontFace.loadFromBytes(ebBytes);
      final notoV1 = await SlugFontFace.loadFromBytes(notoV1Bytes);
      addTearDown(() {
        eb.dispose();
        notoV1.dispose();
      });

      // NotoColorEmoji-COLRv1 explicitly supports UVS (0x2764 + 0xFE0F).
      expect(notoV1.hasGlyph(0x2764, variationSelector: 0xFE0F), isTrue);

      final chain = SlugFontChain(primary: eb, fallbacks: [notoV1]);

      // Variation selector U+FE0F keeps '❤️' together and routes to emoji face.
      final heartRuns = chain.itemize('A❤️B');
      expect(heartRuns, hasLength(3));
      expect(heartRuns[0].face.faceId, equals(eb.faceId));
      expect(heartRuns[1].face.faceId, equals(notoV1.faceId));
      expect(heartRuns[1].text, equals('❤️'));
      expect(heartRuns[2].face.faceId, equals(eb.faceId));

      // Skin-tone modifier '👍🏽' stays in one emoji run and shapes to 1 glyph.
      final thumbRuns = chain.itemize('ok 👍🏽!');
      final thumbRun = thumbRuns.singleWhere(
        (r) => r.face.faceId == notoV1.faceId,
      );
      expect(thumbRun.text, equals('👍🏽'));
      expect(notoV1.shape(thumbRun.text), hasLength(1));

      // ZWJ family sequence '👨‍👩‍👧' stays in one emoji run and ligates to 1 glyph.
      final familyRuns = chain.itemize('hi 👨‍👩‍👧.');
      final familyRun = familyRuns.singleWhere(
        (r) => r.face.faceId == notoV1.faceId,
      );
      expect(familyRun.text, equals('👨‍👩‍👧'));
      expect(notoV1.shape(familyRun.text), hasLength(1));
    });

    test(
      'shapes skin-tone & ZWJ clusters (🧑🏾, 👩🏽‍💻, 🤝🏿) to single fused COLRv1 '
      'glyphs and routes 4-face fallback across EBGaramond, FiraCode, COLRv1, '
      'and Twemoji COLRv0',
      () async {
        final ebBytes = await loadTestFontBytes('EBGaramond.ttf');
        final firaBytes = await loadTestFontBytes(
          'FiraCode-VariableFont_wght.ttf',
        );
        final notoV1Bytes = await loadTestFontBytes(
          'NotoColorEmoji-COLRv1-subset.ttf',
        );
        final twemojiBytes = await loadTestFontBytes(
          'TwemojiMozilla-COLRv0-subset.ttf',
        );

        final eb = await SlugFontFace.loadFromBytes(ebBytes);
        final fira = await SlugFontFace.loadFromBytes(firaBytes);
        final notoV1 = await SlugFontFace.loadFromBytes(notoV1Bytes);
        final twemoji = await SlugFontFace.loadFromBytes(twemojiBytes);
        addTearDown(() {
          eb.dispose();
          fira.dispose();
          notoV1.dispose();
          twemoji.dispose();
        });

        final chain = SlugFontChain(
          primary: eb,
          fallbacks: [fira, notoV1, twemoji],
        );

        // Each skin-tone / ZWJ grapheme cluster must resolve to notoV1 and
        // ligate to exactly 1 non-.notdef COLRv1 glyph (never decomposed).
        final acc = SlugAtlasAccumulator();
        for (final grapheme in const [
          '\u{1F9D1}\u{1F3FE}', // 🧑🏾
          '\u{1F469}\u{1F3FD}\u{200D}\u{1F4BB}', // 👩🏽‍💻
          '\u{1F91D}\u{1F3FF}', // 🤝🏿
        ]) {
          final runs = chain.itemize(grapheme);
          expect(
            runs,
            hasLength(1),
            reason: 'Expected single run for $grapheme',
          );
          expect(runs.single.face.faceId, equals(notoV1.faceId));

          final shaped = notoV1.shape(grapheme);
          expect(
            shaped,
            hasLength(1),
            reason: 'Expected 1 fused glyph for $grapheme, got $shaped',
          );
          final gid = shaped.single.glyphId;
          expect(
            gid,
            isNot(equals(0)),
            reason: 'Unexpected .notdef for $grapheme',
          );
          expect(
            notoV1.colorGlyphFormat(gid),
            equals(SlugColorGlyphFormat.colrV1PaintGraph),
          );
          final colorGlyph = notoV1.extractColorGlyph(gid);
          expect(colorGlyph, isA<SlugColrV1Glyph>());
          expect((colorGlyph! as SlugColrV1Glyph).paints, isNotEmpty);

          acc.append(notoV1, [gid]);
          expect(acc.contains(SlugGlyphKey(notoV1.faceId, gid)), isTrue);
        }

        // Crimson heart suit with VS16 ('♥️') skips monochrome FiraCode and
        // missing COLRv1 entry, falling through to Twemoji COLRv0 (#BE1931).
        const v0Heart = '\u{2665}\u{FE0F}';
        final heartRuns = chain.itemize(v0Heart);
        expect(heartRuns, hasLength(1));
        expect(heartRuns.single.face.faceId, equals(twemoji.faceId));
        final heartShaped = twemoji.shape(v0Heart);
        expect(heartShaped, hasLength(1));
        expect(heartShaped.single.glyphId, isNot(equals(0)));
        expect(
          twemoji.colorGlyphFormat(heartShaped.single.glyphId),
          equals(SlugColorGlyphFormat.colrV0Layers),
        );
        final heartV0 =
            twemoji.extractColorGlyph(heartShaped.single.glyphId)!
                as SlugColrV0Glyph;
        expect(heartV0.layers, hasLength(1));
        expect(
          heartV0.layers.first.color,
          equals(const SlugRgbaColor(0xBE, 0x19, 0x31, 0xFF)),
        );

        // Combined 4-face paragraph exercises EBGaramond (with ffi/ffl),
        // FiraCode (≢, ⟹, ✓), Noto COLRv1 (🔥, 🧑🏾, 👩🏽‍💻, 🤝🏿), and Twemoji COLRv0 (♥️).
        const mixedSample =
            'office \u{2262} waffle \u{27F9} \u{2713}\n'
            '\u{1F525} \u{1F9D1}\u{1F3FE} \u{1F469}\u{1F3FD}\u{200D}\u{1F4BB} '
            '\u{1F91D}\u{1F3FF} \u{00B7} \u{2665}\u{FE0F} v0';
        final layout = SlugTextLayout.layout(
          text: mixedSample,
          fontChain: chain,
          fontSize: 18.0,
          maxWidth: 316.0,
        );
        expect(layout.glyphs.every((g) => g.glyphId != 0), isTrue);
        final usedFaceIds = {for (final g in layout.glyphs) g.face.faceId};
        expect(
          usedFaceIds,
          containsAll([eb.faceId, fira.faceId, notoV1.faceId, twemoji.faceId]),
        );
        expect(
          layout.clusters.any((c) => c.ligatureComponentCount == 3),
          isTrue,
          reason: 'Expected EBGaramond ffi/ffl 3-char ligatures',
        );
        expect(
          layout.lines,
          hasLength(2),
          reason: 'Both lines must fit cleanly within 316px card text width',
        );
      },
    );

    test('extracts COLRv0 layers with CPAL RGBA colors and auto-bakes all '
        'layer contours into SlugAtlasAccumulator', () async {
      final twemojiBytes = await loadTestFontBytes(
        'TwemojiMozilla-COLRv0-subset.ttf',
      );
      final twemoji = await SlugFontFace.loadFromBytes(twemojiBytes);
      addTearDown(twemoji.dispose);

      final fireGid = twemoji.shape('🔥').first.glyphId;
      final rocketGid = twemoji.shape('🚀').first.glyphId;
      final heartGid = twemoji.shape('❤️').first.glyphId;

      expect(
        twemoji.colorGlyphFormat(fireGid),
        equals(SlugColorGlyphFormat.colrV0Layers),
      );
      expect(
        twemoji.colorGlyphFormat(rocketGid),
        equals(SlugColorGlyphFormat.colrV0Layers),
      );

      final fireColor = twemoji.extractColorGlyph(fireGid);
      expect(fireColor, isA<SlugColrV0Glyph>());
      final fireV0 = fireColor! as SlugColrV0Glyph;
      expect(fireV0.layers.length, greaterThanOrEqualTo(2));

      // Twemoji red heart CPAL entry is #DD2E44 (verifies 0xBBGGRRAA unpacking!).
      final heartV0 = twemoji.extractColorGlyph(heartGid)! as SlugColrV0Glyph;
      expect(heartV0.layers, hasLength(1));
      expect(
        heartV0.layers.first.color,
        equals(const SlugRgbaColor(0xDD, 0x2E, 0x44, 0xFF)),
      );

      // Appending the base COLRv0 glyph must auto-bake every vector layer key.
      final acc = SlugAtlasAccumulator();
      final delta = acc.append(twemoji, [fireGid]);
      expect(delta.isEmpty, isFalse);
      expect(acc.contains(SlugGlyphKey(twemoji.faceId, fireGid)), isTrue);
      for (final layer in fireV0.layers) {
        expect(acc.contains(layer.glyphKey), isTrue);
      }
      // Re-appending must be a no-op.
      expect(acc.append(twemoji, [fireGid]), equals(SlugAtlasDelta.empty));

      // Rasterize one of the fire vector layer contours via SlugCpuEvaluator.
      final atlas = acc.snapshot();
      final eval = SlugCpuEvaluator(atlas);
      final firstLayerEntry = atlas.glyphs[fireV0.layers.first.glyphKey]!;
      expect(firstLayerEntry.isEmpty, isFalse);
      final grid = eval.rasterizeGlyph(firstLayerEntry, width: 24, height: 24);
      var maxCov = 0.0;
      for (final row in grid) {
        for (final v in row) {
          if (v > maxCov) maxCov = v;
        }
      }
      expect(maxCov, greaterThan(0.90));
    });

    test('extracts COLRv1 paint graphs (solid, gradients, composite ops) and '
        'auto-bakes clipped contours', () async {
      final notoV1Bytes = await loadTestFontBytes(
        'NotoColorEmoji-COLRv1-subset.ttf',
      );
      final notoV1 = await SlugFontFace.loadFromBytes(notoV1Bytes);
      addTearDown(notoV1.dispose);

      final fireGid = notoV1.shape('🔥').first.glyphId;
      final rocketGid = notoV1.shape('🚀').first.glyphId;
      final ticketGid = notoV1.shape('🎫').first.glyphId;

      expect(
        notoV1.colorGlyphFormat(fireGid),
        equals(SlugColorGlyphFormat.colrV1PaintGraph),
      );

      final fireColor = notoV1.extractColorGlyph(fireGid);
      expect(fireColor, isA<SlugColrV1Glyph>());
      final fireV1 = fireColor! as SlugColrV1Glyph;
      expect(fireV1.paints, isNotEmpty);
      expect(
        _containsPaintOfType<SlugColrV1RadialGradientPaint>(fireV1.paints),
        isTrue,
      );
      var sawAnisotropicPaintTransform = false;
      for (final p in fireV1.paints) {
        if (p is SlugColrV1RadialGradientPaint) {
          expect(p.stops.length, greaterThanOrEqualTo(2));
          expect(p.isClippedToGlyph, isTrue);
          if (!p.paintTransform.isIdentity) {
            sawAnisotropicPaintTransform = true;
            final inv = p.paintTransform.tryInvert();
            expect(inv, isNotNull);
            final roundTrip = p.paintTransform.multiply(inv!);
            expect(roundTrip.xx, closeTo(1.0, 1e-6));
            expect(roundTrip.yy, closeTo(1.0, 1e-6));
            expect(roundTrip.xy, closeTo(0.0, 1e-6));
            expect(roundTrip.yx, closeTo(0.0, 1e-6));
          }
        }
      }
      expect(sawAnisotropicPaintTransform, isTrue);

      final rocketV1 = notoV1.extractColorGlyph(rocketGid)! as SlugColrV1Glyph;
      expect(
        _containsPaintOfType<SlugColrV1SolidPaint>(rocketV1.paints),
        isTrue,
      );

      // Ticket emoji ('🎫') exercises real OpenType PaintComposite nodes,
      // affine-transformed clip glyphs (translated body + 7 scaled barcode bars),
      // and unclipped solid group-opacity SRC_IN backdrops.
      final ticketV1 = notoV1.extractColorGlyph(ticketGid)! as SlugColrV1Glyph;
      expect(
        _containsPaintOfType<SlugColrV1CompositePaint>(ticketV1.paints),
        isTrue,
      );
      var sawTransformedClip = false;
      var sawUnclippedGroupBackdrop = false;
      void inspectTicket(SlugColrV1Paint node) {
        switch (node) {
          case SlugColrV1SolidPaint(
            :final clipTransform,
            :final isClippedToGlyph,
          ):
            if (!clipTransform.isIdentity) sawTransformedClip = true;
            if (!isClippedToGlyph) sawUnclippedGroupBackdrop = true;
          case SlugColrV1LinearGradientPaint(:final clipTransform):
            if (!clipTransform.isIdentity) sawTransformedClip = true;
          case SlugColrV1RadialGradientPaint(:final clipTransform):
            if (!clipTransform.isIdentity) sawTransformedClip = true;
          case SlugColrV1SweepGradientPaint(:final clipTransform):
            if (!clipTransform.isIdentity) sawTransformedClip = true;
          case SlugColrV1CompositePaint(:final backdrop, :final source):
            inspectTicket(backdrop);
            inspectTicket(source);
        }
      }

      for (final p in ticketV1.paints) {
        inspectTicket(p);
      }
      expect(sawTransformedClip, isTrue);
      expect(sawUnclippedGroupBackdrop, isTrue);

      // Family emoji ('👨‍👩‍👧') exercises horizontally mirrored clip glyphs (xx = -1).
      final familyGid = notoV1.shape('👨‍👩‍👧').first.glyphId;
      final familyV1 = notoV1.extractColorGlyph(familyGid)! as SlugColrV1Glyph;
      expect(
        familyV1.paints.any(
          (p) => p is SlugColrV1SolidPaint && p.clipTransform.xx < 0.0,
        ),
        isTrue,
      );

      // Auto-baking COLRv1 base glyph must register all clipped sub-glyphs.
      final acc = SlugAtlasAccumulator();
      final delta = acc.append(notoV1, [fireGid]);
      expect(delta.isEmpty, isFalse);
      for (final p in fireV1.paints) {
        if (p is SlugColrV1RadialGradientPaint) {
          expect(acc.contains(p.glyphKey), isTrue);
        }
      }
    });

    test('extracts CBDT embedded PNG strikes into SlugBitmapGlyph', () async {
      final cbdtBytes = await loadTestFontBytes(
        'NotoColorEmoji-CBDT-subset.ttf',
      );
      final cbdt = await SlugFontFace.loadFromBytes(cbdtBytes);
      addTearDown(cbdt.dispose);

      final fireGid = cbdt.shape('🔥').first.glyphId;
      expect(
        cbdt.colorGlyphFormat(fireGid),
        equals(SlugColorGlyphFormat.bitmapPng),
      );

      final colorGlyph = cbdt.extractColorGlyph(fireGid);
      expect(colorGlyph, isA<SlugBitmapGlyph>());
      final bitmap = colorGlyph! as SlugBitmapGlyph;
      expect(bitmap.pixelWidth, greaterThan(0));
      expect(bitmap.pixelHeight, greaterThan(0));
      expect(bitmap.ppem, greaterThan(0));
      // PNG magic bytes: 89 50 4E 47 0D 0A 1A 0A
      expect(
        bitmap.pngBytes.sublist(0, 8),
        equals([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
      );

      // appendColorGlyph for bitmap glyphs is a safe no-op.
      final acc = SlugAtlasAccumulator();
      expect(acc.appendColorGlyph(cbdt, bitmap), equals(SlugAtlasDelta.empty));
    });
  });
}
