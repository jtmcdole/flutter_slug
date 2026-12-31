import 'dart:io';

import 'package:flutter_slug/src/slug_web_shader_fallback.dart';
import 'package:flutter_test/flutter_test.dart';

({Directory flutterSlugRoot, Directory slugFontRoot}) _locatePackageRoots() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    final flutterSlug = Directory(
      '${dir.path}${Platform.pathSeparator}shaders',
    );
    final siblingSlugFont = Directory(
      '${dir.parent.path}${Platform.pathSeparator}slug_font',
    );
    if (flutterSlug.existsSync() && siblingSlugFont.existsSync()) {
      return (flutterSlugRoot: dir, slugFontRoot: siblingSlugFont);
    }
    final nestedFlutterSlug = Directory(
      '${dir.path}${Platform.pathSeparator}packages${Platform.pathSeparator}flutter_slug',
    );
    final nestedSlugFont = Directory(
      '${dir.path}${Platform.pathSeparator}packages${Platform.pathSeparator}slug_font',
    );
    if (nestedFlutterSlug.existsSync() && nestedSlugFont.existsSync()) {
      return (
        flutterSlugRoot: nestedFlutterSlug,
        slugFontRoot: nestedSlugFont,
      );
    }
    if (dir.parent.path == dir.path) break;
    dir = dir.parent;
  }
  throw StateError(
    'Unable to locate flutter_slug and slug_font package roots from '
    '${Directory.current.path}.',
  );
}

void runShaderAndAssetParityTests() {
  test(
    'web fallback GLSL sources match packages/flutter_slug/shaders/*.glsl '
    'byte-for-byte and obey all hardware shader invariants',
    () {
      final roots = _locatePackageRoots();

      for (final entry in kSlugWebFallbackShaderSources.entries) {
        final diskFile = File(
          '${roots.flutterSlugRoot.path}${Platform.pathSeparator}'
          'shaders${Platform.pathSeparator}${entry.key}',
        );
        expect(
          diskFile.existsSync(),
          isTrue,
          reason: 'Missing shader file ${diskFile.path}',
        );
        final diskContent = diskFile.readAsStringSync();
        expect(
          diskContent.contains('\r'),
          isFalse,
          reason: '${entry.key} must use Unix LF line endings',
        );
        expect(
          entry.value,
          equals(diskContent),
          reason:
              'Web fallback string for ${entry.key} drifted from '
              'packages/flutter_slug/shaders/${entry.key}',
        );
      }

      // Hardware Invariant #1: fwidth(v_emCoord) hoisted to top of main(),
      // zero early returns inside main().
      final slugFrag = kSlugWebFallbackShaderSources['slug_text.frag']!;
      final mainIdx = slugFrag.indexOf('void main()');
      expect(mainIdx, greaterThan(0));
      final mainNoComments = slugFrag
          .substring(mainIdx)
          .replaceAll(RegExp(r'//.*'), '');
      final fwidthIdx = mainNoComments.indexOf('fwidth(v_emCoord)');
      final firstIfIdx = mainNoComments.indexOf('if (');
      expect(fwidthIdx, greaterThan(0));
      expect(fwidthIdx, lessThan(firstIfIdx));
      expect(RegExp(r'\breturn\b').hasMatch(mainNoComments), isFalse);
    },
  );

  test(
    'bundled harfbuzz.wasm and web test fonts stay byte-identical to slug_font',
    () {
      final roots = _locatePackageRoots();

      final wasmSrc = File(
        '${roots.slugFontRoot.path}${Platform.pathSeparator}lib'
        '${Platform.pathSeparator}src${Platform.pathSeparator}wasm'
        '${Platform.pathSeparator}harfbuzz.wasm',
      ).readAsBytesSync();
      final wasmDst = File(
        '${roots.flutterSlugRoot.path}${Platform.pathSeparator}assets'
        '${Platform.pathSeparator}wasm${Platform.pathSeparator}harfbuzz.wasm',
      ).readAsBytesSync();
      expect(wasmDst, equals(wasmSrc));

      for (final fontName in const [
        'EBGaramond.ttf',
        'FiraCode-VariableFont_wght.ttf',
        'TwemojiMozilla-COLRv0-subset.ttf',
        'NotoColorEmoji-COLRv1-subset.ttf',
        'NotoColorEmoji-CBDT-subset.ttf',
      ]) {
        final src = File(
          '${roots.slugFontRoot.path}${Platform.pathSeparator}test_assets'
          '${Platform.pathSeparator}$fontName',
        ).readAsBytesSync();
        final dst = File(
          '${roots.flutterSlugRoot.path}${Platform.pathSeparator}test'
          '${Platform.pathSeparator}test_fonts${Platform.pathSeparator}$fontName',
        ).readAsBytesSync();
        expect(dst, equals(src), reason: 'Font fixture $fontName drifted');
      }
    },
  );
}
