// What a proxy, a sign-in page or a captive portal answers in the Gateway's
// place is not the Gateway's: the saved content stays, with the reason.
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/activity/activity_data.dart';
import 'package:pirc_app/src/cache/snapshot_reads.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/data.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/activity_fixtures.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

ApiResponse _page(int status) => ApiResponse(
  status,
  utf8.encode('<!doctype html><title>Sign in</title>'),
  headers: const {'content-type': 'text/html'},
);

const _portal = 'a captive portal';

final _answers = <String, ApiResponse>{
  '502': _page(502),
  '503': _page(503),
  '504': const ApiResponse(504, []),
  _portal: _page(200),
  'a redirect': const ApiResponse(302, []),
};

/// Answers every request with its sign-in page.
class _Portal extends FakeGateway {
  @override
  Future<ApiResponse> answer(ApiRequest request) async => _page(200);
}

void main() {
  for (final MapEntry(key: name, value: answer) in _answers.entries) {
    appTest('$name keeps the saved list of sessions', (tester) async {
      final gateway = WorkFixture().install();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        location: '/work',
        reduceMotion: true,
      );
      final before = container.read(sessionsProvider).value!;
      expect(before, isNotEmpty);

      gateway.json['GET /api/sessions'] = (_) => answer;
      container.invalidate(sessionsProvider);
      await tester.pump(const Duration(seconds: 1));
      final after = container.read(sessionsProvider).value;
      expect(after!.map((s) => s.id), before.map((s) => s.id));
      expect(
        container.read(snapshotStaleProvider(SnapshotKeys.sessions)),
        isTrue,
      );
    });
  }

  appTest('a captive portal is not an old Gateway', (tester) async {
    final container = await pumpApp(
      tester,
      gateway: _Portal(),
      location: '/work',
      reduceMotion: true,
      settle: false,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(container.read(connectionProvider).phase, ConnectionPhase.offline);
  });

  appTest('Activity opened after a break shows the saved list', (tester) async {
    final gateway = WorkFixture().install();
    gateway.json['GET /api/activity'] = (_) => {
      'activity': [activityJson('a1', 'dm', 'p-butler', 'A saved entry', 1)],
    };
    final container = await pumpApp(
      tester,
      gateway: gateway,
      location: '/activity',
      reduceMotion: true,
    );
    const ActivityQuery query = (potId: null, kind: null);
    final saved = container.read(activityFeedProvider(query)).entries.length;
    expect(saved, 1);
    gateway.json['GET /api/activity'] = (_) => _page(502);
    container.invalidate(activityFeedProvider(query));
    final subscription = container.listen(
      activityFeedProvider(query),
      (_, _) {},
    );
    await tester.pump(const Duration(seconds: 1));
    final feed = container.read(activityFeedProvider(query));
    expect(feed.entries, hasLength(saved));
    expect(feed.error, isA<GatewayUnanswered>());
    subscription.close();
  });

  appTest('a start without the Gateway keeps the saved hosts', (tester) async {
    final gateway = WorkFixture().install(
      FakeGateway(capabilities: capabilitiesJson(offlineNodes: true)),
    );
    final container = await pumpApp(
      tester,
      gateway: gateway,
      location: '/work',
      reduceMotion: true,
    );
    final scope = container.read(snapshotIdentityProvider)!;
    final store = container.read(snapshotStoreProvider);
    container.listen(nodesProvider, (_, _) {});
    await tester.pump(const Duration(seconds: 1));
    expect(await store.read(scope, SnapshotKeys.nodes), isNotNull);

    // A start that asks without the Gateway's features, then finds nothing.
    Object? asked = #unanswered;
    final replay = FutureProvider<void>((ref) async {
      asked = await readSaved(
        ref,
        SnapshotKeys.nodes,
        (api) => DirectoryApi(api).nodes(),
      );
    });
    container.listen(replay, (_, _) {});
    await tester.pump(const Duration(seconds: 1));
    expect(asked, isNull);
    expect(await store.read(scope, SnapshotKeys.nodes), isNotNull);
  });

  appTest('without a network the status says so', (tester) async {
    final gateway = WorkFixture().install();
    final network = FakeNetworkHint();
    final container = await pumpApp(
      tester,
      gateway: gateway,
      location: '/work',
      reduceMotion: true,
      network: network,
    );
    network.set(false);
    gateway.connectErrors['/api/hints'] = const TransportException('away');
    gateway.socket('/api/hints')!.serverClose(1006);
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      container.read(appConnectionStateProvider),
      AppConnectionState.offline,
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.textContaining('No internet connection'), findsWidgets);
  });
}
