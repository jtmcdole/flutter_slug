import 'package:slug_font/slug_font.dart';
import 'package:test/test.dart';

import 'test_font_loader.dart';

double _sumCoverage(List<List<double>> grid) {
  var total = 0.0;
  for (final row in grid) {
    for (final v in row) {
      total += v;
    }
  }
  return total;
}

void main() {
  group('Variable axes & multi-face incremental atlas safety', () {
    test(
      'distinguishes identical glyphIds across wght 300 and 700 siblings with '
      'measurably wider bold stems and exact SlugAtlasDelta dirty rows',
      () async {
        final bytes = await loadTestFontBytes('FiraCode-VariableFont_wght.ttf');
        final light = await SlugFontFace.loadFromBytes(
          bytes,
          variations: const [SlugFontVariation.weight(300)],
        );
        final bold = light.withVariations(const [
          SlugFontVariation.weight(700),
        ]);
        addTearDown(() {
          light.dispose();
          bold.dispose();
        });

        expect(bold.faceId, greaterThan(light.faceId));
        expect(light.faceId, inInclusiveRange(0, SlugGlyphKey.maxFaceId));
        expect(bold.faceId, inInclusiveRange(0, SlugGlyphKey.maxFaceId));

        final lightGlyphId = light.shape('H').first.glyphId;
        final boldGlyphId = bold.shape('H').first.glyphId;
        expect(lightGlyphId, equals(boldGlyphId));

        final lightKey = SlugGlyphKey(light.faceId, lightGlyphId);
        final boldKey = SlugGlyphKey(bold.faceId, boldGlyphId);
        expect(lightKey, isNot(equals(boldKey)));

        final accumulator = SlugAtlasAccumulator();
        expect(accumulator.contains(lightKey), isFalse);
        expect(accumulator.contains(boldKey), isFalse);

        // Append light 'H'.
        final delta1 = accumulator.append(light, [lightGlyphId, lightGlyphId]);
        expect(delta1.isEmpty, isFalse);
        expect(delta1.addedKeys, equals([lightKey]));
        expect(delta1.startCurveRow, equals(0));
        expect(delta1.endCurveRow, equals(1));
        expect(delta1.startBandRow, equals(0));
        expect(delta1.endBandRow, equals(1));
        expect(delta1.curveTextureResized, isFalse);
        expect(delta1.bandTextureResized, isFalse);
        expect(accumulator.contains(lightKey), isTrue);
        expect(accumulator.contains(boldKey), isFalse);

        // Re-appending already-baked keys must return SlugAtlasDelta.empty.
        expect(
          accumulator.append(light, [lightGlyphId]),
          equals(SlugAtlasDelta.empty),
        );

        final snapshotAfterLight = accumulator.snapshot();
        expect(snapshotAfterLight.glyphCount, equals(1));

        // Append bold 'H' (identical glyphId, different faceId).
        final delta2 = accumulator.append(bold, [boldGlyphId]);
        expect(delta2.addedKeys, equals([boldKey]));
        expect(delta2.startCurveRow, equals(0));
        expect(delta2.endCurveRow, equals(1));
        expect(delta2.startBandRow, equals(0));
        expect(delta2.endBandRow, equals(1));
        expect(accumulator.contains(boldKey), isTrue);

        // Earlier snapshot must remain immutable.
        expect(snapshotAfterLight.glyphCount, equals(1));

        final combinedAtlas = accumulator.snapshot();
        expect(combinedAtlas.glyphCount, equals(2));
        final lightEntry = combinedAtlas.glyphs[lightKey]!;
        final boldEntry = combinedAtlas.glyphs[boldKey]!;

        // Rasterize both into 48x48 grids and verify bold stems are measurably
        // wider / denser than light stems.
        final evaluator = SlugCpuEvaluator(combinedAtlas);
        final lightGrid = evaluator.rasterizeGlyph(
          lightEntry,
          width: 48,
          height: 48,
        );
        final boldGrid = evaluator.rasterizeGlyph(
          boldEntry,
          width: 48,
          height: 48,
        );

        final lightInk = _sumCoverage(lightGrid);
        final boldInk = _sumCoverage(boldGrid);
        expect(
          boldInk,
          greaterThan(lightInk * 1.35),
          reason:
              'Expected wght=700 ink coverage ($boldInk) to substantially '
              'exceed wght=300 ($lightInk).',
        );
      },
    );

    test(
      'grows curve and band texture rows cleanly across 4096-texel wraps and '
      'reports exact dirty rows and resize flags',
      () async {
        final ebBytes = await loadTestFontBytes('EBGaramond.ttf');
        final firaBytes = await loadTestFontBytes(
          'FiraCode-VariableFont_wght.ttf',
        );
        final eb = await SlugFontFace.loadFromBytes(ebBytes);
        final fira = await SlugFontFace.loadFromBytes(firaBytes);
        final firaBold = fira.withVariations(const [
          SlugFontVariation.weight(700),
        ]);
        addTearDown(() {
          eb.dispose();
          fira.dispose();
          firaBold.dispose();
        });

        // Printable ASCII covers ~94 glyphs per face (~280 glyphs across 3 faces),
        // guaranteed to cross multiple 4096-texel rows in both curve and band atlases.
        final ascii = String.fromCharCodes([
          for (var c = 33; c <= 126; c++) c,
        ]);
        final ebIds = [for (final g in eb.shape(ascii)) g.glyphId];
        final firaIds = [for (final g in fira.shape(ascii)) g.glyphId];
        final boldIds = [for (final g in firaBold.shape(ascii)) g.glyphId];

        final acc = SlugAtlasAccumulator();
        final d1 = acc.append(eb, ebIds);
        final snap1 = acc.snapshot();
        expect(d1.addedKeys, isNotEmpty);
        expect(d1.startCurveRow, equals(0));
        expect(d1.endCurveRow, equals(snap1.curveTexHeight));
        expect(d1.startBandRow, equals(0));
        expect(d1.endBandRow, equals(snap1.bandTexHeight));

        final prevCurveHeight = snap1.curveTexHeight;
        final prevBandHeight = snap1.bandTexHeight;

        final d2 = acc.append(fira, firaIds);
        final d3 = acc.append(firaBold, boldIds);
        final snap3 = acc.snapshot();

        expect(snap3.curveTexHeight, greaterThan(1));
        expect(snap3.bandTexHeight, greaterThan(1));
        expect(
          d1.curveTextureResized ||
              d2.curveTextureResized ||
              d3.curveTextureResized,
          isTrue,
        );
        expect(
          d1.bandTextureResized ||
              d2.bandTextureResized ||
              d3.bandTextureResized,
          isTrue,
        );

        // Once the atlas has wrapped onto row >= 1, incremental appends must
        // report startCurveRow / startBandRow >= 1 (not dirtying row 0).
        if (prevCurveHeight > 1) {
          expect(d2.startCurveRow, greaterThanOrEqualTo(prevCurveHeight - 1));
        }
        if (prevBandHeight > 1) {
          expect(d2.startBandRow, greaterThanOrEqualTo(prevBandHeight - 1));
        }

        // Verify a glyph baked on a wrapped row (> 0) evaluates cleanly.
        final lastKey = d3.addedKeys.last;
        final lastEntry = snap3.glyphs[lastKey]!;
        expect(lastEntry.bandOriginY, greaterThan(0));
        final eval = SlugCpuEvaluator(snap3);
        final grid = eval.rasterizeGlyph(lastEntry, width: 24, height: 24);
        var maxCov = 0.0;
        for (final row in grid) {
          for (final v in row) {
            if (v > maxCov) maxCov = v;
          }
        }
        expect(maxCov, greaterThan(0.85));

        // Verify SlugAtlasBaker.bakeMultiFace parity.
        final multiAtlas = SlugAtlasBaker().bakeMultiFace([
          (font: eb, glyphIds: ebIds),
          (font: fira, glyphIds: firaIds),
          (font: firaBold, glyphIds: boldIds),
        ]);
        expect(multiAtlas.glyphCount, equals(snap3.glyphCount));
        expect(multiAtlas.totalCurves, equals(snap3.totalCurves));
      },
    );
  });
}
