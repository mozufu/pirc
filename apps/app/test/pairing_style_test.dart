import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/pairing.dart';
import 'package:pirc_app/src/connection/pairing_v2.dart';
import 'package:pirc_app/src/connection/pairing_widgets.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/links.dart';
import 'package:pirc_app/src/platform/scanner.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';

const _link = 'pirc://pair?url=https%3A%2F%2Fgateway.test&token=new-token';
const _otherLink = 'pirc://pair?url=https%3A%2F%2Fother.test&token=other-token';
final _now = DateTime(2026, 11, 27, 9);
const _poll = Duration(seconds: 1);

/// A scanner whose calls wait until the test completes them.
class _HeldScanner implements Scanner {
  final completers = <Completer<String?>>[];

  @override
  Future<String?> scan() {
    final completer = Completer<String?>();
    completers.add(completer);
    return completer.future;
  }
}

/// A Gateway whose first capabilities request can be held to observe a v1
/// pairing check while a runtime link arrives.
class _HoldCapabilitiesGateway extends FakeGateway {
  Completer<void>? holdFirstCapabilities;
  int capabilitiesCalls = 0;

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (request.method == 'GET' && request.path == '/api/capabilities') {
      capabilitiesCalls++;
      if (capabilitiesCalls == 1 && holdFirstCapabilities != null) {
        await holdFirstCapabilities!.future;
      }
    }
    return super.answer(request);
  }
}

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
      pairingV2PollIntervalProvider.overrideWithValue(_poll),
      clockProvider.overrideWithValue(() => _now),
    ],
  );

  Future<void> begin(WidgetTester tester) async {
    if (find.byKey(const Key('pairing-v2-address')).evaluate().isEmpty) {
      await tester.tap(find.byKey(const Key('pairing-manual-toggle')));
      await tester.pumpAndSettle();
    }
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

final _reveal = find.byKey(const ValueKey('pairing-address-reveal'));

double _revealHeight(WidgetTester tester) => tester.getSize(_reveal).height;

double _revealOpacity(WidgetTester tester) => tester
    .widget<Opacity>(
      find.descendant(of: _reveal, matching: find.byType(Opacity)).first,
    )
    .opacity;

bool _focusInField() =>
    FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<TextField>() !=
    null;

int _filledActionCount() => find
    .byWidgetPredicate((widget) => widget is FilledButton)
    .evaluate()
    .length;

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
      await openPairingLink(tester);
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
      await openPairingLink(tester);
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
    await openPairingLink(tester);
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
    expect(find.text('Pair this device'), findsNothing);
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
      await _reach(tester, scan);
      expect(tester.getRect(scan).right, lessThanOrEqualTo(375));
      expect(find.byKey(const Key('pairing-v2-start')), findsNothing);

      // Manual entry expands inline; Scan and Continue fit and stack.
      await _reach(tester, find.byKey(const Key('pairing-manual-toggle')));
      await tester.tap(find.byKey(const Key('pairing-manual-toggle')));
      await tester.pumpAndSettle();
      await _reach(tester, find.byKey(const Key('pairing-v2-address')));
      await _reach(tester, find.byKey(const Key('pairing-v2-name')));
      final submit = find.byKey(const Key('pairing-v2-start'));
      await _reach(tester, scan);
      final scanRect = tester.getRect(scan);
      final submitRect = tester.getRect(submit);
      expect(scanRect.right, lessThanOrEqualTo(375));
      expect(submitRect.right, lessThanOrEqualTo(375));
      expect(scanRect.bottom, lessThanOrEqualTo(submitRect.top + 0.1));

      // The pairing link fits too.
      await openPairingLink(tester);
      await _reach(tester, find.byKey(const Key('pairing-link')));
      await _reach(tester, find.byKey(const Key('pairing-submit')));
      expect(
        tester.getRect(find.byKey(const Key('pairing-submit'))).right,
        lessThanOrEqualTo(375),
      );
      await openPairingLink(tester);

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

      await _reach(tester, find.byKey(const Key('pairing-manual-toggle')));
      await tester.tap(find.byKey(const Key('pairing-manual-toggle')));
      await tester.pumpAndSettle();
      final scan = find.byKey(const Key('pairing-scan'));
      await _reach(tester, find.byKey(const Key('pairing-v2-address')));
      await _reach(tester, find.byKey(const Key('pairing-v2-name')));
      final submit = find.byKey(const Key('pairing-v2-start'));
      await _reach(tester, scan);
      expect(
        tester.getRect(scan).bottom,
        lessThanOrEqualTo(tester.getRect(submit).top + 0.1),
      );
      expect(tester.getRect(submit).right, lessThanOrEqualTo(375));
    });
  }

  appTest('on a phone with a scanner, Scan is primary and manual entry '
      'expands inline with one primary', (tester) async {
    await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved.unpaired(),
      width: 375,
      height: 812,
      scanner: FakeScanner(),
    );
    expect(find.byKey(const Key('pairing-scan')), findsOneWidget);
    expect(
      tester.widget(find.byKey(const Key('pairing-scan'))),
      isA<FilledButton>(),
    );
    expect(find.byKey(const Key('pairing-v2-start')), findsNothing);
    expect(find.byKey(const Key('pairing-v2-address')), findsNothing);
    expect(find.byKey(const Key('pairing-manual-toggle')), findsOneWidget);
    expect(find.byKey(const Key('pairing-help')), findsOneWidget);
    expect(_filledActionCount(), 1);
    expect(_revealHeight(tester), 0);

    await tester.tap(find.byKey(const Key('pairing-manual-toggle')));
    await tester.pump();
    await tester.pump();
    expect(_focusInField(), isTrue);
    expect(
      tester.widget(find.byKey(const Key('pairing-v2-start'))),
      isA<FilledButton>(),
    );
    expect(
      tester.widget(find.byKey(const Key('pairing-scan'))),
      isA<OutlinedButton>(),
    );
    expect(_filledActionCount(), 1);

    await tester.pump(PircMotion.standard ~/ 2);
    final half = _revealHeight(tester);
    final halfOpacity = _revealOpacity(tester);
    await tester.pump(PircMotion.standard);
    final full = _revealHeight(tester);
    expect(full, greaterThan(0));
    expect(half, closeTo(full * PircMotion.standardCurve.transform(0.5), 1));
    expect(halfOpacity, closeTo(PircMotion.standardCurve.transform(0.5), 0.05));
    expect(_revealHeight(tester), closeTo(full, 0.01));
    expect(_revealOpacity(tester), 1);
    expect(find.byKey(const Key('pairing-v2-address')), findsOneWidget);
  });

  appTest('manual entry keeps text, selection, error and focus across '
      'collapse, rotation and resize', (tester) async {
    await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved.unpaired(),
      width: 375,
      height: 812,
      scanner: FakeScanner(),
    );
    await tester.tap(find.byKey(const Key('pairing-manual-toggle')));
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('pairing-v2-address'));
    expect(field, findsOneWidget);
    expect(_focusInField(), isTrue);

    await tester.enterText(field, 'not-an-address');
    await tester.tap(find.byKey(const Key('pairing-v2-start')));
    await tester.pumpAndSettle();
    expect(
      find.text('This is not a Gateway address, such as https://pirc.example.'),
      findsOneWidget,
    );
    final controller = tester.widget<TextField>(field).controller!;
    controller.selection = const TextSelection(baseOffset: 0, extentOffset: 4);
    await tester.pump();

    await tester.tap(find.byKey(const Key('pairing-manual-toggle')));
    await tester.pumpAndSettle();
    expect(field, findsNothing);
    expect(
      find.text('This is not a Gateway address, such as https://pirc.example.'),
      findsOneWidget,
    );
    expect(controller.text, 'not-an-address');
    expect(
      controller.selection,
      const TextSelection(baseOffset: 0, extentOffset: 4),
    );

    await tester.tap(find.byKey(const Key('pairing-manual-toggle')));
    await tester.pumpAndSettle();
    expect(field, findsOneWidget);
    expect(_focusInField(), isTrue);
    expect(
      controller.selection,
      const TextSelection(baseOffset: 0, extentOffset: 4),
    );
    expect(
      find.text('This is not a Gateway address, such as https://pirc.example.'),
      findsOneWidget,
    );

    // IME composition stays intact across rotation and resize.
    controller.value = controller.value.copyWith(
      composing: const TextRange(start: 0, end: 4),
    );
    await tester.pump();
    tester.view.physicalSize = const Size(812, 375);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(field, findsOneWidget);
    expect(controller.text, 'not-an-address');
    expect(
      controller.selection,
      const TextSelection(baseOffset: 0, extentOffset: 4),
    );
    expect(controller.value.composing, const TextRange(start: 0, end: 4));
    expect(
      find.text('This is not a Gateway address, such as https://pirc.example.'),
      findsOneWidget,
    );
    expect(_focusInField(), isTrue);

    tester.view.physicalSize = const Size(700, 900);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(controller.text, 'not-an-address');
    expect(
      controller.selection,
      const TextSelection(baseOffset: 0, extentOffset: 4),
    );
    expect(controller.value.composing, const TextRange(start: 0, end: 4));
    expect(
      find.text('This is not a Gateway address, such as https://pirc.example.'),
      findsOneWidget,
    );
    expect(_focusInField(), isTrue);
  });

  appTest('manual entry opens inline focused and stays above the keyboard', (
    tester,
  ) async {
    final saved = Saved.unpaired();
    await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: saved,
      width: 375,
      height: 812,
      scanner: FakeScanner(),
    );
    await tester.tap(find.byKey(const Key('pairing-manual-toggle')));
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('pairing-v2-address'));
    expect(field, findsOneWidget);
    expect(_focusInField(), isTrue);
    await tester.enterText(field, _link);
    final controller = tester.widget<TextField>(field).controller!;
    controller.selection = const TextSelection(baseOffset: 5, extentOffset: 9);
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
    expect(controller.text, _link);
    expect(
      controller.selection,
      const TextSelection(baseOffset: 5, extentOffset: 9),
    );
    final submit = find.byKey(const Key('pairing-v2-start'));
    await _reach(tester, submit);
    expect(tester.getRect(submit).bottom, lessThanOrEqualTo(visibleBottom));
  });

  appTest('reduced motion fades manual entry over 150 ms without moving it', (
    tester,
  ) async {
    await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved.unpaired(),
      width: 375,
      height: 812,
      scanner: FakeScanner(),
      reduceMotion: true,
    );
    await tester.tap(find.byKey(const Key('pairing-manual-toggle')));
    await tester.pump();
    await tester.pump();
    final full = _revealHeight(tester);
    expect(full, greaterThan(0));
    expect(_revealOpacity(tester), 0);
    await tester.pump(const Duration(milliseconds: 75));
    expect(_revealHeight(tester), closeTo(full, 0.01));
    expect(_revealOpacity(tester), closeTo(0.5, 0.05));
    await tester.pump(const Duration(milliseconds: 75));
    expect(_revealHeight(tester), closeTo(full, 0.01));
    expect(_revealOpacity(tester), 1);

    await tester.tap(find.byKey(const Key('pairing-manual-toggle')));
    await tester.pump();
    expect(_revealHeight(tester), closeTo(full, 0.01));
    expect(_revealOpacity(tester), 1);
    await tester.pump(const Duration(milliseconds: 75));
    expect(_revealHeight(tester), closeTo(full, 0.01));
    expect(_revealOpacity(tester), closeTo(0.5, 0.05));
    await tester.pump(const Duration(milliseconds: 75));
    await tester.pump(const Duration(milliseconds: 1));
    expect(_revealHeight(tester), 0);
    expect(find.byKey(const Key('pairing-v2-address')), findsNothing);
  });

  appTest('motion off jumps to the end state, including midway', (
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
    container
        .read(motionPreferenceProvider.notifier)
        .select(PircMotionPreference.off);
    await tester.pump();
    await tester.tap(find.byKey(const Key('pairing-manual-toggle')));
    await tester.pump();
    await tester.pump();
    final full = _revealHeight(tester);
    expect(full, greaterThan(0));
    expect(_revealOpacity(tester), 1);
    expect(find.byKey(const Key('pairing-v2-address')), findsOneWidget);
    await tester.tap(find.byKey(const Key('pairing-manual-toggle')));
    await tester.pump();
    expect(_revealHeight(tester), 0);
    expect(find.byKey(const Key('pairing-v2-address')), findsNothing);

    container
        .read(motionPreferenceProvider.notifier)
        .select(PircMotionPreference.full);
    await tester.pump();
    await tester.tap(find.byKey(const Key('pairing-manual-toggle')));
    await tester.pump();
    await tester.pump();
    await tester.pump(PircMotion.standard ~/ 2);
    expect(_revealHeight(tester), greaterThan(0));
    expect(_revealHeight(tester), lessThan(full));
    container
        .read(motionPreferenceProvider.notifier)
        .select(PircMotionPreference.off);
    await tester.pump();
    expect(_revealHeight(tester), closeTo(full, 0.01));
    expect(_revealOpacity(tester), 1);
  });

  appTest('without a scanner the address fields are shown with Continue as '
      'the one primary', (tester) async {
    final saved = Saved.unpaired();
    final gateway = FakeGateway();
    await pumpApp(
      tester,
      gateway: gateway,
      saved: saved,
      width: 375,
      height: 812,
    );
    expect(find.byKey(const Key('pairing-v2-address')), findsOneWidget);
    expect(
      tester.widget(find.byKey(const Key('pairing-v2-start'))),
      isA<FilledButton>(),
    );
    expect(find.byKey(const Key('pairing-scan')), findsNothing);
    expect(find.byKey(const Key('pairing-manual-toggle')), findsNothing);
    expect(find.byKey(const Key('pairing-mode-toggle')), findsOneWidget);
    expect(find.byKey(const Key('pairing-help')), findsOneWidget);
    expect(find.byKey(const Key('pairing-body')), findsOneWidget);
    expect(_filledActionCount(), 1);

    // The pairing link: its field, Pair and the error that keeps the input.
    await openPairingLink(tester);
    expect(
      tester.widget(find.byKey(const Key('pairing-submit'))),
      isA<FilledButton>(),
    );
    expect(_filledActionCount(), 1);
    await tester.enterText(
      find.byKey(const Key('pairing-link')),
      'https://gateway.test/pair',
    );
    await tester.tap(find.byKey(const Key('pairing-submit')));
    await tester.pumpAndSettle();
    expect(find.text('This is not a pairing link.'), findsOneWidget);
    final field = tester.widget<TextField>(
      find.byKey(const Key('pairing-link')),
    );
    expect(field.controller!.text, 'https://gateway.test/pair');

    await tester.enterText(find.byKey(const Key('pairing-link')), _link);
    await tester.tap(find.byKey(const Key('pairing-submit')));
    await tester.pumpAndSettle();
    expect(saved.secrets.values[deviceTokenKey], 'new-token');
  });

  appTest('opened links show only the host and never leak the token', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final gateway = FakeGateway()..sendError = const TransportException('down');
    final saved = Saved.unpaired();
    await pumpApp(
      tester,
      gateway: gateway,
      saved: saved,
      width: 375,
      height: 812,
      links: FakeAppLinks(initial: _link),
      reduceMotion: true,
    );
    expect(
      find.text(
        'A pairing link for gateway.test was opened. Tap Pair to use it.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('new-token'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('new-token')), findsNothing);
    expect(find.byKey(const Key('pairing-body')), findsNothing);
    var field = tester.widget<TextField>(
      find.byKey(const Key('pairing-link'), skipOffstage: false),
    );
    expect(field.controller!.text, isEmpty);
    expect(gateway.requests, isEmpty);
    expect(saved.secrets.values, isEmpty);

    await tester.tap(find.byKey(const Key('pairing-submit')));
    await tester.pumpAndSettle();
    expect(find.text('The Gateway could not be reached.'), findsOneWidget);
    expect(find.textContaining('new-token'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('new-token')), findsNothing);
    field = tester.widget<TextField>(
      find.byKey(const Key('pairing-link'), skipOffstage: false),
    );
    expect(field.controller!.text, isEmpty);
    expect(saved.secrets.values, isEmpty);
    handle.dispose();
  });

  appTest('Help is a secondary action that leaves pairing untouched', (
    tester,
  ) async {
    final gateway = FakeGateway();
    final saved = Saved.unpaired();
    await pumpApp(
      tester,
      gateway: gateway,
      saved: saved,
      width: 375,
      height: 812,
      scanner: FakeScanner(),
    );
    final help = find.byKey(const Key('pairing-help'));
    expect(help, findsOneWidget);
    await _reach(tester, help);
    await tester.tap(help);
    await tester.pumpAndSettle();
    expect(gateway.requests, isEmpty);
    expect(saved.secrets.values, isEmpty);
  });

  appTest('manual link input is obscured from semantics while keeping IME, '
      'selection and paste', (tester) async {
    final handle = tester.ensureSemantics();
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        switch (call.method) {
          case 'Clipboard.getData':
            return clipboard == null ? null : {'text': clipboard};
          case 'Clipboard.hasStrings':
            return {'value': clipboard != null};
          case 'Clipboard.setData':
            clipboard = (call.arguments as Map?)?['text'] as String?;
            return null;
          default:
            return null;
        }
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved.unpaired(),
      width: 375,
      height: 812,
    );
    await openPairingLink(tester);
    final field = find.byKey(const Key('pairing-link'));
    final widget = tester.widget<TextField>(field);
    expect(widget.obscureText, isTrue);
    expect(widget.readOnly, isFalse);
    expect(widget.enabled, isTrue);
    expect(widget.enableSuggestions, isFalse);
    expect(widget.autocorrect, isFalse);
    final controller = widget.controller!;
    await tester.tap(field);
    await tester.pump();
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: _link,
        selection: const TextSelection(baseOffset: 5, extentOffset: 9),
        composing: const TextRange(start: 0, end: 9),
      ),
    );
    await tester.pump();
    expect(controller.text, _link);
    expect(
      controller.selection,
      const TextSelection(baseOffset: 5, extentOffset: 9),
    );
    expect(controller.value.composing, const TextRange(start: 0, end: 9));
    expect(find.bySemanticsLabel(RegExp('new-token')), findsNothing);
    final semantics = tester.getSemantics(find.byType(EditableText));
    expect(semantics.value, isNot(contains('new-token')));
    expect(semantics.toStringDeep(), isNot(contains('new-token')));
    expect(semantics.value, matches(RegExp(r'^•+$')));

    // Paste still works and keeps the value obscured from semantics.
    clipboard = _link;
    controller.value = const TextEditingValue(
      selection: TextSelection.collapsed(offset: 0),
    );
    await tester.pump();
    final editable = tester.state<EditableTextState>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    await editable.pasteText(SelectionChangedCause.toolbar);
    await tester.pump();
    expect(controller.text, _link);
    expect(controller.selection, TextSelection.collapsed(offset: _link.length));
    expect(
      tester
          .getSemantics(
            find.descendant(of: field, matching: find.byType(EditableText)),
          )
          .toStringDeep(),
      isNot(contains('new-token')),
    );
    handle.dispose();
  });

  appTest('scanner cannot launch twice at once', (tester) async {
    final scanner = _HeldScanner();
    await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved.unpaired(),
      width: 375,
      height: 812,
      scanner: scanner,
    );
    final scan = find.byKey(const Key('pairing-scan'));
    await tester.tap(scan);
    await tester.tap(scan);
    await tester.pump();
    expect(scanner.completers, hasLength(1));
    expect(tester.widget<FilledButton>(scan).onPressed, isNull);
    scanner.completers.single.complete(null);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(scan).onPressed, isNotNull);
    expect(scanner.completers, hasLength(1));
  });

  appTest('a delayed scanner result cannot override a newer runtime link', (
    tester,
  ) async {
    final gateway = FakeGateway();
    final saved = Saved.unpaired();
    final links = FakeAppLinks();
    final scanner = _HeldScanner();
    await pumpApp(
      tester,
      gateway: gateway,
      saved: saved,
      width: 375,
      height: 812,
      links: links,
      scanner: scanner,
      reduceMotion: true,
    );
    await tester.tap(find.byKey(const Key('pairing-scan')));
    await tester.pump();
    expect(scanner.completers, hasLength(1));
    links.push(_otherLink);
    await tester.pump();
    await tester.pump();
    expect(
      find.text(
        'A pairing link for other.test was opened. Tap Pair to use it.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('gateway.test'), findsNothing);
    scanner.completers.single.complete(_link);
    await tester.pumpAndSettle();
    expect(
      find.text(
        'A pairing link for other.test was opened. Tap Pair to use it.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('gateway.test'), findsNothing);
    expect(gateway.requests, isEmpty);
    expect(saved.secrets.values, isEmpty);
    await tester.tap(find.byKey(const Key('pairing-submit')));
    await tester.pumpAndSettle();
    expect(saved.secrets.values[deviceTokenKey], 'other-token');
    expect(saved.secrets.values[deviceTokenKey], isNot('new-token'));
  });

  appTest('a runtime link during checking keeps the host being paired', (
    tester,
  ) async {
    final hold = Completer<void>();
    final gateway = _HoldCapabilitiesGateway()..holdFirstCapabilities = hold;
    final links = FakeAppLinks(initial: _link);
    final saved = Saved.unpaired();
    final container = await pumpApp(
      tester,
      gateway: gateway,
      saved: saved,
      width: 375,
      height: 812,
      links: links,
      reduceMotion: true,
    );
    expect(
      find.text(
        'A pairing link for gateway.test was opened. Tap Pair to use it.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('pairing-submit')));
    await tester.pump();
    for (var i = 0; i < 20 && gateway.capabilitiesCalls < 1; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    await tester.pump();
    expect(gateway.capabilitiesCalls, 1);
    expect(container.read(pairingProvider).phase, PairingPhase.checking);
    expect(find.text('Checking…'), findsOneWidget);

    links.push(_otherLink);
    await tester.pump();
    await tester.pump();
    expect(container.read(pairingProvider).phase, PairingPhase.checking);
    expect(
      find.text(
        'A pairing link for gateway.test was opened. Tap Pair to use it.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('other.test'), findsNothing);
    expect(container.read(pairLinkInboxProvider), isNull);

    hold.complete();
    await tester.pumpAndSettle();
    expect(saved.secrets.values[deviceTokenKey], 'new-token');
    expect(saved.secrets.values[deviceTokenKey], isNot('other-token'));
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
  });

  appTest('an invalid runtime link does not reset the pairing error', (
    tester,
  ) async {
    final links = FakeAppLinks();
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved.unpaired(),
      width: 375,
      height: 812,
      links: links,
    );
    await openPairingLink(tester);
    await tester.enterText(
      find.byKey(const Key('pairing-link')),
      'https://gateway.test/pair',
    );
    await tester.tap(find.byKey(const Key('pairing-submit')));
    await tester.pumpAndSettle();
    expect(find.text('This is not a pairing link.'), findsOneWidget);
    expect(container.read(pairingProvider).phase, PairingPhase.invalid);

    links.push('not-a-link');
    await tester.pump();
    await tester.pump();
    expect(find.text('This is not a pairing link.'), findsOneWidget);
    expect(container.read(pairingProvider).phase, PairingPhase.invalid);
    expect(container.read(pairLinkInboxProvider), isNull);
  });

  for (final language in ['en', 'zh-TW']) {
    appTest('collapsed scanner and 1.3x keyboard keep the primary in view '
        '($language)', (tester) async {
      final container = await pumpApp(
        tester,
        gateway: FakeGateway(),
        saved: Saved.unpaired(),
        width: 375,
        height: 667,
        scanner: FakeScanner(),
        reduceMotion: true,
      );
      container.read(languageProvider.notifier).select(language);
      container.read(textScaleProvider.notifier).select(1.3);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('pairing-body')), findsNothing);
      expect(find.byKey(const Key('pairing-help')), findsOneWidget);

      const keyboard = 280.0;
      tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();
      final visibleBottom = 667 - keyboard;
      final scan = find.byKey(const Key('pairing-scan'));
      final scanRect = tester.getRect(scan);
      expect(scanRect.top, greaterThanOrEqualTo(0));
      expect(scanRect.bottom, lessThanOrEqualTo(visibleBottom));

      await tester.tap(find.byKey(const Key('pairing-manual-toggle')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('pairing-v2-address')), findsOneWidget);
      // The keyboard leaves no room for the explanation above the fields.
      expect(find.byKey(const Key('pairing-body')), findsNothing);
      final submit = find.byKey(const Key('pairing-v2-start'));
      final submitRect = tester.getRect(submit);
      expect(submitRect.top, greaterThanOrEqualTo(0));
      expect(submitRect.bottom, lessThanOrEqualTo(visibleBottom));
      expect(submitRect.right, lessThanOrEqualTo(375));
    });
  }
}
