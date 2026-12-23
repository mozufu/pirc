import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pirc_app/src/calendar/calendar_screen.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_app/src/connection/pairing.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/work/session_controller.dart';
import 'package:pirc_app/src/work/timeline.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';

const _link = 'pirc://pair?url=https%3A%2F%2Fgateway.test&token=new-token';

Future<void> _pairWith(WidgetTester tester, String link) async {
  if (find.byKey(const Key('pairing-link')).evaluate().isEmpty) {
    await openPairingLink(tester);
  }
  await tester.enterText(find.byKey(const Key('pairing-link')), link);
  await tester.tap(find.text('Pair'));
  await tester.pumpAndSettle();
}

const _workBinding = {
  'version': 1,
  'membership': {'revision': 3, 'legacyWorkspaceId': 'm3air:notes'},
  'execution': {
    'generation': 7,
    'workspaceId': 'm3air:notes',
    'nodeId': null,
    'modeId': 'default',
  },
};

const _workModels = [
  {
    'provider': 'anthropic',
    'id': 'opus',
    'name': 'Opus',
    'reasoning': true,
    'thinkingLevels': ['low', 'medium', 'high', 'max'],
  },
];

/// A Gateway whose capabilities request can be held to observe connecting.
class _HoldGateway extends FakeGateway {
  Completer<void>? holdCapabilities;
  Completer<void>? holdNextSnapshot;

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    final hold = holdCapabilities;
    if (hold != null &&
        request.method == 'GET' &&
        request.path == '/api/capabilities') {
      requests.add(request);
      await hold.future;
      return reply(200, capabilities);
    }
    final snapshotHold = holdNextSnapshot;
    if (snapshotHold != null &&
        request.method == 'GET' &&
        request.path == '/api/sessions/s2/snapshot') {
      holdNextSnapshot = null;
      await snapshotHold.future;
      return super.answer(request);
    }
    return super.answer(request);
  }
}

class _WorkFixture {
  _WorkFixture({int historyCount = 30}) : gateway = _HoldGateway() {
    final s = FixtureSession('joined-mid-stream.json');
    session = s;
    (s.snapshot['session']! as Map)['binding'] = _workBinding;
    s.snapshot['agent'] = {
      'model': {'provider': 'anthropic', 'id': 'opus'},
      'thinkingLevel': 'medium',
    };
    final history = s.snapshot['history']! as List;
    for (var i = 0; i < historyCount; i++) {
      history.add({
        'role': 'user',
        'content': 'History item $i',
        'timestamp': 1100 + i,
      });
    }
    s.install(gateway);
    gateway.json['GET /api/models'] = (_) => {'models': _workModels};
  }

  final _HoldGateway gateway;
  late final FixtureSession session;

  Iterable<ApiRequest> sent(String method, String path) =>
      gateway.sent(method, path);

  int get commandWrites => sent('POST', '/api/sessions/s2/commands').length;
}

class _ConnectionStateControl extends Notifier<AppConnectionState> {
  @override
  AppConnectionState build() => AppConnectionState.online;

  void set(AppConnectionState value) => state = value;
}

final _connectionStateControlProvider =
    NotifierProvider<_ConnectionStateControl, AppConnectionState>(
      _ConnectionStateControl.new,
    );

List<Object> _controlledConnection() => [
  appConnectionStateProvider.overrideWith(
    (ref) => ref.watch(_connectionStateControlProvider),
  ),
];

const _historyAnchor = 'History item 12';

Finder _historyFinder() =>
    find.textContaining(_historyAnchor, findRichText: true);

/// Types a draft with a non-collapsed selection, scrolls the timeline up to a
/// stable history item, and optionally opens the model sheet.
Future<Offset> _prepareWork(
  WidgetTester tester, {
  bool openModelSheet = true,
}) async {
  final field = find.byKey(const Key('composer-field'));
  await tester.tap(field);
  await tester.enterText(field, 'Keep this draft');
  await tester.pump();
  tester.widget<TextField>(field).controller!.selection = const TextSelection(
    baseOffset: 5,
    extentOffset: 9,
  );
  await tester.pump();
  final scrollable = find.descendant(
    of: find.byType(WorkTimeline),
    matching: find.byType(Scrollable),
  );
  await tester.drag(scrollable, const Offset(0, 600));
  await tester.pumpAndSettle();
  expect(_historyFinder(), findsOneWidget);
  final anchorTop = tester.getTopLeft(_historyFinder());
  if (openModelSheet) {
    await tester.tap(find.byKey(const Key('model-button')));
    await tester.pumpAndSettle();
    expect(find.text('Thinking'), findsOneWidget);
  }
  return anchorTop;
}

void _expectDraftKept(WidgetTester tester) {
  final field = tester.widget<TextField>(
    find.byKey(const Key('composer-field')),
  );
  expect(field.controller!.text, 'Keep this draft');
  expect(
    field.controller!.selection,
    const TextSelection(baseOffset: 5, extentOffset: 9),
  );
}

bool _focusInComposer() =>
    FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<TextField>() !=
    null;

double _slotHeight(WidgetTester tester) =>
    tester.getSize(find.byKey(const Key('connection-hint-slot'))).height;

Finder _bannerInSlotText(String text) => find.descendant(
  of: find.byType(ConnectionBanner),
  matching: find.text(text),
);

double _bannerOpacity(WidgetTester tester) => tester
    .widget<Opacity>(
      find.ancestor(
        of: find.byType(ConnectionBanner),
        matching: find.byType(Opacity),
      ),
    )
    .opacity;

