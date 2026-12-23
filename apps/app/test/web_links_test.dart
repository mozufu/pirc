// The addresses the Web build is opened at (plans/roadmap.md M11): the two
// approval pages are query parameters of the real address
// (`/?pair=`, `/?nativeManagement=`), everything else is a `#/` route. A link
// can carry several parameters, unknown ones and values nothing can read.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/chat_list_screen.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/notifications/notification_check.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/settings/devices_page.dart';
import 'package:pirc_app/src/settings/pairing_approval.dart';
import 'package:pirc_app/src/work/panels/panel_container.dart';
import 'package:pirc_app/src/work/work_conversation.dart';
import 'package:pirc_app/src/work/work_list_screen.dart';

import 'support/harness.dart';

/// Opens the Web build (or a native one) at [address], as a browser does: no
/// location is chosen for the router.
Future<ProviderContainer> _openAt(
  WidgetTester tester,
  String address, {
  bool web = true,
  FakeGateway? gateway,
  String? startTab,
  String? location,
}) => pumpApp(
  tester,
  gateway: gateway ?? FakeGateway(),
  web: web,
  location: location,
  saved: Saved(
    prefs: {
      PrefKeys.gatewayUrl: 'https://gateway.test/',
      PrefKeys.startTab: ?startTab,
    },
  ),
  overrides: [
    webAddressProvider.overrideWithValue(
      Uri.parse('https://gateway.test$address'),
    ),
  ],
);

Uri _where(ProviderContainer container) =>
    container.read(routerProvider).routeInformationProvider.value.uri;

