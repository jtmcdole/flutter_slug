import 'dart:math' as math;

import 'package:meta/meta.dart';

import 'grapheme_clusters.dart';
import 'harfbuzz_common.dart';
import 'hit_testing.dart';
import 'shaping_types.dart';
import 'slug_font_chain.dart';
import 'slug_font_face.dart';
import 'slug_glyph_key.dart';

/// A single positioned glyph produced by [SlugParagraphLayout] in layout space
/// (Y-down baseline coordinates scaled by `fontSize`).
@immutable
final class SlugPositionedGlyph {
  /// Creates a positioned glyph record.
  const SlugPositionedGlyph({
    required this.face,
    required this.key,
    required this.glyphId,
    required this.clusterIndex,
    required this.lineIndex,
    required this.x,
    required this.baselineY,
    required this.xAdvance,
    required this.xOffset,
    required this.yOffset,
    this.fontSize,
  });

  /// Font face that shaped this glyph.
  final SlugFontFace face;

  /// Composite `(faceId, glyphId)` key for atlas lookup.
  final SlugGlyphKey key;

  /// OpenType glyph identifier within [face].
  final int glyphId;

  /// Index into [SlugParagraphLayout.clusters] owning this glyph.
  final int clusterIndex;

  /// Zero-based line index into [SlugParagraphLayout.lines].
  final int lineIndex;

  /// Pen X coordinate before applying [xOffset] in layout units.
  final double x;

  /// Line baseline Y coordinate in Y-down layout units.
  final double baselineY;

  /// Horizontal advance in layout units.
  final double xAdvance;

  /// Shaping X placement offset in layout units.
  final double xOffset;

  /// Shaping Y placement offset in layout units (Y-up em scaled by fontSize).
  final double yOffset;

  /// Optional per-glyph font size in layout units (overrides
  /// [SlugParagraphLayout.fontSize] when composing multi-size blocks via
  /// [SlugParagraphLayout.compose]).
  final double? fontSize;
}

/// Metrics and cluster bounds for one laid-out visual line.
@immutable
final class SlugTextLine {
  /// Creates a laid-out line record.
  const SlugTextLine({
    required this.lineIndex,
    required this.utf16Start,
    required this.utf16End,
    required this.topY,
    required this.bottomY,
    required this.baselineY,
    required this.width,
    required this.clusterStart,
    required this.clusterEnd,
    this.left = 0.0,
  });

  /// Zero-based line index.
  final int lineIndex;

  /// Inclusive source UTF-16 start offset of this line.
  final int utf16Start;

  /// Exclusive source UTF-16 end offset of this line (excluding trailing `\n`).
  final int utf16End;

  /// Top Y coordinate of the line box (Y-down).
  final double topY;

  /// Bottom Y coordinate of the line box (Y-down).
  final double bottomY;

  /// Baseline Y coordinate of this line (Y-down).
  final double baselineY;

  /// Left X offset of this line in layout units (reflecting [SlugTextAlign]
  /// and `firstLineIndent`).
  final double left;

  /// Visual horizontal width of this line in layout units.
  final double width;

  /// Inclusive index into [SlugParagraphLayout.clusters].
  final int clusterStart;

  /// Exclusive index into [SlugParagraphLayout.clusters].
  final int clusterEnd;
}

/// A positioned [SlugParagraphLayout] block passed to
/// [SlugParagraphLayout.compose] to assemble multi-style or multi-size
/// typography (such as book pages with running headers, chapter titles,
/// justified body paragraphs, and folios) into a single GPU-renderable layout.
@immutable
final class SlugLayoutBlock {
  /// Creates a positioned layout block.
  const SlugLayoutBlock({
    required this.layout,
    this.offsetX = 0.0,
    this.offsetY = 0.0,
  });

  /// Laid-out paragraph block.
  final SlugParagraphLayout layout;

  /// Horizontal offset in layout units.
  final double offsetX;

  /// Vertical offset in layout units.
  final double offsetY;
}

final class _ClusterDetail {
  const _ClusterDetail({
    required this.cluster,
    required this.lineIndex,
    required this.componentOffsets,
    required this.caretXs,
  });

  final SlugTextCluster cluster;
  final int lineIndex;

  /// Length `ligatureComponentCount + 1`: UTF-16 boundary offsets of each
  /// logical caret slot inside this cluster.
  final List<int> componentOffsets;

  /// Length `ligatureComponentCount + 1`: visual X coordinate for each logical
  /// caret slot (ascending for LTR, descending for RTL).
  final List<double> caretXs;

  double xForOffset(int utf16Offset) {
    final m = componentOffsets.length - 1;
    if (utf16Offset <= componentOffsets.first) {
      return caretXs.first;
    }
    if (utf16Offset >= componentOffsets.last) {
      return caretXs.last;
    }
    for (var k = 0; k < m; k++) {
      final start = componentOffsets[k];
      final end = componentOffsets[k + 1];
      if (utf16Offset == start) {
        return caretXs[k];
      }
      if (utf16Offset < end) {
        // Snapped inside a multi-code-unit component (such as a surrogate pair).
        return caretXs[k];
      }
    }
    return caretXs.last;
  }

  int snapOffset(int utf16Offset) {
    if (utf16Offset <= componentOffsets.first) {
      return componentOffsets.first;
    }
    if (utf16Offset >= componentOffsets.last) {
      return componentOffsets.last;
    }
    for (var k = 0; k < componentOffsets.length - 1; k++) {
      if (utf16Offset < componentOffsets[k + 1]) {
        return componentOffsets[k];
      }
    }
    return componentOffsets.last;
  }
}

final class _PendingCluster {
  _PendingCluster({
    required this.face,
    required this.utf16Start,
    required this.utf16End,
    required this.isRtl,
    required this.isWhitespace,
    required this.shapedGlyphs,
    required this.advance,
    required this.componentOffsets,
    required this.relativeCarets,
  });

  final SlugFontFace face;
  final int utf16Start;
  final int utf16End;
  final bool isRtl;
  final bool isWhitespace;
  final List<SlugShapedGlyph> shapedGlyphs;
  final double advance;
  final List<int> componentOffsets;

  /// Caret positions relative to the cluster's left edge (`0..advance`),
  /// length `componentOffsets.length` (`ligatureComponentCount + 1`).
  final List<double> relativeCarets;
}

final class _PreparedLine {
  const _PreparedLine({
    required this.clusters,
    required this.utf16Start,
    required this.utf16End,
    required this.isFirstLineOfParagraph,
    required this.isLastLineOfParagraph,
    required this.lineIsRtl,
    required this.visibleEnd,
    required this.firstVisible,
    required this.visibleWidth,
    required this.gapCount,
    required this.indent,
  });

