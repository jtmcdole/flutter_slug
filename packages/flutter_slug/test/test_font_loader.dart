import 'dart:typed_data';

import 'test_font_loader_io.dart'
    if (dart.library.js_interop) 'test_font_loader_web.dart';

/// Loads a vendored Step 1/2 test font byte buffer across both native Impeller
/// VM tests and headless Chrome `dart2wasm` tests.
Future<Uint8List> loadSlugTestFontBytes(String fileName) =>
    loadSlugTestFontBytesImpl(fileName);
