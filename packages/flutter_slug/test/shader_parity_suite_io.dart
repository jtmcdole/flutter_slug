import 'dart:convert';
import 'dart:io';

import 'package:flutter_slug/src/slug_web_shader_fallback.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slug_test_fonts/slug_test_fonts.dart';

Directory _resolvePackageRoot(String packageName) {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    final configFile = File(
      '${dir.path}${Platform.pathSeparator}.dart_tool'
      '${Platform.pathSeparator}package_config.json',
    );
    if (configFile.existsSync()) {
      final decoded = jsonDecode(configFile.readAsStringSync());
      if (decoded is Map<String, Object?>) {
        final packages = decoded['packages'];
        if (packages is List<Object?>) {
          for (final item in packages) {
            if (item is Map<String, Object?> && item['name'] == packageName) {
              final rootUri = item['rootUri'] as String?;
              if (rootUri != null) {
                final rootDir = Directory.fromUri(
                  configFile.uri.resolve(rootUri),
                );
                if (rootDir.existsSync()) {
                  return rootDir;
                }
              }
            }
          }
        }
      }
    }
    final sibling = Directory(
      '${dir.path}${Platform.pathSeparator}packages'
      '${Platform.pathSeparator}$packageName',
    );
    if (sibling.existsSync()) {
      return sibling;
    }
    if (dir.parent.path == dir.path) {
      break;
    }
    dir = dir.parent;
  }
  throw StateError(
    'Unable to locate package:$packageName root from '
    '${Directory.current.path}.',
  );
}

void runShaderAndAssetParityTests() {
  test(
    'web fallback GLSL sources match packages/flutter_slug/shaders/*.glsl '
    'byte-for-byte and obey all hardware shader invariants',
    () {
      final flutterSlugRoot = _resolvePackageRoot('flutter_slug');

      for (final entry in kSlugWebFallbackShaderSources.entries) {
        final diskFile = File(
          '${flutterSlugRoot.path}${Platform.pathSeparator}'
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
    'canonical harfbuzz.wasm, test fonts, and verbatim licenses resolve without duplication',
    () {
      final flutterSlugRoot = _resolvePackageRoot('flutter_slug');
      final slugFontRoot = _resolvePackageRoot('slug_font');
      final testFontsRoot = _resolvePackageRoot('slug_test_fonts');

      // Single canonical harfbuzz.wasm lives in slug_font and is referenced
      // directly via Flutter's package asset path from flutter_slug/pubspec.yaml.
      final wasmFile = File(
        '${slugFontRoot.path}${Platform.pathSeparator}lib'
        '${Platform.pathSeparator}src${Platform.pathSeparator}wasm'
        '${Platform.pathSeparator}harfbuzz.wasm',
      );
      expect(wasmFile.existsSync(), isTrue);
      final wasmBytes = wasmFile.readAsBytesSync();
      expect(wasmBytes.length, greaterThan(100_000));
      expect(wasmBytes.sublist(0, 4), equals([0x00, 0x61, 0x73, 0x6D]));

      final duplicateWasm = File(
        '${flutterSlugRoot.path}${Platform.pathSeparator}assets'
        '${Platform.pathSeparator}wasm${Platform.pathSeparator}harfbuzz.wasm',
      );
      expect(
        duplicateWasm.existsSync(),
        isFalse,
        reason:
            'harfbuzz.wasm must not be duplicated inside flutter_slug/assets',
      );

      final pubspecText = File(
        '${flutterSlugRoot.path}${Platform.pathSeparator}pubspec.yaml',
      ).readAsStringSync();
      expect(
        pubspecText,
        contains('packages/slug_font/src/wasm/harfbuzz.wasm'),
      );

      // All 5 canonical TrueType fonts resolve from packages/slug_test_fonts/lib/fonts/.
      for (final fontName in SlugTestFonts.allFileNames) {
        final fontFile = File(
          '${testFontsRoot.path}${Platform.pathSeparator}lib'
          '${Platform.pathSeparator}fonts${Platform.pathSeparator}$fontName',
        );
        expect(
          fontFile.existsSync(),
          isTrue,
          reason: 'Missing canonical font fixture ${fontFile.path}',
        );
        final bytes = fontFile.readAsBytesSync();
        expect(bytes.length, greaterThan(1_000));
        expect(bytes.sublist(0, 4), equals([0x00, 0x01, 0x00, 0x00]));
      }

      // All 4 verbatim license files resolve from packages/slug_test_fonts/lib/licenses/.
      for (final licenseName in SlugTestLicenses.allFileNames) {
        final licenseFile = File(
          '${testFontsRoot.path}${Platform.pathSeparator}lib'
          '${Platform.pathSeparator}licenses'
          '${Platform.pathSeparator}$licenseName',
        );
        expect(
          licenseFile.existsSync(),
          isTrue,
          reason: 'Missing verbatim license file ${licenseFile.path}',
        );
        final text = licenseFile.readAsStringSync();
        expect(text.trim(), isNotEmpty);
        expect(text.contains('\r'), isFalse);
      }
    },
  );
}
