import 'dart:async';
import 'dart:math' as math;

import 'package:slug_font/slug_font.dart';

import '../corpus/corpus_loader.dart';

/// Page geometry and book typography configuration for *The Maltese Falcon*.
final class BookPageConfig {
  /// Creates a book typography configuration matching classic hardcover
  /// proportions (`540 x 740`).
  const BookPageConfig({
    this.pageWidth = 540.0,
    this.pageHeight = 740.0,
    this.marginLeft = 54.0,
    this.marginRight = 54.0,
    this.marginTop = 64.0,
    this.marginBottom = 60.0,
    this.bodyFontSize = 15.5,
    this.chapterTitleFontSize = 20.0,
    this.chapterNumberFontSize = 12.5,
    this.runningHeaderFontSize = 10.5,
    this.lineHeightMultiplier = 1.42,
    this.paragraphSpacingEm = 0.35,
    this.firstLineIndentEm = 1.65,
    this.justifyBody = true,
  });

  /// Logical page width.
  final double pageWidth;

  /// Logical page height.
  final double pageHeight;

  /// Left text margin.
  final double marginLeft;

  /// Right text margin.
  final double marginRight;

  /// Top text margin.
  final double marginTop;

  /// Bottom text margin.
  final double marginBottom;

  /// Body prose font size.
  final double bodyFontSize;

  /// Chapter title font size.
  final double chapterTitleFontSize;

  /// Chapter number heading font size.
  final double chapterNumberFontSize;

  /// Running header and page-number folio font size.
  final double runningHeaderFontSize;

  /// Body line-height multiplier.
  final double lineHeightMultiplier;

  /// Inter-paragraph vertical spacing in em units.
  final double paragraphSpacingEm;

  /// First-line paragraph indent in em units.
  final double firstLineIndentEm;

  /// Whether body prose uses [SlugTextAlign.justify].
  final bool justifyBody;

  /// Horizontal text measure inside margins.
  double get contentWidth => pageWidth - marginLeft - marginRight;

  /// Vertical bottom limit for body text baselines.
  double get contentBottom => pageHeight - marginBottom;
}

/// Chapter table-of-contents entry mapping a chapter to its starting page.
final class ChapterEntry {
  /// Creates a chapter navigation entry.
  const ChapterEntry({
    required this.chapterLabel,
    required this.title,
    required this.pageIndex,
  });

  /// Heading label (e.g. `CHAPTER 1`).
  final String chapterLabel;

  /// Chapter title (e.g. `SPADE & ARCHER`).
  final String title;

  /// Zero-based starting page index in [PaginatedNovel.pages].
  final int pageIndex;
}

/// One composed, GPU-ready page of the paginated novel.
final class NovelPage {
  /// Creates a paginated novel page.
  const NovelPage({
    required this.pageIndex,
    required this.layout,
    required this.characterCount,
    required this.lineCount,
    required this.chapterTitle,
  });

  /// Zero-based page index.
  final int pageIndex;

  /// Single composed [SlugParagraphLayout] holding running header, chapter
  /// headings, justified body paragraphs, and folio number.
  final SlugParagraphLayout layout;

  /// Body character count placed on this page.
  final int characterCount;

  /// Visual text lines on this page (excluding running header/footer chrome).
  final int lineCount;

  /// Active chapter title on this page.
  final String chapterTitle;
}

/// Result of paginating the full novel through [SlugTextLayout.layout].
final class PaginatedNovel {
  /// Creates a paginated novel container.
  const PaginatedNovel({
    required this.config,
    required this.pages,
    required this.chapters,
    required this.uniqueGlyphKeys,
    required this.totalCharacters,
    required this.totalGlyphs,
    required this.layoutDurationMs,
  });

  /// Page dimensions and typography settings.
  final BookPageConfig config;

  /// All paginated pages ready for GPU rendering via `flutter_slug`.
  final List<NovelPage> pages;

  /// Chapter jump table (`Chapters 1–20`).
  final List<ChapterEntry> chapters;

  /// Distinct `(faceId, glyphId)` keys appearing across the entire book.
  final Set<SlugGlyphKey> uniqueGlyphKeys;

  /// Total characters paginated across all pages.
  final int totalCharacters;

  /// Total positioned glyphs across all pages.
  final int totalGlyphs;

  /// Wall-clock full-book pagination time in milliseconds.
  final double layoutDurationMs;

  /// Mean layout duration per page in milliseconds.
  double get avgPerPageLayoutMs =>
      pages.isNotEmpty ? layoutDurationMs / pages.length : 0.0;
}

/// Full-book paginator built 100% on `slug_font`'s [SlugTextLayout.layout],
/// [SlugParagraphLayout.sliceLines], and [SlugParagraphLayout.compose].
abstract final class BookPaginator {
  /// Synchronously paginates [document] through [fontChain].
  static PaginatedNovel paginate(
    BookDocument document,
    SlugFontChain fontChain, {
    BookPageConfig config = const BookPageConfig(),
    int? maxPages,
  }) {
    final state = _PaginatorState(
      document: document,
      fontChain: fontChain,
      config: config,
      maxPages: maxPages,
    );
    for (final block in document.blocks) {
      if (state.reachedLimit) break;
      state.consumeBlock(block);
    }
    return state.finish();
  }

