import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/first_run/first_run.dart';
import 'package:pirc_app/src/first_run/onboarding_avatar.dart';
import 'package:pirc_app/src/first_run/welcome_screen.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/links.dart';
import 'package:pirc_app/src/platform/notifications.dart';
import 'package:pirc_app/src/platform/push.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'support/harness.dart';

const _link = 'pirc://pair?url=https%3A%2F%2Fgateway.test&token=new-token';
final _now = DateTime(2026, 11, 27, 9);

String _path(ProviderContainer container) {
  final router = container.read(routerProvider);
  try {
    return router.state.uri.path;
  } catch (_) {
    return router.routeInformationProvider.value.uri.path;
  }
}

Map<String, Object> _prefsSnapshot(SharedPreferences prefs) => {
  for (final key in prefs.getKeys()) key: prefs.get(key)!,
};

/// Links whose initial link arrives only when the test completes it.
class _DeferredLinks implements AppLinks {
  final _initial = Completer<String?>();
  final _links = StreamController<String>.broadcast();

  void completeInitial(String? link) => _initial.complete(link);

  void push(String link) => _links.add(link);

  @override
  Future<String?> initialLink() => _initial.future;

  @override
  Stream<String> get links => _links.stream;

  @override
  Future<void> openBrowser(Uri address) async {}
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  int max = 40,
}) async {
  for (var i = 0; i < max && !condition(); i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

/// A Gateway whose capabilities request fails from the second call on, so a
/// pairing's validation succeeds and its real connection goes offline.
class _FailSecondCapabilitiesGateway extends FakeGateway {
  int calls = 0;
  bool failConnection = true;

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (request.method == 'GET' && request.path == '/api/capabilities') {
      calls++;
      if (failConnection && calls >= 2) {
        requests.add(request);
        throw const TransportException('down');
      }
    }
    return super.answer(request);
  }
}

class _FailingStore extends SharedPreferencesStorePlatform {
  _FailingStore({required this.sync});

  final bool sync;

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    if (sync) throw StateError('disk full');
    return Future<bool>.error(StateError('disk full'));
  }

  @override
  Future<bool> remove(String key) async => true;

  @override
  Future<bool> clear() async => true;

  @override
  Future<Map<String, Object>> getAll() async => {};
}

double _toastOpacity(WidgetTester tester) => tester
    .widget<Opacity>(
      find.ancestor(
        of: find.byKey(const Key('pairing-success')),
        matching: find.byType(Opacity),
      ),
    )
    .opacity;

Offset _toastTranslation(WidgetTester tester) => MatrixUtils.transformPoint(
  tester
      .widget<Transform>(find.byKey(const Key('pairing-success-motion')))
      .transform,
  Offset.zero,
);

/// A Gateway that refuses the saved token (401) when connecting.
class _RefusingGateway extends FakeGateway {
  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (request.method == 'GET' && request.path == '/api/capabilities') {
      requests.add(request);
      return apiError(401, 'unauthenticated');
    }
    return super.answer(request);
  }
}

/// A Gateway whose chosen capabilities replies can be held to observe the
/// connecting phase.
class _HoldGateway extends FakeGateway {
  final holds = <int, Completer<void>>{};
  int capabilitiesCalls = 0;

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (request.method == 'GET' && request.path == '/api/capabilities') {
      capabilitiesCalls++;
      final hold = holds.remove(capabilitiesCalls);
      if (hold != null) {
        requests.add(request);
        await hold.future;
        return reply(200, capabilities);
      }
    }
    return super.answer(request);
  }
}

bool _visibleTextHas(String needle) =>
    find.byType(Text).evaluate().where((element) {
      final widget = element.widget as Text;
      return (widget.data ?? '').contains(needle) ||
          (widget.textSpan?.toPlainText() ?? '').contains(needle);
    }).isNotEmpty;