  final List<_PendingCluster> clusters;
  final int utf16Start;
  final int utf16End;
  final bool isFirstLineOfParagraph;
  final bool isLastLineOfParagraph;
  final bool lineIsRtl;
  final int visibleEnd;
  final int firstVisible;
  final double visibleWidth;
  final int gapCount;
  final double indent;

  double get naturalExtent => indent + visibleWidth;
}

/// Pure-Dart multi-run, ligature-aware text layout implementing [SlugTextLayout]
/// with zero Flutter SDK dependency.
///
/// Supports grapheme-safe [SlugFontChain] fallback itemization, `GDEF` ligature
/// caret queries (with uniform advance fallback when absent), line wrapping,
/// horizontal [SlugTextAlign] (`start`, `center`, `end`, `justify`),
/// first-line paragraph indentation without synthetic space characters,
/// sub-ligature caret stepping, fractional selection boxes, line slicing, and
/// multi-block page composition.
final class SlugParagraphLayout implements SlugTextLayout {
  SlugParagraphLayout._({
    required this.text,
    required this.fontSize,
    required this.lineAdvance,
    required this.width,
    required this.height,
    required this.runs,
    required this.lines,
    required this.glyphs,
    required this.clusters,
    required List<_ClusterDetail> details,
    this.textAlign = .start,
    this.firstLineIndent = 0.0,
  }) : _details = details;

