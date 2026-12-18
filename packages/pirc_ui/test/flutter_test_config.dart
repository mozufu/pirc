import 'dart:async';

import 'flutter_test_config_vm.dart'
    if (dart.library.js_interop) 'flutter_test_config_web.dart'
    as config;

export 'flutter_test_config_vm.dart'
    if (dart.library.js_interop) 'flutter_test_config_web.dart';

/// Runs every test file with the VM golden comparator or the web setup.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  await config.runTestExecutable(testMain);
}
