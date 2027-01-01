/// Canonical open-licensed TrueType font fixtures and verbatim license texts
/// shared across `slug_font`, `flutter_slug`, and `apps/gallery_bench`.
///
/// This internal workspace package has zero dependency on Flutter or `dart:ui`
/// so pure-Dart packages like `slug_font` can depend on it in
/// `dev_dependencies`.
library;

/// Canonical test and showcase TrueType font filenames and asset paths.
abstract final class SlugTestFonts {
  /// Package asset prefix under `lib/fonts/` for Flutter's `rootBundle`.
  static const String assetPrefix = 'packages/slug_test_fonts/fonts/';

  /// Package URI prefix for Dart VM `Isolate.resolvePackageUri`.
  static const String packageUriPrefix = 'package:slug_test_fonts/fonts/';

  /// EB Garamond variable serif (`fvar`, `gvar`, `GSUB`, `GPOS`).
  static const String ebGaramond = 'EBGaramond.ttf';

  /// Fira Code variable monospace (`wght` axis, coding ligatures, stylistic sets).
  static const String firaCode = 'FiraCode-VariableFont_wght.ttf';

  /// Twemoji Mozilla v0.7.0 subset (`COLRv0` + `CPAL` flat vector layers).
  static const String twemojiColrV0 = 'TwemojiMozilla-COLRv0-subset.ttf';

  /// Google Noto Color Emoji v2.047 subset (`COLRv1` + `CPAL` gradients).
  static const String notoColrV1 = 'NotoColorEmoji-COLRv1-subset.ttf';

  /// Google Noto Color Emoji v2.047 subset (`CBDT`/`CBLC` embedded PNG strikes).
  static const String notoCbdt = 'NotoColorEmoji-CBDT-subset.ttf';

  /// All five canonical font filenames bundled under `lib/fonts/`.
  static const List<String> allFileNames = [
    ebGaramond,
    firaCode,
    twemojiColrV0,
    notoColrV1,
    notoCbdt,
  ];

  /// Returns the Flutter `rootBundle` asset key for [fileName].
  static String assetPath(String fileName) => '$assetPrefix$fileName';

  /// Returns the `package:slug_test_fonts/fonts/<fileName>` URI for [fileName].
  static Uri packageUri(String fileName) =>
      Uri.parse('$packageUriPrefix$fileName');
}

/// Verbatim third-party license text filenames and asset paths.
abstract final class SlugTestLicenses {
  /// Package asset prefix under `lib/licenses/` for Flutter's `rootBundle`.
  static const String assetPrefix = 'packages/slug_test_fonts/licenses/';

  /// Package URI prefix for Dart VM `Isolate.resolvePackageUri`.
  static const String packageUriPrefix = 'package:slug_test_fonts/licenses/';

  /// SIL Open Font License 1.1 with copyright notices for EB Garamond,
  /// Fira Code, and Google Noto Color Emoji.
  static const String ofl11 = 'OFL-1.1.txt';

  /// Apache License 2.0 with attribution notices for Twemoji Mozilla.
  static const String apache20 = 'Apache-2.0.txt';

  /// Creative Commons Attribution 4.0 International Public License with
  /// attribution notices for Twemoji artwork.
  static const String ccBy40 = 'CC-BY-4.0.txt';

  /// MIT / Old MIT license notices for HarfBuzz (`harfbuzz.wasm`) and
  /// `harfbuzzjs`.
  static const String mitHarfBuzz = 'MIT-HarfBuzz.txt';

  /// All four verbatim license text filenames bundled under `lib/licenses/`.
  static const List<String> allFileNames = [
    ofl11,
    apache20,
    ccBy40,
    mitHarfBuzz,
  ];

  /// Returns the Flutter `rootBundle` asset key for [fileName].
  static String assetPath(String fileName) => '$assetPrefix$fileName';

  /// Returns the `package:slug_test_fonts/licenses/<fileName>` URI for [fileName].
  static Uri packageUri(String fileName) =>
      Uri.parse('$packageUriPrefix$fileName');
}
