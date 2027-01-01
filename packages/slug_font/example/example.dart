import 'dart:io';

import 'package:slug_font/slug_font.dart';

/// Demonstrates pure-Dart HarfBuzz shaping, justified paragraph layout,
/// ligature-aware hit-testing, and Lengyel Slug atlas packing via `slug_font`.
///
/// Run from the `packages/slug_font` directory with any `.ttf` or `.otf` file:
///
/// ```bash
/// dart run example/example.dart ../../packages/slug_test_fonts/lib/fonts/EBGaramond.ttf
/// ```
Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('Usage: dart run example/example.dart <path-to-font.ttf>');
    exitCode = 64;
    return;
  }

  final bytes = await File(args.first).readAsBytes();
  final face = await SlugFontFace.loadFromBytes(bytes);

  try {
    final chain = SlugFontChain.single(face);
    const sample =
        'Samuel Spade\'s jaw was long and bony, his chin a jutting v under '
        'the more flexible v of his mouth. Official waffle ligatures stay '
        'selectable across every wrapped line.';

    final layout = SlugTextLayout.layout(
      text: sample,
      fontChain: chain,
      fontSize: 18.0,
      maxWidth: 420.0,
      textAlign: .justify,
      firstLineIndent: 24.0,
    );

    final glyphIds = <int>{for (final glyph in layout.glyphs) glyph.glyphId};

    final accumulator = SlugAtlasBaker().createAccumulator();
    final delta = accumulator.append(face, glyphIds);
    final atlas = accumulator.snapshot();
    final hit = layout.hitTest(64.0, 12.0);

    stdout.writeln(
      'Laid out ${layout.lines.length} lines (${layout.clusters.length} '
      'clusters, ${layout.width.toStringAsFixed(1)} x '
      '${layout.height.toStringAsFixed(1)} px).',
    );
    stdout.writeln(
      'Baked ${atlas.glyphCount} unique glyphs (${atlas.totalCurves} quadratic '
      'Bezier curves) into u_curveTex ${atlas.curveTexWidth}x'
      '${atlas.curveTexHeight} and u_bandTex ${atlas.bandTexWidth}x'
      '${atlas.bandTexHeight} (dirty curve rows: ${delta.dirtyCurveRowCount}).',
    );
    stdout.writeln(
      'Hit-test at (64, 12): utf16=${hit.caret.utf16Offset}, '
      'cluster=${hit.clusterIndex}, '
      'ligatureSlot=${hit.ligatureComponentIndex}.',
    );
  } finally {
    face.dispose();
  }
}
