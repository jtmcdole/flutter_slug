import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:slug_test_fonts/slug_test_fonts.dart';
import 'package:web/web.dart' as web;

const Duration _webFetchTimeout = Duration(seconds: 15);

final Map<String, Uint8List> _cache = {};

Future<Uint8List> loadSlugTestFontBytesImpl(String fileName) async {
  final cached = _cache[fileName];
  if (cached != null) {
    return cached;
  }

  final href = web.window.location.href;
  final origin = web.window.location.origin;
  final assetPath = SlugTestFonts.assetPath(fileName);
  final candidates = [
    '$origin/$assetPath',
    web.URL(assetPath, href).href,
    '$origin/assets/$assetPath',
    web.URL('assets/$assetPath', href).href,
  ];

  final errors = <String>[];
  for (final url in candidates) {
    final controller = web.AbortController();
    try {
      final response = await web.window
          .fetch(url.toJS, web.RequestInit(signal: controller.signal))
          .toDart
          .timeout(
            _webFetchTimeout,
            onTimeout: () {
              controller.abort();
              throw TimeoutException(
                'Timed out after ${_webFetchTimeout.inSeconds}s during fetch '
                'for test font "$fileName" ($url)',
                _webFetchTimeout,
              );
            },
          );
      if (response.ok) {
        final buf = await response.arrayBuffer().toDart.timeout(
          _webFetchTimeout,
          onTimeout: () {
            controller.abort();
            throw TimeoutException(
              'Timed out after ${_webFetchTimeout.inSeconds}s during '
              'arrayBuffer() for test font "$fileName" ($url)',
              _webFetchTimeout,
            );
          },
        );
        final bytes = buf.toDart.asUint8List();
        // Verify valid SFNT header (\x00\x01\x00\x00 or 'OTTO').
        final isSfnt =
            bytes.length > 16 &&
            ((bytes[0] == 0x00 &&
                    bytes[1] == 0x01 &&
                    bytes[2] == 0x00 &&
                    bytes[3] == 0x00) ||
                (bytes[0] == 0x4F &&
                    bytes[1] == 0x54 &&
                    bytes[2] == 0x54 &&
                    bytes[3] == 0x4F));
        if (isSfnt) {
          _cache[fileName] = bytes;
          return bytes;
        }
        errors.add('$url -> non-font payload (${bytes.length} bytes)');
      } else {
        errors.add('$url -> HTTP ${response.status}');
      }
    } on Object catch (e) {
      errors.add('$url -> $e');
    }
  }
  throw StateError(
    'Failed to fetch test font "$fileName" on Web:\n${errors.join('\n')}',
  );
}
