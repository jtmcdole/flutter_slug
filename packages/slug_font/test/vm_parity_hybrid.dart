import 'dart:io';
import 'dart:isolate';

import 'package:slug_font/slug_font.dart';
import 'package:stream_channel/stream_channel.dart';

Future<Map<String, Object?>> _captureFontSnapshot(
  String fileName, {
  required List<String> samples,
  required List<SlugFontVariation> variations,
  required List<String> rasterChars,
}) async {
  final pkgUri = await Isolate.resolvePackageUri(
    Uri.parse('package:slug_font/slug_font.dart'),
  );
  final packageRoot = File.fromUri(pkgUri!).parent.parent;
  final bytes = File(
    '${packageRoot.path}${Platform.pathSeparator}'
    'test_assets${Platform.pathSeparator}$fileName',
  ).readAsBytesSync();

  final face = await SlugFontFace.loadFromBytes(bytes, variations: variations);
  try {
    final shapedSamples = <String, List<Map<String, Object>>>{};
    final curveCounts = <String, int>{};
    final rasterIds = <int>[];
    final rasterCharToId = <String, int>{};

    for (final text in samples) {
      final shaped = face.shape(text);
      shapedSamples[text] = [
        for (final g in shaped)
          {
            'gid': g.glyphId,
            'cl': g.cluster,
            'xa': g.xAdvance,
            'ya': g.yAdvance,
            'xo': g.xOffset,
            'yo': g.yOffset,
          },
      ];
      for (final g in shaped) {
        final key = '${g.glyphId}';
        if (!curveCounts.containsKey(key)) {
          curveCounts[key] = face.extractOutline(g.glyphId).curves.length;
        }
      }
    }

    for (final ch in rasterChars) {
      final shaped = face.shape(ch);
      final gid = shaped.first.glyphId;
      rasterIds.add(gid);
      rasterCharToId[ch] = gid;
    }

    final atlas = SlugAtlasBaker().bake(face, rasterIds);
    final evaluator = SlugCpuEvaluator(atlas);
    final grids = <String, List<double>>{};
    for (final ch in rasterChars) {
      final gid = rasterCharToId[ch]!;
      final entry = atlas.glyphs[SlugGlyphKey(face.faceId, gid)]!;
      final grid = evaluator.rasterizeGlyph(entry, width: 24, height: 24);
      grids[ch] = [
        for (final row in grid) ...row,
      ];
    }

    return {
      'upem': face.metrics.upem,
      'ascender': face.metrics.ascender,
      'descender': face.metrics.descender,
      'lineGap': face.metrics.lineGap,
      'hasA': face.hasGlyph(0x0041),
      'hasEmDash': face.hasGlyph(0x2014),
      'hasFire': face.hasGlyph(0x1F525),
      'shaped': shapedSamples,
      'curveCounts': curveCounts,
      'grids': grids,
    };
  } finally {
    face.dispose();
  }
}

Future<Map<String, Object?>> _captureColorSnapshot() async {
  final pkgUri = await Isolate.resolvePackageUri(
    Uri.parse('package:slug_font/slug_font.dart'),
  );
  final assetsDir =
      '${File.fromUri(pkgUri!).parent.parent.path}${Platform.pathSeparator}'
      'test_assets${Platform.pathSeparator}';

  final tw = await SlugFontFace.loadFromBytes(
    File('${assetsDir}TwemojiMozilla-COLRv0-subset.ttf').readAsBytesSync(),
  );
  final v1 = await SlugFontFace.loadFromBytes(
    File('${assetsDir}NotoColorEmoji-COLRv1-subset.ttf').readAsBytesSync(),
  );
  final cbdt = await SlugFontFace.loadFromBytes(
    File('${assetsDir}NotoColorEmoji-CBDT-subset.ttf').readAsBytesSync(),
  );
  try {
    final twFire = tw.extractColorGlyph(tw.shape('🔥').first.glyphId)!
        as SlugColrV0Glyph;
    final v1Fire = v1.extractColorGlyph(v1.shape('🔥').first.glyphId)!
        as SlugColrV1Glyph;
    final v1Ticket = v1.extractColorGlyph(v1.shape('🎫').first.glyphId)!
        as SlugColrV1Glyph;
    final cbdtFire = cbdt.extractColorGlyph(cbdt.shape('🔥').first.glyphId)!
        as SlugBitmapGlyph;

    return {
      'colrV0FireLayers': [
        for (final l in twFire.layers)
          {
            'gid': l.glyphKey.glyphId,
            'argb': l.color?.argb32,
            'fg': l.useForegroundColor,
          },
      ],
      'colrV1FirePaintCount': v1Fire.paints.length,
      'colrV1TicketPaintCount': v1Ticket.paints.length,
      'cbdtFirePngLen': cbdtFire.pngBytes.length,
      'cbdtFireW': cbdtFire.pixelWidth,
      'cbdtFireH': cbdtFire.pixelHeight,
    };
  } finally {
    tw.dispose();
    v1.dispose();
    cbdt.dispose();
  }
}

Future<void> hybridMain(StreamChannel<Object?> channel, Object? message) async {
  final eb = await _captureFontSnapshot(
    'EBGaramond.ttf',
    samples: const ['office', 'Spade — fi', 'AVE'],
    variations: const [],
    rasterChars: const ['S', 'a', 'e', 'g'],
  );
  final fira = await _captureFontSnapshot(
    'FiraCode-VariableFont_wght.ttf',
    samples: const ['a !== b', 'a => b', '0123456789'],
    variations: const [SlugFontVariation.weight(700)],
    rasterChars: const ['H', '8'],
  );
  final color = await _captureColorSnapshot();

  channel.sink.add({'eb': eb, 'fira': fira, 'color': color});
  await channel.sink.close();
}
