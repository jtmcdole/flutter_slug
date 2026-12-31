import 'package:slug_font/slug_font.dart';
import 'package:test/test.dart';

void main() {
  group('SlugFontVariation', () {
    test('constructs standard OpenType variation axes with exact tags', () {
      const weight = SlugFontVariation.weight(650.0);
      const width = SlugFontVariation.width(110.0);
      const opsz = SlugFontVariation.opticalSize(14.0);
      const slant = SlugFontVariation.slant(-10.0);
      const italic = SlugFontVariation.italic(1.0);
      const grade = SlugFontVariation.grade(-25.0);

      expect(weight.tag, equals(OpenTypeTag.wght));
      expect(weight.value, equals(650.0));
      expect(width.tag, equals(OpenTypeTag.wdth));
      expect(opsz.tag, equals(OpenTypeTag.opsz));
      expect(slant.tag, equals(OpenTypeTag.slnt));
      expect(italic.tag, equals(OpenTypeTag.ital));
      expect(grade.tag, equals(OpenTypeTag.grad));
      expect(grade.value, equals(-25.0));
    });

    test('supports custom 4-character tags and rejects invalid inputs', () {
      final custom = SlugFontVariation.custom('CASL', 0.75);
      expect(custom.tag.toAscii(), equals('CASL'));
      expect(custom.value, equals(0.75));
      expect(custom, equals(SlugFontVariation.custom('CASL', 0.75)));
      expect(
        custom.hashCode,
        equals(SlugFontVariation.custom('CASL', 0.75).hashCode),
      );

      expect(() => SlugFontVariation.custom('BAD', 1.0), throwsArgumentError);
      expect(
        () => SlugFontVariation.custom('CASL', double.nan),
        throwsArgumentError,
      );
      expect(
        () => SlugFontVariation.custom('CASL', double.infinity),
        throwsArgumentError,
      );
    });

    test('enforces standard axis range assertions', () {
      expect(
        () => SlugFontVariation.weight(0.0),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => SlugFontVariation.weight(1001.0),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => SlugFontVariation.width(0.0),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => SlugFontVariation.opticalSize(-1.0),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => SlugFontVariation.slant(-91.0),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => SlugFontVariation.italic(1.5),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => SlugFontVariation.grade(double.nan),
        throwsA(isA<AssertionError>()),
      );
    });
  });
}
