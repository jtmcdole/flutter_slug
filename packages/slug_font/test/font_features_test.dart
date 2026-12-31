import 'package:slug_font/slug_font.dart';
import 'package:test/test.dart';

void main() {
  group('SlugOpenTypeFeature', () {
    test('builds stylistic sets ss01..ss20 and rejects out-of-range sets', () {
      final ss1 = SlugOpenTypeFeature.stylisticSet(1);
      final ss20 = SlugOpenTypeFeature.stylisticSet(20, enabled: false);

      expect(ss1.tag.toAscii(), equals('ss01'));
      expect(ss1.value, equals(1));
      expect(ss1.start, equals(0));
      expect(ss1.end, equals(SlugOpenTypeFeature.globalEnd));

      expect(ss20.tag.toAscii(), equals('ss20'));
      expect(ss20.value, equals(0));

      expect(() => SlugOpenTypeFeature.stylisticSet(0), throwsRangeError);
      expect(() => SlugOpenTypeFeature.stylisticSet(21), throwsRangeError);
    });

    test(
      'builds character variants cv01..cv99 and rejects out-of-range variants',
      () {
        final cv1 = SlugOpenTypeFeature.characterVariant(1);
        final cv99 = SlugOpenTypeFeature.characterVariant(
          99,
          value: 2,
          start: 3,
          end: 8,
        );

        expect(cv1.tag.toAscii(), equals('cv01'));
        expect(cv1.value, equals(1));

        expect(cv99.tag.toAscii(), equals('cv99'));
        expect(cv99.value, equals(2));
        expect(cv99.start, equals(3));
        expect(cv99.end, equals(8));

        expect(() => SlugOpenTypeFeature.characterVariant(0), throwsRangeError);
        expect(
          () => SlugOpenTypeFeature.characterVariant(100),
          throwsRangeError,
        );
        expect(
          () => SlugOpenTypeFeature.characterVariant(5, value: -1),
          throwsArgumentError,
        );
        expect(
          () => SlugOpenTypeFeature.characterVariant(5, start: 10, end: 4),
          throwsArgumentError,
        );
      },
    );
  });

  group('SlugFontFeatures', () {
    test(
      'compiles structured options and extras in deterministic HarfBuzz order',
      () {
        final features = SlugFontFeatures(
          ligatures: .allDiscretionary,
          numericFigure: .oldstyleTabular,
          kerning: true,
          smallCaps: true,
          slashedZero: true,
          extras: [
            SlugOpenTypeFeature.stylisticSet(4),
            SlugOpenTypeFeature.characterVariant(12),
          ],
        );

        final compiled = features.toOpenTypeFeatures();
        expect(
          compiled,
          equals([
            const SlugOpenTypeFeature.enabled(.kern),
            const SlugOpenTypeFeature.enabled(.liga),
            const SlugOpenTypeFeature.enabled(.clig),
            const SlugOpenTypeFeature.enabled(.dlig),
            const SlugOpenTypeFeature.enabled(.onum),
            const SlugOpenTypeFeature.enabled(.tnum),
            const SlugOpenTypeFeature.enabled(.smcp),
            const SlugOpenTypeFeature.enabled(.zero),
            SlugOpenTypeFeature.stylisticSet(4),
            SlugOpenTypeFeature.characterVariant(12),
          ]),
        );
      },
    );

    test('disables kerning and ligatures explicitly when set to off', () {
      const features = SlugFontFeatures(
        ligatures: .none,
        numericFigure: .liningProportional,
        kerning: false,
      );

      expect(
        features.toOpenTypeFeatures(),
        equals(const [
          SlugOpenTypeFeature.disabled(.kern),
          SlugOpenTypeFeature.disabled(.liga),
          SlugOpenTypeFeature.disabled(.clig),
          SlugOpenTypeFeature.disabled(.dlig),
          SlugOpenTypeFeature.enabled(.lnum),
          SlugOpenTypeFeature.enabled(.pnum),
        ]),
      );
    });

    test('supports structural value equality across extras lists', () {
      final a = SlugFontFeatures(
        smallCaps: true,
        extras: [SlugOpenTypeFeature.stylisticSet(2)],
      );
      final b = SlugFontFeatures(
        smallCaps: true,
        extras: [SlugOpenTypeFeature.stylisticSet(2)],
      );
      final c = SlugFontFeatures(
        smallCaps: true,
        extras: [SlugOpenTypeFeature.stylisticSet(3)],
      );

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });
  });
}