  /// Chunked async pagination that yields periodically so the UI loading
  /// indicator stays responsive on both Desktop and WebAssembly while laying
  /// out all ~253 pages.
  static Future<PaginatedNovel> paginateChunked(
    BookDocument document,
    SlugFontChain fontChain, {
    BookPageConfig config = const BookPageConfig(),
    int? maxPages,
    int blocksPerChunk = 180,
    void Function(double progress)? onProgress,
  }) async {
    final state = _PaginatorState(
      document: document,
      fontChain: fontChain,
      config: config,
      maxPages: maxPages,
    );
    final totalBlocks = document.blocks.length;
    for (var i = 0; i < totalBlocks; i++) {
      if (state.reachedLimit) break;
      state.consumeBlock(document.blocks[i]);
      if ((i + 1) % blocksPerChunk == 0) {
        onProgress?.call((i + 1) / totalBlocks);
        await Future<void>.delayed(Duration.zero);
      }
    }
    onProgress?.call(1.0);
    return state.finish();
  }
}

final class _PaginatorState {
  _PaginatorState({
    required this.document,
    required this.fontChain,
    required this.config,
    required this.maxPages,
  }) : _bodyLineHeight = config.bodyFontSize * config.lineHeightMultiplier,
       _ascender = fontChain.primary.metrics.ascender,
       _headerEven = SlugTextLayout.layout(
         text: document.title,
         fontChain: fontChain,
         fontSize: config.runningHeaderFontSize,
         maxWidth: config.contentWidth,
         textAlign: .center,
       ),
       _headerOdd = SlugTextLayout.layout(
         text: document.author,
         fontChain: fontChain,
         fontSize: config.runningHeaderFontSize,
         maxWidth: config.contentWidth,
         textAlign: .center,
       ),
       _cursorY = config.marginTop {
    _sw.start();
  }

  final BookDocument document;
  final SlugFontChain fontChain;
  final BookPageConfig config;
  final int? maxPages;

  final double _bodyLineHeight;
  final double _ascender;
  final SlugParagraphLayout _headerEven;
  final SlugParagraphLayout _headerOdd;
  final Stopwatch _sw = Stopwatch();

  final List<NovelPage> _pages = [];
  final List<ChapterEntry> _chapters = [];
  final Set<SlugGlyphKey> _uniqueKeys = {};

  List<SlugLayoutBlock> _currentBlocks = [];
  int _currentChars = 0;
  int _currentLines = 0;
  int _totalChars = 0;
  int _totalGlyphs = 0;
  double _cursorY;

  String? _pendingChapterLabel;
  int? _pendingChapterPageIdx;
  String _activeChapterTitle = 'CHAPTER 1';

  bool get reachedLimit => maxPages != null && _pages.length >= maxPages!;

  void _recordGlyphKeys(SlugParagraphLayout layout) {
    for (final g in layout.glyphs) {
      _uniqueKeys.add(g.key);
    }
  }

  void _flushPage() {
    if (_currentBlocks.isEmpty) return;
    final pageIdx = _pages.length;

    final headerLayout = pageIdx.isEven ? _headerEven : _headerOdd;
    final headerOffsetY =
        config.marginTop * 0.56 - _ascender * config.runningHeaderFontSize;

    final folioLayout = SlugTextLayout.layout(
      text: '${pageIdx + 1}',
      fontChain: fontChain,
      fontSize: config.runningHeaderFontSize,
      maxWidth: config.contentWidth,
      textAlign: .center,
    );
    final folioOffsetY =
        (config.pageHeight - config.marginBottom * 0.45) -
        _ascender * config.runningHeaderFontSize;

    final allBlocks = <SlugLayoutBlock>[
      SlugLayoutBlock(
        layout: headerLayout,
        offsetX: config.marginLeft,
        offsetY: headerOffsetY,
      ),
      ..._currentBlocks,
      SlugLayoutBlock(
        layout: folioLayout,
        offsetX: config.marginLeft,
        offsetY: folioOffsetY,
      ),
    ];

    final composed = SlugParagraphLayout.compose(
      allBlocks,
      width: config.pageWidth,
      height: config.pageHeight,
    );
    _recordGlyphKeys(headerLayout);
    _recordGlyphKeys(folioLayout);

    _pages.add(
      NovelPage(
        pageIndex: pageIdx,
        layout: composed,
        characterCount: _currentChars,
        lineCount: _currentLines,
        chapterTitle: _activeChapterTitle,
      ),
    );
    _totalChars += _currentChars;
    _totalGlyphs += composed.glyphs.length;

    _currentBlocks = [];
    _currentChars = 0;
    _currentLines = 0;
    _cursorY = config.marginTop;
  }

