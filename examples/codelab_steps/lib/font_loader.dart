import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:slug_font/slug_font.dart';

/// Fetches raw `.ttf` bytes from [uri] (injectable for offline tests).
typedef FontBytesLoader = Future<Uint8List> Function(Uri uri);

/// Open-licensed font URLs hosted on jsDelivr so DartPad needs zero local
/// `rootBundle` font assets.
abstract final class CodelabFontUrls {
  static const String _base =
      'https://cdn.jsdelivr.net/gh/jtmcdole/flutter_slug@main/'
      'packages/slug_test_fonts/lib/fonts';

  static final Uri ebGaramond = Uri.parse('$_base/EBGaramond.ttf');
  static final Uri firaCode = Uri.parse(
    '$_base/FiraCode-VariableFont_wght.ttf',
  );
  static final Uri notoColrV1 = Uri.parse(
    '$_base/NotoColorEmoji-COLRv1-subset.ttf',
  );
}

/// Loaded font faces and fallback chains shared across all four codelab steps.
final class CodelabFonts {
  const CodelabFonts({
    required this.serif,
    required this.code,
    required this.emoji,
    required this.serifChain,
    required this.codeChain,
  });

  final SlugFontFace serif;
  final SlugFontFace code;
  final SlugFontFace emoji;
  final SlugFontChain serifChain;
  final SlugFontChain codeChain;

  void dispose() {
    serif.dispose();
    code.dispose();
    emoji.dispose();
  }
}

/// Downloads `.ttf` bytes over HTTPS and loads them via `SlugFontFace`.
///
/// Inside DartPad's sandboxed iframe, `slug_font` automatically falls back to
/// its CORS-enabled jsDelivr `harfbuzz.wasm` runtime with zero manual setup.
Future<CodelabFonts> loadCodelabFonts({FontBytesLoader? fetchBytes}) async {
  final loader = fetchBytes ?? http.readBytes;
  final results = await Future.wait<Uint8List>([
    loader(CodelabFontUrls.ebGaramond),
    loader(CodelabFontUrls.firaCode),
    loader(CodelabFontUrls.notoColrV1),
  ]);

  final serif = await SlugFontFace.loadFromBytes(results[0]);
  final code = await SlugFontFace.loadFromBytes(results[1]);
  final emoji = await SlugFontFace.loadFromBytes(results[2]);

  return CodelabFonts(
    serif: serif,
    code: code,
    emoji: emoji,
    serifChain: SlugFontChain(primary: serif, fallbacks: [code, emoji]),
    codeChain: SlugFontChain(primary: code, fallbacks: [serif, emoji]),
  );
}
