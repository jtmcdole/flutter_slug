import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueChanged, VoidCallback;

import 'font_file_loader_io.dart'
    if (dart.library.js_interop) 'font_file_loader_web.dart';

/// User-selected `.ttf` or `.otf` font payload loaded at runtime.
final class LoadedFontFile {
  /// Creates a loaded font payload.
  const LoadedFontFile({required this.name, required this.bytes});

  /// Display filename or source label.
  final String name;

  /// Raw TrueType or OpenType binary bytes.
  final Uint8List bytes;
}

/// Discovered local system font candidate on desktop platforms.
final class SystemFontCandidate {
  /// Creates a system font descriptor.
  const SystemFontCandidate({required this.label, required this.path});

  /// Human-readable font name.
  final String label;

  /// Absolute path to the font file on disk.
  final String path;
}

/// Platform-aware runtime `.ttf`/`.otf` loader with zero native plugin bloat.
///
/// Uses pure HTML `<input type="file">` and drag-and-drop listeners on Web, and
/// direct `dart:io` file loading plus common system font discovery on desktop.
abstract final class StudioFontFileLoader {
  /// Whether the active runtime supports the HTML browser file picker and drop.
  static bool get supportsBrowserPicker => supportsBrowserPickerImpl;

  /// Whether the active runtime supports reading local filesystem paths.
  static bool get supportsLocalPath => supportsLocalPathImpl;

  /// Returns available OS system font candidates discovered on desktop hosts.
  static List<SystemFontCandidate> discoverSystemFonts() =>
      discoverSystemFontsImpl();

  /// Opens a pure HTML `<input type="file" accept=".ttf,.otf">` picker on Web.
  static Future<LoadedFontFile?> pickFromBrowser() => pickFromBrowserImpl();

  /// Reads raw bytes from a local desktop `.ttf` or `.otf` file [path].
  static Future<LoadedFontFile> loadFromPath(String path) =>
      loadFromPathImpl(path);

  /// Attaches global Web drag-and-drop listeners for `.ttf`/`.otf` font files.
  ///
  /// Returns a cleanup callback that removes the registered listeners.
  static VoidCallback attachWebDropListener({
    required ValueChanged<LoadedFontFile> onFontLoaded,
    required ValueChanged<String> onError,
  }) => attachWebDropListenerImpl(
    onFontLoaded: onFontLoaded,
    onError: onError,
  );
}
