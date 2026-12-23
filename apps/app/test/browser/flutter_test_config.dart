import 'dart:async';

/// Tests of this folder run in a browser (`flutter test --platform chrome`),
/// where the golden comparator of the folder above does not compile. They
/// compare no images.
Future<void> testExecutable(FutureOr<void> Function() testMain) async =>
    await testMain();
