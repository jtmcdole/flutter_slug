import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';

final Map<String, Uint8List> _cache = {};

Future<Uint8List> loadTestFontBytesImpl(String fileName) async {
  final cached = _cache[fileName];
  if (cached != null) {
    return cached;
  }
  final channel = spawnHybridUri('test_asset_hybrid.dart', message: fileName);
  try {
    final encoded = await channel.stream.first as String;
    final bytes = base64Decode(encoded);
    _cache[fileName] = bytes;
    return bytes;
  } finally {
    await channel.sink.close();
  }
}
