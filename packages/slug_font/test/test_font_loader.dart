import 'dart:typed_data';

import 'test_font_loader_io.dart'
    if (dart.library.js_interop) 'test_font_loader_web.dart';

/// Loads a vendored font file from `packages/slug_font/test_assets/[fileName]`
/// cleanly on both Dart VM (`dart:io`) and Chrome Wasm (`spawnHybridUri`).
Future<Uint8List> loadTestFontBytes(String fileName) =>
    loadTestFontBytesImpl(fileName);