void main() {
  group('pairing links', () {
    test('a v1 link gives the origin and the token', () {
      final link = PairingLink.parse(_link)!;
      expect(link.gateway, Uri.parse('https://gateway.test/'));
      expect(link.token, 'new-token');
    });

    test('anything else is refused', () {
      for (final text in [
        '',
        'https://gateway.test',
        'pirc://pair?url=https%3A%2F%2Fgateway.test',
        'pirc://pair?token=t',
        'pirc://other?url=https%3A%2F%2Fgateway.test&token=t',
        'pirc://pair?url=ftp%3A%2F%2Fgateway.test&token=t',
        'pirc://pair?url=https%3A%2F%2Fgateway.test%2Fapi&token=t',
        'pirc://pair?url=https%3A%2F%2Fu%3Ap%40gateway.test&token=t',
      ]) {
        expect(PairingLink.parse(text), isNull, reason: text);
      }
    });
  });

  testWidgets('an unpaired device opens the pairing page', (tester) async {
    await pumpApp(tester, gateway: FakeGateway(), saved: Saved.unpaired());
    expect(find.text('Pair this device'), findsOneWidget);
  });

  testWidgets('a valid link is checked, then saved, then connects', (
    tester,
  ) async {
    final gateway = FakeGateway();
    final saved = Saved.unpaired();
    final container = await pumpApp(tester, gateway: gateway, saved: saved);
    await _pairWith(tester, _link);
    expect(saved.secrets.values[deviceTokenKey], 'new-token');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(PrefKeys.gatewayUrl), 'https://gateway.test/');
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
    expect(find.text('Pair this device'), findsNothing);
    // The token was checked with connect() before it was saved.
    expect(gateway.configs.first.baseUri, Uri.parse('https://gateway.test/'));
    expect(await gateway.tokens.first!.read(), 'new-token');
  });

  testWidgets('a failed save keeps the link for retry', (tester) async {
    final gateway = FakeGateway();
    final secrets = _FlakySecrets();
    final container = await pumpApp(
      tester,
      gateway: gateway,
      saved: Saved.unpaired(),
      platformSecrets: true,
      overrides: [secretStoreProvider.overrideWithValue(secrets)],
    );
    await _pairWith(tester, _link);
    expect(secrets.writes, 1);
    expect(find.text('Pairing failed.'), findsOneWidget);
    expect(find.byKey(const Key('pairing-link')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('pairing-link')))
          .controller!
          .text,
      _link,
    );
    final submit = find.byKey(const Key('pairing-submit'));
    expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
    expect(find.text('Paired'), findsNothing);
    expect(container.read(connectionProvider).phase, ConnectionPhase.unpaired);
    expect(await secrets.read(deviceTokenKey), isNull);

    secrets.failWrites = false;
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(secrets.writes, 2);
    expect(await secrets.read(deviceTokenKey), 'new-token');
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(PrefKeys.gatewayUrl), 'https://gateway.test/');
  });

  testWidgets('Pair ignores a second attempt while checking', (tester) async {
    final gateway = _HoldGateway();
    final saved = Saved.unpaired();
    final container = await pumpApp(tester, gateway: gateway, saved: saved);
    await openPairingLink(tester);
    await tester.enterText(find.byKey(const Key('pairing-link')), _link);
    final hold = Completer<void>();
    gateway.holdCapabilities = hold;
    final submit = find.byKey(const Key('pairing-submit'));
    await tester.tap(submit);
    await tester.tap(submit);
    await tester.pump();
    expect(find.text('Checking…'), findsOneWidget);
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    expect(gateway.sent('GET', '/api/capabilities'), hasLength(1));
    expect(find.text('Paired'), findsNothing);
    expect(find.text('Paired and connected'), findsNothing);

    unawaited(container.read(pairingProvider.notifier).submit(_link));
    await tester.pump();
    expect(gateway.sent('GET', '/api/capabilities'), hasLength(1));

    gateway.holdCapabilities = null;
    hold.complete();
    await tester.pumpAndSettle();
    expect(gateway.sent('GET', '/api/capabilities'), hasLength(2));
    expect(saved.secrets.values[deviceTokenKey], 'new-token');
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
  });

  testWidgets('a saved pairing stays on Pair while connecting', (tester) async {
    final gateway = _PairingRouteGateway();
    final saved = Saved.unpaired();
    final hold = Completer<void>();
    gateway
      ..holdCapabilityCall = 2
      ..holdAtCapability = hold;
    final container = await pumpApp(tester, gateway: gateway, saved: saved);
    await openPairingLink(tester);
    await tester.enterText(find.byKey(const Key('pairing-link')), _link);
    await tester.tap(find.byKey(const Key('pairing-submit')));
    for (var i = 0; i < 20 && gateway.capabilitiesCalls < 2; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    await tester.pump();
    expect(gateway.capabilitiesCalls, 2);
    expect(
      container.read(connectionProvider).phase,
      ConnectionPhase.connecting,
    );
    expect(container.read(routerProvider).state.uri.path, '/pair');
    expect(find.byType(LoadingOverlay), findsOneWidget);
    expect(
      tester
          .widget<PircPotAvatar>(find.byType(PircPotAvatar))
          .presentation
          .mood,
      PotMood.thinking,
    );
    expect(find.byType(PircProgress), findsNothing);
    expect(find.byKey(const Key('pairing-submit')), findsNothing);
    expect(
      find.byKey(const Key('pairing-link'), skipOffstage: false),
      findsNothing,
    );
    expect(find.text('Paired'), findsNothing);
    expect(find.text('Paired and connected'), findsNothing);
    expect(saved.secrets.values[deviceTokenKey], 'new-token');

    hold.complete();
    await tester.pumpAndSettle();
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
    expect(container.read(routerProvider).state.uri.path, '/chat');
    expect(saved.secrets.values[deviceTokenKey], 'new-token');
  });

  testWidgets('a saved pairing that fails while connecting keeps its offline '
      'retry', (tester) async {
    final hold = Completer<void>();
    final gateway = _PairingRouteGateway()
      ..holdCapabilityCall = 2
      ..holdAtCapability = hold
      ..failCapabilities = true
      ..failFromCapability = 2;
    final saved = Saved.unpaired();
    final container = await pumpApp(tester, gateway: gateway, saved: saved);
    await openPairingLink(tester);
    await tester.enterText(find.byKey(const Key('pairing-link')), _link);
    await tester.tap(find.byKey(const Key('pairing-submit')));
    for (var i = 0; i < 20 && gateway.capabilitiesCalls < 2; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    await tester.pump();
    expect(gateway.capabilitiesCalls, 2);
    expect(
      container.read(connectionProvider).phase,
      ConnectionPhase.connecting,
    );
    expect(find.byType(LoadingOverlay), findsOneWidget);
    expect(container.read(routerProvider).state.uri.path, '/pair');
    expect(saved.secrets.values[deviceTokenKey], 'new-token');

    hold.complete();
    await tester.pumpAndSettle();
    expect(container.read(connectionProvider).phase, ConnectionPhase.offline);
    expect(container.read(routerProvider).state.uri.path, '/pair');
    expect(find.byKey(const Key('pairing-status')), findsOneWidget);
    expect(find.text('The Gateway could not be reached.'), findsOneWidget);
    final retry = find.byKey(const Key('pairing-retry'));
    expect(retry, findsOneWidget);
    expect(tester.widget(retry), isA<FilledButton>());
    expect(find.byKey(const Key('pairing-submit')), findsNothing);
    expect(
      find.byKey(const Key('pairing-link'), skipOffstage: false),
      findsNothing,
    );
    expect(find.text('Paired'), findsNothing);
    expect(find.text('Paired and connected'), findsNothing);
    expect(saved.secrets.values[deviceTokenKey], 'new-token');
    expect(gateway.capabilitiesCalls, 2);

    gateway.failCapabilities = false;
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(gateway.capabilitiesCalls, 3);
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
    expect(container.read(routerProvider).state.uri.path, '/chat');
    expect(saved.secrets.values[deviceTokenKey], 'new-token');
  });

  testWidgets('an offline saved pairing retries the connection only', (
    tester,
  ) async {
    final gateway = _PairingRouteGateway()
      ..failCapabilities = true
      ..failFromCapability = 2;
    final saved = Saved.unpaired();
    final container = await pumpApp(tester, gateway: gateway, saved: saved);
    await openPairingLink(tester);
    await tester.enterText(find.byKey(const Key('pairing-link')), _link);
    await tester.tap(find.byKey(const Key('pairing-submit')));
    for (var i = 0; i < 20; i++) {
      if (container.read(connectionProvider).phase == ConnectionPhase.offline) {
        break;
      }
      await tester.pump(const Duration(milliseconds: 10));
    }
    await tester.pump();
    expect(container.read(connectionProvider).phase, ConnectionPhase.offline);
    expect(container.read(routerProvider).state.uri.path, '/pair');
    expect(find.text('The Gateway could not be reached.'), findsOneWidget);
    final retry = find.byKey(const Key('pairing-retry'));
    expect(retry, findsOneWidget);
    expect(tester.widget(retry), isA<FilledButton>());
    expect(find.byKey(const Key('pairing-submit')), findsNothing);
    expect(
      find.byKey(const Key('pairing-link'), skipOffstage: false),
      findsNothing,
    );
    expect(find.text('Paired'), findsNothing);
    expect(find.text('Paired and connected'), findsNothing);
    expect(gateway.capabilitiesCalls, 2);
    expect(saved.secrets.values[deviceTokenKey], 'new-token');

    gateway.failCapabilities = false;
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(gateway.capabilitiesCalls, 3);
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
    expect(container.read(routerProvider).state.uri.path, '/chat');
    expect(saved.secrets.values[deviceTokenKey], 'new-token');
  });

  testWidgets('a wrong link says so and saves nothing', (tester) async {
    final saved = Saved.unpaired();
    final gateway = FakeGateway();
    await pumpApp(tester, gateway: gateway, saved: saved);
    await _pairWith(tester, 'https://gateway.test/pair');
    expect(find.text('This is not a pairing link.'), findsOneWidget);
    expect(saved.secrets.values, isEmpty);
    expect(gateway.requests, isEmpty);
  });

  testWidgets('a refused token (401) is not saved', (tester) async {
    final saved = Saved.unpaired();
    await pumpApp(
      tester,
      gateway: _Refusing(401, 'unauthenticated'),
      saved: saved,
    );
    await _pairWith(tester, _link);
    expect(
      find.text('The Gateway did not accept this link. Create a new one.'),
      findsOneWidget,
    );
    expect(saved.secrets.values, isEmpty);
  });

  testWidgets('a Gateway that refuses this build (426) says to update', (
    tester,
  ) async {
    final saved = Saved.unpaired();
    await pumpApp(
      tester,
      gateway: _Refusing(426, 'client_upgrade_required'),
      saved: saved,
    );
    await _pairWith(tester, _link);
    expect(
      find.text('This app is too old for the Gateway. Update the app.'),
      findsOneWidget,
    );
    expect(saved.secrets.values, isEmpty);
  });

  testWidgets('close code 4401 on the hint socket removes the token', (
    tester,
  ) async {
    final gateway = FakeGateway();
    final saved = Saved();
    final container = await pumpApp(tester, gateway: gateway, saved: saved);
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
    gateway.socket('/api/hints')!.serverClose(4401);
    await tester.pumpAndSettle();
    expect(saved.secrets.values.containsKey(deviceTokenKey), isFalse);
    expect(container.read(connectionProvider).phase, ConnectionPhase.unpaired);
    expect(find.text('Pair this device'), findsOneWidget);
  });

  testWidgets('a 401 on an ordinary read removes the token and pairs again', (
    tester,
  ) async {
    final gateway = FakeGateway();
    gateway.json['GET /api/sessions'] = (_) => apiError(401, 'unauthenticated');
    final saved = Saved();
    final container = await pumpApp(tester, gateway: gateway, saved: saved);
    await tester.pumpAndSettle();
    expect(gateway.sent('GET', '/api/sessions'), isNotEmpty);
    expect(saved.secrets.values.containsKey(deviceTokenKey), isFalse);
    expect(container.read(connectionProvider).phase, ConnectionPhase.unpaired);
    expect(find.text('Pair this device'), findsOneWidget);
  });

  testWidgets('a 426 on an ordinary read shows the update page', (
    tester,
  ) async {
    final gateway = FakeGateway();
    gateway.json['GET /api/sessions'] = (_) =>
        apiError(426, 'client_upgrade_required');
    final saved = Saved();
    final container = await pumpApp(tester, gateway: gateway, saved: saved);
    await tester.pumpAndSettle();
    expect(
      container.read(connectionProvider).phase,
      ConnectionPhase.upgradeRequired,
    );
    expect(find.text('Update the app'), findsOneWidget);
    // The token stays: only the build is too old.
    expect(saved.secrets.values.containsKey(deviceTokenKey), isTrue);
  });

  testWidgets('a 426 at start shows the blocking update page', (tester) async {
    await pumpApp(tester, gateway: _Refusing(426, 'client_upgrade_required'));
    expect(find.text('Update the app'), findsOneWidget);
  });

  testWidgets('the Web build has no pairing page and no token', (tester) async {
    final gateway = FakeGateway();
    final container = await pumpApp(
      tester,
      gateway: gateway,
      saved: Saved.unpaired(),
      web: true,
    );
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
    expect(gateway.tokens.single, isNull);
    expect(find.text('Pair this device'), findsNothing);
  });

  testWidgets('an unreachable Gateway shows the offline bar and retries', (
    tester,
  ) async {
    final gateway = FakeGateway()..sendError = const TransportException('down');
    final container = await pumpApp(
      tester,
      gateway: gateway,
      location: '/work',
      settle: false,
    );
    await tester.pump();
    await tester.pump();
    expect(container.read(connectionProvider).phase, ConnectionPhase.offline);
    expect(
      find.text(
        'Not connected to the Gateway. What you see may be out of date.',
      ),
      findsOneWidget,
    );
    gateway.sendError = null;
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
    expect(
      find.text(
        'Not connected to the Gateway. What you see may be out of date.',
      ),
      findsNothing,
    );
  });

  testWidgets('the hint socket reconnecting shows the bar; hints bump lists', (
    tester,
  ) async {
    final gateway = FakeGateway();
    final container = await pumpApp(tester, gateway: gateway);
    final hints = gateway.socket('/api/hints')!;
    expect(hints.target.queryParameters.keys.toSet(), appHintKinds);
    expect(
      appHintKinds,
      containsAll([
        'threads',
        'activity',
        'budgetRequests',
        'notifications',
        'causalRoots',
      ]),
    );
    final before = container.read(hintRevisionsProvider);
    expect(before['sessions_changed'], 1, reason: 'the open reads everything');
    hints.push({'type': 'sessions_changed'});
    await tester.pump();
    expect(container.read(hintRevisionsProvider)['sessions_changed'], 2);
    expect(container.read(hintRevisionsProvider)['pots_changed'], 1);
    hints.push({'type': 'threads_changed'});
    await tester.pump();
    expect(container.read(hintRevisionsProvider)['threads_changed'], 2);
    hints.serverClose(1006);
    await tester.pump();
    // The bar, and the Chat tab's title line.
    expect(
      find.descendant(
        of: find.byType(ConnectionBanner),
        matching: find.text('Reconnecting…'),
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Reconnecting…'), findsNothing);
    expect(container.read(hintRevisionsProvider)['pots_changed'], 2);
  });

  testWidgets(
    'a Gateway that lists no hint kinds is asked for the base kinds only',
    (tester) async {
      final gateway = FakeGateway(
        capabilities: capabilitiesJson(hintKinds: null),
      );
      await pumpApp(tester, gateway: gateway);
      final kinds = gateway.socket('/api/hints')!.target.queryParameters.keys;
      expect(kinds.toSet(), baseHintKinds);
      expect(kinds, isNot(contains('updates')));
      expect(kinds, isNot(contains('devices')));
    },
  );

  testWidgets('a Gateway that lists its hint kinds is asked for those only', (
    tester,
  ) async {
    final gateway = FakeGateway(
      capabilities: capabilitiesJson(
        hintKinds: {...baseHintKinds, 'updates', 'someFutureKind'},
      ),
    );
    await pumpApp(tester, gateway: gateway);
    expect(gateway.socket('/api/hints')!.target.queryParameters.keys.toSet(), {
      ...baseHintKinds,
      'updates',
    });
  });

  testWidgets(
    'a hint socket closed with 4400 leaves Connected and reconnects',
    (tester) async {
      final gateway = FakeGateway();
      final container = await pumpApp(tester, gateway: gateway);
      expect(
        container.read(appConnectionStateProvider),
        AppConnectionState.online,
      );
      int hintSockets() => gateway.sockets
          .where((socket) => socket.target.path == '/api/hints')
          .length;

      expect(hintSockets(), 1);
      gateway.socket('/api/hints')!.serverClose(4400);
      await tester.pump();
      expect(
        container.read(appConnectionStateProvider),
        AppConnectionState.reconnecting,
      );
      expect(container.read(hintsProvider), EventConnectionState.waiting);
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      await tester.pump(const Duration(seconds: 2));
      expect(hintSockets(), 2, reason: 'the hint socket is opened again');
      expect(
        container.read(appConnectionStateProvider),
        AppConnectionState.online,
      );
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'language, appearance, text size and start tab survive a restart',
    (tester) async {
      final gateway = FakeGateway();
      final container = await pumpApp(tester, gateway: gateway);
      container.read(languageProvider.notifier).select('zh-TW');
      container.read(themeModeProvider.notifier).select(ThemeMode.dark);
      container.read(textScaleProvider.notifier).select(1.15);
      container.read(startTabProvider.notifier).select('/calendar');
      final prefs = await SharedPreferences.getInstance();
      final values = {for (final key in prefs.getKeys()) key: prefs.get(key)!};
      await tester.pumpWidget(const SizedBox());
      final again = await pumpApp(
        tester,
        gateway: gateway,
        saved: Saved(prefs: values),
      );
      expect(again.read(languageProvider), 'zh-TW');
      expect(again.read(themeModeProvider), ThemeMode.dark);
      expect(again.read(textScaleProvider), 1.15);
      expect(
        find.byType(CalendarScreen),
        findsOneWidget,
        reason: 'opens on Calendar',
      );
      expect(find.text('月'), findsOneWidget, reason: 'in Chinese');
    },
  );

  group('connection frame', () {
    appTest('without a hint the slot is zero and keeps the top inset', (
      tester,
    ) async {
      final fixture = _WorkFixture();
      await pumpApp(
        tester,
        gateway: fixture.gateway,
        location: '/work?open=s2',
        overrides: _controlledConnection(),
      );
      tester.view.padding = const FakeViewPadding(top: 24);
      await tester.pump();

      expect(_slotHeight(tester), 0);
      expect(find.byType(ConnectionBanner), findsNothing);
      final content = find.byType(AdaptiveScaffold).first;
      expect(tester.getTopLeft(content).dy, 0);
      expect(MediaQuery.paddingOf(tester.element(content)).top, 24);
    });

    appTest('a hint handles the top inset once and pushes content below it', (
      tester,
    ) async {
      final fixture = _WorkFixture();
      final container = await pumpApp(
        tester,
        gateway: fixture.gateway,
        location: '/work?open=s2',
        overrides: _controlledConnection(),
      );
      tester.view.padding = const FakeViewPadding(top: 24);
      await tester.pump();
      final control = container.read(_connectionStateControlProvider.notifier);

      control.set(AppConnectionState.offline);
      await tester.pump();
      await tester.pump(PircMotion.standard);

      expect(find.byType(ConnectionBanner), findsOneWidget);
      final banner = tester.getRect(find.byType(ConnectionBanner));
      expect(banner.top, 0);
      expect(_slotHeight(tester), closeTo(banner.height, 0.01));
      final bannerText = tester.getTopLeft(
        find.descendant(
          of: find.byType(ConnectionBanner),
          matching: find.text(
            'Not connected to the Gateway. What you see may be out of date.',
          ),
        ),
      );
      // 24 top inset + 8 vertical stack: the banner has no second safe area.
      expect(bannerText.dy, closeTo(24 + PircSpacing.stackSm, 0.5));
      final content = find.byType(AdaptiveScaffold).first;
      expect(tester.getTopLeft(content).dy, closeTo(banner.height, 0.01));
      expect(MediaQuery.paddingOf(tester.element(content)).top, 0);

      control.set(AppConnectionState.online);
      await tester.pump();
      await tester.pump(PircMotion.standard);
      expect(_slotHeight(tester), 0);
      expect(find.byType(ConnectionBanner), findsNothing);
      expect(tester.getTopLeft(content).dy, 0);
      expect(MediaQuery.paddingOf(tester.element(content)).top, 24);
    });

    appTest('the hint slot expands, reverses and keeps its last text on exit', (
      tester,
    ) async {
      final fixture = _WorkFixture();
      final container = await pumpApp(
        tester,
        gateway: fixture.gateway,
        location: '/work?open=s2',
        overrides: _controlledConnection(),
      );
      final control = container.read(_connectionStateControlProvider.notifier);
      const offline =
          'Not connected to the Gateway. What you see may be out of date.';
      const reconnecting = 'Reconnecting…';

      control.set(AppConnectionState.offline);
      await tester.pump();
      expect(_slotHeight(tester), 0, reason: 'the expand starts clipped');
      final natural = tester.getSize(find.byType(ConnectionBanner)).height;
      expect(natural, greaterThan(0));
      await tester.pump(PircMotion.standard ~/ 2);
      expect(
        _slotHeight(tester),
        closeTo(natural * PircMotion.standardCurve.transform(0.5), 0.01),
      );
      expect(_bannerInSlotText(offline), findsOneWidget);
      expect(_bannerOpacity(tester), 1);
      await tester.pump(PircMotion.standard);
      expect(_slotHeight(tester), closeTo(natural, 0.01));

      // Exit keeps the last text while the slot collapses, then removes it.
      control.set(AppConnectionState.online);
      await tester.pump();
      expect(_slotHeight(tester), closeTo(natural, 0.01));
      expect(_bannerInSlotText(offline), findsOneWidget);
      await tester.pump(PircMotion.standard ~/ 2);
      expect(
        _slotHeight(tester),
        closeTo(natural * (1 - PircMotion.standardCurve.transform(0.5)), 0.01),
      );
      expect(_bannerInSlotText(offline), findsOneWidget);
      await tester.pump(PircMotion.standard);
      expect(_slotHeight(tester), 0);
      expect(find.byType(ConnectionBanner), findsNothing);
      expect(find.text(offline), findsNothing);

      // Reverse while opening: the height returns toward zero and still keeps
      // the last text until it reaches it.
      control.set(AppConnectionState.offline);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final opening = _slotHeight(tester);
      expect(opening, greaterThan(0));
      expect(opening, lessThan(natural));
      control.set(AppConnectionState.online);
      await tester.pump();
      await tester.pump(PircMotion.standard ~/ 2);
      final reversing = _slotHeight(tester);
      expect(reversing, greaterThan(0));
      expect(reversing, lessThan(opening));
      expect(_bannerInSlotText(offline), findsOneWidget);
      await tester.pump(PircMotion.standard);
      expect(_slotHeight(tester), 0);
      expect(find.byType(ConnectionBanner), findsNothing);

      // Reconnecting changing to offline must not close the slot first.
      control.set(AppConnectionState.reconnecting);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final beforeOffline = _slotHeight(tester);
      control.set(AppConnectionState.offline);
      await tester.pump();
      expect(_slotHeight(tester), greaterThanOrEqualTo(beforeOffline - 0.01));
      expect(_bannerInSlotText(offline), findsOneWidget);
      expect(_bannerInSlotText(reconnecting), findsNothing);
      await tester.pump(PircMotion.standard ~/ 2);
      final grown = _slotHeight(tester);
      expect(grown, greaterThan(beforeOffline));
      expect(grown, lessThan(natural));
      await tester.pump(PircMotion.standard);
      expect(_slotHeight(tester), closeTo(natural, 0.01));
      expect(_bannerInSlotText(offline), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ConnectionBanner),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Semantics && widget.properties.liveRegion == true,
          ),
        ),
        findsOneWidget,
      );
    });

    appTest('reduced motion fades linearly without moving the slot', (
      tester,
    ) async {
      final fixture = _WorkFixture();
      final container = await pumpApp(
        tester,
        gateway: fixture.gateway,
        location: '/work?open=s2',
        reduceMotion: true,
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.motion: 'reduced',
          },
        ),
        overrides: _controlledConnection(),
      );
      final control = container.read(_connectionStateControlProvider.notifier);
      const offline =
          'Not connected to the Gateway. What you see may be out of date.';

      control.set(AppConnectionState.offline);
      await tester.pump();
      expect(find.byType(ConnectionBanner), findsOneWidget);
      final fullHeight = tester.getSize(find.byType(ConnectionBanner)).height;
      expect(_slotHeight(tester), closeTo(fullHeight, 0.01));
      expect(_bannerOpacity(tester), 0);
      // The system disableAnimations flag is on; the 150 ms fade must not be
      // shortened to Flutter's default 5% scale.
      await tester.pump(const Duration(milliseconds: 75));
      expect(_bannerOpacity(tester), closeTo(0.5, 0.02));
      expect(_slotHeight(tester), closeTo(fullHeight, 0.01));
      await tester.pump(const Duration(milliseconds: 75));
      expect(_bannerOpacity(tester), 1);
      expect(_slotHeight(tester), closeTo(fullHeight, 0.01));

      control.set(AppConnectionState.online);
      await tester.pump();
      expect(_slotHeight(tester), closeTo(fullHeight, 0.01));
      expect(_bannerOpacity(tester), 1);
      expect(find.text(offline), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 75));
      expect(_bannerOpacity(tester), closeTo(0.5, 0.02));
      expect(_slotHeight(tester), closeTo(fullHeight, 0.01));
      expect(find.text(offline), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 75));
      expect(_slotHeight(tester), 0);
      expect(find.byType(ConnectionBanner), findsNothing);
    });

    appTest('motion off jumps to the end state, including midway', (
      tester,
    ) async {
      final fixture = _WorkFixture();
      final container = await pumpApp(
        tester,
        gateway: fixture.gateway,
        location: '/work?open=s2',
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.motion: 'full',
          },
        ),
        overrides: _controlledConnection(),
      );
      final control = container.read(_connectionStateControlProvider.notifier);
      control.set(AppConnectionState.offline);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(_slotHeight(tester), greaterThan(0));
      expect(_slotHeight(tester), lessThan(80));

      container
          .read(motionPreferenceProvider.notifier)
          .select(PircMotionPreference.off);
      await tester.pump();
      final full = tester.getSize(find.byType(ConnectionBanner)).height;
      expect(_slotHeight(tester), closeTo(full, 0.01));
      expect(_bannerOpacity(tester), 1);
      expect(
        find.text(
          'Not connected to the Gateway. What you see may be out of date.',
        ),
        findsOneWidget,
      );

      control.set(AppConnectionState.online);
      await tester.pump();
      expect(_slotHeight(tester), 0);
      expect(find.byType(ConnectionBanner), findsNothing);
    });

    appTest('cold start blocks with no buttons and reduced motion is static', (
      tester,
    ) async {
      final fixture = _WorkFixture();
      final hold = Completer<void>();
      fixture.gateway.holdCapabilities = hold;
      final container = await pumpApp(
        tester,
        gateway: fixture.gateway,
        location: '/work?open=s2',
        settle: false,
      );
      await tester.pump();
      expect(find.byType(LoadingOverlay), findsOneWidget);
      expect(find.byType(PircPotAvatar), findsNothing);
      expect(find.byType(PircProgress), findsOneWidget);
      expect(
        find.text('Reconnecting and fetching the latest state…'),
        findsOneWidget,
      );
      expect(
        find.text('No buttons are shown until the state is known.'),
        findsOneWidget,
      );
      expect(find.byType(ConnectionBanner), findsNothing);
      expect(find.byType(IconButton), findsNothing);
      expect(find.byType(TextButton), findsNothing);
      expect(find.byType(FilledButton), findsNothing);
      expect(find.byType(OutlinedButton), findsNothing);
      expect(
        find.byType(Scaffold),
        findsNothing,
        reason: 'the router is not mounted while first loading',
      );
      expect(
        container.read(connectionProvider).phase,
        ConnectionPhase.connecting,
      );
      expect(container.read(connectionProvider).connection, isNull);

      fixture.gateway.holdCapabilities = null;
      hold.complete();
      await tester.pumpAndSettle();
      expect(find.byType(LoadingOverlay), findsNothing);
      expect(find.byKey(const Key('composer-field')), findsOneWidget);
    });

    appTest('reduced-motion cold start uses a static indicator', (
      tester,
    ) async {
      final fixture = _WorkFixture();
      final hold = Completer<void>();
      fixture.gateway.holdCapabilities = hold;
      await pumpApp(
        tester,
        gateway: fixture.gateway,
        location: '/work?open=s2',
        settle: false,
        reduceMotion: true,
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.motion: 'full',
          },
        ),
      );
      await tester.pump();
      expect(find.byType(LoadingOverlay), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(PircProgress), findsOneWidget);
      final painter =
          tester
                  .widget<CustomPaint>(
                    find.descendant(
                      of: find.byType(PircProgress),
                      matching: find.byType(CustomPaint),
                    ),
                  )
                  .painter!
              as PircProgressPainter;
      expect(painter.fullCircle, isTrue);
      expect(find.byIcon(Icons.sync), findsNothing);
      fixture.gateway.holdCapabilities = null;
      hold.complete();
      await tester.pumpAndSettle();
    });

    appTest('a fatal gate clears the hint slot without an ordinary banner', (
      tester,
    ) async {
      final fixture = _WorkFixture();
      final container = await pumpApp(
        tester,
        gateway: fixture.gateway,
        location: '/work?open=s2',
      );
      expect(find.byKey(const Key('composer-field')), findsOneWidget);
      fixture.gateway.socket('/api/hints')!.serverClose(4401);
      await tester.pumpAndSettle();
      expect(find.text('Pair this device'), findsOneWidget);
      expect(find.byType(ConnectionBanner), findsNothing);
      expect(find.byType(LoadingOverlay), findsNothing);
      expect(_slotHeight(tester), 0);
      expect(container.read(connectionProvider).connection, isNull);
      expect(
        container.read(connectionProvider).phase,
        ConnectionPhase.unpaired,
      );
    });

    appTest('two rounds of reconnecting and offline keep work state', (
      tester,
    ) async {
      final fixture = _WorkFixture();
      final container = await pumpApp(
        tester,
        gateway: fixture.gateway,
        location: '/work?open=s2',
        overrides: _controlledConnection(),
      );
      final anchorTop = await _prepareWork(tester);
      final control = container.read(_connectionStateControlProvider.notifier);
      const offline =
          'Not connected to the Gateway. What you see may be out of date.';
      const reconnecting = 'Reconnecting…';
      final writesBefore = fixture.commandWrites;
      final requestsBefore = fixture.gateway.requests.length;
      final snapshotsBefore = fixture
          .sent('GET', '/api/sessions/s2/snapshot')
          .length;

      for (var round = 0; round < 2; round++) {
        control.set(AppConnectionState.reconnecting);
        await tester.pump();
        expect(find.byType(ConnectionBanner), findsOneWidget);
        expect(_bannerInSlotText(reconnecting), findsOneWidget);
        await tester.pump(PircMotion.standard);
        expect(_slotHeight(tester), greaterThan(0));
        expect(find.text('Thinking'), findsOneWidget);
        _expectDraftKept(tester);
        expect(tester.getTopLeft(_historyFinder()), anchorTop);

        control.set(AppConnectionState.offline);
        await tester.pump();
        final full = tester.getSize(find.byType(ConnectionBanner)).height;
        expect(_slotHeight(tester), closeTo(full, 0.01));
        expect(_bannerInSlotText(offline), findsOneWidget);
        await tester.pump(PircMotion.standard);
        expect(_slotHeight(tester), closeTo(full, 0.01));
        expect(find.text('Thinking'), findsOneWidget);
        _expectDraftKept(tester);
        expect(tester.getTopLeft(_historyFinder()), anchorTop);

        control.set(AppConnectionState.online);
        await tester.pump();
        expect(_bannerInSlotText(offline), findsOneWidget);
        await tester.pump(PircMotion.standard ~/ 2);
        expect(_slotHeight(tester), greaterThan(0));
        await tester.pump(PircMotion.standard);
        expect(find.byType(ConnectionBanner), findsNothing);
        expect(_slotHeight(tester), 0);
        expect(find.text('Thinking'), findsOneWidget);
        _expectDraftKept(tester);
        expect(tester.getTopLeft(_historyFinder()), anchorTop);
        expect(fixture.commandWrites, writesBefore);
        expect(fixture.gateway.requests.length, requestsBefore);
        expect(
          fixture.sent('GET', '/api/sessions/s2/snapshot').length,
          snapshotsBefore,
        );
      }
    });

    appTest(
      'a real hint socket reconnect keeps work state and writes nothing',
      (tester) async {
        final fixture = _WorkFixture();
        await pumpApp(
          tester,
          gateway: fixture.gateway,
          location: '/work?open=s2',
        );
        final anchorTop = await _prepareWork(tester);
        final writesBefore = fixture.commandWrites;
        final snapshotsBefore = fixture
            .sent('GET', '/api/sessions/s2/snapshot')
            .length;
        int hintSockets() => fixture.gateway.sockets
            .where((socket) => socket.target.path == '/api/hints')
            .length;
        expect(hintSockets(), 1);

        fixture.gateway.socket('/api/hints')!.serverClose(4400);
        await tester.pump();
        await tester.pump();
        expect(find.byType(ConnectionBanner), findsOneWidget);
        expect(_bannerInSlotText('Reconnecting…'), findsOneWidget);
        await tester.pump(PircMotion.standard);
        expect(_slotHeight(tester), greaterThan(0));
        expect(find.text('Thinking'), findsOneWidget);
        _expectDraftKept(tester);
        expect(tester.getTopLeft(_historyFinder()), anchorTop);

        await tester.pump(const Duration(seconds: 2));
        await tester.pump();
        await tester.pump(PircMotion.standard);
        await tester.pumpAndSettle();
        expect(hintSockets(), 2);
        expect(find.byType(ConnectionBanner), findsNothing);
        expect(_slotHeight(tester), 0);
        expect(find.text('Thinking'), findsOneWidget);
        _expectDraftKept(tester);
        expect(tester.getTopLeft(_historyFinder()), anchorTop);
        expect(fixture.commandWrites, writesBefore);
        expect(
          fixture.sent('GET', '/api/sessions/s2/snapshot').length,
          snapshotsBefore,
        );
      },
    );

    appTest('a focused composer keeps focus across a hint cycle', (
      tester,
    ) async {
      final fixture = _WorkFixture();
      final container = await pumpApp(
        tester,
        gateway: fixture.gateway,
        location: '/work?open=s2',
        overrides: _controlledConnection(),
      );
      final field = find.byKey(const Key('composer-field'));
      await tester.tap(field);
      await tester.enterText(field, 'Keep typing');
      await tester.pump();
      tester.widget<TextField>(field).controller!.selection =
          const TextSelection(baseOffset: 5, extentOffset: 9);
      await tester.pump();
      expect(_focusInComposer(), isTrue);
      final control = container.read(_connectionStateControlProvider.notifier);
      for (final state in [
        AppConnectionState.reconnecting,
        AppConnectionState.offline,
        AppConnectionState.online,
      ]) {
        control.set(state);
        await tester.pump();
        if (state != AppConnectionState.online) {
          await tester.pump(PircMotion.standard);
        } else {
          await tester.pump(PircMotion.standard ~/ 2);
          await tester.pump(PircMotion.standard);
        }
      }
      await tester.pump();
      expect(_focusInComposer(), isTrue);
      final widget = tester.widget<TextField>(field);
      expect(widget.controller!.text, 'Keep typing');
      expect(
        widget.controller!.selection,
        const TextSelection(baseOffset: 5, extentOffset: 9),
      );
    });

    appTest('switching account is a blocking load, not a banner', (
      tester,
    ) async {
      final fixture = _WorkFixture();
      final container = await pumpApp(
        tester,
        gateway: fixture.gateway,
        location: '/work?open=s2',
      );
      expect(container.read(connectionProvider).connection?.account, 'ana');
      final hold = Completer<void>();
      fixture.gateway.holdCapabilities = hold;
      fixture.gateway.capabilities = {
        ...capabilitiesJson(),
        'account': {'user': 'bob'},
      };
      final pairing = container
          .read(connectionProvider.notifier)
          .savePairing(Uri.parse('https://gateway.test/'), 'new-token');
      await tester.pump();
      await tester.pump();
      expect(
        container.read(connectionProvider).phase,
        ConnectionPhase.connecting,
      );
      expect(container.read(connectionProvider).connection, isNull);
      expect(find.byType(LoadingOverlay), findsOneWidget);
      expect(find.byType(ConnectionBanner), findsNothing);
      expect(find.byType(Scaffold), findsNothing);

      fixture.gateway.holdCapabilities = null;
      hold.complete();
      await pairing;
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      expect(container.read(connectionProvider).connection?.account, 'bob');
      expect(find.byType(ConnectionBanner), findsNothing);
    });

    appTest('a blocked same-session connect ignores keyboard input', (
      tester,
    ) async {
      final fixture = _WorkFixture();
      final container = await pumpApp(
        tester,
        gateway: fixture.gateway,
        location: '/work?open=s2',
      );
      final field = find.byKey(const Key('composer-field'));
      await tester.tap(field);
      await tester.enterText(field, 'Keep typing');
      await tester.pump();
      tester.widget<TextField>(field).controller!.selection =
          const TextSelection(baseOffset: 5, extentOffset: 9);
      await tester.pump();
      expect(_focusInComposer(), isTrue);

      final hold = Completer<void>();
      fixture.gateway.holdCapabilities = hold;
      final connecting = container.read(connectionProvider.notifier).start();
      await tester.pump();
      await tester.pump();
      expect(
        container.read(connectionProvider).phase,
        ConnectionPhase.connecting,
      );
      expect(container.read(connectionProvider).connection, isNull);
      expect(container.read(connectionProvider).restoringSession, isTrue);
      expect(find.byType(ConnectionBanner), findsOneWidget);
      expect(_focusInComposer(), isFalse);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      final during = tester.widget<TextField>(field);
      expect(during.controller!.text, 'Keep typing');
      expect(
        during.controller!.selection,
        const TextSelection(baseOffset: 5, extentOffset: 9),
      );
      expect(fixture.commandWrites, 0);
      expect(_focusInComposer(), isFalse);

      fixture.gateway.holdCapabilities = null;
      hold.complete();
      await connecting;
      await tester.pump();
      await tester.pump(PircMotion.standard);
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      await tester.pump();
      expect(_focusInComposer(), isTrue);
      final after = tester.widget<TextField>(field);
      expect(after.controller!.text, 'Keep typing');
      expect(
        after.controller!.selection,
        const TextSelection(baseOffset: 5, extentOffset: 9),
      );
      expect(fixture.commandWrites, 0);
    });

    appTest('focus is not restored after tapping another control', (
      tester,
    ) async {
      final fixture = _WorkFixture();
      final container = await pumpApp(
        tester,
        gateway: fixture.gateway,
        location: '/work?open=s2',
        overrides: _controlledConnection(),
      );
      final field = find.byKey(const Key('composer-field'));
      await tester.tap(field);
      await tester.enterText(field, 'Keep typing');
      await tester.pump();
      expect(_focusInComposer(), isTrue);
      final control = container.read(_connectionStateControlProvider.notifier);
      control.set(AppConnectionState.offline);
      await tester.pump();
      expect(find.byType(ConnectionBanner), findsOneWidget);
      await tester.tap(find.byTooltip('Panels'));
      await tester.pumpAndSettle();
      control.set(AppConnectionState.online);
      await tester.pump();
      await tester.pump(PircMotion.standard);
      await tester.pump();
      expect(_focusInComposer(), isFalse);
    });

    appTest('focus is not restored over a sheet opened during the outage', (
      tester,
    ) async {
      final fixture = _WorkFixture();
      final container = await pumpApp(
        tester,
        gateway: fixture.gateway,
        location: '/work?open=s2',
        overrides: _controlledConnection(),
      );
      final field = find.byKey(const Key('composer-field'));
      await tester.tap(field);
      await tester.enterText(field, 'Keep typing');
      await tester.pump();
      expect(_focusInComposer(), isTrue);
      final control = container.read(_connectionStateControlProvider.notifier);
      control.set(AppConnectionState.offline);
      await tester.pump();
      final context = tester.element(find.byType(Scaffold).first);
      unawaited(
        showModalBottomSheet<void>(
          context: context,
          builder: (_) => const SafeArea(
            child: SizedBox(height: 100, child: Text('Offline sheet')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Offline sheet'), findsOneWidget);
      control.set(AppConnectionState.online);
      await tester.pump();
      await tester.pump(PircMotion.standard);
      await tester.pump();
      expect(find.text('Offline sheet'), findsOneWidget);
      expect(_focusInComposer(), isFalse);
    });

    appTest('focus is not restored after leaving the work screen', (
      tester,
    ) async {
      final fixture = _WorkFixture();
      final container = await pumpApp(
        tester,
        gateway: fixture.gateway,
        location: '/work?open=s2',
        overrides: _controlledConnection(),
      );
      final field = find.byKey(const Key('composer-field'));
      await tester.tap(field);
      await tester.enterText(field, 'Keep typing');
      await tester.pump();
      expect(_focusInComposer(), isTrue);
      final control = container.read(_connectionStateControlProvider.notifier);
      control.set(AppConnectionState.offline);
      await tester.pump();
      GoRouter.of(tester.element(find.byType(Scaffold).first)).go('/settings');
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsWidgets);
      control.set(AppConnectionState.online);
      await tester.pump();
      await tester.pump(PircMotion.standard);
      expect(find.byKey(const Key('composer-field')), findsNothing);
      expect(_focusInComposer(), isFalse);
    });

    appTest('a changed saved gateway is a fresh load, not a restored session', (
      tester,
    ) async {
      final fixture = _WorkFixture();
      final container = await pumpApp(
        tester,
        gateway: fixture.gateway,
        location: '/work?open=s2',
      );
      expect(container.read(connectionProvider).connection?.account, 'ana');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(PrefKeys.gatewayUrl, 'https://other.test/');
      final hold = Completer<void>();
      fixture.gateway.holdCapabilities = hold;
      final connecting = container.read(connectionProvider.notifier).start();
      await tester.pump();
      await tester.pump();
      expect(
        container.read(connectionProvider).phase,
        ConnectionPhase.connecting,
      );
      expect(container.read(connectionProvider).restoringSession, isFalse);
      expect(find.byType(LoadingOverlay), findsOneWidget);
      expect(find.byType(ConnectionBanner), findsNothing);
      expect(find.byType(Scaffold), findsNothing);
      fixture.gateway.holdCapabilities = null;
      hold.complete();
      await connecting;
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      expect(container.read(connectionProvider).connection?.account, 'ana');
    });

    appTest('a changed account clears the old snapshot before reloading it', (
      tester,
    ) async {
      final fixture = _WorkFixture();
      final container = await pumpApp(
        tester,
        gateway: fixture.gateway,
        location: '/work?open=s2',
      );
      expect(container.read(sessionControllerProvider('s2')).state, isNotNull);
      expect(
        find.textContaining('History item 29', findRichText: true),
        findsOneWidget,
      );
      fixture.gateway.capabilities = {
        ...capabilitiesJson(),
        'account': {'user': 'bob'},
      };
      final snapshotHold = Completer<void>();
      fixture.gateway.holdNextSnapshot = snapshotHold;
      final connecting = container.read(connectionProvider.notifier).start();
      await connecting;
      await tester.pump();
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      expect(container.read(connectionProvider).connection?.account, 'bob');
      expect(container.read(connectionProvider).restoringSession, isFalse);
      // The previous account's snapshot and authorization are gone while
      // the new snapshot is still loading.
      final session = container.read(sessionControllerProvider('s2'));
      expect(session.state, isNull);
      expect(session.control, ControlState.unknown);
      expect(session.lease, isNull);
      expect(
        find.textContaining('History item 29', findRichText: true),
        findsNothing,
      );
      expect(find.byKey(const Key('composer-field')), findsNothing);
      snapshotHold.complete();
      await tester.pumpAndSettle();
      expect(container.read(sessionControllerProvider('s2')).state, isNotNull);
    });

    appTest('a retry with an existing session keeps the tree blocked', (
      tester,
    ) async {
      final fixture = _WorkFixture();
      final container = await pumpApp(
        tester,
        gateway: fixture.gateway,
        location: '/work?open=s2',
      );
      final anchorTop = await _prepareWork(tester);
      final writesBefore = fixture.commandWrites;
      final snapshotsBefore = fixture
          .sent('GET', '/api/sessions/s2/snapshot')
          .length;

      // Put the existing session offline: the old transport is closed and
      // no stale connection or account stays in the status.
      fixture.gateway.sendError = const TransportException('down');
      await container.read(connectionProvider.notifier).start();
      await tester.pump();
      expect(container.read(connectionProvider).phase, ConnectionPhase.offline);
      expect(container.read(connectionProvider).connection, isNull);
      expect(find.byType(ConnectionBanner), findsOneWidget);
      await tester.pump(PircMotion.standard);
      // The work list shows its saved answer here, and says from when.
      expect(
        find.descendant(
          of: find.byType(ConnectionBanner),
          matching: find.textContaining(
            'Not connected to the Gateway · showing',
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('Thinking'), findsOneWidget);
      expect(tester.getTopLeft(_historyFinder()), anchorTop);
      _expectDraftKept(tester);

      // Retry: connecting without a connection must not replace the tree with
      // the cold loading page; the original route, open sheet, reading anchor
      // and draft selection stay, with interaction blocked.
      fixture.gateway.sendError = null;
      final hold = Completer<void>();
      fixture.gateway.holdCapabilities = hold;
      container.read(connectionProvider.notifier).retryNow();
      await tester.pump();
      await tester.pump();
      expect(
        container.read(connectionProvider).phase,
        ConnectionPhase.connecting,
      );
      expect(container.read(connectionProvider).connection, isNull);
      expect(find.byType(LoadingOverlay), findsNothing);
      expect(find.byType(ConnectionBanner), findsOneWidget);
      expect(_bannerInSlotText('Reconnecting…'), findsOneWidget);
      await tester.pump(PircMotion.standard);
      expect(find.text('Thinking'), findsOneWidget);
      expect(tester.getTopLeft(_historyFinder()), anchorTop);
      _expectDraftKept(tester);
      final requestsWhileBlocked = fixture.gateway.requests.length;
      await tester.tap(find.text('Thinking'), warnIfMissed: false);
      await tester.pump();
      expect(find.text('Low'), findsNothing, reason: 'interaction is blocked');
      expect(fixture.gateway.requests.length, requestsWhileBlocked);
      expect(fixture.commandWrites, writesBefore);

      // The retry loads a new snapshot: append a message so the snapshot is
      // visibly different from the cached one.
      (fixture.session.snapshot['history']! as List).add({
        'role': 'user',
        'content': 'After reconnect',
        'timestamp': 2000,
      });
      fixture.gateway.holdCapabilities = null;
      hold.complete();
      await tester.pump();
      await tester.pump(PircMotion.standard);
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      expect(container.read(connectionProvider).connection?.account, 'ana');
      expect(
        fixture.sent('GET', '/api/sessions/s2/snapshot').length,
        greaterThan(snapshotsBefore),
      );
      expect(find.byType(ConnectionBanner), findsNothing);
      expect(find.text('Thinking'), findsOneWidget);
      // The old snapshot stayed mounted while the new one was fetched, so the
      // visible anchor and selection did not reset.
      expect(tester.getTopLeft(_historyFinder()), anchorTop);
      _expectDraftKept(tester);
      expect(fixture.commandWrites, writesBefore);
      // The sheet is usable again after the retry.
      await tester.tap(find.text('Thinking'));
      await tester.pump();
      expect(find.text('Low'), findsOneWidget);
      expect(fixture.commandWrites, writesBefore);
    });
  });
}

/// Refuses every request except the hint socket.
class _Refusing extends FakeGateway {
  _Refusing(this.status, this.code);
  final int status;
  final String code;

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    requests.add(request);
    return apiError(status, code);
  }
}

/// A Gateway whose capabilities calls can be held or refused, to observe the
/// connecting and offline pairing states.
class _PairingRouteGateway extends FakeGateway {
  int capabilitiesCalls = 0;
  bool failCapabilities = false;
  int failFromCapability = 1;
  int? holdCapabilityCall;
  Completer<void>? holdAtCapability;

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (request.method == 'GET' && request.path == '/api/capabilities') {
      capabilitiesCalls++;
      final call = capabilitiesCalls;
      if (holdCapabilityCall == call) {
        await holdAtCapability!.future;
      }
      if (failCapabilities && call >= failFromCapability) {
        requests.add(request);
        throw const TransportException('down');
      }
    }
    return super.answer(request);
  }
}

/// A secret store whose writes fail until [failWrites] is cleared.
class _FlakySecrets implements SecretStore {
  final _inner = MemorySecretStore();
  bool failWrites = true;
  int writes = 0;

  @override
  Future<String?> read(String key) => _inner.read(key);

  @override
  Future<void> write(String key, String value) async {
    writes++;
    if (failWrites) throw PlatformException(code: 'CREDENTIALS');
    await _inner.write(key, value);
  }

  @override
  Future<void> delete(String key) => _inner.delete(key);
}
