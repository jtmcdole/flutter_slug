/// Pure-Dart extended grapheme cluster (UAX #29) segmentation utilities.
///
/// Keeps surrogate pairs, CRLF pairs, combining marks, Variation Selectors
/// (`U+FE0E`/`U+FE0F`), emoji skin-tone modifiers (`U+1F3FB..U+1F3FF`),
/// Regional Indicator flag pairs, tag sequences, Hangul Jamo, and `ZWJ`
/// (`U+200D`) emoji sequences intact inside single grapheme clusters.
library;

/// Decodes the Unicode scalar value at UTF-16 index [index] in [text],
/// returning `(codePoint, utf16UnitCount)`.
({int codePoint, int unitCount}) decodeRuneAt(String text, int index) {
  final first = text.codeUnitAt(index);
  if (first >= 0xD800 && first <= 0xDBFF && index + 1 < text.length) {
    final second = text.codeUnitAt(index + 1);
    if (second >= 0xDC00 && second <= 0xDFFF) {
      final cp = 0x10000 + (((first - 0xD800) << 10) | (second - 0xDC00));
      return (codePoint: cp, unitCount: 2);
    }
  }
  return (codePoint: first, unitCount: 1);
}

/// Decodes all Unicode scalar values in `text.substring(start, end)`.
List<int> decodeRunesInRange(String text, [int start = 0, int? end]) {
  final limit = end ?? text.length;
  final runes = <int>[];
  var i = start;
  while (i < limit) {
    final (:codePoint, :unitCount) = decodeRuneAt(text, i);
    runes.add(codePoint);
    i += unitCount;
  }
  return runes;
}

/// Segments [text] into half-open UTF-16 `[utf16Start, utf16End)` extended
/// grapheme cluster spans.
List<({int utf16Start, int utf16End})> segmentGraphemeClusters(String text) {
  if (text.isEmpty) {
    return const [];
  }

  final spans = <({int utf16Start, int utf16End})>[];
  final len = text.length;
  var clusterStart = 0;
  var i = 0;

  var prev = decodeRuneAt(text, 0);
  var prevProp = _classify(prev.codePoint);
  var riOddCount = prevProp == _GraphemeProp.regionalIndicator ? 1 : 0;
  var inExtendedPictographic = prevProp == _GraphemeProp.extendedPictographic;
  i += prev.unitCount;

  while (i < len) {
    final curr = decodeRuneAt(text, i);
    final currProp = _classify(curr.codePoint);

    final shouldJoin = _shouldJoin(
      prevProp: prevProp,
      currProp: currProp,
      riOddCount: riOddCount,
      inExtendedPictographic: inExtendedPictographic,
    );

    if (!shouldJoin) {
      spans.add((utf16Start: clusterStart, utf16End: i));
      clusterStart = i;
      riOddCount = currProp == _GraphemeProp.regionalIndicator ? 1 : 0;
      inExtendedPictographic =
          currProp == _GraphemeProp.extendedPictographic;
    } else {
      if (currProp == _GraphemeProp.regionalIndicator) {
        riOddCount++;
      } else {
        riOddCount = 0;
      }
      if (currProp == _GraphemeProp.extendedPictographic) {
        inExtendedPictographic = true;
      } else if (currProp != _GraphemeProp.extend &&
          currProp != _GraphemeProp.zwj) {
        inExtendedPictographic = false;
      }
    }

    prev = curr;
    prevProp = currProp;
    i += curr.unitCount;
  }

  spans.add((utf16Start: clusterStart, utf16End: len));
  return spans;
}

enum _GraphemeProp {
  other,
  cr,
  lf,
  control,
  extend,
  zwj,
  regionalIndicator,
  spacingMark,
  hangulL,
  hangulV,
  hangulT,
  hangulLV,
  hangulLVT,
  extendedPictographic,
}

