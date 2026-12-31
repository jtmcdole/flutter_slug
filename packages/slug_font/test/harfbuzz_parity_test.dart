import 'dart:math' as math;

import 'package:slug_font/slug_font.dart';
import 'package:test/test.dart';

import 'test_font_loader.dart';

const bool _isWeb = bool.fromEnvironment('dart.library.js_interop');

void main() {
  group('HarfBuzz VM FFI vs Chrome Wasm parity', () {
    test(
      'matches metrics, hasGlyph, shaping, UTF-16 clusters, curves, and CPU '
      'coverage grids identically across EBGaramond and FiraCode',
      () async {
        final ebBytes = await loadTestFontBytes('EBGaramond.ttf');
        final firaBytes = await loadTestFontBytes(
          'FiraCode-VariableFont_wght.ttf',
        );

        final eb = await SlugFontFace.loadFromBytes(ebBytes);
        final firaBold = await SlugFontFace.loadFromBytes(
          firaBytes,
          variations: const [SlugFontVariation.weight(700)],
        );
        addTearDown(() {
          eb.dispose();
          firaBold.dispose();
        });

        // Deterministic baseline checks on both VM and Web.
        expect(eb.metrics.upem, equals(1000));
        expect(firaBold.metrics.upem, equals(2000));
        expect(eb.hasGlyph(0x0041), isTrue); // 'A'
        expect(eb.hasGlyph(0x2014), isTrue); // '—'
        expect(eb.hasGlyph(0x1F525), isFalse); // '🔥'
        expect(eb.hasGlyph(-1), isFalse);
        expect(eb.hasGlyph(0x110000), isFalse);

        // Non-ASCII UTF-16 cluster alignment ('—' is 3 UTF-8 bytes, 1 UTF-16 unit).
        final emDashShaped = eb.shape('Spade — fi');
        // S(0) p(1) a(2) d(3) e(4) ' '(5) '—'(6) ' '(7) fi(8..10)
        expect(
          [for (final g in emDashShaped) g.cluster],
          equals([0, 1, 2, 3, 4, 5, 6, 7, 8]),
        );

        // Live VM FFI vs Chrome Wasm parity verification via hybrid VM worker.
        if (_isWeb) {
          final channel = spawnHybridUri('vm_parity_hybrid.dart');
          try {
            final vmData = await channel.stream.first as Map<Object?, Object?>;
            await _assertFaceMatchesVmSnapshot(
              eb,
              vmData['eb']! as Map<Object?, Object?>,
              samples: const ['office', 'Spade — fi', 'AVE'],
              rasterChars: const ['S', 'a', 'e', 'g'],
            );
            await _assertFaceMatchesVmSnapshot(
              firaBold,
              vmData['fira']! as Map<Object?, Object?>,
              samples: const ['a !== b', 'a => b', '0123456789'],
              rasterChars: const ['H', '8'],
            );
            await _assertColorMatchesVmSnapshot(
              vmData['color']! as Map<Object?, Object?>,
            );
          } finally {
            await channel.sink.close();
          }
        }
      },
    );

    test(
      'applies explicit direction, script, language, and OpenType features',
      () async {
        final ebBytes = await loadTestFontBytes('EBGaramond.ttf');
        final firaBytes = await loadTestFontBytes(
          'FiraCode-VariableFont_wght.ttf',
        );
        final eb = await SlugFontFace.loadFromBytes(ebBytes);
        final fira = await SlugFontFace.loadFromBytes(firaBytes);
        addTearDown(() {
          eb.dispose();
          fira.dispose();
        });

        // Standard ligature on vs off in EBGaramond.
        final withLiga = eb.shape('office');
        final withoutLiga = eb.shape(
          'office',
          options: const SlugShapingOptions(
            direction: .ltr,
            script: .latn,
            language: 'en-US',
            features: SlugFontFeatures(ligatures: .none),
          ),
        );
        expect(withLiga, hasLength(4)); // o, ffi, c, e
        expect(withoutLiga, hasLength(6)); // o, f, f, i, c, e

        // Partial-range feature disabling ligature on only the second 'fi'.
        final twoFi = eb.shape(
          'fi — fi',
          options: const SlugShapingOptions(
            features: SlugFontFeatures(
              extras: [
                SlugOpenTypeFeature.disabled(.liga, start: 5, end: 7),
              ],
            ),
          ),
        );
        // First 'fi' ligates (1 glyph at 0), ' '(2), '—'(3), ' '(4), second 'f'(5), 'i'(6).
        expect([for (final g in twoFi) g.cluster], equals([0, 2, 3, 4, 5, 6]));

        // Slashed zero feature toggle in FiraCode.
        final defaultZero = fira.shape('0');
        final slashedZero = fira.shape(
          '0',
          options: const SlugShapingOptions(
            features: SlugFontFeatures(slashedZero: true),
          ),
        );
        expect(defaultZero, hasLength(1));
        expect(slashedZero, hasLength(1));
        expect(
          slashedZero.first.glyphId,
          isNot(equals(defaultZero.first.glyphId)),
        );

        // Explicit RTL shaping reverses visual cluster order.
        final rtl = eb.shape(
          'abc',
          options: const SlugShapingOptions(direction: .rtl),
        );
        expect([for (final g in rtl) g.cluster], equals([2, 1, 0]));
      },
    );

    test(
      'supports independent disposal order for withVariations siblings and '
      'rejects post-dispose operations',
      () async {
        final firaBytes = await loadTestFontBytes(
          'FiraCode-VariableFont_wght.ttf',
        );
        final parent = await SlugFontFace.loadFromBytes(
          firaBytes,
          variations: const [SlugFontVariation.weight(300)],
        );
        final sibling = parent.withVariations(const [
          SlugFontVariation.weight(700),
        ]);

        expect(sibling.faceId, greaterThan(parent.faceId));
        expect(parent.variations, equals(const [SlugFontVariation.weight(300)]));
        expect(
          sibling.variations,
          equals(const [SlugFontVariation.weight(700)]),
        );

        // Disposing parent first must leave sibling completely usable.
        parent.dispose();
        parent.dispose(); // idempotent
        expect(() => parent.shape('A'), throwsStateError);
        expect(() => parent.hasGlyph(0x41), throwsStateError);
        expect(() => parent.extractOutline(1), throwsStateError);
        expect(() => parent.withVariations(const []), throwsStateError);

        final shaped = sibling.shape('H');
        expect(shaped, hasLength(1));
        expect(sibling.extractOutline(shaped.first.glyphId).curves, isNotEmpty);

        sibling.dispose();
        expect(() => sibling.shape('H'), throwsStateError);
      },
    );
  });
}

