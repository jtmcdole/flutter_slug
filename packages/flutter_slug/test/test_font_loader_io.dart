import 'dart:io';
import 'dart:typed_data';

final Map<String, Uint8List> _cache = {};

File _findTestFontFile(String fileName) {
  final cwd = Directory.current;
  final candidates = [
    File(
      '${cwd.path}${Platform.pathSeparator}test${Platform.pathSeparator}'
      'test_fonts${Platform.pathSeparator}$fileName',
    ),
    File(
      '${cwd.parent.path}${Platform.pathSeparator}slug_font'
      '${Platform.pathSeparator}test_assets${Platform.pathSeparator}$fileName',
    ),
    File(
      '${cwd.path}${Platform.pathSeparator}packages${Platform.pathSeparator}'
      'slug_font${Platform.pathSeparator}test_assets'
      '${Platform.pathSeparator}$fileName',
    ),
  ];
  for (final file in candidates) {
    if (file.existsSync()) {
      return file;
    }
  }
  throw StateError(
    'Unable to locate test font "$fileName" from ${cwd.path}.',
  );
}

Future<Uint8List> loadSlugTestFontBytesImpl(String fileName) async {
  final cached = _cache[fileName];
  if (cached != null) {
    return cached;
  }
  final bytes = _findTestFontFile(fileName).readAsBytesSync();
  _cache[fileName] = bytes;
  return bytes;
}
