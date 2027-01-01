import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:slug_test_fonts/slug_test_fonts.dart';

final Map<String, Uint8List> _cache = {};

Future<Uint8List> loadTestFontBytesImpl(String fileName) async {
  final cached = _cache[fileName];
  if (cached != null) {
    return cached;
  }
  final fontUri = await Isolate.resolvePackageUri(
    SlugTestFonts.packageUri(fileName),
  );
  if (fontUri == null) {
    throw StateError(
      'Unable to resolve ${SlugTestFonts.packageUri(fileName)}.',
    );
  }
  final file = File.fromUri(fontUri);
  if (!file.existsSync()) {
    throw StateError('Missing test font asset: ${file.path}');
  }
  final bytes = file.readAsBytesSync();
  _cache[fileName] = bytes;
  return bytes;
}
