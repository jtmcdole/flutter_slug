@TestOn('vm')
library;

import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:harfbuzz_ffi/harfbuzz_ffi_bindings.dart';
import 'package:slug_font/slug_font.dart';
import 'package:slug_test_fonts/slug_test_fonts.dart';
import 'package:test/test.dart';

int _hbTagFromString(String ascii) {
  return using((arena) {
    final nativeStr = ascii.toNativeUtf8(allocator: arena);
    return hb_tag_from_string(nativeStr.cast(), ascii.length);
  });
}

String _hbTagToString(int hbTag) {
  return using((arena) {
    final buf = arena<ffi.Char>(4);
    hb_tag_to_string(hbTag, buf);
    final bytes = buf.cast<ffi.Uint8>().asTypedList(4);
    return String.fromCharCodes(bytes);
  });
}

void main() {
  test(
    'OpenTypeTag matches HarfBuzz native hb_tag_from_string and hb_tag_to_string',
    () {
      const tags = [
        ('wght', OpenTypeTag.wght),
        ('wdth', OpenTypeTag.wdth),
        ('opsz', OpenTypeTag.opsz),
        ('slnt', OpenTypeTag.slnt),
        ('ital', OpenTypeTag.ital),
        ('GRAD', OpenTypeTag.grad),
        ('kern', OpenTypeTag.kern),
        ('liga', OpenTypeTag.liga),
        ('clig', OpenTypeTag.clig),
        ('dlig', OpenTypeTag.dlig),
        ('hlig', OpenTypeTag.hlig),
        ('smcp', OpenTypeTag.smcp),
        ('zero', OpenTypeTag.zero),
        ('lnum', OpenTypeTag.lnum),
        ('onum', OpenTypeTag.onum),
        ('pnum', OpenTypeTag.pnum),
        ('tnum', OpenTypeTag.tnum),
        ('Latn', OpenTypeTag.latn),
        ('Arab', OpenTypeTag.arab),
        ('Grek', OpenTypeTag.grek),
        ('Cyrl', OpenTypeTag.cyrl),
      ];

      for (final (ascii, expected) in tags) {
        final nativeTag = _hbTagFromString(ascii);
        expect(
          expected.hbTag,
          equals(nativeTag),
          reason:
              'OpenTypeTag.$ascii did not match hb_tag_from_string("$ascii")',
        );
        expect(
          OpenTypeTag.fromAscii(ascii).hbTag,
          equals(nativeTag),
          reason: 'OpenTypeTag.fromAscii("$ascii") mismatch',
        );
        expect(
          _hbTagToString(expected.hbTag),
          equals(ascii),
          reason: 'hb_tag_to_string round-trip failed for "$ascii"',
        );
      }

      // Verify dynamic stylistic set & character variant tags against HarfBuzz.
      for (var i = 1; i <= 20; i++) {
        final label = 'ss${i.toString().padLeft(2, '0')}';
        final feature = SlugOpenTypeFeature.stylisticSet(i);
        expect(feature.tag.hbTag, equals(_hbTagFromString(label)));
        expect(_hbTagToString(feature.tag.hbTag), equals(label));
      }
      for (final i in [1, 9, 10, 42, 99]) {
        final label = 'cv${i.toString().padLeft(2, '0')}';
        final feature = SlugOpenTypeFeature.characterVariant(i);
        expect(feature.tag.hbTag, equals(_hbTagFromString(label)));
        expect(_hbTagToString(feature.tag.hbTag), equals(label));
      }

      // Verify trailing-space OpenType tags match HarfBuzz padding.
      for (final padded in ['a   ', 'ab  ', 'abc ']) {
        final tag = OpenTypeTag.fromAscii(padded);
        expect(tag.hbTag, equals(_hbTagFromString(padded)));
        expect(_hbTagToString(tag.hbTag), equals(padded));
      }
    },
  );

  test(
    'canonical test fonts exist and contain valid TrueType sfnt headers',
    () async {
      const fonts = [SlugTestFonts.ebGaramond, SlugTestFonts.firaCode];
      for (final fileName in fonts) {
        final fontUri = await Isolate.resolvePackageUri(
          SlugTestFonts.packageUri(fileName),
        );
        expect(
          fontUri,
          isNotNull,
          reason: 'Unable to resolve ${SlugTestFonts.packageUri(fileName)}',
        );
        final file = File.fromUri(fontUri!);
        expect(file.existsSync(), isTrue, reason: 'Missing ${file.path}');
        final bytes = file.readAsBytesSync();
        expect(bytes.length, greaterThan(100_000));
        // TrueType sfnt version 0x00010000.
        expect(bytes[0], equals(0x00));
        expect(bytes[1], equals(0x01));
        expect(bytes[2], equals(0x00));
        expect(bytes[3], equals(0x00));
      }
    },
  );
}
