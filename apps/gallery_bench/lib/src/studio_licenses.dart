import 'package:flutter/foundation.dart'
    show LicenseEntry, LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/services.dart' show rootBundle;
import 'package:slug_test_fonts/slug_test_fonts.dart';

bool _studioLicensesRegistered = false;

/// Registers full verbatim third-party font and WebAssembly runtime licenses
/// with Flutter's [LicenseRegistry].
///
/// Safe to invoke multiple times; subsequent calls are no-ops.
void registerStudioLicenses() {
  if (_studioLicensesRegistered) {
    return;
  }
  _studioLicensesRegistered = true;
  LicenseRegistry.addLicense(_loadBundledLicenses);
}

Stream<LicenseEntry> _loadBundledLicenses() async* {
  final oflText = await rootBundle.loadString(
    SlugTestLicenses.assetPath(SlugTestLicenses.ofl11),
  );
  yield LicenseEntryWithLineBreaks(
    const ['EB Garamond', 'Fira Code', 'Noto Color Emoji'],
    oflText,
  );

  final apacheText = await rootBundle.loadString(
    SlugTestLicenses.assetPath(SlugTestLicenses.apache20),
  );
  yield LicenseEntryWithLineBreaks(
    const ['Twemoji Mozilla'],
    apacheText,
  );

  final ccByText = await rootBundle.loadString(
    SlugTestLicenses.assetPath(SlugTestLicenses.ccBy40),
  );
  yield LicenseEntryWithLineBreaks(
    const ['Twemoji Mozilla'],
    ccByText,
  );

  final harfbuzzText = await rootBundle.loadString(
    SlugTestLicenses.assetPath(SlugTestLicenses.mitHarfBuzz),
  );
  yield LicenseEntryWithLineBreaks(
    const ['HarfBuzz (harfbuzz.wasm)'],
    harfbuzzText,
  );
}
