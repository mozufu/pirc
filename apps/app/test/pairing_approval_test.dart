import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:pirc_app/src/format.dart';

import 'support/harness.dart';

final _now = DateTime(2026, 11, 27, 9);

Map<String, Object?> _view(
  String status, {
  String? code,
  int? askedAgo,
  String? source,
  bool replaced = false,
}) => {
  'id': 'p1',
  'status': status,
  'expiresAt': _now.millisecondsSinceEpoch + 600000,
  'serverNow': _now.millisecondsSinceEpoch,
  'deviceName': 'Pixel 9',
  'platform': 'android',
  'pairing': {'idleDays': 7, 'maxDays': 30},
  'code': ?code,
  if (askedAgo != null) 'createdAt': _now.millisecondsSinceEpoch - askedAgo,
  'sourceAddress': ?source,
  if (replaced) 'replaced': true,
};

/// The Web build's Gateway with one pairing request, `p1`.
FakeGateway _gateway(Map<String, Object?> Function() current) {
  final gateway = FakeGateway();
  gateway.json['GET /api/pairing/approvals/p1'] = (_) => current();
  return gateway;
}

Future<void> _open(WidgetTester tester, FakeGateway gateway) => pumpApp(
  tester,
  gateway: gateway,
  web: true,
  saved: Saved.unpaired(),
  location: '/?pair=p1',
  overrides: [clockProvider.overrideWithValue(() => _now)],
);

