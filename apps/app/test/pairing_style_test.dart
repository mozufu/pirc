import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/pairing.dart';
import 'package:pirc_app/src/connection/pairing_v2.dart';
import 'package:pirc_app/src/connection/pairing_widgets.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/links.dart';
import 'package:pirc_app/src/platform/scanner.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';

const _link = 'pirc://pair?url=https%3A%2F%2Fgateway.test&token=new-token';
final _now = DateTime(2026, 11, 27, 9);
const _poll = Duration(seconds: 1);

/// A Gateway with one pairing v2 request, `p1`, for the layout tests.
class _V2 {
  _V2() {
    gateway.json['POST /api/pairing/requests'] = (_) => reply(201, {
      'id': 'p1',
      'expiresAt': _now.add(const Duration(minutes: 10)).millisecondsSinceEpoch,
      'serverNow': _now.millisecondsSinceEpoch,
      'approvePath': '/?pair=p1',
    });
    gateway.routes.add((request) {
      if (request.path != '/api/pairing/requests/p1/claim') return null;
      final body = request.json! as Map<String, Object?>;
      final code = body['code'] as String?;
      if (code == null || status == 'pending') {
        return reply(202, {
          'status': status,
          'expiresAt': _now
              .add(const Duration(minutes: 10))
              .millisecondsSinceEpoch,
          'serverNow': _now.millisecondsSinceEpoch,
        });
      }
      if (code != '123456') {
        return reply(403, {
          'error': {
            'code': 'invalid_code',
            'message': 'The confirmation code is wrong',
            'details': {'attemptsLeft': 4},
          },
        });
      }
      return reply(200, {
        'device': {
          'id': 'd1',
          'name': 'Android phone',
          'createdAt': _now.millisecondsSinceEpoch,
          'expiresAt': _now
              .add(const Duration(days: 30))
              .millisecondsSinceEpoch,
          'lastUsedAt': _now.millisecondsSinceEpoch,
          'idleExpiresAt': _now
              .add(const Duration(days: 7))
              .millisecondsSinceEpoch,
        },
        'token': 'pirc_dev_v2',
      });
    });
  }

  final gateway = FakeGateway();
  final links = FakeAppLinks();
  final saved = Saved.unpaired();
  String status = 'pending';

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    double width = 375,
    double height = 812,
    Scanner? scanner,
  }) => pumpApp(
    tester,
    gateway: gateway,
    saved: saved,
    width: width,
    height: height,
    links: links,
    scanner: scanner,
    reduceMotion: true,
    overrides: [
      pairingV2EnabledProvider.overrideWithValue(true),
      pairingV2PollIntervalProvider.overrideWithValue(_poll),
      clockProvider.overrideWithValue(() => _now),
    ],
  );

  Future<void> begin(WidgetTester tester) async {
    await tester.enterText(
      find.byKey(const Key('pairing-v2-address')),
      'https://gateway.test',
    );
    await tester.ensureVisible(find.byKey(const Key('pairing-v2-start')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('pairing-v2-start')));
    await tester.pumpAndSettle();
  }

  Future<void> approve(WidgetTester tester) async {
    status = 'approved';
    await tester.pump(_poll);
    await tester.pumpAndSettle();
  }
}

BoxDecoration _decorationOf(WidgetTester tester, Finder finder) =>
    tester.widget<Container>(finder).decoration! as BoxDecoration;

bool _hasBox(List<Container> containers, Color color) => containers.any((c) {
  final decoration = c.decoration;
  return decoration is BoxDecoration &&
      decoration.color == color &&
      decoration.borderRadius == BorderRadius.circular(PircRadius.md);
});

Future<void> _reach(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  expect(tester.takeException(), isNull);
}

