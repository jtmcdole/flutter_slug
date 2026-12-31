import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

final Map<String, Uint8List> _cache = {};

Future<Uint8List> loadTestFontBytesImpl(String fileName) async {
  final cached = _cache[fileName];
  if (cached != null) {
    return cached;
  }
  final pkgUri = await Isolate.resolvePackageUri(
    Uri.parse('package:slug_font/slug_font.dart'),
  );
  if (pkgUri == null) {
    throw StateError('Unable to resolve package:slug_font URI.');
  }
  final packageRoot = File.fromUri(pkgUri).parent.parent;
  final file = File(
    '${packageRoot.path}${Platform.pathSeparator}'
    'test_assets${Platform.pathSeparator}$fileName',
  );
  if (!file.existsSync()) {
    throw StateError('Missing test font asset: ${file.path}');
  }
  final bytes = file.readAsBytesSync();
  _cache[fileName] = bytes;
  return bytes;
}
