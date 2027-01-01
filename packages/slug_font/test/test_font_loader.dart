import 'dart:typed_data';

import 'test_font_loader_io.dart'
    if (dart.library.js_interop) 'test_font_loader_web.dart';

/// Loads a canonical font fixture from `package:slug_test_fonts/fonts/[fileName]`
/// cleanly on both Dart VM (`dart:io`) and Chrome Wasm (`spawnHybridUri`).
Future<Uint8List> loadTestFontBytes(String fileName) =>
    loadTestFontBytesImpl(fileName);
