import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:stream_channel/stream_channel.dart';

Future<void> hybridMain(StreamChannel<Object?> channel, Object? message) async {
  final fileName = message as String;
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
  channel.sink.add(base64Encode(file.readAsBytesSync()));
  await channel.sink.close();
}