  /// Shapes and lays out [text] across [fontChain] at [fontSize].
  ///
  /// When [maxWidth] is provided and positive, lines wrap at whitespace
  /// boundaries (falling back to cluster boundaries for overlong words).
  ///
  /// [textAlign] controls horizontal line alignment (`start`, `center`, `end`,
  /// or `justify`). [firstLineIndent] indents line 0 of each hard paragraph in
  /// layout units without inserting synthetic space characters, preserving
  /// exact UTF-16 indices for `clusters`, `hitTest`, `caretForOffset`, and
  /// `selectionBoxesForRange`.
  factory SlugParagraphLayout.layout({
    required String text,
    required SlugFontChain fontChain,
    double fontSize = 1.0,
    double? maxWidth,
    SlugShapingOptions options = const SlugShapingOptions(),
    double? lineHeight,
    double letterSpacing = 0.0,
    SlugTextAlign textAlign = .start,
    double firstLineIndent = 0.0,
  }) {
    if (!fontSize.isFinite || fontSize <= 0.0) {
      throw ArgumentError.value(
        fontSize,
        'fontSize',
        'Must be finite and positive.',
      );
    }
    if (maxWidth != null && (!maxWidth.isFinite || maxWidth <= 0.0)) {
      throw ArgumentError.value(
        maxWidth,
        'maxWidth',
        'Must be finite and positive when specified.',
      );
    }
    if (lineHeight != null && (!lineHeight.isFinite || lineHeight <= 0.0)) {
      throw ArgumentError.value(
        lineHeight,
        'lineHeight',
        'Must be finite and positive when specified.',
      );
    }
    if (!letterSpacing.isFinite) {
      throw ArgumentError.value(
        letterSpacing,
        'letterSpacing',
        'Must be finite.',
      );
    }
    if (!firstLineIndent.isFinite || firstLineIndent < 0.0) {
      throw ArgumentError.value(
        firstLineIndent,
        'firstLineIndent',
        'Must be finite and non-negative.',
      );
    }

    final metrics = fontChain.primary.metrics;
    final lineAdvance = (lineHeight ?? metrics.lineHeight) * fontSize;
    final ascenderPx = metrics.ascender * fontSize;

    final allRuns = <SlugTextRun>[];
    final allLines = <SlugTextLine>[];
    final allGlyphs = <SlugPositionedGlyph>[];
    final allClusters = <SlugTextCluster>[];
    final allDetails = <_ClusterDetail>[];

    if (text.isEmpty) {
      final emptyLeft = _emptyLineStartX(
        alignWidth: maxWidth ?? 0.0,
        indent: firstLineIndent,
        textAlign: textAlign,
        isRtl: options.direction == .rtl,
        hasMaxWidth: maxWidth != null,
      );
      return SlugParagraphLayout._(
        text: text,
        fontSize: fontSize,
        lineAdvance: lineAdvance,
        width: 0.0,
        height: lineAdvance,
        runs: const [],
        lines: [
          SlugTextLine(
            lineIndex: 0,
            utf16Start: 0,
            utf16End: 0,
            topY: 0.0,
            bottomY: lineAdvance,
            baselineY: ascenderPx,
            left: emptyLeft,
            width: 0.0,
            clusterStart: 0,
            clusterEnd: 0,
          ),
        ],
        glyphs: const [],
        clusters: const [],
        details: const [],
        textAlign: textAlign,
        firstLineIndent: firstLineIndent,
      );
    }

    // Split into hard paragraphs on `\n` (stripping optional preceding `\r`).
    final hardLines = <({int start, int end})>[];
    var lineStart = 0;
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) == 0x0A) {
        final lineEnd = (i > lineStart && text.codeUnitAt(i - 1) == 0x0D)
            ? i - 1
            : i;
        hardLines.add((start: lineStart, end: lineEnd));
        lineStart = i + 1;
      }
    }
    hardLines.add((start: lineStart, end: text.length));

    final preparedLines = <_PreparedLine>[];
    var maxNaturalExtent = 0.0;

    void prepareLine(
      List<_PendingCluster> lineClusters, {
      required int utf16Start,
      required int utf16End,
      required bool isFirstLineOfParagraph,
      required bool isLastLineOfParagraph,
    }) {
      var lineIsRtl = options.direction == .rtl;
      if (options.direction == .auto && lineClusters.isNotEmpty) {
        lineIsRtl = lineClusters.first.isRtl;
        for (final c in lineClusters) {
          if (!c.isWhitespace) {
            lineIsRtl = c.isRtl;
            break;
          }
        }
      }

      var visibleEnd = lineClusters.length;
      if (!isLastLineOfParagraph || textAlign != .start) {
        while (visibleEnd > 0 && lineClusters[visibleEnd - 1].isWhitespace) {
          visibleEnd--;
        }
      }
      var firstVisible = 0;
      while (firstVisible < visibleEnd &&
          lineClusters[firstVisible].isWhitespace) {
        firstVisible++;
      }

      var visibleWidth = 0.0;
      var gapCount = 0;
      for (var k = 0; k < visibleEnd; k++) {
        if (k > 0) {
          visibleWidth += letterSpacing;
        }
        visibleWidth += lineClusters[k].advance;
        if (k > firstVisible &&
            k < visibleEnd - 1 &&
            lineClusters[k].isWhitespace) {
          gapCount++;
        }
      }

      final indent = isFirstLineOfParagraph ? firstLineIndent : 0.0;
      final prepared = _PreparedLine(
        clusters: lineClusters,
        utf16Start: utf16Start,
        utf16End: utf16End,
        isFirstLineOfParagraph: isFirstLineOfParagraph,
        isLastLineOfParagraph: isLastLineOfParagraph,
        lineIsRtl: lineIsRtl,
        visibleEnd: visibleEnd,
        firstVisible: firstVisible,
        visibleWidth: visibleWidth,
        gapCount: gapCount,
        indent: indent,
      );
      preparedLines.add(prepared);
      if (prepared.naturalExtent > maxNaturalExtent) {
        maxNaturalExtent = prepared.naturalExtent;
      }
    }

    for (final hard in hardLines) {
      final slice = text.substring(hard.start, hard.end);
      if (slice.isEmpty) {
        prepareLine(
          const [],
          utf16Start: hard.start,
          utf16End: hard.end,
          isFirstLineOfParagraph: true,
          isLastLineOfParagraph: true,
        );
        continue;
      }

      final lineRuns = fontChain.itemize(slice);
      final pending = <_PendingCluster>[];

      for (final localRun in lineRuns) {
        final globalStart = hard.start + localRun.utf16Start;
        final globalEnd = hard.start + localRun.utf16End;
        allRuns.add(
          SlugTextRun(
            face: localRun.face,
            utf16Start: globalStart,
            utf16End: globalEnd,
            text: localRun.text,
          ),
        );

        final shaped = localRun.face.shape(localRun.text, options: options);
        if (shaped.isEmpty) {
          continue;
        }

        final runIsRtl = _detectRunRtl(localRun.text, shaped, options);
        final runClusters = _buildPendingClusters(
          fullText: text,
          face: localRun.face,
          runGlobalStart: globalStart,
          runGlobalEnd: globalEnd,
          shaped: shaped,
          fontSize: fontSize,
          isRtl: runIsRtl,
          direction: runIsRtl ? .rtl : .ltr,
        );
        pending.addAll(runClusters);
      }

      if (maxWidth == null || pending.isEmpty) {
        prepareLine(
          pending,
          utf16Start: hard.start,
          utf16End: hard.end,
          isFirstLineOfParagraph: true,
          isLastLineOfParagraph: true,
        );
      } else {
        final wrapped = _wrapClusters(
          pending,
          maxWidth: maxWidth,
          letterSpacing: letterSpacing,
          firstLineIndent: firstLineIndent,
        );
        for (var wIdx = 0; wIdx < wrapped.length; wIdx++) {
          final visualClusters = wrapped[wIdx];
          var lineUtf16Start = hard.start;
          var lineUtf16End = hard.end;
          if (visualClusters.isNotEmpty) {
            lineUtf16Start = visualClusters.first.utf16Start;
            lineUtf16End = visualClusters.first.utf16End;
            for (final c in visualClusters) {
              if (c.utf16Start < lineUtf16Start) {
                lineUtf16Start = c.utf16Start;
              }
              if (c.utf16End > lineUtf16End) {
                lineUtf16End = c.utf16End;
              }
            }
          }
          prepareLine(
            visualClusters,
            utf16Start: lineUtf16Start,
            utf16End: lineUtf16End,
            isFirstLineOfParagraph: wIdx == 0,
            isLastLineOfParagraph: wIdx == wrapped.length - 1,
          );
        }
      }
    }

    final alignWidth = maxWidth ?? maxNaturalExtent;
    var maxRightEdge = 0.0;

    for (final prepared in preparedLines) {
      final lineIndex = allLines.length;
      final topY = lineIndex * lineAdvance;
      final bottomY = topY + lineAdvance;
      final baselineY = topY + ascenderPx;
      final clusterStartIdx = allClusters.length;
      final lineClusters = prepared.clusters;

      if (lineClusters.isEmpty) {
        final emptyLeft = _emptyLineStartX(
          alignWidth: alignWidth,
          indent: prepared.indent,
          textAlign: textAlign,
          isRtl: prepared.lineIsRtl,
          hasMaxWidth: maxWidth != null || preparedLines.length > 1,
        );
        allLines.add(
          SlugTextLine(
            lineIndex: lineIndex,
            utf16Start: prepared.utf16Start,
            utf16End: prepared.utf16End,
            topY: topY,
            bottomY: bottomY,
            baselineY: baselineY,
            left: emptyLeft,
            width: 0.0,
            clusterStart: clusterStartIdx,
            clusterEnd: clusterStartIdx,
          ),
        );
        continue;
      }

      var extraPerGap = 0.0;
      final double startX;
      switch (textAlign) {
        case .start:
          startX = prepared.lineIsRtl
              ? math.max(
                  0.0,
                  alignWidth - prepared.visibleWidth - prepared.indent,
                )
              : prepared.indent;
        case .end:
          startX = prepared.lineIsRtl
              ? 0.0
              : math.max(0.0, alignWidth - prepared.visibleWidth);
        case .center:
          final avail = math.max(0.0, alignWidth - prepared.indent);
          final pad = math.max(0.0, (avail - prepared.visibleWidth) * 0.5);
          startX = (prepared.lineIsRtl ? 0.0 : prepared.indent) + pad;
        case .justify:
          final canJustify =
              maxWidth != null &&
              !prepared.isLastLineOfParagraph &&
              prepared.gapCount > 0 &&
              prepared.visibleWidth < (alignWidth - prepared.indent);
          if (canJustify) {
            final slack = alignWidth - prepared.indent - prepared.visibleWidth;
            extraPerGap = slack / prepared.gapCount;
            startX = prepared.lineIsRtl ? 0.0 : prepared.indent;
          } else {
            // Final line of a hard paragraph or single-word line aligns to start.
            startX = prepared.lineIsRtl
                ? math.max(
                    0.0,
                    alignWidth - prepared.visibleWidth - prepared.indent,
                  )
                : prepared.indent;
          }
      }

      final collapseTrailingSpaces =
          !prepared.isLastLineOfParagraph && textAlign != .start;

      var penX = startX;
      for (var cIdx = 0; cIdx < lineClusters.length; cIdx++) {
        final pending = lineClusters[cIdx];
        final isTrailing = cIdx >= prepared.visibleEnd;
        final isCollapsedTrailing = isTrailing && collapseTrailingSpaces;
        final isJustifyGap =
            extraPerGap > 0.0 &&
            cIdx > prepared.firstVisible &&
            cIdx < prepared.visibleEnd - 1 &&
            pending.isWhitespace;
        final extra = isJustifyGap ? extraPerGap : 0.0;
        final effectiveAdvance = isCollapsedTrailing
            ? 0.0
            : pending.advance + extra;
        final isLastActive =
            cIdx == lineClusters.length - 1 ||
            (collapseTrailingSpaces && cIdx >= prepared.visibleEnd - 1);
        final tracking = isLastActive ? 0.0 : letterSpacing;

        final minX = penX;
        final maxX = penX + effectiveAdvance;
        final glyphStart = allGlyphs.length;
        final clusterGlobalIndex = allClusters.length;

        var glyphPenX = penX;
        final glyphCount = pending.shapedGlyphs.length;
        for (var gIdx = 0; gIdx < glyphCount; gIdx++) {
          final g = pending.shapedGlyphs[gIdx];
          final double xAdv;
          if (isCollapsedTrailing) {
            xAdv = 0.0;
          } else if (extra > 0.0 && gIdx == glyphCount - 1) {
            xAdv = g.xAdvance * fontSize + extra;
          } else {
            xAdv = g.xAdvance * fontSize;
          }
          allGlyphs.add(
            SlugPositionedGlyph(
              face: pending.face,
              key: SlugGlyphKey(pending.face.faceId, g.glyphId),
              glyphId: g.glyphId,
              clusterIndex: clusterGlobalIndex,
              lineIndex: lineIndex,
              x: glyphPenX,
              baselineY: baselineY,
              xAdvance: xAdv,
              xOffset: g.xOffset * fontSize,
              yOffset: g.yOffset * fontSize,
              fontSize: fontSize,
            ),
          );
          glyphPenX += xAdv;
        }

        final componentCount = pending.componentOffsets.length - 1;
        final cluster = SlugTextCluster(
          utf16Start: pending.utf16Start,
          utf16End: pending.utf16End,
          glyphStart: glyphStart,
          glyphCount: glyphCount,
          minX: minX,
          maxX: maxX,
          minY: topY,
          maxY: bottomY,
          ligatureComponentCount: componentCount,
          isRtl: pending.isRtl,
        );

        final List<double> caretXs;
        if (isCollapsedTrailing) {
          caretXs = List<double>.filled(
            pending.componentOffsets.length,
            minX,
            growable: false,
          );
        } else if (extra > 0.0) {
          if (pending.advance > 1e-9) {
            final scale = effectiveAdvance / pending.advance;
            caretXs = [
              for (final rel in pending.relativeCarets) minX + rel * scale,
            ];
          } else {
            final comps = math.max(1, componentCount);
            caretXs = List<double>.generate(comps + 1, (k) {
              final t = k / comps;
              return pending.isRtl
                  ? minX + effectiveAdvance * (1.0 - t)
                  : minX + effectiveAdvance * t;
            }, growable: false);
          }
        } else {
          caretXs = [for (final rel in pending.relativeCarets) minX + rel];
        }

        allClusters.add(cluster);
        allDetails.add(
          _ClusterDetail(
            cluster: cluster,
            lineIndex: lineIndex,
            componentOffsets: pending.componentOffsets,
            caretXs: caretXs,
          ),
        );

        penX = maxX + tracking;
      }

      final lineWidth = math.max(0.0, penX - startX);
      if (penX > maxRightEdge) {
        maxRightEdge = penX;
      }
      allLines.add(
        SlugTextLine(
          lineIndex: lineIndex,
          utf16Start: prepared.utf16Start,
          utf16End: prepared.utf16End,
          topY: topY,
          bottomY: bottomY,
          baselineY: baselineY,
          left: startX,
          width: lineWidth,
          clusterStart: clusterStartIdx,
          clusterEnd: allClusters.length,
        ),
      );
    }

    return SlugParagraphLayout._(
      text: text,
      fontSize: fontSize,
      lineAdvance: lineAdvance,
      width: maxRightEdge,
      height: allLines.length * lineAdvance,
      runs: List<SlugTextRun>.unmodifiable(allRuns),
      lines: List<SlugTextLine>.unmodifiable(allLines),
      glyphs: List<SlugPositionedGlyph>.unmodifiable(allGlyphs),
      clusters: List<SlugTextCluster>.unmodifiable(allClusters),
      details: List<_ClusterDetail>.unmodifiable(allDetails),
      textAlign: textAlign,
      firstLineIndent: firstLineIndent,
    );
  }

  /// Composes multiple positioned [SlugLayoutBlock]s (potentially with
  /// different font sizes, alignments, or font chains) into a single unified
  /// [SlugParagraphLayout].
  ///
  /// Preserves per-glyph font sizes (`SlugPositionedGlyph.fontSize`) so a
  /// multi-style book page renders in one GPU mesh and one draw call while
  /// retaining full `hitTest`, `caretForOffset`, and `selectionBoxesForRange`
  /// geometry across all blocks.
  factory SlugParagraphLayout.compose(
    List<SlugLayoutBlock> blocks, {
    double? width,
    double? height,
  }) {
    if (width != null && (!width.isFinite || width < 0.0)) {
      throw ArgumentError.value(width, 'width', 'Must be finite and >= 0.');
    }
    if (height != null && (!height.isFinite || height < 0.0)) {
      throw ArgumentError.value(height, 'height', 'Must be finite and >= 0.');
    }
    if (blocks.isEmpty) {
      return SlugParagraphLayout._(
        text: '',
        fontSize: 1.0,
        lineAdvance: 1.0,
        width: width ?? 0.0,
        height: height ?? 0.0,
        runs: const [],
        lines: const [],
        glyphs: const [],
        clusters: const [],
        details: const [],
      );
    }

    final textBuffer = StringBuffer();
    final allRuns = <SlugTextRun>[];
    final allLines = <SlugTextLine>[];
    final allGlyphs = <SlugPositionedGlyph>[];
    final allClusters = <SlugTextCluster>[];
    final allDetails = <_ClusterDetail>[];

    var maxRight = 0.0;
    var maxBottom = 0.0;

    for (var bIdx = 0; bIdx < blocks.length; bIdx++) {
      final block = blocks[bIdx];
      final src = block.layout;
      if (bIdx > 0) {
        textBuffer.write('\n');
      }
      final utf16Base = textBuffer.length;
      textBuffer.write(src.text);

      final dx = block.offsetX;
      final dy = block.offsetY;
      final lineBase = allLines.length;
      final clusterBase = allClusters.length;
      final glyphBase = allGlyphs.length;

      for (final run in src.runs) {
        allRuns.add(
          SlugTextRun(
            face: run.face,
            utf16Start: utf16Base + run.utf16Start,
            utf16End: utf16Base + run.utf16End,
            text: run.text,
          ),
        );
      }

      for (final line in src.lines) {
        final shiftedLeft = dx + line.left;
        final shiftedTop = dy + line.topY;
        final shiftedBottom = dy + line.bottomY;
        final shiftedRight = shiftedLeft + line.width;
        if (shiftedRight > maxRight) {
          maxRight = shiftedRight;
        }
        if (shiftedBottom > maxBottom) {
          maxBottom = shiftedBottom;
        }
        allLines.add(
          SlugTextLine(
            lineIndex: lineBase + line.lineIndex,
            utf16Start: utf16Base + line.utf16Start,
            utf16End: utf16Base + line.utf16End,
            topY: shiftedTop,
            bottomY: shiftedBottom,
            baselineY: dy + line.baselineY,
            left: shiftedLeft,
            width: line.width,
            clusterStart: clusterBase + line.clusterStart,
            clusterEnd: clusterBase + line.clusterEnd,
          ),
        );
      }

      for (final detail in src._details) {
        final c = detail.cluster;
        final shifted = SlugTextCluster(
          utf16Start: utf16Base + c.utf16Start,
          utf16End: utf16Base + c.utf16End,
          glyphStart: glyphBase + c.glyphStart,
          glyphCount: c.glyphCount,
          minX: dx + c.minX,
          maxX: dx + c.maxX,
          minY: dy + c.minY,
          maxY: dy + c.maxY,
          ligatureComponentCount: c.ligatureComponentCount,
          isRtl: c.isRtl,
        );
        if (shifted.maxX > maxRight) {
          maxRight = shifted.maxX;
        }
        if (shifted.maxY > maxBottom) {
          maxBottom = shifted.maxY;
        }
        allClusters.add(shifted);
        allDetails.add(
          _ClusterDetail(
            cluster: shifted,
            lineIndex: lineBase + detail.lineIndex,
            componentOffsets: [
              for (final off in detail.componentOffsets) utf16Base + off,
            ],
            caretXs: [for (final cx in detail.caretXs) dx + cx],
          ),
        );
      }

      for (final g in src.glyphs) {
        allGlyphs.add(
          SlugPositionedGlyph(
            face: g.face,
            key: g.key,
            glyphId: g.glyphId,
            clusterIndex: clusterBase + g.clusterIndex,
            lineIndex: lineBase + g.lineIndex,
            x: dx + g.x,
            baselineY: dy + g.baselineY,
            xAdvance: g.xAdvance,
            xOffset: g.xOffset,
            yOffset: g.yOffset,
            fontSize: g.fontSize ?? src.fontSize,
          ),
        );
      }
    }

    final primary = blocks.first.layout;
    return SlugParagraphLayout._(
      text: textBuffer.toString(),
      fontSize: primary.fontSize,
      lineAdvance: primary.lineAdvance,
      width: width ?? maxRight,
      height: height ?? maxBottom,
      runs: List<SlugTextRun>.unmodifiable(allRuns),
      lines: List<SlugTextLine>.unmodifiable(allLines),
      glyphs: List<SlugPositionedGlyph>.unmodifiable(allGlyphs),
      clusters: List<SlugTextCluster>.unmodifiable(allClusters),
      details: List<_ClusterDetail>.unmodifiable(allDetails),
      textAlign: primary.textAlign,
      firstLineIndent: primary.firstLineIndent,
    );
  }

  /// Extracts visual lines `[startLine, endLine)` into a self-contained
  /// [SlugParagraphLayout] rebased vertically to `topY = 0.0`.
  ///
  /// Useful for splitting justified paragraphs cleanly across page breaks
  /// without re-shaping or disturbing justification and first-line indentation.
  SlugParagraphLayout sliceLines(int startLine, [int? endLine]) {
    final end = endLine ?? lines.length;
    if (startLine < 0 || end < startLine || end > lines.length) {
      throw RangeError(
        'Line slice [$startLine, $end) out of range 0..${lines.length}.',
      );
    }
    if (startLine == end) {
      return SlugParagraphLayout._(
        text: '',
        fontSize: fontSize,
        lineAdvance: lineAdvance,
        width: 0.0,
        height: 0.0,
        runs: const [],
        lines: const [],
        glyphs: const [],
        clusters: const [],
        details: const [],
        textAlign: textAlign,
        firstLineIndent: startLine == 0 ? firstLineIndent : 0.0,
      );
    }

    final baseTopY = lines[startLine].topY;
    var sliceUtf16Start = text.length;
    var sliceUtf16End = 0;
    for (var lIdx = startLine; lIdx < end; lIdx++) {
      final l = lines[lIdx];
      if (l.utf16Start < sliceUtf16Start) {
        sliceUtf16Start = l.utf16Start;
      }
      if (l.utf16End > sliceUtf16End) {
        sliceUtf16End = l.utf16End;
      }
      for (var cIdx = l.clusterStart; cIdx < l.clusterEnd; cIdx++) {
        final c = clusters[cIdx];
        if (c.utf16Start < sliceUtf16Start) {
          sliceUtf16Start = c.utf16Start;
        }
        if (c.utf16End > sliceUtf16End) {
          sliceUtf16End = c.utf16End;
        }
      }
    }
    sliceUtf16Start = sliceUtf16Start.clamp(0, text.length);
    sliceUtf16End = sliceUtf16End.clamp(sliceUtf16Start, text.length);
    final slicedText = text.substring(sliceUtf16Start, sliceUtf16End);

    final outLines = <SlugTextLine>[];
    final outClusters = <SlugTextCluster>[];
    final outDetails = <_ClusterDetail>[];
    final outGlyphs = <SlugPositionedGlyph>[];
    var maxRight = 0.0;
    var maxBottom = 0.0;

    for (var lIdx = startLine; lIdx < end; lIdx++) {
      final srcLine = lines[lIdx];
      final newLineIdx = outLines.length;
      final newClusterStart = outClusters.length;

      for (var cIdx = srcLine.clusterStart; cIdx < srcLine.clusterEnd; cIdx++) {
        final srcDetail = _details[cIdx];
        final srcCluster = srcDetail.cluster;
        final newClusterIdx = outClusters.length;
        final newGlyphStart = outGlyphs.length;

        for (
          var gIdx = srcCluster.glyphStart;
          gIdx < srcCluster.glyphStart + srcCluster.glyphCount;
          gIdx++
        ) {
          final g = glyphs[gIdx];
          outGlyphs.add(
            SlugPositionedGlyph(
              face: g.face,
              key: g.key,
              glyphId: g.glyphId,
              clusterIndex: newClusterIdx,
              lineIndex: newLineIdx,
              x: g.x,
              baselineY: g.baselineY - baseTopY,
              xAdvance: g.xAdvance,
              xOffset: g.xOffset,
              yOffset: g.yOffset,
              fontSize: g.fontSize ?? fontSize,
            ),
          );
        }

        final shiftedCluster = SlugTextCluster(
          utf16Start: (srcCluster.utf16Start - sliceUtf16Start).clamp(
            0,
            slicedText.length,
          ),
          utf16End: (srcCluster.utf16End - sliceUtf16Start).clamp(
            0,
            slicedText.length,
          ),
          glyphStart: newGlyphStart,
          glyphCount: srcCluster.glyphCount,
          minX: srcCluster.minX,
          maxX: srcCluster.maxX,
          minY: srcCluster.minY - baseTopY,
          maxY: srcCluster.maxY - baseTopY,
          ligatureComponentCount: srcCluster.ligatureComponentCount,
          isRtl: srcCluster.isRtl,
        );
        outClusters.add(shiftedCluster);
        outDetails.add(
          _ClusterDetail(
            cluster: shiftedCluster,
            lineIndex: newLineIdx,
            componentOffsets: [
              for (final off in srcDetail.componentOffsets)
                (off - sliceUtf16Start).clamp(0, slicedText.length),
            ],
            caretXs: srcDetail.caretXs,
          ),
        );
      }

      final topY = srcLine.topY - baseTopY;
      final bottomY = srcLine.bottomY - baseTopY;
      final right = srcLine.left + srcLine.width;
      if (right > maxRight) maxRight = right;
      if (bottomY > maxBottom) maxBottom = bottomY;

      outLines.add(
        SlugTextLine(
          lineIndex: newLineIdx,
          utf16Start: (srcLine.utf16Start - sliceUtf16Start).clamp(
            0,
            slicedText.length,
          ),
          utf16End: (srcLine.utf16End - sliceUtf16Start).clamp(
            0,
            slicedText.length,
          ),
          topY: topY,
          bottomY: bottomY,
          baselineY: srcLine.baselineY - baseTopY,
          left: srcLine.left,
          width: srcLine.width,
          clusterStart: newClusterStart,
          clusterEnd: outClusters.length,
        ),
      );
    }

    final outRuns = <SlugTextRun>[];
    for (final r in runs) {
      if (r.utf16End <= sliceUtf16Start || r.utf16Start >= sliceUtf16End) {
        continue;
      }
      final s = math.max(r.utf16Start, sliceUtf16Start) - sliceUtf16Start;
      final e = math.min(r.utf16End, sliceUtf16End) - sliceUtf16Start;
      outRuns.add(
        SlugTextRun(
          face: r.face,
          utf16Start: s,
          utf16End: e,
          text: slicedText.substring(s, e),
        ),
      );
    }

    return SlugParagraphLayout._(
      text: slicedText,
      fontSize: fontSize,
      lineAdvance: lineAdvance,
      width: maxRight,
      height: maxBottom,
      runs: List<SlugTextRun>.unmodifiable(outRuns),
      lines: List<SlugTextLine>.unmodifiable(outLines),
      glyphs: List<SlugPositionedGlyph>.unmodifiable(outGlyphs),
      clusters: List<SlugTextCluster>.unmodifiable(outClusters),
      details: List<_ClusterDetail>.unmodifiable(outDetails),
      textAlign: textAlign,
      firstLineIndent: startLine == 0 ? firstLineIndent : 0.0,
    );
  }

  static double _emptyLineStartX({
    required double alignWidth,
    required double indent,
    required SlugTextAlign textAlign,
    required bool isRtl,
    required bool hasMaxWidth,
  }) {
    if (!hasMaxWidth) {
      return isRtl ? 0.0 : indent;
    }
    return switch (textAlign) {
      .start || .justify => isRtl ? math.max(0.0, alignWidth - indent) : indent,
      .end => isRtl ? 0.0 : alignWidth,
      .center => (isRtl ? 0.0 : indent) + math.max(0.0, alignWidth - indent) * 0.5,
    };
  }

  /// Source text laid out by this instance.
  final String text;

  /// Primary font size in layout units.
  final double fontSize;

  /// Vertical line advance per visual line in layout units.
  final double lineAdvance;

  /// Horizontal alignment configured during layout.
  final SlugTextAlign textAlign;

  /// First-line paragraph indentation in layout units.
  final double firstLineIndent;

  /// Widest visual line width in layout units.
  final double width;

  /// Total layout height (`lines.length * lineAdvance`).
  final double height;

  /// Itemized font runs across the paragraph.
  final List<SlugTextRun> runs;

  /// Laid-out visual lines in top-to-bottom order.
  final List<SlugTextLine> lines;

  /// Positioned shaped glyphs across all lines.
  final List<SlugPositionedGlyph> glyphs;

  @override
  final List<SlugTextCluster> clusters;

  final List<_ClusterDetail> _details;

  @override
  SlugHitTestResult hitTest(double localX, double localY) {
    if (lines.isEmpty || _details.isEmpty) {
      return SlugHitTestResult(
        caret: SlugCaretPosition(
          utf16Offset: 0,
          x: 0.0,
          topY: 0.0,
          bottomY: lineAdvance,
        ),
        clusterIndex: 0,
        ligatureComponentIndex: 0,
        isInsideGlyphBounds: false,
      );
    }

    final line = _findLineForY(localY);
    if (line.clusterStart >= line.clusterEnd) {
      return SlugHitTestResult(
        caret: SlugCaretPosition(
          utf16Offset: line.utf16Start,
          x: line.left,
          topY: line.topY,
          bottomY: line.bottomY,
        ),
        clusterIndex: line.clusterStart.clamp(0, _details.length - 1),
        ligatureComponentIndex: 0,
        isInsideGlyphBounds: false,
      );
    }

    // Find visual cluster containing localX or nearest horizontally.
    var matchedIdx = line.clusterStart;
    if (localX <= _details[line.clusterStart].cluster.minX) {
      matchedIdx = line.clusterStart;
    } else if (localX >= _details[line.clusterEnd - 1].cluster.maxX) {
      matchedIdx = line.clusterEnd - 1;
    } else {
      var bestDist = double.infinity;
      for (var i = line.clusterStart; i < line.clusterEnd; i++) {
        final c = _details[i].cluster;
        if (localX >= c.minX && localX <= c.maxX) {
          matchedIdx = i;
          break;
        }
        final dist = localX < c.minX ? (c.minX - localX) : (localX - c.maxX);
        if (dist < bestDist) {
          bestDist = dist;
          matchedIdx = i;
        }
      }
    }

    final detail = _details[matchedIdx];
    final cluster = detail.cluster;
    final isInside =
        localX >= cluster.minX &&
        localX <= cluster.maxX &&
        localY >= cluster.minY &&
        localY <= cluster.maxY;

    final componentCount = cluster.ligatureComponentCount;
    var compIdx = 0;
    var caretSlot = 0;
    var affinity = SlugTextAffinity.downstream;

    for (var k = 0; k < componentCount; k++) {
      final xStart = detail.caretXs[k];
      final xEnd = detail.caretXs[k + 1];
      final left = math.min(xStart, xEnd);
      final right = math.max(xStart, xEnd);
      if (localX >= left && localX <= right) {
        compIdx = k;
        final mid = 0.5 * (left + right);
        final inLeadingHalf = cluster.isRtl ? localX >= mid : localX < mid;
        caretSlot = inLeadingHalf ? k : k + 1;
        affinity = inLeadingHalf ? .downstream : .upstream;
        break;
      }
      if (k == 0 && localX < left) {
        compIdx = cluster.isRtl ? componentCount - 1 : 0;
        caretSlot = cluster.isRtl ? componentCount : 0;
        affinity = cluster.isRtl ? .upstream : .downstream;
        break;
      }
      if (k == componentCount - 1 && localX > right) {
        compIdx = cluster.isRtl ? 0 : componentCount - 1;
        caretSlot = cluster.isRtl ? 0 : componentCount;
        affinity = cluster.isRtl ? .downstream : .upstream;
      }
    }

    return SlugHitTestResult(
      caret: SlugCaretPosition(
        utf16Offset: detail.componentOffsets[caretSlot],
        affinity: affinity,
        x: detail.caretXs[caretSlot],
        topY: cluster.minY,
        bottomY: cluster.maxY,
      ),
      clusterIndex: matchedIdx,
      ligatureComponentIndex: compIdx,
      isInsideGlyphBounds: isInside,
    );
  }

  @override
  SlugCaretPosition caretForOffset(
    int utf16Offset, {
    SlugTextAffinity affinity = .downstream,
  }) {
    final clamped = utf16Offset.clamp(0, text.length);
    if (_details.isEmpty) {
      final line = lines.first;
      return SlugCaretPosition(
        utf16Offset: clamped,
        affinity: affinity,
        x: 0.0,
        topY: line.topY,
        bottomY: line.bottomY,
      );
    }

    // 1. Check whether offset lands strictly inside a cluster (including
    //    internal ligature boundaries).
    for (final detail in _details) {
      final c = detail.cluster;
      if (clamped > c.utf16Start && clamped < c.utf16End) {
        final snapped = detail.snapOffset(clamped);
        return SlugCaretPosition(
          utf16Offset: snapped,
          affinity: affinity,
          x: detail.xForOffset(snapped),
          topY: c.minY,
          bottomY: c.maxY,
        );
      }
    }

    // 2. Match exact cluster boundaries, honoring upstream/downstream affinity
    //    at soft-wrap or hard-break boundaries.
    _ClusterDetail? endingAtOffset;
    _ClusterDetail? startingAtOffset;
    for (final detail in _details) {
      final c = detail.cluster;
      if (c.utf16End == clamped) {
        endingAtOffset = detail;
      }
      if (c.utf16Start == clamped && startingAtOffset == null) {
        startingAtOffset = detail;
      }
    }

    if (affinity == .upstream && endingAtOffset != null) {
      final c = endingAtOffset.cluster;
      return SlugCaretPosition(
        utf16Offset: clamped,
        affinity: affinity,
        x: endingAtOffset.caretXs.last,
        topY: c.minY,
        bottomY: c.maxY,
      );
    }
    if (startingAtOffset != null) {
      final c = startingAtOffset.cluster;
      return SlugCaretPosition(
        utf16Offset: clamped,
        affinity: affinity,
        x: startingAtOffset.caretXs.first,
        topY: c.minY,
        bottomY: c.maxY,
      );
    }
    if (endingAtOffset != null) {
      final c = endingAtOffset.cluster;
      return SlugCaretPosition(
        utf16Offset: clamped,
        affinity: affinity,
        x: endingAtOffset.caretXs.last,
        topY: c.minY,
        bottomY: c.maxY,
      );
    }

    // 3. Handle empty lines created by leading/trailing/consecutive `\n`.
    for (final line in lines) {
      if (clamped >= line.utf16Start && clamped <= line.utf16End) {
        return SlugCaretPosition(
          utf16Offset: clamped,
          affinity: affinity,
          x: clamped == line.utf16Start ? line.left : (line.left + line.width),
          topY: line.topY,
          bottomY: line.bottomY,
        );
      }
    }

    final lastLine = lines.last;
    return SlugCaretPosition(
      utf16Offset: clamped,
      affinity: affinity,
      x: lastLine.left + lastLine.width,
      topY: lastLine.topY,
      bottomY: lastLine.bottomY,
    );
  }

  @override
  List<({double left, double top, double right, double bottom})>
  selectionBoxesForRange(int startUtf16, int endUtf16) {
    final start = startUtf16.clamp(0, text.length);
    final end = endUtf16.clamp(0, text.length);
    if (start >= end || _details.isEmpty) {
      return const [];
    }

    final boxes = <({double left, double top, double right, double bottom})>[];

    for (final line in lines) {
      double? runLeft;
      double? runRight;

      void flushRun() {
        if (runLeft != null && runRight != null && runRight! > runLeft!) {
          boxes.add((
            left: runLeft!,
            top: line.topY,
            right: runRight!,
            bottom: line.bottomY,
          ));
        }
        runLeft = null;
        runRight = null;
      }

      for (var i = line.clusterStart; i < line.clusterEnd; i++) {
        final detail = _details[i];
        final c = detail.cluster;
        if (c.utf16End <= start || c.utf16Start >= end) {
          flushRun();
          continue;
        }

        final clippedStart = math.max(start, c.utf16Start);
        final clippedEnd = math.min(end, c.utf16End);
        final xA = detail.xForOffset(clippedStart);
        final xB = detail.xForOffset(clippedEnd);
        final segLeft = math.min(xA, xB);
        final segRight = math.max(xA, xB);

        if (runLeft == null) {
          runLeft = segLeft;
          runRight = segRight;
        } else if (segLeft <= runRight! + 1e-5 && segRight >= runLeft! - 1e-5) {
          runLeft = math.min(runLeft!, segLeft);
          runRight = math.max(runRight!, segRight);
        } else {
          flushRun();
          runLeft = segLeft;
          runRight = segRight;
        }
      }
      flushRun();
    }

    return List.unmodifiable(boxes);
  }

  SlugTextLine _findLineForY(double localY) {
    if (localY <= lines.first.topY) {
      return lines.first;
    }
    var best = lines.first;
    var bestDist = double.infinity;
    for (final line in lines) {
      if (localY >= line.topY && localY < line.bottomY) {
        return line;
      }
      final dist = localY < line.topY
          ? (line.topY - localY)
          : (localY - line.bottomY);
      if (dist < bestDist) {
        bestDist = dist;
        best = line;
      }
    }
    return best;
  }

  static bool _detectRunRtl(
    String runText,
    List<SlugShapedGlyph> shaped,
    SlugShapingOptions options,
  ) {
    if (options.direction == .rtl) {
      return true;
    }
    if (options.direction == .ltr) {
      return false;
    }
    if (shaped.length >= 2) {
      if (shaped.first.cluster > shaped.last.cluster) {
        return true;
      }
      if (shaped.first.cluster < shaped.last.cluster) {
        return false;
      }
    }
    // Single-cluster or uniform cluster fallback: check strong RTL blocks.
    for (final cp in decodeRunesInRange(runText)) {
      if ((cp >= 0x0590 && cp <= 0x08FF) ||
          (cp >= 0xFB1D && cp <= 0xFDFF) ||
          (cp >= 0xFE70 && cp <= 0xFEFF)) {
        return true;
      }
    }
    return false;
  }

  static List<_PendingCluster> _buildPendingClusters({
    required String fullText,
    required SlugFontFace face,
    required int runGlobalStart,
    required int runGlobalEnd,
    required List<SlugShapedGlyph> shaped,
    required double fontSize,
    required bool isRtl,
    required SlugTextDirection direction,
  }) {
    // Group consecutive glyphs with identical HarfBuzz cluster offset.
    final groups = <({int globalStart, List<SlugShapedGlyph> glyphs})>[];
    var i = 0;
    while (i < shaped.length) {
      final rawCluster = shaped[i].cluster;
      final groupGlyphs = <SlugShapedGlyph>[shaped[i]];
      var j = i + 1;
      while (j < shaped.length && shaped[j].cluster == rawCluster) {
        groupGlyphs.add(shaped[j]);
        j++;
      }
      groups.add((
        globalStart: runGlobalStart + rawCluster,
        glyphs: groupGlyphs,
      ));
      i = j;
    }

    // Compute exact exclusive UTF-16 end for every distinct cluster start.
    final sortedStarts = [for (final g in groups) g.globalStart]..sort();
    final uniqueStarts = <int>[];
    for (final s in sortedStarts) {
      if (uniqueStarts.isEmpty || uniqueStarts.last != s) {
        uniqueStarts.add(s);
      }
    }
    final endForStart = <int, int>{};
    for (var k = 0; k < uniqueStarts.length; k++) {
      endForStart[uniqueStarts[k]] = k + 1 < uniqueStarts.length
          ? uniqueStarts[k + 1]
          : runGlobalEnd;
    }

    final result = <_PendingCluster>[];
    for (final group in groups) {
      final utf16Start = group.globalStart.clamp(runGlobalStart, runGlobalEnd);
      final utf16End = (endForStart[group.globalStart] ?? runGlobalEnd).clamp(
        utf16Start,
        runGlobalEnd,
      );

      var advance = 0.0;
      for (final g in group.glyphs) {
        advance += g.xAdvance * fontSize;
      }

      final List<int> componentOffsets;
      final List<double> relativeCarets;
      final bool isWhitespace;
      if (utf16End - utf16Start == 1) {
        final u = fullText.codeUnitAt(utf16Start);
        isWhitespace = u == 0x20 || u == 0x09;
        componentOffsets = [utf16Start, utf16End];
        relativeCarets = isRtl ? [advance, 0.0] : [0.0, advance];
      } else {
        final clusterText = fullText.substring(utf16Start, utf16End);
        isWhitespace = _isWhitespaceSlice(clusterText);
        final graphemeSpans = segmentGraphemeClusters(clusterText);
        componentOffsets = <int>[
          if (graphemeSpans.isEmpty)
            utf16Start
          else
            for (final sp in graphemeSpans) utf16Start + sp.utf16Start,
          utf16End,
        ];
        final componentCount = math.max(1, componentOffsets.length - 1);
        relativeCarets = _computeRelativeCarets(
          face: face,
          glyphs: group.glyphs,
          componentCount: componentCount,
          advance: advance,
          fontSize: fontSize,
          isRtl: isRtl,
          direction: direction,
        );
      }

      result.add(
        _PendingCluster(
          face: face,
          utf16Start: utf16Start,
          utf16End: utf16End,
          isRtl: isRtl,
          isWhitespace: isWhitespace,
          shapedGlyphs: group.glyphs,
          advance: advance,
          componentOffsets: componentOffsets,
          relativeCarets: relativeCarets,
        ),
      );
    }

    return result;
  }

  static List<double> _computeRelativeCarets({
    required SlugFontFace face,
    required List<SlugShapedGlyph> glyphs,
    required int componentCount,
    required double advance,
    required double fontSize,
    required bool isRtl,
    required SlugTextDirection direction,
  }) {
    if (componentCount <= 1) {
      return isRtl ? [advance, 0.0] : [0.0, advance];
    }

    // Query GDEF ligature carets when the cluster collapsed to a single glyph
    // and the font exposes HarfBuzz GDEF caret positions.
    if (glyphs.length == 1 && face is SlugLigatureCaretFace) {
      final rawCarets = face.ligatureCarets(
        glyphs.first.glyphId,
        direction: direction,
      );
      if (rawCarets.length == componentCount - 1) {
        final scaled = [for (final c in rawCarets) c * fontSize];
        if (_areValidInternalCarets(scaled, advance, isRtl: isRtl)) {
          return isRtl
              ? [advance, ...scaled, 0.0]
              : [0.0, ...scaled, advance];
        }
      }
    }

    // Clean uniform advance division fallback across ligature components.
    return List<double>.generate(componentCount + 1, (k) {
      final t = k / componentCount;
      return isRtl ? advance * (1.0 - t) : advance * t;
    }, growable: false);
  }

  static bool _areValidInternalCarets(
    List<double> carets,
    double advance, {
    required bool isRtl,
  }) {
    if (advance <= 0.0) {
      return false;
    }
    var prev = isRtl ? advance : 0.0;
    for (final c in carets) {
      if (!c.isFinite || c <= 0.0 || c >= advance) {
        return false;
      }
      if (isRtl ? c >= prev : c <= prev) {
        return false;
      }
      prev = c;
    }
    return true;
  }

  static bool _isWhitespaceSlice(String s) {
    if (s.isEmpty) return false;
    for (var i = 0; i < s.length; i++) {
      final u = s.codeUnitAt(i);
      if (u != 0x20 && u != 0x09) {
        return false;
      }
    }
    return true;
  }

  static List<List<_PendingCluster>> _wrapClusters(
    List<_PendingCluster> clusters, {
    required double maxWidth,
    required double letterSpacing,
    double firstLineIndent = 0.0,
  }) {
    final lines = <List<_PendingCluster>>[];
    var current = <_PendingCluster>[];
    var currentWidth = 0.0;
    var lastBreakIdx = -1;

    for (final c in clusters) {
      final lineLimit = lines.isEmpty
          ? math.max(0.0, maxWidth - firstLineIndent)
          : maxWidth;
      final added = (current.isEmpty ? 0.0 : letterSpacing) + c.advance;
      if (current.isNotEmpty &&
          !c.isWhitespace &&
          currentWidth + added > lineLimit) {
        if (lastBreakIdx >= 0) {
          lines.add(current.sublist(0, lastBreakIdx + 1));
          final carry = current.sublist(lastBreakIdx + 1);
          current = [...carry, c];
        } else {
          lines.add(current);
          current = [c];
        }
        currentWidth = 0.0;
        lastBreakIdx = -1;
        for (var k = 0; k < current.length; k++) {
          if (k > 0) currentWidth += letterSpacing;
          currentWidth += current[k].advance;
          if (current[k].isWhitespace) {
            lastBreakIdx = k;
          }
        }
      } else {
        current.add(c);
        currentWidth += added;
        if (c.isWhitespace) {
          lastBreakIdx = current.length - 1;
        }
      }
    }

    if (current.isNotEmpty) {
      lines.add(current);
    }
    return lines;
  }
}