  void consumeBlock(BookBlock block) {
    if (reachedLimit) return;

    switch (block.kind) {
      case .chapterNumber:
        final usableH =
            config.pageHeight - config.marginTop - config.marginBottom;
        if (_currentLines > 0 && _cursorY > config.marginTop + usableH * 0.65) {
          _flushPage();
          if (reachedLimit) return;
        } else if (_currentLines > 0) {
          _cursorY += _bodyLineHeight * 1.4;
        } else {
          _cursorY += _bodyLineHeight * 0.7;
        }

        final numLayout = SlugTextLayout.layout(
          text: block.text,
          fontChain: fontChain,
          fontSize: config.chapterNumberFontSize,
          maxWidth: config.contentWidth,
          textAlign: .center,
        );
        _recordGlyphKeys(numLayout);
        _currentBlocks.add(
          SlugLayoutBlock(
            layout: numLayout,
            offsetX: config.marginLeft,
            offsetY: _cursorY,
          ),
        );
        _currentChars += block.text.length;
        _currentLines += numLayout.lines.length;
        _cursorY += config.chapterNumberFontSize * 1.75;

        if (block.text.startsWith('CHAPTER ')) {
          _pendingChapterLabel = block.text;
          _pendingChapterPageIdx = _pages.length;
          _activeChapterTitle = block.text;
        }

      case .chapterTitle:
        if (_cursorY > config.contentBottom - _bodyLineHeight * 2.5) {
          _flushPage();
          if (reachedLimit) return;
        }
        final titleLayout = SlugTextLayout.layout(
          text: block.text,
          fontChain: fontChain,
          fontSize: config.chapterTitleFontSize,
          maxWidth: config.contentWidth,
          textAlign: .center,
        );
        _recordGlyphKeys(titleLayout);
        _currentBlocks.add(
          SlugLayoutBlock(
            layout: titleLayout,
            offsetX: config.marginLeft,
            offsetY: _cursorY,
          ),
        );
        _currentChars += block.text.length;
        _currentLines += titleLayout.lines.length;
        _cursorY += config.chapterTitleFontSize * 1.85;

        final label = _pendingChapterLabel;
        if (label != null) {
          _chapters.add(
            ChapterEntry(
              chapterLabel: label,
              title: block.text,
              pageIndex: _pendingChapterPageIdx ?? _pages.length,
            ),
          );
          _activeChapterTitle = '$label · ${block.text}';
          _pendingChapterLabel = null;
          _pendingChapterPageIdx = null;
        }

      case .paragraph || .paragraphNoIndent:
        final firstIndent = block.kind == .paragraph
            ? config.firstLineIndentEm * config.bodyFontSize
            : 0.0;
        final paraLayout = SlugTextLayout.layout(
          text: block.text,
          fontChain: fontChain,
          fontSize: config.bodyFontSize,
          maxWidth: config.contentWidth,
          lineHeight: config.lineHeightMultiplier,
          textAlign: config.justifyBody ? .justify : .start,
          firstLineIndent: firstIndent,
        );
        if (paraLayout.lines.isEmpty) return;
        _recordGlyphKeys(paraLayout);

        var lineOffset = 0;
        final totalLines = paraLayout.lines.length;
        while (lineOffset < totalLines) {
          if (reachedLimit) return;
          final availableH = config.contentBottom - _cursorY;
          final maxFit = (availableH / _bodyLineHeight).floor();

          if (maxFit <= 0) {
            if (_currentBlocks.isNotEmpty) {
              _flushPage();
              if (reachedLimit) return;
              continue;
            }
          }

          final take = maxFit <= 0
              ? 1
              : math.min(maxFit, totalLines - lineOffset);
          final slice = (lineOffset == 0 && take == totalLines)
              ? paraLayout
              : paraLayout.sliceLines(lineOffset, lineOffset + take);

          _currentBlocks.add(
            SlugLayoutBlock(
              layout: slice,
              offsetX: config.marginLeft,
              offsetY: _cursorY,
            ),
          );
          _currentChars += slice.text.length;
          _currentLines += slice.lines.length;
          _cursorY += slice.lines.length * _bodyLineHeight;
          lineOffset += take;

          if (lineOffset < totalLines) {
            _flushPage();
          }
        }
        _cursorY += config.bodyFontSize * config.paragraphSpacingEm;
    }
  }

  PaginatedNovel finish() {
    if (!reachedLimit) {
      _flushPage();
    }
    _sw.stop();
    return PaginatedNovel(
      config: config,
      pages: List<NovelPage>.unmodifiable(_pages),
      chapters: List<ChapterEntry>.unmodifiable(_chapters),
      uniqueGlyphKeys: Set<SlugGlyphKey>.unmodifiable(_uniqueKeys),
      totalCharacters: _totalChars,
      totalGlyphs: _totalGlyphs,
      layoutDurationMs: _sw.elapsedMicroseconds / 1000.0,
    );
  }
}
