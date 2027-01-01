import 'dart:io';

import 'package:flutter/foundation.dart' show ValueChanged, VoidCallback;

import 'font_file_loader.dart';

/// Desktop IO runtimes do not expose browser HTML file inputs.
bool get supportsBrowserPickerImpl => false;

/// Desktop IO runtimes support direct local filesystem path loading.
bool get supportsLocalPathImpl => true;

/// Probes well-known OS font directories for a handful of local `.ttf`/`.otf`
/// files without scanning entire disks or adding plugin dependencies.
List<SystemFontCandidate> discoverSystemFontsImpl() {
  final candidates = switch (Platform.operatingSystem) {
    'windows' => const <(String, String)>[
      ('Georgia (Windows)', r'C:\Windows\Fonts\georgia.ttf'),
      ('Consolas (Windows)', r'C:\Windows\Fonts\consola.ttf'),
      ('Segoe UI (Windows)', r'C:\Windows\Fonts\segoeui.ttf'),
      ('Cambria (Windows)', r'C:\Windows\Fonts\cambriab.ttf'),
    ],
    'macos' => const <(String, String)>[
      ('Georgia (macOS)', '/System/Library/Fonts/Supplemental/Georgia.ttf'),
      ('Menlo / SF Mono', '/System/Library/Fonts/SFNSMono.ttf'),
      ('Arial (macOS)', '/System/Library/Fonts/Supplemental/Arial.ttf'),
    ],
    _ => const <(String, String)>[
      ('DejaVu Serif', '/usr/share/fonts/truetype/dejavu/DejaVuSerif.ttf'),
      (
        'DejaVu Sans Mono',
        '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
      ),
      (
        'Liberation Serif',
        '/usr/share/fonts/truetype/liberation/LiberationSerif-Regular.ttf',
      ),
    ],
  };

  return [
    for (final (label, path) in candidates)
      if (File(path).existsSync())
        SystemFontCandidate(label: label, path: path),
  ];
}

/// No-op on desktop IO runtimes.
Future<LoadedFontFile?> pickFromBrowserImpl() async => null;

/// Loads raw font bytes from [path] on desktop IO runtimes.
Future<LoadedFontFile> loadFromPathImpl(String path) async {
  final trimmed = path.trim().replaceAll('"', '');
  if (trimmed.isEmpty) {
    throw ArgumentError('Enter a path to a .ttf or .otf file.');
  }
  final file = File(trimmed);
  if (!await file.exists()) {
    throw FileSystemException('Font file not found', trimmed);
  }
  final bytes = await file.readAsBytes();
  if (bytes.length < 16) {
    throw const FormatException('Selected file is too small to be a font.');
  }
  final segments = trimmed.split(RegExp(r'[/\\]'));
  final name = segments.isNotEmpty && segments.last.isNotEmpty
      ? segments.last
      : trimmed;
  return LoadedFontFile(name: name, bytes: bytes);
}

/// Desktop drag-and-drop is handled via path input; returns a no-op cleanup.
VoidCallback attachWebDropListenerImpl({
  required ValueChanged<LoadedFontFile> onFontLoaded,
  required ValueChanged<String> onError,
}) => () {};
