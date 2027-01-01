import 'package:flutter/foundation.dart'
    show LicenseEntry, LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/services.dart' show rootBundle;
import 'package:slug_test_fonts/slug_test_fonts.dart';

bool _readerLicensesRegistered = false;

/// Registers full verbatim third-party font, HarfBuzz Wasm, Slug algorithm,
/// and public-domain novel attribution notices with Flutter's
/// [LicenseRegistry].
///
/// Safe to invoke multiple times; subsequent calls are no-ops.
void registerReaderLicenses() {
  if (_readerLicensesRegistered) {
    return;
  }
  _readerLicensesRegistered = true;
  LicenseRegistry.addLicense(_loadReaderLicenses);
}

Stream<LicenseEntry> _loadReaderLicenses() async* {
  final oflText = await rootBundle.loadString(
    SlugTestLicenses.assetPath(SlugTestLicenses.ofl11),
  );
  yield LicenseEntryWithLineBreaks(const [
    'EB Garamond',
    'Fira Code',
    'Noto Color Emoji',
  ], oflText);

  final harfbuzzText = await rootBundle.loadString(
    SlugTestLicenses.assetPath(SlugTestLicenses.mitHarfBuzz),
  );
  yield LicenseEntryWithLineBreaks(const [
    'HarfBuzz (harfbuzz.wasm)',
  ], harfbuzzText);

  yield const LicenseEntryWithLineBreaks(
    ['The Maltese Falcon (1930 US Public Domain)'],
    'Title: The Maltese Falcon\n'
    'Author: Dashiell Hammett\n'
    'Original Publication: 1930 by Alfred A. Knopf (New York)\n\n'
    'This work entered the United States public domain on January 1, 2026 '
    'and is free of copyright restrictions in the United States.',
  );

  yield const LicenseEntryWithLineBreaks(
    ['Slug GPU Vector Text Algorithm'],
    'GPU quadratic Bezier text rendering implements Eric Lengyel\'s Slug '
    'algorithm (U.S. Patent No. 10,373,352 dedicated to the public domain; '
    'reference shaders dual-licensed under MIT and Apache-2.0).',
  );
}