void main() {
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    appTest('pairing surfaces, fields and errors use semantic tokens '
        '(${mode.name})', (tester) async {
      final container = await pumpApp(
        tester,
        gateway: FakeGateway(),
        saved: Saved.unpaired(),
        width: 375,
        height: 812,
      );
      container.read(themeModeProvider.notifier).select(mode);
      await tester.pumpAndSettle();
      final brightness = mode == ThemeMode.light
          ? Brightness.light
          : Brightness.dark;
      final colors = PircTheme.colors(brightness);

      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(scaffold.backgroundColor, colors['surface.grouped']);
      final card = _decorationOf(
        tester,
        find
            .descendant(
              of: find.byType(PairingCard),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(card.color, colors['surface.layer']);
      expect(card.borderRadius, BorderRadius.circular(PircRadius.lg));

      final field = tester.widget<TextField>(
        find.byKey(const Key('pairing-link')),
      );
      expect(field.decoration!.border, isNull);
      expect(field.decoration!.labelText, 'Pairing link');

      await tester.enterText(
        find.byKey(const Key('pairing-link')),
        'not-a-link',
      );
      await tester.tap(find.byKey(const Key('pairing-submit')));
      await tester.pumpAndSettle();
      expect(find.text('This is not a pairing link.'), findsOneWidget);
      final boxes = tester
          .widgetList<Container>(
            find.ancestor(
              of: find.text('This is not a pairing link.'),
              matching: find.byType(Container),
            ),
          )
          .toList();
      expect(_hasBox(boxes, colors['status.dangerSoft']!), isTrue);
      expect(
        find.ancestor(
          of: find.text('This is not a pairing link.'),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Semantics && widget.properties.liveRegion == true,
          ),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('pairing-link')), findsOneWidget);
    });

    appTest('the expired pairing notice uses the warning surface '
        '(${mode.name})', (tester) async {
      final gateway = FakeGateway();
      gateway.json['GET /api/sessions'] = (_) =>
          apiError(401, 'unauthenticated');
      final container = await pumpApp(
        tester,
        gateway: gateway,
        saved: Saved(),
        width: 375,
        height: 812,
      );
      container.read(themeModeProvider.notifier).select(mode);
      await tester.pumpAndSettle();
      final brightness = mode == ThemeMode.light
          ? Brightness.light
          : Brightness.dark;
      final colors = PircTheme.colors(brightness);
      expect(
        find.text('Pairing expired; your settings are kept.'),
        findsOneWidget,
      );
      final notice = _decorationOf(
        tester,
        find
            .descendant(
              of: find.byKey(const Key('pairing-expired')),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(notice.color, colors['status.warningSoft']);
      expect(notice.borderRadius, BorderRadius.circular(PircRadius.md));
      expect(
        find.descendant(
          of: find.byKey(const Key('pairing-expired')),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Semantics && widget.properties.liveRegion == true,
          ),
        ),
        findsOneWidget,
      );
    });
  }

  appTest('the pairing field keeps its input and the action stays above the '
      'keyboard', (tester) async {
    final saved = Saved.unpaired();
    final gateway = FakeGateway();
    await pumpApp(
      tester,
      gateway: gateway,
      saved: saved,
      width: 375,
      height: 812,
    );
    final field = find.byKey(const Key('pairing-link'));
    await tester.tap(field);
    await tester.enterText(field, _link);
    await tester.pump();

    const keyboard = 320.0;
    tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);

    final visibleBottom = 812 - keyboard;
    final fieldRect = tester.getRect(field);
    expect(fieldRect.top, greaterThanOrEqualTo(0));
    expect(fieldRect.bottom, lessThanOrEqualTo(visibleBottom));
    expect(tester.widget<TextField>(field).controller!.text, _link);

    final submit = find.byKey(const Key('pairing-submit'));
    await _reach(tester, submit);
    expect(tester.getRect(submit).bottom, lessThanOrEqualTo(visibleBottom));
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(saved.secrets.values[deviceTokenKey], 'new-token');
    expect(find.text('Pair this device'), findsNothing);
  });

  appTest('the v2 code field and Pair stay reachable with the keyboard', (
    tester,
  ) async {
    final v2 = _V2();
    await v2.pump(tester);
    await v2.begin(tester);
    await v2.approve(tester);
    expect(
      find.text('Approved. Type the 6-digit code that the browser shows.'),
      findsOneWidget,
    );

    final code = find.byKey(const Key('pairing-v2-code'));
    await _reach(tester, code);
    await tester.tap(code);
    await tester.enterText(code, '123456');
    await tester.pump();

    const keyboard = 320.0;
    tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);

    final visibleBottom = 812 - keyboard;
    final codeRect = tester.getRect(code);
    expect(codeRect.top, greaterThanOrEqualTo(0));
    expect(codeRect.bottom, lessThanOrEqualTo(visibleBottom));
    final claim = find.byKey(const Key('pairing-v2-claim'));
    await _reach(tester, claim);
    expect(tester.getRect(claim).bottom, lessThanOrEqualTo(visibleBottom));
    await tester.tap(claim);
    await tester.pumpAndSettle();
    expect(v2.saved.secrets.values[deviceTokenKey], 'pirc_dev_v2');
    expect(find.text('Pair with a browser'), findsNothing);
  });

  for (final language in ['en', 'zh-TW']) {
    appTest('pairing fits 200% text on a phone ($language)', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final v2 = _V2();
      final container = await v2.pump(tester, scanner: FakeScanner([_link]));
      container.read(languageProvider.notifier).select(language);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final scan = find.byKey(const Key('pairing-scan'));
      final submit = find.byKey(const Key('pairing-submit'));
      await _reach(tester, scan);
      final scanRect = tester.getRect(scan);
      final submitRect = tester.getRect(submit);
      expect(scanRect.right, lessThanOrEqualTo(375));
      expect(submitRect.right, lessThanOrEqualTo(375));
      expect(scanRect.bottom, lessThanOrEqualTo(submitRect.top + 0.1));

      // The v2 address fields and action fit too.
      await _reach(tester, find.byKey(const Key('pairing-v2-address')));
      await _reach(tester, find.byKey(const Key('pairing-v2-name')));
      await _reach(tester, find.byKey(const Key('pairing-v2-start')));
      expect(
        tester.getRect(find.byKey(const Key('pairing-v2-start'))).right,
        lessThanOrEqualTo(375),
      );

      await v2.begin(tester);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('pairing-v2-status')), findsOneWidget);
      await _reach(tester, find.byKey(const Key('pairing-v2-open')));
      await _reach(tester, find.byKey(const Key('pairing-v2-approve-address')));
      await _reach(tester, find.byKey(const Key('pairing-v2-code')));
      await _reach(tester, find.byKey(const Key('pairing-v2-claim')));
      expect(tester.takeException(), isNull);
      expect(v2.links.opened, [Uri.parse('https://gateway.test/?pair=p1')]);
      expect(find.byKey(const Key('pairing-link')), findsNothing);
    });

    appTest('the Web approval page fits 200% text on a phone ($language)', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final gateway = FakeGateway();
      Map<String, Object?> view(String status, {String? code}) => {
        'id': 'p1',
        'status': status,
        'expiresAt': _now
            .add(const Duration(minutes: 10))
            .millisecondsSinceEpoch,
        'serverNow': _now.millisecondsSinceEpoch,
        'deviceName': 'Pixel 9 Pro XL with a long descriptive device name',
        'platform': 'android',
        'pairing': {'idleDays': 7, 'maxDays': 30},
        'code': ?code,
      };
      gateway.json['GET /api/pairing/approvals/p1'] = (_) => view('pending');
      gateway.json['POST /api/pairing/approvals/p1/approve'] = (_) =>
          view('approved', code: '042917');
      final container = await pumpApp(
        tester,
        gateway: gateway,
        web: true,
        saved: Saved.unpaired(),
        location: '/?pair=p1',
        width: 375,
        height: 812,
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => _now)],
      );
      container.read(languageProvider.notifier).select(language);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final deny = find.byKey(const Key('pairing-approval-deny'));
      final approve = find.byKey(const Key('pairing-approval-approve'));
      await _reach(tester, deny);
      final denyRect = tester.getRect(deny);
      final approveRect = tester.getRect(approve);
      expect(denyRect.right, lessThanOrEqualTo(375));
      expect(approveRect.right, lessThanOrEqualTo(375));
      expect(denyRect.bottom, lessThanOrEqualTo(approveRect.top + 0.1));
      await tester.tap(approve);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final code = tester.widget<SelectableText>(
        find.byKey(const Key('pairing-approval-code')),
      );
      expect(code.data, '042 917');
      expect(code.style!.fontSize, greaterThanOrEqualTo(40));
      await _reach(tester, find.byKey(const Key('pairing-approval-code')));
    });

    appTest('pairing stacks its actions at 130% text ($language)', (
      tester,
    ) async {
      final container = await pumpApp(
        tester,
        gateway: FakeGateway(),
        saved: Saved.unpaired(),
        width: 375,
        height: 812,
        scanner: FakeScanner(),
      );
      container.read(languageProvider.notifier).select(language);
      container.read(textScaleProvider.notifier).select(1.3);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final scan = find.byKey(const Key('pairing-scan'));
      final submit = find.byKey(const Key('pairing-submit'));
      await _reach(tester, scan);
      expect(
        tester.getRect(scan).bottom,
        lessThanOrEqualTo(tester.getRect(submit).top + 0.1),
      );
      expect(tester.getRect(submit).right, lessThanOrEqualTo(375));
    });
  }
}
