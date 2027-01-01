import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueChanged, VoidCallback;
import 'package:web/web.dart' as web;

import 'font_file_loader.dart';

/// Web runtimes support pure HTML `<input type="file">` and drag-and-drop.
bool get supportsBrowserPickerImpl => true;

/// Web sandboxes cannot read arbitrary local paths.
bool get supportsLocalPathImpl => false;

/// Web sandboxes do not enumerate local OS font directories.
List<SystemFontCandidate> discoverSystemFontsImpl() => const [];

/// Opens a pure HTML `<input type="file" accept=".ttf,.otf">` dialog and
/// returns the selected font bytes.
Future<LoadedFontFile?> pickFromBrowserImpl() async {
  final completer = Completer<LoadedFontFile?>();
  final input = web.document.createElement('input') as web.HTMLInputElement
    ..type = 'file'
    ..accept = '.ttf,.otf';

  late final JSFunction onChange;
  late final JSFunction onCancel;

  void cleanup() {
    input.removeEventListener('change', onChange);
    input.removeEventListener('cancel', onCancel);
    input.remove();
  }

  onChange = ((web.Event _) {
    final files = input.files;
    if (files == null || files.length == 0) {
      cleanup();
      if (!completer.isCompleted) completer.complete(null);
      return;
    }
    final file = files.item(0);
    if (file == null) {
      cleanup();
      if (!completer.isCompleted) completer.complete(null);
      return;
    }
    unawaited(
      _readWebFile(file).then(
        (loaded) {
          cleanup();
          if (!completer.isCompleted) completer.complete(loaded);
        },
        onError: (Object err) {
          cleanup();
          if (!completer.isCompleted) completer.completeError(err);
        },
      ),
    );
  }).toJS;

  onCancel = ((web.Event _) {
    cleanup();
    if (!completer.isCompleted) completer.complete(null);
  }).toJS;

  input.addEventListener('change', onChange);
  input.addEventListener('cancel', onCancel);
  input.click();
  return completer.future;
}

/// Unsupported on Web sandboxes.
Future<LoadedFontFile> loadFromPathImpl(String path) async {
  throw UnsupportedError('Local filesystem paths are unavailable on Web.');
}

/// Attaches HTML5 drag-and-drop listeners onto `window` for `.ttf`/`.otf`
/// files dropped directly onto the browser viewport.
VoidCallback attachWebDropListenerImpl({
  required ValueChanged<LoadedFontFile> onFontLoaded,
  required ValueChanged<String> onError,
}) {
  final onDragOver = ((web.Event event) {
    event.preventDefault();
  }).toJS;

  final onDrop = ((web.Event event) {
    event.preventDefault();
    final dragEvent = event as web.DragEvent;
    final files = dragEvent.dataTransfer?.files;
    if (files == null || files.length == 0) return;
    final file = files.item(0);
    if (file == null) return;
    final lower = file.name.toLowerCase();
    if (!lower.endsWith('.ttf') && !lower.endsWith('.otf')) {
      onError('Drop a .ttf or .otf font file (received "${file.name}").');
      return;
    }
    unawaited(
      _readWebFile(file).then(
        onFontLoaded,
        onError: (Object err) => onError('Failed to read "${file.name}": $err'),
      ),
    );
  }).toJS;

  web.window.addEventListener('dragover', onDragOver);
  web.window.addEventListener('drop', onDrop);

  return () {
    web.window.removeEventListener('dragover', onDragOver);
    web.window.removeEventListener('drop', onDrop);
  };
}

Future<LoadedFontFile> _readWebFile(web.File file) async {
  final buffer = await file.arrayBuffer().toDart;
  final bytes = Uint8List.fromList(buffer.toDart.asUint8List());
  if (bytes.length < 16) {
    throw const FormatException('Dropped file is too small to be a font.');
  }
  return LoadedFontFile(name: file.name, bytes: bytes);
}