void main() {
  group('the page address', () {
    test('names an approval page or nothing', () {
      String? at(String address) =>
          approvalLocation(Uri.parse('https://gateway.test$address'));
      expect(at('/?pair=p1'), '/?pair=p1');
      expect(at('/?nativeManagement=req1'), '/?nativeManagement=req1');
      expect(at('/?pair=p1#/chat'), '/?pair=p1');
      expect(at('/?pair=p1&utm=x'), '/?pair=p1&utm=x');
      expect(at('/?pair=p1&x=%ff'), '/?pair=p1');
      expect(at('?pair=p1'), '/?pair=p1');
      for (final address in [
        '',
        '/',
        '/#/work',
        '/?session=s1',
        '/?pair=%ff',
        '/?Pair=p1',
        '/work?pair=p1',
      ]) {
        expect(at(address), isNull, reason: address);
      }
    });

    test('drops only the query values nothing can read', () {
      String? read(String location) => readableLocation(Uri.parse(location));
      expect(read('/work?open=s1&side=panel%3Aterminal'), isNull);
      expect(read('/work?open=%zz'), isNull);
      expect(read('/work?open=%ff'), '/work');
      expect(read('/work?open=s1&side=%ff'), '/work?open=s1');
      expect(read('/?%ff=1&pair=a%20b&x=%c3'), '/?pair=a%20b');
    });

    appTest('/?pair= opens the pairing approval page', (tester) async {
      final gateway = FakeGateway();
      final container = await _openAt(tester, '/?pair=p1', gateway: gateway);
      expect(find.byType(PairingApprovalScreen), findsOneWidget);
      expect(gateway.sent('GET', '/api/pairing/approvals/p1'), hasLength(1));
      expect(_where(container).toString(), '/?pair=p1');
    });

    appTest('/?nativeManagement= opens the management approval page', (
      tester,
    ) async {
      final gateway = FakeGateway();
      await _openAt(tester, '/?nativeManagement=req1', gateway: gateway);
      expect(find.byType(ManagementApprovalScreen), findsOneWidget);
      expect(
        gateway.sent('GET', '/api/native-management/requests/req1'),
        hasLength(1),
      );
    });

    appTest('both at once open the management approval page', (tester) async {
      final gateway = FakeGateway();
      await _openAt(
        tester,
        '/?pair=p1&open=s1&nativeManagement=req1',
        gateway: gateway,
      );
      expect(find.byType(ManagementApprovalScreen), findsOneWidget);
      expect(find.byType(PairingApprovalScreen), findsNothing);
      expect(gateway.requests.any((r) => r.path.contains('p1')), isFalse);
    });

    for (final address in [
      '/?session=s1',
      '/?open=s1&side=panel%3Aterminal',
      '/?pair=%ff',
    ]) {
      appTest('$address opens the start tab', (tester) async {
        final container = await _openAt(tester, address, startTab: '/work');
        expect(_where(container).toString(), '/work');
        expect(find.byType(WorkListScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    appTest('a route in the address comes before its query', (tester) async {
      // What a browser reports for `/?pair=p1#/work`.
      tester.platformDispatcher.defaultRouteNameTestValue = '/work';
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      final container = await _openAt(tester, '/?pair=p1');
      expect(_where(container).toString(), '/work');
      expect(find.byType(PairingApprovalScreen), findsNothing);
    });

    appTest('a page reloaded to sign in keeps its approval page', (
      tester,
    ) async {
      // The reload leaves `#/signed-out` behind the query.
      final container = await _openAt(
        tester,
        '/?pair=p1',
        location: '/signed-out',
      );
      expect(_where(container).toString(), '/?pair=p1');
      expect(find.byType(PairingApprovalScreen), findsOneWidget);
    });

    appTest('a native build has no approval pages', (tester) async {
      final gateway = FakeGateway();
      final container = await _openAt(
        tester,
        '/?pair=p1',
        web: false,
        gateway: gateway,
      );
      expect(_where(container).toString(), '/chat');
      expect(gateway.requests.any((r) => r.path.contains('p1')), isFalse);
    });
  });

  group('routes of the app', () {
    Future<ProviderContainer> go(WidgetTester tester, String location) =>
        _openAt(tester, '/', location: location);

    appTest('/ with an unknown query goes to the start tab', (tester) async {
      for (final location in ['/', '/?session=s1', '/?open=s1&x=1']) {
        final container = await go(tester, location);
        expect(_where(container).toString(), '/chat', reason: location);
        expect(find.byType(ChatListScreen), findsOneWidget);
        await disposeApp(tester);
      }
    });

    appTest('open= and side= show their item and panel, with others beside '
        'them', (tester) async {
      const location =
          '/work?open=s1&side=panel%3Aterminal&from=project%3Ax&pair=p1&junk=1';
      final container = await go(tester, location);
      expect(_where(container).toString(), location);
      expect(find.byType(WorkConversation), findsOneWidget);
      expect(find.byType(PanelContainer), findsOneWidget);
      expect(find.byType(PairingApprovalScreen), findsNothing);
    });

    appTest('the locations a notification opens', (tester) async {
      var container = await go(
        tester,
        '/notification?session=s1&interaction=q1&epoch=3&extra=1',
      );
      expect(find.byType(NotificationCheckScreen), findsOneWidget);
      await disposeApp(tester);
      for (final location in [
        '/settings/notifications',
        '/activity?notification=n1',
        '/calendar?open=run%3Ar1',
        '/chat?open=t1',
      ]) {
        container = await go(tester, location);
        expect(_where(container).toString(), location);
        await disposeApp(tester);
      }
    });

    appTest('a malformed value is left out and the rest still works', (
      tester,
    ) async {
      for (final (location, lands) in [
        ('/work?open=%ff', '/work'),
        ('/work?open=s1&side=%ff', '/work?open=s1'),
        ('/work?open=%ff&side=panel%3Aterminal', '/work?side=panel%3Aterminal'),
        ('/chat?open=%ff&side=%ff', '/chat'),
        ('/calendar?open=%ff', '/calendar'),
        ('/work?approval=%ff', '/work'),
        ('/chat?budget=%ff&effectApproval=%ff', '/chat'),
        // A question that names no readable session cannot be checked.
        ('/notification?session=%ff&interaction=q1&epoch=3', '/chat'),
        ('/?pair=%ff', '/chat'),
        ('/?nativeManagement=%ff', '/chat'),
        ('/?pair=p1&x=%ff', '/?pair=p1'),
      ]) {
        final container = await go(tester, location);
        expect(tester.takeException(), isNull, reason: location);
        expect(_where(container).toString(), lands, reason: location);
        await disposeApp(tester);
      }
    });

    appTest('a malformed value in the address the app starts at', (
      tester,
    ) async {
      tester.platformDispatcher.defaultRouteNameTestValue = '/work?open=%ff';
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      final container = await _openAt(tester, '/');
      expect(tester.takeException(), isNull);
      expect(_where(container).toString(), '/work');
      expect(find.byType(WorkListScreen), findsOneWidget);
    });

    appTest('a malformed address typed while the app runs is cleaned, and '
        'the app goes on', (tester) async {
      final container = await go(tester, '/work?open=s1');
      // As the browser reports an edited address, or Back to one.
      final reported = <FlutterErrorDetails>[];
      final report = FlutterError.onError;
      FlutterError.onError = reported.add;
      try {
        await tester.binding.handlePushRoute('/work?open=s1&side=%ff');
        await tester.pumpAndSettle();
      } finally {
        FlutterError.onError = report;
      }
      // Flutter's own observers, which do nothing with a route here, say
      // that they cannot read it; nothing else is reported.
      for (final details in reported) {
        expect(
          details.context.toString(),
          contains('WidgetsBindingObserver.didPushRouteInformation'),
        );
      }
      expect(tester.takeException(), isNull);
      expect(_where(container).toString(), '/work?open=s1');
      container.read(routerProvider).go('/work');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(_where(container).toString(), '/work');
    });

    appTest('a value that names nothing shows the list, not an error', (
      tester,
    ) async {
      for (final location in [
        '/work?open=s1&side=panel%3Anothing',
        '/work?open=s1&side=nothing',
        '/chat?open=nothing%3Aat-all',
        '/work?open=',
        '/?pair=',
        '/?nativeManagement=..',
      ]) {
        await go(tester, location);
        expect(tester.takeException(), isNull, reason: location);
        expect(find.byType(PanelContainer), findsNothing, reason: location);
        await disposeApp(tester);
      }
    });
  });
}