void main() {
  group('native first run', () {
    appTest('a fresh install shows welcome once and Get started pairs', (
      tester,
    ) async {
      final gateway = FakeGateway();
      final saved = Saved.fresh();
      final notifications = FakeNotifications();
      final push = FakePush();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        saved: saved,
        notifications: notifications,
        push: push,
      );
      expect(find.byType(WelcomeScreen), findsOneWidget);
      expect(find.text('Welcome to pirc'), findsOneWidget);
      expect(find.text('Pair this device'), findsNothing);
      expect(_path(container), welcomeLocation);
      expect(gateway.requests, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      // Seeing welcome writes the durable marker for a later launch, while
      // this session stays on welcome until Get started or a pairing link.
      expect(prefs.getBool(PrefKeys.firstRunSeen), isTrue);
      expect(container.read(firstRunSeenProvider), isFalse);

      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.text('Pair this device'), findsOneWidget);
      // Pairing v2 comes first.
      expect(find.byKey(const Key('pairing-v2-start')), findsOneWidget);
      expect(find.byKey(const Key('pairing-submit')), findsNothing);
      expect(_path(container), '/pair');
      expect(prefs.getBool(PrefKeys.firstRunSeen), isTrue);
      expect(container.read(firstRunSeenProvider), isTrue);
      expect(gateway.requests, isEmpty);
      expect(saved.secrets.values, isEmpty);

      // Pressing Get started again, or rebuilding the gate after it is done,
      // neither replays welcome nor opens a second pairing page.
      container.read(firstRunSeenProvider.notifier).completeWelcome();
      await tester.pumpAndSettle();
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.byKey(const Key('pairing-v2-start')), findsOneWidget);
      expect(_path(container), '/pair');

      // A later launch with the marker goes directly to pairing.
      final kept = _prefsSnapshot(prefs);
      await disposeApp(tester);
      await pumpApp(
        tester,
        gateway: FakeGateway(),
        saved: Saved(prefs: kept, secrets: {}),
      );
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.text('Pair this device'), findsOneWidget);
    });

    appTest('seeing welcome once skips it after a force quit', (tester) async {
      final prefs = await pumpApp(
        tester,
        gateway: FakeGateway(),
        saved: Saved.fresh(),
      ).then((_) => SharedPreferences.getInstance());
      expect(find.byType(WelcomeScreen), findsOneWidget);
      expect(prefs.getBool(PrefKeys.firstRunSeen), isTrue);
      final kept = _prefsSnapshot(prefs);
      await disposeApp(tester);
      final container = await pumpApp(
        tester,
        gateway: FakeGateway(),
        saved: Saved(prefs: kept, secrets: {}),
      );
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.text('Pair this device'), findsOneWidget);
      expect(_path(container), '/pair');
    });

    appTest('preference changes on welcome keep welcome active', (
      tester,
    ) async {
      final container = await pumpApp(
        tester,
        gateway: FakeGateway(),
        saved: Saved.fresh(),
      );
      expect(find.byType(WelcomeScreen), findsOneWidget);
      expect(container.read(firstRunSeenProvider), isFalse);

      container.read(languageProvider.notifier).select('zh-TW');
      await tester.pumpAndSettle();
      expect(find.byType(WelcomeScreen), findsOneWidget);
      expect(find.text('歡迎使用 pirc'), findsOneWidget);
      expect(_path(container), welcomeLocation);

      container.read(themeModeProvider.notifier).select(ThemeMode.dark);
      await tester.pumpAndSettle();
      expect(find.byType(WelcomeScreen), findsOneWidget);
      expect(container.read(firstRunSeenProvider), isFalse);
      expect(_path(container), welcomeLocation);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PrefKeys.firstRunSeen), isTrue);

      await tester.tap(find.text('開始使用'));
      await tester.pumpAndSettle();
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(_path(container), '/pair');
    });

    test('failed first-run marker writes never escape', () async {
      for (final sync in [false, true]) {
        SharedPreferences.setMockInitialValues({});
        SharedPreferencesStorePlatform.instance = _FailingStore(sync: sync);
        SharedPreferences.resetStatic();
        final prefs = await SharedPreferences.getInstance();
        await expectLater(persistFirstRunSeen(prefs), completes);
      }
      SharedPreferences.setMockInitialValues({});
    });

    appTest('Web has no native gate and still approves pairings', (
      tester,
    ) async {
      final gateway = FakeGateway();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        saved: Saved.fresh(),
        web: true,
      );
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.text('Pair this device'), findsNothing);
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PrefKeys.firstRunSeen), isNull);
      await disposeApp(tester);

      final approval = FakeGateway();
      approval.json['GET /api/pairing/approvals/p1'] = (_) => {
        'id': 'p1',
        'status': 'pending',
        'expiresAt': _now.millisecondsSinceEpoch + 600000,
        'serverNow': _now.millisecondsSinceEpoch,
        'deviceName': 'Pixel 9',
        'platform': 'android',
        'pairing': {'idleDays': 7, 'maxDays': 30},
      };
      await pumpApp(
        tester,
        gateway: approval,
        saved: Saved.fresh(),
        web: true,
        location: '/?pair=p1',
        overrides: [clockProvider.overrideWithValue(() => _now)],
      );
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.text('Pair Pixel 9?'), findsOneWidget);
    });

    appTest('existing marker opens pairing directly', (tester) async {
      await pumpApp(tester, gateway: FakeGateway(), saved: Saved.unpaired());
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.text('Pair this device'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PrefKeys.firstRunSeen), isTrue);
    });

    appTest('existing paired data skips welcome and keeps the start tab', (
      tester,
    ) async {
      final prefs = {
        PrefKeys.gatewayUrl: 'https://gateway.test/',
        PrefKeys.startTab: '/calendar',
        '${PrefKeys.draftPrefix}s2': 'Keep this draft',
      };
      final container = await pumpApp(
        tester,
        gateway: FakeGateway(),
        saved: Saved(prefs: prefs),
      );
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      expect(_path(container), '/calendar');
      final stored = await SharedPreferences.getInstance();
      expect(stored.getBool(PrefKeys.firstRunSeen), isTrue);
      expect(stored.getString('${PrefKeys.draftPrefix}s2'), 'Keep this draft');
    });

    appTest('existing local data without a pairing skips welcome', (
      tester,
    ) async {
      final container = await pumpApp(
        tester,
        gateway: FakeGateway(),
        saved: Saved(
          prefs: {
            PrefKeys.language: 'en',
            '${PrefKeys.draftPrefix}s1': 'Old draft',
          },
          secrets: {},
        ),
      );
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.text('Pair this device'), findsOneWidget);
      expect(_path(container), '/pair');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PrefKeys.firstRunSeen), isTrue);
      expect(prefs.getString('${PrefKeys.draftPrefix}s1'), 'Old draft');
    });

    appTest('an expired pairing skips welcome and keeps the expired notice', (
      tester,
    ) async {
      final saved = Saved();
      await pumpApp(tester, gateway: _RefusingGateway(), saved: saved);
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.text('Pair this device'), findsOneWidget);
      expect(
        find.text('Pairing expired; your settings are kept.'),
        findsOneWidget,
      );
      expect(saved.secrets.values.containsKey(deviceTokenKey), isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PrefKeys.gatewayUrl), 'https://gateway.test/');
      expect(prefs.getBool(PrefKeys.firstRunSeen), isTrue);
    });
  });

  group('deep links', () {
    appTest('an initial link bypasses welcome even on first launch', (
      tester,
    ) async {
      final gateway = FakeGateway();
      final saved = Saved.fresh();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        saved: saved,
        links: FakeAppLinks(initial: _link),
        reduceMotion: true,
      );
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.text('Pair this device'), findsOneWidget);
      expect(find.byKey(const Key('pairing-submit')), findsOneWidget);
      expect(_path(container), '/pair');
      expect(
        find.text(
          'A pairing link for gateway.test was opened. Tap Pair to use it.',
        ),
        findsOneWidget,
      );
      expect(gateway.requests, isEmpty);
      expect(saved.secrets.values, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PrefKeys.firstRunSeen), isTrue);
      expect(_visibleTextHas('new-token'), isFalse);

      await tester.tap(find.byKey(const Key('pairing-submit')));
      await tester.pumpAndSettle();
      expect(saved.secrets.values[deviceTokenKey], 'new-token');
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      expect(_path(container), '/chat');
    });

    appTest('a runtime link skips welcome and waits for Pair', (tester) async {
      final links = FakeAppLinks();
      final gateway = FakeGateway();
      final saved = Saved.fresh();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        saved: saved,
        links: links,
        reduceMotion: true,
      );
      expect(find.byType(WelcomeScreen), findsOneWidget);
      links.push(_link);
      await tester.pumpAndSettle();
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.text('Pair this device'), findsOneWidget);
      expect(
        find.text(
          'A pairing link for gateway.test was opened. Tap Pair to use it.',
        ),
        findsOneWidget,
      );
      expect(gateway.requests, isEmpty);
      expect(saved.secrets.values, isEmpty);
      expect(_path(container), '/pair');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PrefKeys.firstRunSeen), isTrue);
    });

    appTest('a delayed initial link never flashes welcome and bypasses it', (
      tester,
    ) async {
      final links = _DeferredLinks();
      final gateway = FakeGateway();
      final saved = Saved.fresh();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        saved: saved,
        links: links,
        settle: false,
        reduceMotion: true,
      );
      await _pumpUntil(tester, () => _path(container) == welcomeLocation);
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.byType(PircProgress), findsOneWidget);
      expect(find.text('Pair this device'), findsNothing);
      expect(find.text('Welcome to pirc'), findsNothing);
      expect(_path(container), welcomeLocation);
      expect(gateway.requests, isEmpty);

      links.completeInitial(_link);
      await tester.pumpAndSettle();
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.text('Pair this device'), findsOneWidget);
      expect(
        find.text(
          'A pairing link for gateway.test was opened. Tap Pair to use it.',
        ),
        findsOneWidget,
      );
      expect(gateway.requests, isEmpty);
      expect(saved.secrets.values, isEmpty);
      expect(_path(container), '/pair');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PrefKeys.firstRunSeen), isTrue);
    });

    appTest('a delayed initial check with no link then shows welcome', (
      tester,
    ) async {
      final links = _DeferredLinks();
      final container = await pumpApp(
        tester,
        gateway: FakeGateway(),
        saved: Saved.fresh(),
        links: links,
        settle: false,
      );
      await _pumpUntil(tester, () => _path(container) == welcomeLocation);
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.byType(PircProgress), findsOneWidget);
      links.completeInitial(null);
      await tester.pumpAndSettle();
      expect(find.byType(WelcomeScreen), findsOneWidget);
      expect(find.text('Welcome to pirc'), findsOneWidget);
    });

    appTest('a hanging initial check times out and a late link is accepted', (
      tester,
    ) async {
      final links = _DeferredLinks();
      final gateway = FakeGateway();
      final saved = Saved.fresh();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        saved: saved,
        links: links,
        settle: false,
        reduceMotion: true,
      );
      await _pumpUntil(tester, () => _path(container) == welcomeLocation);
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.byType(PircProgress), findsOneWidget);
      expect(find.text('Welcome to pirc'), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PrefKeys.firstRunSeen), isNull);

      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(find.byType(WelcomeScreen), findsOneWidget);
      expect(find.text('Welcome to pirc'), findsOneWidget);
      expect(prefs.getBool(PrefKeys.firstRunSeen), isTrue);

      links.completeInitial(_link);
      await tester.pumpAndSettle();
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.text('Pair this device'), findsOneWidget);
      expect(
        find.text(
          'A pairing link for gateway.test was opened. Tap Pair to use it.',
        ),
        findsOneWidget,
      );
      expect(_path(container), '/pair');
      expect(gateway.requests, isEmpty);
      expect(saved.secrets.values, isEmpty);
    });

    appTest('a newer runtime link wins over a stale initial link', (
      tester,
    ) async {
      const runtime =
          'pirc://pair?url=https%3A%2F%2Fnew.test&token=runtime-token';
      const stale = 'pirc://pair?url=https%3A%2F%2Fold.test&token=stale-token';
      final links = _DeferredLinks();
      final gateway = FakeGateway();
      final saved = Saved.fresh();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        saved: saved,
        links: links,
        settle: false,
        reduceMotion: true,
      );
      await _pumpUntil(tester, () => _path(container) == welcomeLocation);
      links.push(runtime);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(_path(container), '/pair');
      expect(
        find.text(
          'A pairing link for new.test was opened. Tap Pair to use it.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('old.test'), findsNothing);

      links.completeInitial(stale);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'A pairing link for new.test was opened. Tap Pair to use it.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('old.test'), findsNothing);
      expect(gateway.requests, isEmpty);
      expect(saved.secrets.values, isEmpty);

      await tester.tap(find.byKey(const Key('pairing-submit')));
      await tester.pumpAndSettle();
      expect(saved.secrets.values[deviceTokenKey], 'runtime-token');
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
    });

    appTest('a refused deep link keeps input and error without the token', (
      tester,
    ) async {
      final gateway = _RefusingGateway();
      final saved = Saved.fresh();
      await pumpApp(
        tester,
        gateway: gateway,
        saved: saved,
        links: FakeAppLinks(initial: _link),
        reduceMotion: true,
      );
      await tester.tap(find.byKey(const Key('pairing-submit')));
      await tester.pumpAndSettle();
      expect(
        find.text('The Gateway did not accept this link. Create a new one.'),
        findsOneWidget,
      );
      expect(saved.secrets.values, isEmpty);
      expect(_visibleTextHas('new-token'), isFalse);
      final semantics = tester.ensureSemantics();
      try {
        expect(find.semantics.byLabel(RegExp('new-token')), findsNothing);
      } finally {
        semantics.dispose();
      }
    });
  });

  group('pairing success and data', () {
    appTest('success waits for real online and honors the start tab', (
      tester,
    ) async {
      final gateway = _HoldGateway();
      final saved = Saved(
        prefs: {
          PrefKeys.firstRunSeen: true,
          PrefKeys.startTab: '/calendar',
          '${PrefKeys.draftPrefix}s2': 'Keep this draft',
          PrefKeys.language: 'en',
          PrefKeys.motion: 'reduced',
        },
        secrets: {},
      );
      final hold = Completer<void>();
      gateway.holds[2] = hold;
      final container = await pumpApp(tester, gateway: gateway, saved: saved);
      expect(_path(container), '/pair');
      await openPairingLink(tester);
      await tester.enterText(find.byKey(const Key('pairing-link')), _link);
      await tester.tap(find.byKey(const Key('pairing-submit')));
      for (var i = 0; i < 20; i++) {
        if (container.read(connectionProvider).phase ==
            ConnectionPhase.connecting) {
          break;
        }
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(
        container.read(connectionProvider).phase,
        ConnectionPhase.connecting,
      );
      expect(container.read(pairingSuccessProvider), isFalse);
      expect(find.text('Paired and connected'), findsNothing);
      expect(_path(container), '/pair');
      expect(saved.secrets.values[deviceTokenKey], 'new-token');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PrefKeys.gatewayUrl), 'https://gateway.test/');

      await tester.pump(const Duration(seconds: 5));
      expect(container.read(pairingSuccessProvider), isFalse);
      expect(find.text('Paired and connected'), findsNothing);
      expect(_path(container), '/pair');

      hold.complete();
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      expect(container.read(pairingSuccessProvider), isTrue);
      expect(_path(container), '/calendar');
      expect(prefs.getString('${PrefKeys.draftPrefix}s2'), 'Keep this draft');
      expect(prefs.getString(PrefKeys.language), 'en');
      expect(prefs.getString(PrefKeys.motion), 'reduced');
      expect(prefs.getString(PrefKeys.startTab), '/calendar');
      expect(prefs.getBool(PrefKeys.firstRunSeen), isTrue);
      expect(saved.secrets.values[deviceTokenKey], 'new-token');
      expect(find.byKey(const Key('pairing-success')), findsOneWidget);
      expect(find.text('Paired and connected'), findsOneWidget);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pairing-success')), findsNothing);

      // An ordinary start/retry is not a pairing success.
      final again = Completer<void>();
      gateway.holds[3] = again;
      final restarting = container.read(connectionProvider.notifier).start();
      for (var i = 0; i < 20; i++) {
        if (container.read(connectionProvider).phase ==
            ConnectionPhase.connecting) {
          break;
        }
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(
        container.read(connectionProvider).phase,
        ConnectionPhase.connecting,
      );
      expect(container.read(pairingSuccessProvider), isFalse);
      expect(find.text('Paired and connected'), findsNothing);
      again.complete();
      await restarting;
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      expect(container.read(pairingSuccessProvider), isFalse);
      expect(find.text('Paired and connected'), findsNothing);
      expect(_path(container), '/calendar');
    });

    appTest(
      'success feedback is localized, styled, one-shot and non-blocking',
      (tester) async {
        final gateway = FakeGateway();
        final saved = Saved(
          prefs: {
            PrefKeys.firstRunSeen: true,
            PrefKeys.startTab: '/calendar',
            PrefKeys.language: 'zh-TW',
          },
          secrets: {},
        );
        final container = await pumpApp(
          tester,
          gateway: gateway,
          saved: saved,
          width: 375,
        );
        await openPairingLink(tester);
        await tester.enterText(find.byKey(const Key('pairing-link')), _link);
        await tester.tap(find.byKey(const Key('pairing-submit')));
        await tester.pumpAndSettle();
        expect(
          container.read(connectionProvider).phase,
          ConnectionPhase.online,
        );
        expect(_path(container), '/calendar');
        expect(find.byKey(const Key('pairing-success')), findsOneWidget);
        expect(find.text('已配對並連線'), findsOneWidget);
        expect(find.byType(OnboardingAvatar), findsOneWidget);
        final successAvatar = tester.widget<OnboardingAvatar>(
          find.byKey(const Key('pairing-success-avatar')),
        );
        expect(successAvatar.mood, OnboardingMood.success);
        expect(successAvatar.diameter, 24);
        final material = tester.widget<Material>(
          find.byKey(const Key('pairing-success')),
        );
        expect(
          material.color,
          PircTheme.colors(Brightness.light)['text.primary'],
        );
        expect(material.shape, isA<StadiumBorder>());
        expect(
          find.ancestor(
            of: find.byKey(const Key('pairing-success')),
            matching: find.byType(IgnorePointer),
          ),
          findsWidgets,
        );

        // The toast does not block navigation or repeat on a rebuild.
        await tester.tap(
          find.descendant(
            of: find.byType(NavigationBar),
            matching: find.text('工作'),
          ),
        );
        await tester.pumpAndSettle();
        expect(_path(container), '/work');
        expect(find.byKey(const Key('pairing-success')), findsOneWidget);
        expect(find.text('已配對並連線'), findsOneWidget);

        container.read(themeModeProvider.notifier).select(ThemeMode.dark);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('pairing-success')), findsOneWidget);
        expect(find.text('已配對並連線'), findsOneWidget);

        // Once hidden it does not replay on preference or route changes.
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('pairing-success')), findsNothing);
        container.read(themeModeProvider.notifier).select(ThemeMode.light);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('pairing-success')), findsNothing);
        container.read(routerProvider).go('/settings');
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('pairing-success')), findsNothing);
      },
    );

    appTest('success feedback clears compact tabs, safe area, keyboard; '
        'wide layouts reserve no tabs', (tester) async {
      tester.view.padding = const FakeViewPadding(bottom: 34);
      addTearDown(tester.view.resetPadding);
      await pumpApp(
        tester,
        gateway: FakeGateway(),
        saved: Saved.unpaired(),
        width: 375,
        height: 812,
      );
      await openPairingLink(tester);
      await tester.enterText(find.byKey(const Key('pairing-link')), _link);
      await tester.tap(find.byKey(const Key('pairing-submit')));
      await tester.pumpAndSettle();
      final nav = find.byType(NavigationBar);
      expect(nav, findsOneWidget);
      final navRect = tester.getRect(nav);
      expect(navRect.bottom, 812);
      expect(navRect.height, PircSize.tabBarHeight + 34);
      final compactToast = tester.getRect(
        find.byKey(const Key('pairing-success')),
      );
      expect(
        compactToast.bottom,
        closeTo(navRect.top - PircSpacing.stackLg, 0.01),
      );

      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();
      final keyboardToast = tester.getRect(
        find.byKey(const Key('pairing-success')),
      );
      expect(
        keyboardToast.bottom,
        closeTo(
          812 - (34 + PircSize.tabBarHeight + 280 + PircSpacing.stackLg),
          0.01,
        ),
      );
      expect(
        keyboardToast.bottom,
        lessThanOrEqualTo(812 - 280 - PircSpacing.stackLg),
      );

      await disposeApp(tester);
      tester.view.resetPadding();
      tester.view.resetViewInsets();
      tester.view.padding = const FakeViewPadding(bottom: 24);
      await pumpApp(
        tester,
        gateway: FakeGateway(),
        saved: Saved.unpaired(),
        width: 1300,
        height: 812,
      );
      await openPairingLink(tester);
      await tester.enterText(find.byKey(const Key('pairing-link')), _link);
      await tester.tap(find.byKey(const Key('pairing-submit')));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsNothing);
      final wideToast = tester.getRect(
        find.byKey(const Key('pairing-success')),
      );
      expect(wideToast.bottom, closeTo(812 - 24 - PircSpacing.stackLg, 0.01));
    });

    appTest('success feedback honors reduced motion with a fade only', (
      tester,
    ) async {
      final gateway = FakeGateway();
      final saved = Saved(
        prefs: {PrefKeys.firstRunSeen: true, PrefKeys.motion: 'reduced'},
        secrets: {},
      );
      final container = await pumpApp(tester, gateway: gateway, saved: saved);
      final pairing = container
          .read(connectionProvider.notifier)
          .savePairing(Uri.parse('https://gateway.test/'), 'new-token');
      await _pumpUntil(
        tester,
        () =>
            container.read(connectionProvider).phase == ConnectionPhase.online,
      );
      await pairing;
      await tester.pump();
      expect(find.byKey(const Key('pairing-success')), findsOneWidget);
      expect(_toastTranslation(tester).dy, 0);
      final start = _toastOpacity(tester);
      await tester.pump(const Duration(milliseconds: 75));
      final mid = _toastOpacity(tester);
      expect(mid, greaterThan(start));
      expect(mid, lessThan(1));
      expect(_toastTranslation(tester).dy, 0);
      await tester.pump(const Duration(milliseconds: 75));
      expect(_toastOpacity(tester), closeTo(1, 0.001));
      expect(_toastTranslation(tester).dy, 0);
    });

    appTest('success feedback honors motion off with immediate states', (
      tester,
    ) async {
      final gateway = FakeGateway();
      final saved = Saved(
        prefs: {PrefKeys.firstRunSeen: true, PrefKeys.motion: 'off'},
        secrets: {},
      );
      final container = await pumpApp(tester, gateway: gateway, saved: saved);
      final pairing = container
          .read(connectionProvider.notifier)
          .savePairing(Uri.parse('https://gateway.test/'), 'new-token');
      await _pumpUntil(
        tester,
        () =>
            container.read(connectionProvider).phase == ConnectionPhase.online,
      );
      await pairing;
      await tester.pump();
      expect(find.byKey(const Key('pairing-success')), findsOneWidget);
      expect(_toastOpacity(tester), 1);
      expect(_toastTranslation(tester).dy, 0);

      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(find.byKey(const Key('pairing-success')), findsNothing);
    });

    appTest('an ordinary offline retry never reports pairing success', (
      tester,
    ) async {
      final gateway = FakeGateway()
        ..sendError = const TransportException('down');
      final saved = Saved(
        prefs: {
          PrefKeys.firstRunSeen: true,
          PrefKeys.gatewayUrl: 'https://gateway.test/',
        },
      );
      final container = await pumpApp(
        tester,
        gateway: gateway,
        saved: saved,
        settle: false,
      );
      await tester.pump();
      await tester.pump();
      expect(container.read(connectionProvider).phase, ConnectionPhase.offline);
      expect(container.read(connectionProvider).pairingInProgress, isFalse);
      expect(_path(container), '/chat');

      gateway.sendError = null;
      container.read(connectionProvider.notifier).retryNow();
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      expect(container.read(pairingSuccessProvider), isFalse);
      expect(find.byKey(const Key('pairing-success')), findsNothing);
      expect(_path(container), '/chat');
    });

    appTest('a stale pairing connection after unpair is ignored', (
      tester,
    ) async {
      final gateway = _HoldGateway();
      final hold = Completer<void>();
      gateway.holds[1] = hold;
      final saved = Saved.unpaired();
      final container = await pumpApp(tester, gateway: gateway, saved: saved);
      expect(_path(container), '/pair');
      final saving = container
          .read(connectionProvider.notifier)
          .savePairing(Uri.parse('https://gateway.test/'), 'new-token');
      await _pumpUntil(
        tester,
        () =>
            container.read(connectionProvider).phase ==
            ConnectionPhase.connecting,
      );
      expect(container.read(connectionProvider).pairingInProgress, isTrue);
      expect(saved.secrets.values[deviceTokenKey], 'new-token');

      await container.read(connectionProvider.notifier).unpair();
      await tester.pump();
      expect(
        container.read(connectionProvider).phase,
        ConnectionPhase.unpaired,
      );
      expect(container.read(connectionProvider).pairingInProgress, isFalse);
      expect(container.read(pairingSuccessProvider), isFalse);

      hold.complete();
      await saving;
      await tester.pumpAndSettle();
      expect(
        container.read(connectionProvider).phase,
        ConnectionPhase.unpaired,
      );
      expect(container.read(connectionProvider).pairingSucceeded, isFalse);
      expect(container.read(connectionProvider).pairingInProgress, isFalse);
      expect(container.read(pairingSuccessProvider), isFalse);
      expect(find.byKey(const Key('pairing-success')), findsNothing);
      expect(saved.secrets.values, isEmpty);
      expect(_path(container), '/pair');
    });

    appTest('unpair keeps the marker and a later launch pairs directly', (
      tester,
    ) async {
      final gateway = FakeGateway();
      final saved = Saved.fresh();
      final container = await pumpApp(tester, gateway: gateway, saved: saved);
      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      await openPairingLink(tester);
      await tester.enterText(find.byKey(const Key('pairing-link')), _link);
      await tester.tap(find.byKey(const Key('pairing-submit')));
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      expect(saved.secrets.values[deviceTokenKey], 'new-token');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PrefKeys.firstRunSeen), isTrue);

      await container.read(connectionProvider.notifier).unpair();
      await tester.pumpAndSettle();
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.text('Pair this device'), findsOneWidget);
      expect(_path(container), '/pair');
      expect(saved.secrets.values, isEmpty);
      expect(prefs.getBool(PrefKeys.firstRunSeen), isTrue);

      final kept = _prefsSnapshot(prefs);
      await disposeApp(tester);
      final next = await pumpApp(
        tester,
        gateway: FakeGateway(),
        saved: Saved(prefs: kept, secrets: {}),
      );
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.text('Pair this device'), findsOneWidget);
      expect(_path(next), '/pair');
    });

    appTest('welcome, pairing and success request no permissions', (
      tester,
    ) async {
      final gateway = FakeGateway();
      final saved = Saved.fresh();
      final notifications = FakeNotifications();
      final push = FakePush();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        saved: saved,
        notifications: notifications,
        push: push,
      );
      expect(find.byType(WelcomeScreen), findsOneWidget);
      expect(notifications.asked, 0);
      expect(notifications.overlayPages, 0);
      expect(notifications.settingsOpened, 0);
      expect(push.calls, isEmpty);

      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      expect(find.text('Pair this device'), findsOneWidget);
      expect(notifications.asked, 0);
      expect(notifications.overlayPages, 0);
      expect(notifications.settingsOpened, 0);

      await openPairingLink(tester);
      await tester.enterText(find.byKey(const Key('pairing-link')), _link);
      await tester.tap(find.byKey(const Key('pairing-submit')));
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      expect(_path(container), '/chat');
      expect(notifications.asked, 0);
      expect(notifications.overlayPages, 0);
      expect(notifications.settingsOpened, 0);
      expect(
        push.calls.where(
          (call) => call.startsWith('enable') || call.startsWith('disable'),
        ),
        isEmpty,
      );
      expect(find.text('Allow notifications?'), findsNothing);
    });
  });

  group('pairing page route guard', () {
    appTest('saved credentials are not parked on pairing while offline', (
      tester,
    ) async {
      final gateway = FakeGateway()
        ..sendError = const TransportException('down');
      final container = await pumpApp(
        tester,
        gateway: gateway,
        saved: Saved(
          prefs: {
            PrefKeys.firstRunSeen: true,
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.startTab: '/calendar',
          },
        ),
        settle: false,
      );
      await tester.pump();
      await tester.pump();
      expect(container.read(connectionProvider).phase, ConnectionPhase.offline);
      container.read(routerProvider).go('/pair');
      await tester.pump();
      await tester.pump();
      expect(_path(container), '/calendar');
      expect(find.byKey(const Key('pairing-submit')), findsNothing);
    });

    appTest('Web is never parked on pairing while offline', (tester) async {
      final gateway = FakeGateway()
        ..sendError = const TransportException('down');
      final container = await pumpApp(
        tester,
        gateway: gateway,
        saved: Saved.fresh(),
        web: true,
        settle: false,
      );
      await tester.pump();
      await tester.pump();
      expect(container.read(connectionProvider).phase, ConnectionPhase.offline);
      container.read(routerProvider).go('/pair');
      await tester.pump();
      await tester.pump();
      expect(_path(container), '/chat');
      expect(find.byKey(const Key('pairing-submit')), findsNothing);
      expect(find.byType(WelcomeScreen), findsNothing);
    });

    appTest('a new pairing that goes offline keeps its controls and retries', (
      tester,
    ) async {
      final gateway = _FailSecondCapabilitiesGateway();
      final saved = Saved.unpaired();
      final container = await pumpApp(tester, gateway: gateway, saved: saved);
      expect(_path(container), '/pair');
      await openPairingLink(tester);
      await tester.enterText(find.byKey(const Key('pairing-link')), _link);
      await tester.tap(find.byKey(const Key('pairing-submit')));
      await _pumpUntil(
        tester,
        () =>
            container.read(connectionProvider).phase == ConnectionPhase.offline,
      );
      expect(container.read(connectionProvider).phase, ConnectionPhase.offline);
      expect(_path(container), '/pair');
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
      expect(container.read(pairingSuccessProvider), isFalse);
      expect(find.byKey(const Key('pairing-success')), findsNothing);
      expect(saved.secrets.values[deviceTokenKey], 'new-token');
      expect(gateway.calls, 2);

      gateway.failConnection = false;
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(gateway.calls, 3);
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      expect(container.read(pairingSuccessProvider), isTrue);
      expect(_path(container), '/chat');
      expect(find.byKey(const Key('pairing-success')), findsOneWidget);
      expect(find.text('Paired and connected'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const Key('pairing-success')), findsOneWidget);
    });
  });
}
