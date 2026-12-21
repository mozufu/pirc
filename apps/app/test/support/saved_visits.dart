import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/cache/snapshot_reads.dart';
import 'package:pirc_app/src/cache/snapshot_store.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_client/pirc_client.dart';

import 'harness.dart';
import 'work_fixtures.dart';

/// Two visits of the app to the same Gateway: the first reads and saves, the
/// second starts with what the first saved and a Gateway that does not answer.

/// What the first visit left behind: the preferences (with the identity of the
/// saved answers) and the snapshot backend.
class LastVisit {
  LastVisit(this.backend, this.saved);

  final MemorySnapshotBackend backend;
  final Saved saved;
}

/// Opens the app at [location] against [gateway], lets it settle (the lists
/// are saved on the way), runs [then], and closes the app.
Future<LastVisit> firstVisit(
  WidgetTester tester,
  FakeGateway gateway,
  String location, {
  Future<void> Function(ProviderContainer container)? then,
}) async {
  final backend = MemorySnapshotBackend();
  final container = await pumpApp(
    tester,
    gateway: gateway,
    location: location,
    width: 375,
    height: 1600,
    reduceMotion: true,
    overrides: [
      persistentSnapshotBackendProvider.overrideWithValue(backend),
      clockProvider.overrideWithValue(() => fixedNow),
    ],
  );
  await tester.pumpAndSettle();
  await then?.call(container);
  final prefs = container.read(sharedPreferencesProvider);
  final kept = <String, Object>{
    for (final key in prefs.getKeys()) key: prefs.get(key)!,
  };
  await disposeApp(tester);
  return LastVisit(backend, Saved(prefs: kept));
}

/// Opens the app again at [location] with what [last] saved.
Future<ProviderContainer> nextVisit(
  WidgetTester tester,
  LastVisit last,
  FakeGateway gateway,
  String location, {
  double width = 375,
  double? height,
  FakeNetworkHint? network,
}) => pumpApp(
  tester,
  gateway: gateway,
  saved: last.saved,
  location: location,
  width: width,
  height: height ?? 1600,
  reduceMotion: true,
  network: network,
  overrides: [
    persistentSnapshotBackendProvider.overrideWithValue(last.backend),
    clockProvider.overrideWithValue(() => fixedNow),
  ],
);

/// A Gateway that does not answer.
FakeGateway unreachableGateway() =>
    FakeGateway()..sendError = const TransportException('down');

/// A Gateway that holds the reads of one path until told to answer.
class HeldRead extends FakeGateway {
  HeldRead(this.path, this.hold);

  final String path;
  final Completer<void> hold;

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (request.method == 'GET' && request.path == path) await hold.future;
    return super.answer(request);
  }
}