Future<void> _assertFaceMatchesVmSnapshot(
  SlugFontFace face,
  Map<Object?, Object?> vm, {
  required List<String> samples,
  required List<String> rasterChars,
}) async {
  expect(face.metrics.upem, equals(vm['upem']));
  expect(face.metrics.ascender, closeTo((vm['ascender']! as num).toDouble(), 1e-6));
  expect(
    face.metrics.descender,
    closeTo((vm['descender']! as num).toDouble(), 1e-6),
  );
  expect(face.metrics.lineGap, closeTo((vm['lineGap']! as num).toDouble(), 1e-6));
  expect(face.hasGlyph(0x0041), equals(vm['hasA']));
  expect(face.hasGlyph(0x2014), equals(vm['hasEmDash']));
  expect(face.hasGlyph(0x1F525), equals(vm['hasFire']));

  final vmShaped = vm['shaped']! as Map<Object?, Object?>;
  final vmCurves = vm['curveCounts']! as Map<Object?, Object?>;

  for (final sample in samples) {
    final actual = face.shape(sample);
    final expected = vmShaped[sample]! as List<Object?>;
    expect(actual.length, equals(expected.length), reason: 'sample "$sample"');
    for (var i = 0; i < actual.length; i++) {
      final exp = expected[i]! as Map<Object?, Object?>;
      expect(actual[i].glyphId, equals(exp['gid']), reason: 'gid "$sample"[$i]');
      expect(actual[i].cluster, equals(exp['cl']), reason: 'cluster "$sample"[$i]');
      expect(
        actual[i].xAdvance,
        closeTo((exp['xa']! as num).toDouble(), 1e-6),
        reason: 'xAdvance "$sample"[$i]',
      );
      expect(
        actual[i].yAdvance,
        closeTo((exp['ya']! as num).toDouble(), 1e-6),
        reason: 'yAdvance "$sample"[$i]',
      );
      expect(
        actual[i].xOffset,
        closeTo((exp['xo']! as num).toDouble(), 1e-6),
        reason: 'xOffset "$sample"[$i]',
      );
      expect(
        actual[i].yOffset,
        closeTo((exp['yo']! as num).toDouble(), 1e-6),
        reason: 'yOffset "$sample"[$i]',
      );

      final outline = face.extractOutline(actual[i].glyphId);
      expect(
        outline.curves.length,
        equals(vmCurves['${actual[i].glyphId}']),
        reason: 'curveCount gid=${actual[i].glyphId}',
      );
    }
  }

  final rasterIds = <String, int>{};
  for (final ch in rasterChars) {
    rasterIds[ch] = face.shape(ch).first.glyphId;
  }
  final atlas = SlugAtlasBaker().bake(face, rasterIds.values);
  final eval = SlugCpuEvaluator(atlas);
  final vmGrids = vm['grids']! as Map<Object?, Object?>;

  for (final ch in rasterChars) {
    final entry = atlas.glyphs[SlugGlyphKey(face.faceId, rasterIds[ch]!)]!;
    final grid = eval.rasterizeGlyph(entry, width: 24, height: 24);
    final expFlat = vmGrids[ch]! as List<Object?>;
    var maxDiff = 0.0;
    for (var r = 0; r < 24; r++) {
      for (var c = 0; c < 24; c++) {
        final diff = (grid[r][c] - (expFlat[r * 24 + c]! as num).toDouble()).abs();
        maxDiff = math.max(maxDiff, diff);
      }
    }
    expect(
      maxDiff,
      lessThan(1e-4),
      reason: 'VM vs Wasm CPU coverage diff for "$ch" was $maxDiff',
    );
  }
}