void main() {
  group('the pairing approval page (/?pair=)', () {
    appTest('shows the device, approves, then shows the code', (tester) async {
      final gateway = _gateway(() => _view('pending'));
      gateway.json['POST /api/pairing/approvals/p1/approve'] = (_) =>
          _view('approved', code: '042917');
      await _open(tester, gateway);
      expect(find.text('Pair Pixel 9?'), findsOneWidget);
      expect(find.textContaining('Platform: android'), findsOneWidget);
      expect(
        find.text(
          'Each new device works for 7 days without use and at most 30 days.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('pairing-approval-code')), findsNothing);

      await tester.tap(find.byKey(const Key('pairing-approval-approve')));
      await tester.pumpAndSettle();
      expect(
        gateway.sent('POST', '/api/pairing/approvals/p1/approve'),
        hasLength(1),
      );
      expect(find.text('Type this code in the app'), findsOneWidget);
      final code = tester.widget<PircSelectableText>(
        find.byKey(const Key('pairing-approval-code')),
      );
      expect(code.data, '042 917');
      expect(code.style!.fontSize, greaterThanOrEqualTo(40));
      // A screen reader gets the code digit by digit, without a press.
      expect(find.bySemanticsLabel('0 4 2, 9 1 7'), findsOneWidget);
      expect(find.byKey(const Key('pairing-approval-approve')), findsNothing);
    });

    appTest('says when and from where the device asked', (tester) async {
      var now = _now;
      final gateway = _gateway(
        () => _view('pending', askedAgo: 2 * 60000, source: '192.0.2.24'),
      );
      await pumpApp(
        tester,
        gateway: gateway,
        web: true,
        saved: Saved.unpaired(),
        location: '/?pair=p1',
        overrides: [clockProvider.overrideWithValue(() => now)],
      );
      expect(find.text('Asked 2 minutes ago'), findsOneWidget);
      expect(find.text('At 08:58'), findsOneWidget);
      expect(find.text('From 192.0.2.24'), findsOneWidget);
      expect(
        find.text('The asking device chose this name\nPlatform: android'),
        findsOneWidget,
      );
      expect(
        find.textContaining('a request you just started yourself'),
        findsOneWidget,
      );
      // The age keeps up while the page stays open; the time does not move.
      now = _now.add(const Duration(minutes: 1));
      await tester.pump(const Duration(seconds: 15));
      expect(find.text('Asked 3 minutes ago'), findsOneWidget);
      expect(find.text('At 08:58'), findsOneWidget);
      // Each row is one node for a screen reader.
      String read(String key) => tester
          .getSemantics(find.byKey(Key('pairing-approval-$key')))
          .getSemanticsData()
          .label;
      expect(read('asked'), 'Asked 3 minutes ago\nAt 08:58');
      expect(read('source'), 'From 192.0.2.24');
    });

    appTest('the time the code works until does not move', (tester) async {
      var now = _now;
      final gateway = _gateway(() => _view('approved', code: '042917'));
      await pumpApp(
        tester,
        gateway: gateway,
        web: true,
        saved: Saved.unpaired(),
        location: '/?pair=p1',
        overrides: [clockProvider.overrideWithValue(() => now)],
      );
      const note = 'The code works until 09:10. Do not share it.';
      expect(find.text(note), findsOneWidget);
      now = _now.add(const Duration(minutes: 3));
      await tester.pump(const Duration(seconds: 15));
      expect(find.text(note), findsOneWidget);
    });

    appTest('an address the Gateway was not told is unknown', (tester) async {
      await _open(tester, _gateway(() => _view('pending', askedAgo: 1000)));
      expect(find.text('Asked just now'), findsOneWidget);
      expect(find.text('Source address unknown'), findsOneWidget);
      expect(
        find.text('The Gateway was not told where this request came from.'),
        findsOneWidget,
      );
    });

    appTest('an older Gateway tells neither', (tester) async {
      await _open(tester, _gateway(() => _view('pending')));
      expect(find.byKey(const Key('pairing-approval-asked')), findsNothing);
      expect(find.byKey(const Key('pairing-approval-source')), findsNothing);
      expect(find.text('Source address unknown'), findsNothing);
      expect(find.byKey(const Key('pairing-approval-approve')), findsOneWidget);
    });

    appTest('a long IPv6 address fits a narrow window', (tester) async {
      const address = '2001:db8:85a3:8d3:1319:8a2e:370:7348';
      await pumpApp(
        tester,
        gateway: _gateway(
          () => _view('pending', askedAgo: 1000, source: address),
        ),
        web: true,
        width: 320,
        saved: Saved.unpaired(),
        location: '/?pair=p1',
        overrides: [clockProvider.overrideWithValue(() => _now)],
      );
      expect(find.text('From $address'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    appTest('a request that lost its place says so', (tester) async {
      await _open(
        tester,
        _gateway(() => _view('expired', askedAgo: 1000, replaced: true)),
      );
      expect(
        find.text(
          "A newer request took this one's place. Start again in the app.",
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('pairing-approval-approve')), findsNothing);
    });

    appTest('denies', (tester) async {
      final gateway = _gateway(() => _view('pending'));
      gateway.json['POST /api/pairing/approvals/p1/deny'] = (_) =>
          _view('denied');
      await _open(tester, gateway);
      await tester.tap(find.byKey(const Key('pairing-approval-deny')));
      await tester.pumpAndSettle();
      expect(find.text('Denied. The device was not paired.'), findsOneWidget);
      expect(find.byKey(const Key('pairing-approval-code')), findsNothing);
    });

    appTest('an expired request offers no decision', (tester) async {
      await _open(tester, _gateway(() => _view('expired')));
      expect(
        find.text('This request expired. Start again in the app.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('pairing-approval-approve')), findsNothing);
      expect(find.byKey(const Key('pairing-approval-deny')), findsNothing);
    });

    appTest('a reload after Approve shows the code again', (tester) async {
      await _open(tester, _gateway(() => _view('approved', code: '042917')));
      final code = tester.widget<PircSelectableText>(
        find.byKey(const Key('pairing-approval-code')),
      );
      expect(code.data, '042 917');
      expect(find.byKey(const Key('pairing-approval-approve')), findsNothing);
    });

    appTest('a request decided without a code shows it was decided', (
      tester,
    ) async {
      // Claimed, or approved by another user: no code is given.
      await _open(tester, _gateway(() => _view('claimed')));
      expect(find.text('This request was already decided.'), findsOneWidget);
      expect(find.byKey(const Key('pairing-approval-code')), findsNothing);
    });

    appTest('a decision made elsewhere (409) reads the request again', (
      tester,
    ) async {
      var status = 'pending';
      final gateway = _gateway(() => _view(status));
      gateway.json['POST /api/pairing/approvals/p1/approve'] = (_) {
        status = 'denied';
        return apiError(409, 'conflict');
      };
      await _open(tester, gateway);
      await tester.tap(find.byKey(const Key('pairing-approval-approve')));
      await tester.pumpAndSettle();
      expect(find.text('This request was already decided.'), findsOneWidget);
    });

    appTest('an unknown request says so', (tester) async {
      await _open(tester, FakeGateway());
      expect(
        find.text('This request does not exist or has expired.'),
        findsOneWidget,
      );
    });

    appTest('does not exist in the native builds', (tester) async {
      final gateway = _gateway(() => _view('pending'));
      await pumpApp(tester, gateway: gateway, location: '/?pair=p1');
      expect(find.text('Pair Pixel 9?'), findsNothing);
      expect(gateway.requests.any((r) => r.path.contains('p1')), isFalse);
    });
  });
}
