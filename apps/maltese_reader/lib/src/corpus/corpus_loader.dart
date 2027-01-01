import 'package:flutter/services.dart' show rootBundle;

/// Semantic block kind parsed from a book HTML corpus.
enum BookBlockKind {
  /// Chapter number heading (`CHAPTER 1`, `THE END`).
  chapterNumber,

  /// Chapter title (`SPADE & ARCHER`).
  chapterTitle,

  /// Standard body paragraph with first-line indentation.
  paragraph,

  /// Opening body paragraph without first-line indentation.
  paragraphNoIndent,
}

/// A cleaned text block extracted from the novel HTML corpus.
final class BookBlock {
  /// Creates a semantic book block.
  const BookBlock({required this.kind, required this.text});

  /// Structural block kind.
  final BookBlockKind kind;

  /// Decoded Unicode text with collapsed whitespace.
  final String text;
}

/// Parsed book document ready for Slug pagination.
final class BookDocument {
  /// Creates a parsed book document.
  const BookDocument({
    required this.title,
    required this.author,
    required this.blocks,
    required this.sourceLabel,
  });

  /// Running header book title.
  final String title;

  /// Running header author name.
  final String author;

  /// Ordered chapters and body paragraphs.
  final List<BookBlock> blocks;

  /// Short corpus provenance label shown in the telemetry HUD.
  final String sourceLabel;

  /// Total Unicode code units across all text blocks.
  int get totalCharacters {
    var count = 0;
    for (final b in blocks) {
      count += b.text.length;
    }
    return count;
  }
}

/// Loads and parses Dashiell Hammett's *The Maltese Falcon* (1930, US Public
/// Domain) from the bundled offline HTML corpus asset.
abstract final class CorpusLoader {
  /// Asset path of the bundled public-domain HTML corpus.
  static const String bundledAssetPath = 'assets/corpus/maltese_falcon.html';

  /// Default provenance label for the bundled 1930 public-domain corpus.
  static const String defaultSourceLabel =
      'Dashiell Hammett (1930, US Public Domain)';

  static final RegExp _blockPattern = RegExp(
    r'<div\s+class="h1"[^>]*>([\s\S]*?)</div>|'
    r'<h2\b[^>]*>([\s\S]*?)</h2>|'
    r'<p\b([^>]*)>([\s\S]*?)</p>',
    caseSensitive: false,
  );

  static final RegExp _tagPattern = RegExp(r'<[^>]+>');
  static final RegExp _whitespacePattern = RegExp(r'\s+');
  static final RegExp _numericEntityPattern = RegExp(r'&#(\d+);');
  static final RegExp _hexEntityPattern = RegExp(r'&#x([0-9a-fA-F]+);');

  /// Loads and parses the bundled full novel (Chapters 1–20) from Flutter
  /// assets.
  static Future<BookDocument> loadBundledAsset() async {
    final html = await rootBundle.loadString(bundledAssetPath);
    return parseHtml(html, sourceLabel: defaultSourceLabel);
  }

  /// Parses the book HTML corpus into clean [BookBlock]s starting at Chapter 1
  /// through `THE END`.
  static BookDocument parseHtml(
    String html, {
    String sourceLabel = 'Parsed HTML',
  }) {
    var startIdx = html.indexOf('<div class="h1">');
    if (startIdx < 0) {
      startIdx = html.indexOf('<h2 class="nobreak">');
    }
    if (startIdx < 0) {
      startIdx = 0;
    }

    var endIdx = html.indexOf('</body>', startIdx);
    if (endIdx < 0 || endIdx <= startIdx) {
      endIdx = html.length;
    }

    final body = html.substring(startIdx, endIdx);
    final blocks = <BookBlock>[];

    for (final match in _blockPattern.allMatches(body)) {
      final chapNumRaw = match.group(1);
      final chapTitleRaw = match.group(2);
      final pAttrs = match.group(3);
      final pBodyRaw = match.group(4);

      if (chapNumRaw != null) {
        final cleaned = _cleanText(chapNumRaw);
        if (cleaned.isNotEmpty) {
          blocks.add(
            BookBlock(
              kind: .chapterNumber,
              text: 'CHAPTER $cleaned',
            ),
          );
        }
      } else if (chapTitleRaw != null) {
        final cleaned = _cleanText(chapTitleRaw);
        if (cleaned.isNotEmpty) {
          blocks.add(
            BookBlock(kind: .chapterTitle, text: cleaned),
          );
        }
      } else if (pBodyRaw != null) {
        final attrs = pAttrs ?? '';
        final cleaned = _cleanText(pBodyRaw);
        if (cleaned.isEmpty) continue;
        if (attrs.contains('class="line"')) {
          if (cleaned == 'THE END') {
            blocks.add(
              const BookBlock(kind: .chapterNumber, text: 'THE END'),
            );
          }
          continue;
        }
        final isNoIndent = attrs.contains('noindent');
        blocks.add(
          BookBlock(
            kind: isNoIndent ? .paragraphNoIndent : .paragraph,
            text: cleaned,
          ),
        );
      }
    }

    return BookDocument(
      title: 'THE MALTESE FALCON',
      author: 'DASHIELL HAMMETT',
      blocks: List<BookBlock>.unmodifiable(blocks),
      sourceLabel: sourceLabel,
    );
  }

  static String _cleanText(String raw) {
    final withoutTags = raw.replaceAll(_tagPattern, ' ');
    final decoded = decodeHtmlEntities(withoutTags);
    return decoded.replaceAll(_whitespacePattern, ' ').trim();
  }

  /// Decodes common named, decimal, and hex HTML entities into Unicode text.
  static String decodeHtmlEntities(String input) {
    if (!input.contains('&')) return input;
    var out = input
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&mdash;', '\u2014')
        .replaceAll('&ndash;', '\u2013')
        .replaceAll('&ldquo;', '\u201C')
        .replaceAll('&rdquo;', '\u201D')
        .replaceAll('&lsquo;', '\u2018')
        .replaceAll('&rsquo;', '\u2019')
        .replaceAll('&hellip;', '\u2026')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&');

    if (out.contains('&#')) {
      out = out.replaceAllMapped(_numericEntityPattern, (m) {
        final code = int.tryParse(m.group(1)!);
        return code != null ? String.fromCharCode(code) : m.group(0)!;
      });
      out = out.replaceAllMapped(_hexEntityPattern, (m) {
        final code = int.tryParse(m.group(1)!, radix: 16);
        return code != null ? String.fromCharCode(code) : m.group(0)!;
      });
    }
    return out;
  }
}
