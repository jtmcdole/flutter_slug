import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:slug_test_fonts/slug_test_fonts.dart';
import 'package:stream_channel/stream_channel.dart';

Future<void> hybridMain(StreamChannel<Object?> channel, Object? message) async {
  final fileName = message as String;
  final fontUri = await Isolate.resolvePackageUri(
    SlugTestFonts.packageUri(fileName),
  );
  if (fontUri == null) {
    throw StateError(
      'Unable to resolve ${SlugTestFonts.packageUri(fileName)}.',
    );
  }
  final file = File.fromUri(fontUri);
  if (!file.existsSync()) {
    throw StateError('Missing test font asset: ${file.path}');
  }
  channel.sink.add(base64Encode(file.readAsBytesSync()));
  await channel.sink.close();
}
