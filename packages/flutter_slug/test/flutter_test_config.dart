import 'dart:async';

import 'golden_config_io.dart'
    if (dart.library.js_interop) 'golden_config_web.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  configureSlugGoldens();
  await testMain();
}
