import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'src/app.dart';
import 'src/build_variant.dart';
import 'src/cache/snapshot_reads.dart';
import 'src/connection/storage.dart';
import 'src/diagnostics/diagnostic_storage.dart';
import 'src/diagnostics/diagnostics.dart';
import 'src/diagnostics/startup_timings.dart';
import 'src/platform/time_zone.dart';

Future<void> main() async {
  // Starts the launch clock before anything else runs.
  launchClock.start();
  resolveBuildVariant();
  WidgetsFlutterBinding.ensureInitialized();
  // Before anything else can fail, so a failing start is in the record.
  final diagnostics = Diagnostics()..installErrorHooks();
  installRenderer();
  // Android 12+ reports AVIF support (M8 step 7); elsewhere this does nothing.
  await NativeRasterImages.loadCapabilities();
  final preferences = await SharedPreferences.getInstance();
  // Where saved answers are kept (files, or IndexedDB on the Web); null
  // keeps them in memory.
  final snapshots = await openSnapshotBackend();
  final diagnosticStorage = await openDiagnosticStorage();
  final timeZone = await readDeviceZone();
  runApp(
    ProviderScope(
      // Lists read again on hints and offer "Try again"; no timed retries.
      retry: noRetry,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        persistentSnapshotBackendProvider.overrideWithValue(snapshots),
        diagnosticsInstanceProvider.overrideWithValue(diagnostics),
        diagnosticStorageProvider.overrideWithValue(diagnosticStorage),
        initialDeviceZoneProvider.overrideWithValue(timeZone),
      ],
      child: const PircApp(),
    ),
  );
}