Future<void> _assertColorMatchesVmSnapshot(Map<Object?, Object?> vmColor) async {
  final tw = await SlugFontFace.loadFromBytes(
    await loadTestFontBytes('TwemojiMozilla-COLRv0-subset.ttf'),
  );
  final v1 = await SlugFontFace.loadFromBytes(
    await loadTestFontBytes('NotoColorEmoji-COLRv1-subset.ttf'),
  );
  final cbdt = await SlugFontFace.loadFromBytes(
    await loadTestFontBytes('NotoColorEmoji-CBDT-subset.ttf'),
  );
  try {
    final twFire = tw.extractColorGlyph(tw.shape('🔥').first.glyphId)!
        as SlugColrV0Glyph;
    final expLayers = vmColor['colrV0FireLayers']! as List<Object?>;
    expect(twFire.layers.length, equals(expLayers.length));
    for (var i = 0; i < twFire.layers.length; i++) {
      final exp = expLayers[i]! as Map<Object?, Object?>;
      expect(twFire.layers[i].glyphKey.glyphId, equals(exp['gid']));
      expect(twFire.layers[i].color?.argb32, equals(exp['argb']));
      expect(twFire.layers[i].useForegroundColor, equals(exp['fg']));
    }

    final v1Fire = v1.extractColorGlyph(v1.shape('🔥').first.glyphId)!
        as SlugColrV1Glyph;
    final v1Ticket = v1.extractColorGlyph(v1.shape('🎫').first.glyphId)!
        as SlugColrV1Glyph;
    expect(v1Fire.paints.length, equals(vmColor['colrV1FirePaintCount']));
    expect(v1Ticket.paints.length, equals(vmColor['colrV1TicketPaintCount']));

    final cbdtFire = cbdt.extractColorGlyph(cbdt.shape('🔥').first.glyphId)!
        as SlugBitmapGlyph;
    expect(cbdtFire.pngBytes.length, equals(vmColor['cbdtFirePngLen']));
    expect(cbdtFire.pixelWidth, equals(vmColor['cbdtFireW']));
    expect(cbdtFire.pixelHeight, equals(vmColor['cbdtFireH']));
  } finally {
    tw.dispose();
    v1.dispose();
    cbdt.dispose();
  }
}
