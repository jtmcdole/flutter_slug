import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

final Map<String, Uint8List> _cache = {};

Future<Uint8List> loadSlugTestFontBytesImpl(String fileName) async {
  final cached = _cache[fileName];
  if (cached != null) {
    return cached;
  }

  final href = web.window.location.href;
  final origin = web.window.location.origin;
  final candidates = [
    '$origin/test_fonts/$fileName',
    web.URL('test_fonts/$fileName', href).href,
  ];

  final errors = <String>[];
  for (final url in candidates) {
    try {
      final response = await web.window.fetch(url.toJS).toDart;
      if (response.ok) {
        final buf = await response.arrayBuffer().toDart;
        final bytes = buf.toDart.asUint8List();
        if (bytes.length > 16) {
          _cache[fileName] = bytes;
          return bytes;
        }
        errors.add('$url -> tiny payload (${bytes.length} bytes)');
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
