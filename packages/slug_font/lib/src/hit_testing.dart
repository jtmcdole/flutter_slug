import 'package:meta/meta.dart';

import 'shaping_types.dart';
import 'slug_font_chain.dart';
import 'slug_text_layout.dart';

/// Caret affinity at line-wrap or bidi run boundaries.
enum SlugTextAffinity {
  /// Associates the caret with the preceding (upstream) character or line.
  upstream,

  /// Associates the caret with the following (downstream) character or line.
  downstream,
}

/// Horizontal line alignment for laid-out paragraphs.
enum SlugTextAlign {
  /// Aligns lines to the reading start edge (left for LTR, right for RTL).
  start,

  /// Centers lines horizontally within the available width.
  center,

  /// Aligns lines to the reading end edge (right for LTR, left for RTL).
  end,

  /// Distributes remaining horizontal width across inter-word whitespace
  /// clusters on wrapped lines while keeping the final line of each hard
  /// paragraph (and single-word lines) aligned to [start].
  justify,
}

/// A shaped grapheme or ligature cluster mapped to layout bounds.
///
/// Tracks [ligatureComponentCount] so multi-codepoint ligatures (such as `fi`,
/// `ffi`, or `!==`) subdivide proportionally for caret placement and partial
/// text selection without breaking HarfBuzz shaping.
@immutable
final class SlugTextCluster {
  /// Creates a shaped layout cluster span.
  const SlugTextCluster({
    required this.utf16Start,
    required this.utf16End,
    required this.glyphStart,
    required this.glyphCount,
    required this.minX,
    required this.maxX,
    required this.minY,
    required this.maxY,
    this.ligatureComponentCount = 1,
    this.isRtl = false,
  }) : assert(utf16Start >= 0, 'utf16Start must be non-negative.'),
       assert(utf16End >= utf16Start, 'utf16End must be >= utf16Start.'),
       assert(glyphStart >= 0, 'glyphStart must be non-negative.'),
       assert(glyphCount >= 0, 'glyphCount must be non-negative.'),
       assert(
         ligatureComponentCount >= 1,
         'ligatureComponentCount must be at least 1.',
       );

  /// Inclusive start index in the source Dart UTF-16 `String`.
  final int utf16Start;

  /// Exclusive end index in the source Dart UTF-16 `String`.
  final int utf16End;

  /// Starting index into the shaped glyph buffer for this cluster.
  final int glyphStart;

  /// Number of shaped glyphs belonging to this cluster.
  final int glyphCount;

  /// Logical bounding box left coordinate.
  final double minX;

  /// Logical bounding box right coordinate.
  final double maxX;

  /// Logical bounding box top coordinate.
  final double minY;

  /// Logical bounding box bottom coordinate.
  final double maxY;

  /// Number of logical caret-addressable components inside this cluster
  /// (`1` for normal graphemes, `>= 2` for ligatures such as `fi` or `ffi`).
  final int ligatureComponentCount;

  /// Whether this cluster belongs to a right-to-left bidi run.
  final bool isRtl;

  /// Logical horizontal width (`maxX - minX`).
  double get width => maxX - minX;

  /// Logical vertical height (`maxY - minY`).
  double get height => maxY - minY;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugTextCluster &&
            other.utf16Start == utf16Start &&
            other.utf16End == utf16End &&
            other.glyphStart == glyphStart &&
            other.glyphCount == glyphCount &&
            other.minX == minX &&
            other.maxX == maxX &&
            other.minY == minY &&
            other.maxY == maxY &&
            other.ligatureComponentCount == ligatureComponentCount &&
            other.isRtl == isRtl);
  }

  @override
  int get hashCode => Object.hash(
    utf16Start,
    utf16End,
    glyphStart,
    glyphCount,
    minX,
    maxX,
    minY,
    maxY,
    ligatureComponentCount,
    isRtl,
  );
}

/// Resolved caret coordinate and UTF-16 string offset inside laid-out text.
@immutable
final class SlugCaretPosition {
  /// Creates a caret position record.
  const SlugCaretPosition({
    required this.utf16Offset,
    required this.x,
    required this.topY,
    required this.bottomY,
    this.affinity = .downstream,
  }) : assert(utf16Offset >= 0, 'utf16Offset must be non-negative.');

