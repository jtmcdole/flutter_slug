import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:slug_test_fonts/slug_test_fonts.dart';

final Map<String, Uint8List> _cache = {};
Directory? _cachedSlugTestFontsLibDir;

Directory _resolvePackageLibDir(String packageName) {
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
              final packageUri = (item['packageUri'] as String?) ?? 'lib/';
              if (rootUri != null) {
                final resolvedRoot = configFile.uri.resolve(rootUri);
                final resolvedLib = resolvedRoot.resolve(packageUri);
                final libDir = Directory.fromUri(resolvedLib);
                if (libDir.existsSync()) {
                  return libDir;
                }
              }
            }
          }
        }
      }
    }
    final sibling = Directory(
      '${dir.path}${Platform.pathSeparator}packages${Platform.pathSeparator}'
      '$packageName${Platform.pathSeparator}lib',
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
    'Unable to locate package:$packageName lib directory from '
    '${Directory.current.path}.',
  );
}

Future<Uint8List> loadSlugTestFontBytesImpl(String fileName) async {
  final cached = _cache[fileName];
  if (cached != null) {
    return cached;
  }
  final libDir = _cachedSlugTestFontsLibDir ??= _resolvePackageLibDir(
    'slug_test_fonts',
  );
  final file = File(
    '${libDir.path}${Platform.pathSeparator}fonts'
    '${Platform.pathSeparator}$fileName',
  );
  if (!file.existsSync()) {
    throw StateError(
      'Missing canonical test font asset ${SlugTestFonts.packageUri(fileName)} '
      'at ${file.path}.',
    );
  }
  final bytes = file.readAsBytesSync();
  _cache[fileName] = bytes;
  return bytes;
}
