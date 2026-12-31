import 'package:slug_font/slug_font.dart';
import 'package:test/test.dart';

void main() {
  group('OpenTypeTag', () {
    test('packs 4 ASCII bytes in big-endian HarfBuzz HB_TAG layout', () {
      // 'w'=0x77, 'g'=0x67, 'h'=0x68, 't'=0x74 -> 0x77676874
      expect(OpenTypeTag.wght.hbTag, equals(0x77676874));
      expect(OpenTypeTag.wght.toAscii(), equals('wght'));

      // 'G'=0x47, 'R'=0x52, 'A'=0x41, 'D'=0x44 -> 0x47524144
      expect(OpenTypeTag.grad.hbTag, equals(0x47524144));
      expect(OpenTypeTag.grad.toAscii(), equals('GRAD'));

      // 'l'=0x6C, 'i'=0x69, 'g'=0x67, 'a'=0x61 -> 0x6C696761
      expect(OpenTypeTag.liga.hbTag, equals(0x6C696761));
      expect(OpenTypeTag.liga.toAscii(), equals('liga'));
    });

    test('round-trips fromAscii, fromHbTag, and toAscii', () {
      const samples = [
        'wght',
        'wdth',
        'opsz',
        'slnt',
        'ital',
        'GRAD',
        'kern',
        'liga',
        'clig',
        'dlig',
        'hlig',
        'smcp',
        'zero',
        'lnum',
        'onum',
        'pnum',
        'tnum',
        'ss01',
        'ss20',
        'cv01',
        'cv99',
        'a   ',
        'ab  ',
        'abc ',
      ];

      for (final sample in samples) {
        final tag = OpenTypeTag.fromAscii(sample);
        expect(tag.toAscii(), equals(sample));
        expect(OpenTypeTag.fromHbTag(tag.hbTag), equals(tag));
        expect(OpenTypeTag.tryParse(sample), equals(tag));
        // Printable ASCII top byte <= 0x7E keeps hbTag positive in int32.
        expect(tag.hbTag, inInclusiveRange(0x21202020, 0x7E7E7E7E));
      }
    });

    test(
      'rejects invalid length, non-ASCII, control chars, and bad spaces',
      () {
        const invalidTags = [
          '',
          'wg',
          'wgh',
          'wght1',
          '    ',
          ' wgh',
          'w gh',
          'wg h',
          'w  h',
          'wgh\n',
          'wgh\x7F',
          'wgh\x00',
          'wghé',
        ];

        for (final bad in invalidTags) {
          expect(
            OpenTypeTag.tryParse(bad),
            isNull,
            reason: 'Expected null for "$bad"',
          );
          expect(
            () => OpenTypeTag.fromAscii(bad),
            throwsArgumentError,
            reason: 'Expected ArgumentError for "$bad"',
          );
        }

        expect(() => OpenTypeTag.fromHbTag(-1), throwsArgumentError);
        expect(() => OpenTypeTag.fromHbTag(0x100000000), throwsArgumentError);
        expect(() => OpenTypeTag.fromHbTag(0x20202020), throwsArgumentError);
        expect(() => OpenTypeTag.fromHbTag(0x77006874), throwsArgumentError);
      },
    );
  });
}
