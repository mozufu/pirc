import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/cache/snapshot_reads.dart';
import 'package:pirc_app/src/cache/snapshot_store.dart';
import 'package:pirc_app/src/connection/data.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';

const _scope = SnapshotScope(gateway: 'https://a.example', account: 'alice');

/// A Gateway with one capability answer.
class _Gateway implements Transport {
  @override
  TransportConfig get config =>
      TransportConfig(baseUri: Uri.parse('https://a.example/'));

  @override
  Future<ApiResponse> send(ApiRequest request) async => ApiResponse(
    200,
    utf8.encode(jsonEncode(capabilitiesJson())),
    headers: const {'content-type': 'application/json'},
  );

  @override
  Future<EventSocket> connectEvents(Uri target) => throw const NotConnected();

  @override
  void close() {}
}

void main() {
  test('a saved answer reads the same through the API as it did when it '
      'arrived', () async {
    final gateway = _Gateway();
    final recording = RecordingTransport(gateway);
    final live = await ApiClient(recording).get('/api/capabilities');
    final store = SnapshotStore.memory(appVersion: 'test');
    await store.write(_scope, 'capabilities', recording.toSnapshot());

    final saved = await store.read(_scope, 'capabilities');
    final replay = replayApi(saved!.data, gateway.config);
    expect(live, isNotNull);
    expect(await replay.get('/api/capabilities'), live);
    expect((await replay.capabilities()).apiVersion, isPositive);
    // What was not saved is not made up.
    await expectLater(replay.get('/api/pots'), throwsA(isA<NotConnected>()));
  });
}
