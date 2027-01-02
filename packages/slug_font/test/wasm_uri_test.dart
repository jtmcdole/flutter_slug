import 'dart:typed_data';

import 'package:slug_font/slug_font.dart';
import 'package:slug_font/src/harfbuzz_common.dart';
import 'package:test/test.dart';

import 'test_font_loader.dart';

void main() {
  group('resolveWebWasmCandidateUrls', () {
    test('orders explicit wasmUri -> defaultWebWasmUri -> local relative -> '
        'CDN fallback last', () {
      final explicit = Uri.parse('https://cdn.example.org/explicit/hb.wasm');
      final defaultUri = Uri.parse('https://cdn.example.org/default/hb.wasm');

      final urls = resolveWebWasmCandidateUrls(
        locationHref: 'https://app.example.com/studio/index.html',
        locationOrigin: 'https://app.example.com',
        locationPathname: '/studio/index.html',
        wasmUri: explicit,
        defaultWasmUri: defaultUri,
      );

      expect(urls.first, equals(explicit.toString()));
      expect(urls[1], equals(defaultUri.toString()));
      expect(
        urls[2],
        equals(
          'https://app.example.com/studio/packages/slug_font/src/wasm/harfbuzz.wasm',
        ),
      );
      expect(
        urls,
        contains(
          'https://app.example.com/studio/assets/packages/slug_font/src/wasm/harfbuzz.wasm',
        ),
      );
      expect(
        urls,
        contains(
          'https://app.example.com/assets/packages/slug_font/src/wasm/harfbuzz.wasm',
        ),
      );
      expect(urls.last, equals(kDefaultWebWasmCdnFallbackUrl));
      expect(
        kDefaultWebWasmCdnFallbackUrl,
        equals(
          'https://cdn.jsdelivr.net/gh/jtmcdole/flutter_slug@main/'
          'packages/slug_font/lib/src/wasm/harfbuzz.wasm',
        ),
      );
      expect(urls.toSet().length, equals(urls.length));
    });

    test('places defaultWasmUri first when explicit wasmUri is omitted', () {
      final defaultUri = Uri.parse('https://cdn.example.org/global/hb.wasm');

      final urls = resolveWebWasmCandidateUrls(
        locationHref: 'https://app.example.com/index.html',
        locationOrigin: 'https://app.example.com',
        locationPathname: '/index.html',
        defaultWasmUri: defaultUri,
      );

      expect(urls.first, equals(defaultUri.toString()));
      expect(
        urls[1],
        equals(
          'https://app.example.com/packages/slug_font/src/wasm/harfbuzz.wasm',
        ),
      );
      expect(urls.last, equals(kDefaultWebWasmCdnFallbackUrl));
      expect(urls.toSet().length, equals(urls.length));
    });

    test('keeps local relative candidates ahead of CDN fallback by default', () {
      final urls = resolveWebWasmCandidateUrls(
        locationHref: 'https://app.example.com/reader/index.html',
        locationOrigin: 'https://app.example.com',
        locationPathname: '/reader/index.html',
      );

      expect(
        urls.first,
        equals(
          'https://app.example.com/reader/packages/slug_font/src/wasm/harfbuzz.wasm',
        ),
      );
      final flutterAssetIdx = urls.indexOf(
        'https://app.example.com/reader/assets/packages/slug_font/src/wasm/harfbuzz.wasm',
      );
      final cdnIdx = urls.indexOf(kDefaultWebWasmCdnFallbackUrl);
      expect(flutterAssetIdx, greaterThan(0));
      expect(cdnIdx, equals(urls.length - 1));
      expect(flutterAssetIdx, lessThan(cdnIdx));
    });

    test(
      'resolves relative explicit and default URIs against locationHref',
      () {
        final urls = resolveWebWasmCandidateUrls(
          locationHref: 'https://app.example.com/nested/app/index.html',
          locationOrigin: 'https://app.example.com',
          locationPathname: '/nested/app/index.html',
          wasmUri: Uri.parse('wasm/custom.wasm'),
          defaultWasmUri: Uri.parse('/shared/harfbuzz.wasm'),
        );

        expect(
          urls[0],
          equals('https://app.example.com/nested/app/wasm/custom.wasm'),
        );
        expect(urls[1], equals('https://app.example.com/shared/harfbuzz.wasm'));
        expect(urls.last, equals(kDefaultWebWasmCdnFallbackUrl));
      },
    );

    test('deduplicates overlapping custom, local, and CDN candidates and '
        'ignores empty URIs', () {
      final cdnUri = Uri.parse(kDefaultWebWasmCdnFallbackUrl);
      final urls = resolveWebWasmCandidateUrls(
        locationHref: 'https://app.example.com/index.html',
        locationOrigin: 'https://app.example.com',
        locationPathname: '/index.html',
        wasmUri: cdnUri,
        defaultWasmUri: Uri.parse(''),
      );

      expect(urls.first, equals(kDefaultWebWasmCdnFallbackUrl));
      expect(
        urls.where((u) => u == kDefaultWebWasmCdnFallbackUrl),
        hasLength(1),
      );
      expect(urls.toSet().length, equals(urls.length));
    });

    test('includes tokenized dart test Chrome runner prefix before relative '
        'candidates and after custom URIs', () {
      final explicit = Uri.parse('https://cdn.example.org/override.wasm');
      final urls = resolveWebWasmCandidateUrls(
        locationHref: 'http://localhost:54321/tok123/test/wasm_uri_test.html',
        locationOrigin: 'http://localhost:54321',
        locationPathname: '/tok123/test/wasm_uri_test.html',
        wasmUri: explicit,
      );

      expect(urls[0], equals(explicit.toString()));
      expect(
        urls[1],
        equals(
          'http://localhost:54321/tok123/packages/slug_font/src/wasm/harfbuzz.wasm',
        ),
      );
      expect(urls.last, equals(kDefaultWebWasmCdnFallbackUrl));
      expect(urls.toSet().length, equals(urls.length));
    });

    test('handles sandboxed DartPad iframe locations without crashing or '
        'emitting invalid null/about URLs', () {
      final srcdocUrls = resolveWebWasmCandidateUrls(
        locationHref: 'about:srcdoc',
        locationOrigin: 'null',
        locationPathname: 'srcdoc',
      );
      expect(srcdocUrls, equals([kDefaultWebWasmCdnFallbackUrl]));

      final customSrcdocUrls = resolveWebWasmCandidateUrls(
        locationHref: 'about:srcdoc',
        locationOrigin: 'null',
        locationPathname: 'srcdoc',
        wasmUri: Uri.parse('https://cdn.example.org/explicit.wasm'),
        defaultWasmUri: Uri.parse('https://cdn.example.org/default.wasm'),
      );
      expect(
        customSrcdocUrls,
        equals([
          'https://cdn.example.org/explicit.wasm',
          'https://cdn.example.org/default.wasm',
          kDefaultWebWasmCdnFallbackUrl,
        ]),
      );

      final sandboxedFrameUrls = resolveWebWasmCandidateUrls(
        locationHref: 'https://dartpad.dev/frame.html',
        locationOrigin: 'null',
        locationPathname: '/frame.html',
      );
      expect(sandboxedFrameUrls.any((u) => u.startsWith('null/')), isFalse);
      expect(
        sandboxedFrameUrls.first,
        equals('https://dartpad.dev/packages/slug_font/src/wasm/harfbuzz.wasm'),
      );
      expect(sandboxedFrameUrls.last, equals(kDefaultWebWasmCdnFallbackUrl));
    });
  });

  group('SlugFontFace wasmUri and defaultWebWasmUri API', () {
    test(
      'defaultWebWasmUri defaults to null and can be updated and cleared',
      () {
        expect(SlugFontFace.defaultWebWasmUri, isNull);
        addTearDown(() => SlugFontFace.defaultWebWasmUri = null);

        final custom = Uri.parse('https://cdn.example.org/harfbuzz.wasm');
        SlugFontFace.defaultWebWasmUri = custom;
        expect(SlugFontFace.defaultWebWasmUri, equals(custom));

        SlugFontFace.defaultWebWasmUri = null;
        expect(SlugFontFace.defaultWebWasmUri, isNull);
      },
    );

    test('loadFromBytes rejects empty bytes even when wasmUri is provided', () {
      expect(
        () => SlugFontFace.loadFromBytes(
          Uint8List(0),
          wasmUri: Uri.parse('https://cdn.example.org/harfbuzz.wasm'),
        ),
        throwsArgumentError,
      );
    });

    test(
      'loadFromBytes accepts explicit wasmUri and defaultWebWasmUri',
      () async {
        addTearDown(() => SlugFontFace.defaultWebWasmUri = null);
        final ebBytes = await loadTestFontBytes('EBGaramond.ttf');

        final faceWithExplicit = await SlugFontFace.loadFromBytes(
          ebBytes,
          wasmUri: Uri.parse('nonexistent-explicit-wasm/harfbuzz.wasm'),
        );
        addTearDown(faceWithExplicit.dispose);

        final shapedExplicit = faceWithExplicit.shape('office');
        expect(shapedExplicit, isNotEmpty);

        SlugFontFace.defaultWebWasmUri = Uri.parse(
          'nonexistent-default-wasm/harfbuzz.wasm',
        );
        final faceWithDefault = await SlugFontFace.loadFromBytes(ebBytes);
        addTearDown(faceWithDefault.dispose);

        final shapedDefault = faceWithDefault.shape('waffle');
        expect(shapedDefault, isNotEmpty);
      },
    );
  });
}
