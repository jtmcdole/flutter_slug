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

  /// Total horizontal advance width of this line.
  final double width;

  /// Inclusive index into [SlugParagraphLayout.clusters].
  final int clusterStart;

  /// Exclusive index into [SlugParagraphLayout.clusters].
  final int clusterEnd;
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

/// Pure-Dart multi-run, ligature-aware text layout implementing [SlugTextLayout]
/// with zero Flutter SDK dependency.
///
/// Supports grapheme-safe [SlugFontChain] fallback itemization, `GDEF` ligature
/// caret queries (with uniform advance fallback when absent), line wrapping,
/// sub-ligature caret stepping, and fractional selection boxes.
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
  }) : _details = details;

  /// Shapes and lays out [text] across [fontChain] at [fontSize].
  ///
  /// When [maxWidth] is provided and positive, lines wrap at whitespace
  /// boundaries (falling back to cluster boundaries for overlong words).
  factory SlugParagraphLayout.layout({
    required String text,
    required SlugFontChain fontChain,
    double fontSize = 1.0,
    double? maxWidth,
    SlugShapingOptions options = const SlugShapingOptions(),
    double? lineHeight,
    double letterSpacing = 0.0,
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

    final metrics = fontChain.primary.metrics;
    final lineAdvance = (lineHeight ?? metrics.lineHeight) * fontSize;
    final ascenderPx = metrics.ascender * fontSize;

    final allRuns = <SlugTextRun>[];
    final allLines = <SlugTextLine>[];
    final allGlyphs = <SlugPositionedGlyph>[];
    final allClusters = <SlugTextCluster>[];
    final allDetails = <_ClusterDetail>[];

    if (text.isEmpty) {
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
            width: 0.0,
            clusterStart: 0,
            clusterEnd: 0,
          ),
        ],
        glyphs: const [],
        clusters: const [],
        details: const [],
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

    var maxLineWidth = 0.0;

    void emitVisualLine(
      List<_PendingCluster> lineClusters, {
      required int utf16Start,
      required int utf16End,
    }) {
      final lineIndex = allLines.length;
      final topY = lineIndex * lineAdvance;
      final bottomY = topY + lineAdvance;
      final baselineY = topY + ascenderPx;
      final clusterStartIdx = allClusters.length;

      var penX = 0.0;
      for (var cIdx = 0; cIdx < lineClusters.length; cIdx++) {
        final pending = lineClusters[cIdx];
        final isLastOnLine = cIdx == lineClusters.length - 1;
        final tracking = isLastOnLine ? 0.0 : letterSpacing;
        final minX = penX;
        final maxX = penX + pending.advance;
        final glyphStart = allGlyphs.length;
        final clusterGlobalIndex = allClusters.length;

        var glyphPenX = penX;
        for (final g in pending.shapedGlyphs) {
          final xAdv = g.xAdvance * fontSize;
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
            ),
          );
          glyphPenX += xAdv;
        }

        final componentCount = pending.componentOffsets.length - 1;
        final cluster = SlugTextCluster(
          utf16Start: pending.utf16Start,
          utf16End: pending.utf16End,
          glyphStart: glyphStart,
          glyphCount: pending.shapedGlyphs.length,
          minX: minX,
          maxX: maxX,
          minY: topY,
          maxY: bottomY,
          ligatureComponentCount: componentCount,
          isRtl: pending.isRtl,
        );

        final caretXs = [for (final rel in pending.relativeCarets) minX + rel];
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

      if (penX > maxLineWidth) {
        maxLineWidth = penX;
      }
      allLines.add(
        SlugTextLine(
          lineIndex: lineIndex,
          utf16Start: utf16Start,
          utf16End: utf16End,
          topY: topY,
          bottomY: bottomY,
          baselineY: baselineY,
          width: penX,
          clusterStart: clusterStartIdx,
          clusterEnd: allClusters.length,
        ),
      );
    }

    for (final hard in hardLines) {
      final slice = text.substring(hard.start, hard.end);
      if (slice.isEmpty) {
        emitVisualLine(
          const [],
          utf16Start: hard.start,
          utf16End: hard.end,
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
        emitVisualLine(pending, utf16Start: hard.start, utf16End: hard.end);
      } else {
        final wrapped = _wrapClusters(
          pending,
          maxWidth: maxWidth,
          letterSpacing: letterSpacing,
        );
        for (final visualClusters in wrapped) {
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
          emitVisualLine(
            visualClusters,
            utf16Start: lineUtf16Start,
            utf16End: lineUtf16End,
          );
        }
      }
    }

    return SlugParagraphLayout._(
      text: text,
      fontSize: fontSize,
      lineAdvance: lineAdvance,
      width: maxLineWidth,
      height: allLines.length * lineAdvance,
      runs: List<SlugTextRun>.unmodifiable(allRuns),
      lines: List<SlugTextLine>.unmodifiable(allLines),
      glyphs: List<SlugPositionedGlyph>.unmodifiable(allGlyphs),
      clusters: List<SlugTextCluster>.unmodifiable(allClusters),
      details: List<_ClusterDetail>.unmodifiable(allDetails),
    );
  }

  /// Source text laid out by this instance.
  final String text;

  /// Font size in layout units.
  final double fontSize;

  /// Vertical line advance per visual line in layout units.
  final double lineAdvance;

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
          x: 0.0,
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
          x: clamped == line.utf16Start ? 0.0 : line.width,
          topY: line.topY,
          bottomY: line.bottomY,
        );
      }
    }

    final lastLine = lines.last;
    return SlugCaretPosition(
      utf16Offset: clamped,
      affinity: affinity,
      x: lastLine.width,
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
    for (final line in lines) {
      if (localY >= line.topY && localY < line.bottomY) {
        return line;
      }
    }
    return lines.last;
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

      final clusterText = fullText.substring(utf16Start, utf16End);
      final graphemeSpans = segmentGraphemeClusters(clusterText);
      final componentOffsets = <int>[
        if (graphemeSpans.isEmpty)
          utf16Start
        else
          for (final sp in graphemeSpans) utf16Start + sp.utf16Start,
        utf16End,
      ];
      final componentCount = math.max(1, componentOffsets.length - 1);

      final relativeCarets = _computeRelativeCarets(
        face: face,
        glyphs: group.glyphs,
        componentCount: componentCount,
        advance: advance,
        fontSize: fontSize,
        isRtl: isRtl,
        direction: direction,
      );

      result.add(
        _PendingCluster(
          face: face,
          utf16Start: utf16Start,
          utf16End: utf16End,
          isRtl: isRtl,
          isWhitespace: _isWhitespaceSlice(clusterText),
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
  }) {
    final lines = <List<_PendingCluster>>[];
    var current = <_PendingCluster>[];
    var currentWidth = 0.0;
    var lastBreakIdx = -1;

    for (final c in clusters) {
      final added = (current.isEmpty ? 0.0 : letterSpacing) + c.advance;
      if (current.isNotEmpty &&
          !c.isWhitespace &&
          currentWidth + added > maxWidth) {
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
