import 'dart:async';

/// Runs tests on the web, where Flutter uses its browser golden comparator.
Future<void> runTestExecutable(FutureOr<void> Function() testMain) async {
  await testMain();
}