bool _shouldJoin({
  required _GraphemeProp prevProp,
  required _GraphemeProp currProp,
  required int riOddCount,
  required bool inExtendedPictographic,
}) {
  // GB3: CR x LF
  if (prevProp == _GraphemeProp.cr && currProp == _GraphemeProp.lf) {
    return true;
  }
  // GB4 / GB5: break around Control / CR / LF.
  if (prevProp == _GraphemeProp.cr ||
      prevProp == _GraphemeProp.lf ||
      prevProp == _GraphemeProp.control ||
      currProp == _GraphemeProp.cr ||
      currProp == _GraphemeProp.lf ||
      currProp == _GraphemeProp.control) {
    return false;
  }
  // GB6, GB7, GB8: Hangul syllable sequences.
  if (prevProp == _GraphemeProp.hangulL &&
      (currProp == _GraphemeProp.hangulL ||
          currProp == _GraphemeProp.hangulV ||
          currProp == _GraphemeProp.hangulLV ||
          currProp == _GraphemeProp.hangulLVT)) {
    return true;
  }
  if ((prevProp == _GraphemeProp.hangulLV ||
          prevProp == _GraphemeProp.hangulV) &&
      (currProp == _GraphemeProp.hangulV ||
          currProp == _GraphemeProp.hangulT)) {
    return true;
  }
  if ((prevProp == _GraphemeProp.hangulLVT ||
          prevProp == _GraphemeProp.hangulT) &&
      currProp == _GraphemeProp.hangulT) {
    return true;
  }
  // GB9: x (Extend | ZWJ)
  if (currProp == _GraphemeProp.extend || currProp == _GraphemeProp.zwj) {
    return true;
  }
  // GB9a: x SpacingMark
  if (currProp == _GraphemeProp.spacingMark) {
    return true;
  }
  // GB11: Extended_Pictographic Extend* ZWJ x Extended_Pictographic
  if (inExtendedPictographic &&
      prevProp == _GraphemeProp.zwj &&
      currProp == _GraphemeProp.extendedPictographic) {
    return true;
  }
  // GB12 / GB13: pair Regional Indicators two at a time.
  if (prevProp == _GraphemeProp.regionalIndicator &&
      currProp == _GraphemeProp.regionalIndicator &&
      riOddCount.isOdd) {
    return true;
  }
  return false;
}

/// Whether [cp] is an emoji Variation Selector (`U+FE0E` or `U+FE0F`) or
/// general Unicode Variation Selector.
bool isVariationSelector(int cp) =>
    (cp >= 0xFE00 && cp <= 0xFE0F) || (cp >= 0xE0100 && cp <= 0xE01EF);

/// Whether [cp] is a Fitzpatrick emoji skin-tone modifier (`U+1F3FB..U+1F3FF`).
bool isEmojiSkinToneModifier(int cp) => cp >= 0x1F3FB && cp <= 0x1F3FF;

/// Whether [cp] is a Regional Indicator (`U+1F1E6..U+1F1FF`).
bool isRegionalIndicator(int cp) => cp >= 0x1F1E6 && cp <= 0x1F1FF;

