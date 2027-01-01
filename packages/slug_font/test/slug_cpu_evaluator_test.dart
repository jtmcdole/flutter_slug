import 'dart:math' as math;

import 'package:slug_font/slug_font.dart';
import 'package:test/test.dart';

import 'test_font_loader.dart';

/// Flood-fills exterior pixels (`cov < 0.05`) from the 4 grid borders and
/// returns the count of enclosed hollow counter pixels (`cov < 0.05` not
/// reachable from the border).
int _countEnclosedHollowPixels(List<List<double>> grid) {
  final h = grid.length;
  final w = grid[0].length;
  final visited = List.generate(h, (_) => List<bool>.filled(w, false));
  final queue = <(int, int)>[];

  void tryEnqueue(int r, int c) {
    if (r < 0 || r >= h || c < 0 || c >= w) return;
    if (visited[r][c]) return;
    if (grid[r][c] >= 0.05) return;
    visited[r][c] = true;
    queue.add((r, c));
  }

  for (var c = 0; c < w; c++) {
    tryEnqueue(0, c);
    tryEnqueue(h - 1, c);
  }
  for (var r = 0; r < h; r++) {
    tryEnqueue(r, 0);
    tryEnqueue(r, w - 1);
  }

  var head = 0;
  while (head < queue.length) {
    final (r, c) = queue[head++];
    tryEnqueue(r - 1, c);
    tryEnqueue(r + 1, c);
    tryEnqueue(r, c - 1);
    tryEnqueue(r, c + 1);
  }

  var enclosed = 0;
  for (var r = 0; r < h; r++) {
    for (var c = 0; c < w; c++) {
      if (!visited[r][c] && grid[r][c] < 0.05) {
        enclosed++;
      }
    }
  }
  return enclosed;
}

double _averageCurvesPerBand(SlugAtlas atlas) {
  var totalEntries = 0;
  var totalBands = 0;
  for (final g in atlas.glyphs.values) {
    if (g.isEmpty) continue;
    final bc = g.bandCount * 2;
    for (var b = 0; b < bc; b++) {
      final x = (g.bandOriginX + b) & (kSlugAtlasWidth - 1);
      final y = g.bandOriginY + ((g.bandOriginX + b) >> 12);
      final base = (y * atlas.bandTexWidth + x) * 4;
      final count = atlas.bandData[base] | (atlas.bandData[base + 1] << 8);
      totalEntries += count;
      totalBands++;
    }
  }
  return totalBands == 0 ? 0.0 : totalEntries / totalBands;
}

void main() {
  group('SlugCpuEvaluator ground-truth rasterization', () {
    test(
      'verifies interior > 0.90, exterior < 0.02, and hollow counters < 0.05 '
      'for a, e, g, and 8 with 16-band vs 8-band parity',
      () async {
        final ebBytes = await loadTestFontBytes('EBGaramond.ttf');
        final eb = await SlugFontFace.loadFromBytes(ebBytes);
        addTearDown(eb.dispose);

        const testChars = ['S', 'a', 'e', 'g', '8'];
        final glyphIds = <String, int>{};
        for (final ch in testChars) {
          final shaped = eb.shape(ch);
          expect(shaped, hasLength(1));
          glyphIds[ch] = shaped.first.glyphId;
        }

        final atlas16 = SlugAtlasBaker().bake(eb, glyphIds.values);
        final atlas8 = SlugAtlasBaker(bandCount: 8).bake(eb, glyphIds.values);
        final eval16 = SlugCpuEvaluator(atlas16);
        final eval8 = SlugCpuEvaluator(atlas8);

        expect(atlas16.bandCount, equals(16));
        expect(atlas16.glyphCount, equals(testChars.length));

        // 16 bands must meaningfully reduce average curves per band vs 8 bands.
        final avg16 = _averageCurvesPerBand(atlas16);
        final avg8 = _averageCurvesPerBand(atlas8);
        expect(avg16, lessThan(avg8 * 0.8));

        for (final ch in testChars) {
          final key = SlugGlyphKey(eb.faceId, glyphIds[ch]!);
          final g16 = atlas16.glyphs[key]!;
          final g8 = atlas8.glyphs[key]!;
          final grid16 = eval16.rasterizeGlyph(g16, width: 40, height: 40);
          final grid8 = eval8.rasterizeGlyph(g8, width: 40, height: 40);

          // Exterior corners must be < 0.02.
          expect(grid16[0][0], lessThan(0.02), reason: 'TL exterior of "$ch"');
          expect(grid16[0][39], lessThan(0.02), reason: 'TR exterior of "$ch"');
          expect(grid16[39][0], lessThan(0.02), reason: 'BL exterior of "$ch"');
          expect(
            grid16[39][39],
            lessThan(0.02),
            reason: 'BR exterior of "$ch"',
          );

          var solidPixels = 0;
          var maxCov = 0.0;
          var maxDiff = 0.0;
          for (var r = 0; r < 40; r++) {
            for (var c = 0; c < 40; c++) {
              final cov = grid16[r][c];
              maxCov = math.max(maxCov, cov);
              if (cov > 0.90) solidPixels++;
              maxDiff = math.max(maxDiff, (cov - grid8[r][c]).abs());
            }
          }

          expect(maxCov, greaterThan(0.95), reason: 'Peak coverage of "$ch"');
          expect(
            solidPixels,
            greaterThan(60),
            reason: 'Expected substantial solid stroke area for "$ch"',
          );
          expect(
            maxDiff,
            lessThan(0.02),
            reason: '16-band vs 8-band parity for "$ch" (maxDiff=$maxDiff)',
          );

          // Hollow counters inside 'a', 'e', 'g', and '8' must drop below 0.05.
          if (ch == 'a' || ch == 'e' || ch == 'g' || ch == '8') {
            final hollowCount = _countEnclosedHollowPixels(grid16);
            expect(
              hollowCount,
              greaterThanOrEqualTo(6),
              reason:
                  'Expected enclosed hollow counter (< 0.05) inside "$ch", '
                  'found $hollowCount pixels.\n'
                  '${SlugCpuEvaluator.toAsciiArt(grid16)}',
            );
          }
        }
      },
    );

    test(
      'verifies Lengyel 0x2E74 root eligibility and linear fallback near a=0',
      () {
        // Monotonically increasing crossing y: -0.5 -> 0 -> +0.5 => bit 1 (code 2).
        expect(SlugCpuEvaluator.calcRootCode(-0.5, 0.0, 0.5), equals(2));
        // Monotonically decreasing crossing y: +0.5 -> 0 -> -0.5 => bit 0 (code 1).
        expect(SlugCpuEvaluator.calcRootCode(0.5, 0.0, -0.5), equals(1));
        // All positive or all negative => no roots (code 0).
        expect(SlugCpuEvaluator.calcRootCode(0.1, 0.2, 0.3), equals(0));
        expect(SlugCpuEvaluator.calcRootCode(-0.1, -0.2, -0.3), equals(0));
        // Parabola crossing twice: +1 -> -1 -> +1 => both roots (code 3).
        expect(SlugCpuEvaluator.calcRootCode(1.0, -1.0, 1.0), equals(3));

        // Straight vertical line x = 0.25 from y = -1 to y = +1 (ay == 0).
        final (r1, r2) = SlugCpuEvaluator.solveHorizPoly(
          0.25,
          -1.0,
          0.25,
          0.0,
          0.25,
          1.0,
        );
        expect(r1, closeTo(0.25, 1e-9));
        expect(r2, closeTo(0.25, 1e-9));
      },
    );
  });
}
