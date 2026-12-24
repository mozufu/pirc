import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:pirc_app/src/connection/storage.dart';

/// Not part of the app. `macos_keychain_proof.sh` builds this in place of
/// lib/main.dart, so it runs with the app's entitlements, signature, plugins
/// and secret store, and shows what a new start of the app finds.
///
/// `PIRC_PROBE` lists the steps (`read`, `write`, `delete`) and
/// `PIRC_PROBE_VALUE` is the value written and expected. It uses a key of its
/// own, never the device token's, and prints no value.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const store = SecureSecretStore();
  const key = 'keychainProbe';
  final value = Platform.environment['PIRC_PROBE_VALUE'] ?? '';
  final steps = Platform.environment['PIRC_PROBE']?.split(',') ?? const [];
  for (final step in steps) {
    var result = 'ok';
    try {
      switch (step) {
        case 'read':
          final found = await store.read(key);
          result = found == null
              ? 'absent'
              : found == value
              ? 'match'
              : 'other';
        case 'write':
          await store.write(key, value);
        case 'delete':
          await store.delete(key);
        default:
          result = 'unknown step';
      }
    } on PlatformException catch (error) {
      result = 'error ${error.details}';
    }
    stdout.writeln('probe $step: $result');
    await stdout.flush();
  }
  exit(0);
}