_GraphemeProp _classify(int cp) {
  if (cp == 0x000D) return _GraphemeProp.cr;
  if (cp == 0x000A) return _GraphemeProp.lf;
  if (cp == 0x200D) return _GraphemeProp.zwj;

  // Control characters (C0/C1 + line/paragraph separators).
  if (cp <= 0x001F ||
      (cp >= 0x007F && cp <= 0x009F) ||
      cp == 0x2028 ||
      cp == 0x2029) {
    return _GraphemeProp.control;
  }

  // Regional Indicators (flags).
  if (isRegionalIndicator(cp)) {
    return _GraphemeProp.regionalIndicator;
  }

  // Emoji skin-tone modifiers, Variation Selectors, Tag characters, keycap.
  if (isEmojiSkinToneModifier(cp) ||
      isVariationSelector(cp) ||
      cp == 0x20E3 ||
      (cp >= 0xE0020 && cp <= 0xE007F)) {
    return _GraphemeProp.extend;
  }

  // Common combining diacritical & non-spacing marks (Extend).
  if ((cp >= 0x0300 && cp <= 0x036F) ||
      (cp >= 0x0483 && cp <= 0x0489) ||
      (cp >= 0x0591 && cp <= 0x05BD) ||
      cp == 0x05BF ||
      cp == 0x05C1 ||
      cp == 0x05C2 ||
      cp == 0x05C4 ||
      cp == 0x05C5 ||
      cp == 0x05C7 ||
      (cp >= 0x0610 && cp <= 0x061A) ||
      (cp >= 0x064B && cp <= 0x065F) ||
      cp == 0x0670 ||
      (cp >= 0x06D6 && cp <= 0x06DC) ||
      (cp >= 0x06DF && cp <= 0x06E4) ||
      (cp >= 0x06E7 && cp <= 0x06E8) ||
      (cp >= 0x06EA && cp <= 0x06ED) ||
      (cp >= 0x0900 && cp <= 0x0902) ||
      cp == 0x093C ||
      (cp >= 0x0941 && cp <= 0x0948) ||
      cp == 0x094D ||
      (cp >= 0x0951 && cp <= 0x0957) ||
      (cp >= 0x1AB0 && cp <= 0x1AFF) ||
      (cp >= 0x1DC0 && cp <= 0x1DFF) ||
      (cp >= 0x20D0 && cp <= 0x20FF) ||
      (cp >= 0xFE20 && cp <= 0xFE2F) ||
      cp == 0x200C) {
    return _GraphemeProp.extend;
  }

  // Hangul Jamo & precomposed syllables.
  if ((cp >= 0x1100 && cp <= 0x115F) || (cp >= 0xA960 && cp <= 0xA97C)) {
    return _GraphemeProp.hangulL;
  }
  if ((cp >= 0x1160 && cp <= 0x11A7) || (cp >= 0xD7B0 && cp <= 0xD7C6)) {
    return _GraphemeProp.hangulV;
  }
  if ((cp >= 0x11A8 && cp <= 0x11FF) || (cp >= 0xD7CB && cp <= 0xD7FB)) {
    return _GraphemeProp.hangulT;
  }
  if (cp >= 0xAC00 && cp <= 0xD7A3) {
    return ((cp - 0xAC00) % 28 == 0)
        ? _GraphemeProp.hangulLV
        : _GraphemeProp.hangulLVT;
  }

  // Extended_Pictographic ranges covering emoji blocks and dingbats/symbols
  // used in ZWJ sequences (heart, sparks, spades, people, animals, flags, etc.).
  if (cp == 0x00A9 ||
      cp == 0x00AE ||
      cp == 0x203C ||
      cp == 0x2049 ||
      cp == 0x2122 ||
      cp == 0x2139 ||
      (cp >= 0x2194 && cp <= 0x2199) ||
      (cp >= 0x21A9 && cp <= 0x21AA) ||
      (cp >= 0x231A && cp <= 0x231B) ||
      cp == 0x2328 ||
      cp == 0x23CF ||
      (cp >= 0x23E9 && cp <= 0x23F3) ||
      (cp >= 0x23F8 && cp <= 0x23FA) ||
      cp == 0x24C2 ||
      (cp >= 0x25AA && cp <= 0x25AB) ||
      cp == 0x25B6 ||
      cp == 0x25C0 ||
      (cp >= 0x25FB && cp <= 0x25FE) ||
      (cp >= 0x2600 && cp <= 0x27BF) ||
      (cp >= 0x2934 && cp <= 0x2935) ||
      (cp >= 0x2B05 && cp <= 0x2B07) ||
      (cp >= 0x2B1B && cp <= 0x2B1C) ||
      cp == 0x2B50 ||
      cp == 0x2B55 ||
      cp == 0x3030 ||
      cp == 0x303D ||
      cp == 0x3297 ||
      cp == 0x3299 ||
      (cp >= 0x1F000 && cp <= 0x1FAFF)) {
    return _GraphemeProp.extendedPictographic;
  }

  return _GraphemeProp.other;
}