  /// Caret index in the source Dart UTF-16 `String`.
  final int utf16Offset;

  /// Upstream/downstream disambiguation at wrap or bidi boundaries.
  final SlugTextAffinity affinity;

  /// Horizontal caret X coordinate in layout space.
  final double x;

  /// Top Y coordinate of the caret vertical bar.
  final double topY;

  /// Bottom Y coordinate of the caret vertical bar.
  final double bottomY;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugCaretPosition &&
            other.utf16Offset == utf16Offset &&
            other.affinity == affinity &&
            other.x == x &&
            other.topY == topY &&
            other.bottomY == bottomY);
  }

  @override
  int get hashCode => Object.hash(utf16Offset, affinity, x, topY, bottomY);
}

/// Result of ligature-aware pointer hit-testing against laid-out Slug text.
@immutable
final class SlugHitTestResult {
  /// Creates a hit-test result.
  const SlugHitTestResult({
    required this.caret,
    required this.clusterIndex,
    required this.ligatureComponentIndex,
    required this.isInsideGlyphBounds,
  }) : assert(clusterIndex >= 0, 'clusterIndex must be non-negative.'),
       assert(
         ligatureComponentIndex >= 0,
         'ligatureComponentIndex must be non-negative.',
       );

  /// Nearest valid caret position (including inside multi-part ligatures).
  final SlugCaretPosition caret;

  /// Index of the matched [SlugTextCluster].
  final int clusterIndex;

  /// Zero-based component index inside a ligature cluster (`0` if non-ligature).
  final int ligatureComponentIndex;

  /// Whether the tested point landed strictly within the cluster bounds.
  final bool isInsideGlyphBounds;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SlugHitTestResult &&
            other.caret == caret &&
            other.clusterIndex == clusterIndex &&
            other.ligatureComponentIndex == ligatureComponentIndex &&
            other.isInsideGlyphBounds == isInsideGlyphBounds);
  }

  @override
  int get hashCode => Object.hash(
    caret,
    clusterIndex,
    ligatureComponentIndex,
    isInsideGlyphBounds,
  );
}

/// Pure-Dart laid-out text contract supporting ligature-aware caret placement
/// and selection geometry without Flutter's `TextPainter` or `Paragraph`.
abstract interface class SlugTextLayout {
  /// Shapes and lays out [text] across [fontChain] at [fontSize] into a
  /// concrete ligature-aware [SlugParagraphLayout].
  static SlugParagraphLayout layout({
    required String text,
    required SlugFontChain fontChain,
    double fontSize = 1.0,
    double? maxWidth,
    SlugShapingOptions options = const SlugShapingOptions(),
    double? lineHeight,
    double letterSpacing = 0.0,
    SlugTextAlign textAlign = .start,
    double firstLineIndent = 0.0,
  }) => SlugParagraphLayout.layout(
    text: text,
    fontChain: fontChain,
    fontSize: fontSize,
    maxWidth: maxWidth,
    options: options,
    lineHeight: lineHeight,
    letterSpacing: letterSpacing,
    textAlign: textAlign,
    firstLineIndent: firstLineIndent,
  );

  /// Ordered grapheme and ligature clusters produced by layout.
  List<SlugTextCluster> get clusters;

  /// Maps a local 2D layout coordinate to the nearest caret and ligature slot.
  SlugHitTestResult hitTest(double localX, double localY);

  /// Computes the caret geometry for a source UTF-16 [utf16Offset].
  SlugCaretPosition caretForOffset(
    int utf16Offset, {
    SlugTextAffinity affinity = .downstream,
  });

  /// Returns selection highlight boxes for `[startUtf16, endUtf16)`, slicing
  /// ligature clusters proportionally when a selection starts or ends inside
  /// a ligature.
  List<({double left, double top, double right, double bottom})>
  selectionBoxesForRange(int startUtf16, int endUtf16);
}
