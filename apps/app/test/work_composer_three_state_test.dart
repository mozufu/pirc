import 'dart:async';

import 'package:flutter/gestures.dart' show kLongPressTimeout, kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/settings/settings_widgets.dart';
import 'package:pirc_app/src/work/composer/attachments.dart';
import 'package:pirc_app/src/work/composer/composer_controller.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pirc_app/src/connection/storage.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

const _binding = {
  'version': 1,
  'membership': {'revision': 3, 'legacyWorkspaceId': 'm3air:notes'},
  'execution': {
    'generation': 7,
    'workspaceId': 'm3air:notes',
    'nodeId': null,
    'modeId': 'default',
  },
};

const _models = [
  {
    'provider': 'anthropic',
    'id': 'opus',
    'name': 'Opus',
    'reasoning': true,
    'thinkingLevels': ['low', 'medium', 'high', 'max'],
  },
];

class _Harness {
  _Harness({bool running = false, String? approvalMode}) {
    session = FixtureSession('joined-mid-stream.json');
    (session.snapshot['session']! as Map)['binding'] = _binding;
    session.snapshot['agent'] = {
      'model': {'provider': 'anthropic', 'id': 'opus'},
      'thinkingLevel': 'medium',
      'approvalMode': ?approvalMode,
    };
    if (running) session.snapshot['run'] = {'id': 'r1', 'status': 'running'};
    session.snapshot['queue'] = {
      'steering': <String>[],
      'followUp': <String>[],
    };
    gateway = session.install();
    gateway.json['GET /api/models'] = (_) => {'models': _models};
    gateway.json['GET /api/pots'] = (_) => {'pots': <Object?>[]};
    gateway.json['GET /api/pot-works'] = (_) => {'works': <Object?>[]};
    gateway.json['GET /api/workspaces'] = (_) => {'workspaces': <Object?>[]};
    gateway.json['GET /api/nodes'] = (_) => {'nodes': <Object?>[]};
    gateway.json['POST /api/sessions/s2/commands'] = (request) {
      final body = request.json! as Map;
      return reply(202, {
        'command': {
          'id': body['commandId'],
          'sessionId': 's2',
          'status': 'accepted',
        },
      });
    };
  }

  late final FixtureSession session;
  late final FakeGateway gateway;

  List<Map> get payloads => [
    for (final request in gateway.sent('POST', '/api/sessions/s2/commands'))
      (request.json! as Map)['payload'] as Map,
  ];
}

Future<ProviderContainer> _pump(
  WidgetTester tester,
  _Harness h, {
  double width = 375,
  double height = 812,
  List overrides = const [],
}) => pumpApp(
  tester,
  gateway: h.gateway,
  width: width,
  height: height,
  location: '/work?open=s2',
  reduceMotion: true,
  overrides: [clockProvider.overrideWithValue(() => fixedNow), ...overrides],
);

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const Key('composer-field')), text);
  await tester.pump();
}

Finder get _overlay => find.byKey(const ValueKey('send-choice-overlay'));

Future<TestGesture> _startLongPress(WidgetTester tester) async {
  final gesture = await tester.startGesture(
    tester.getCenter(find.byKey(const Key('send-button'))),
  );
  await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
  await tester.pump();
  return gesture;
}

Future<void> _pressShiftF10(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.f10);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pumpAndSettle();
}

void main() {
  group('three-state composer', () {
    appTest('collapsed is one row with attach and send, expands on focus '
        'and content, and collapses only on empty blur', (tester) async {
      final h = _Harness();
      await _pump(tester, h);
      final field = find.byKey(const Key('composer-field'));
      expect(find.byTooltip('Attach files'), findsOneWidget);
      expect(find.byKey(const Key('send-button')), findsOneWidget);
      expect(find.byKey(const Key('stop-button')), findsNothing);
      expect(find.byKey(const Key('model-button')), findsNothing);
      expect(find.byTooltip('Approval mode'), findsNothing);
      expect(tester.getSize(field).height, closeTo(52, 4));
      expect(tester.takeException(), isNull);

      await tester.tap(field);
      await tester.pump();
      expect(find.byKey(const Key('model-button')), findsOneWidget);
      expect(find.byTooltip('Approval mode'), findsNothing);
      expect(find.byTooltip('Attach files'), findsOneWidget);
      expect(tester.getSize(field).height, closeTo(52, 4));

      await _type(tester, 'Keep this');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(find.byKey(const Key('model-button')), findsOneWidget);

      await _type(tester, '');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(find.byKey(const Key('model-button')), findsNothing);
      expect(tester.getSize(field).height, closeTo(52, 4));
      expect(find.byTooltip('Attach files'), findsOneWidget);
    });

    appTest('full access keeps its shield warning collapsed and moves the '
        'shield beside the model when expanded', (tester) async {
      final h = _Harness(running: true, approvalMode: 'full-access');
      await _pump(tester, h);
      expect(find.byKey(const Key('stop-button')).hitTestable(), findsOne);
      expect(find.byTooltip('Approval mode'), findsOneWidget);
      expect(find.byIcon(LucideIcons.shieldOff), findsOneWidget);
      expect(find.byKey(const Key('model-button')), findsNothing);
      expect(find.byTooltip('Attach files'), findsOneWidget);
      expect(tester.takeException(), isNull);

      final topBar = find.byType(PircTopBar);
      expect(
        find.descendant(of: topBar, matching: find.byTooltip('Approval mode')),
        findsNothing,
      );
      final search = find.descendant(
        of: topBar,
        matching: find.byTooltip('Search messages'),
      );
      expect(search, findsOneWidget);
      expect(
        tester.getCenter(search).dx,
        greaterThan(tester.getCenter(topBar).dx),
        reason: 'search now rests at the trailing edge',
      );

      await tester.tap(find.byKey(const Key('composer-field')));
      await tester.pump();
      final model = tester.getRect(find.byKey(const Key('model-button')));
      final shield = tester.getRect(find.byTooltip('Approval mode'));
      expect(shield.left, greaterThanOrEqualTo(model.right - 0.5));

      await tester.tap(find.byTooltip('Approval mode'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pirc-select-menu')), findsOneWidget);
      expect(
        find.byKey(const Key('model-button')),
        findsOneWidget,
        reason: 'the open menu does not collapse the composer',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pirc-select-menu')), findsNothing);
      expect(
        find.byKey(const Key('model-button')),
        findsOneWidget,
        reason: 'the closed menu returns focus inside the composer',
      );
    });

    appTest('a collapsed full-access warning can change mode in place', (
      tester,
    ) async {
      final h = _Harness(running: true, approvalMode: 'full-access');
      await _pump(tester, h);
      await tester.tap(find.byTooltip('Approval mode'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pirc-select-menu')), findsOneWidget);
      expect(
        find.byKey(const Key('model-button')),
        findsNothing,
        reason: 'the collapsed warning keeps its row while the menu is open',
      );
      await tester.tap(find.widgetWithText(PircOptionRow, 'Auto'));
      await tester.pumpAndSettle();
      expect(h.payloads, [
        {'type': 'set_approval_mode', 'mode': 'auto'},
      ]);
      expect(tester.takeException(), isNull);
    });

    appTest('full access confirmation stays expanded and writes once', (
      tester,
    ) async {
      final h = _Harness(approvalMode: 'auto');
      final container = await _pump(tester, h, width: 700);
      container
          .read(approvalShieldProvider.notifier)
          .select(ApprovalShield.always);
      await tester.tap(find.byKey(const Key('composer-field')));
      await tester.pump();
      await tester.tap(find.byTooltip('Approval mode'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(PircOptionRow, 'Full access'));
      await tester.pumpAndSettle();
      expect(find.textContaining('without asking'), findsOneWidget);
      expect(
        find.byKey(const Key('model-button')),
        findsOneWidget,
        reason: 'the confirmation sheet does not collapse the composer',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(h.payloads, isEmpty);

      await tester.tap(find.byTooltip('Approval mode'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(PircOptionRow, 'Full access'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Allow full access'));
      await tester.pumpAndSettle();
      expect(h.payloads, [
        {'type': 'set_approval_mode', 'mode': 'full-access'},
      ]);
    });

    appTest('transient model sheet keeps the composer expanded and keeps '
        'selection, ending an IME composition', (tester) async {
      final h = _Harness();
      await _pump(tester, h);
      final field = find.byKey(const Key('composer-field'));
      await tester.tap(field);
      await tester.pump();
      await tester.tap(find.byKey(const Key('model-button')));
      await tester.pumpAndSettle();
      expect(find.text('Thinking'), findsOneWidget);
      expect(
        find.byKey(const Key('model-button')),
        findsOneWidget,
        reason: 'the model sheet does not collapse the empty focused row',
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('model-button')),
        findsOneWidget,
        reason: 'closing a transient sheet restores the composer',
      );

      await tester.tap(field);
      await tester.pump();
      const value = TextEditingValue(
        text: 'ni hao',
        selection: TextSelection(baseOffset: 0, extentOffset: 2),
        composing: TextRange(start: 0, end: 2),
      );
      tester.testTextInput.updateEditingValue(value);
      await tester.pump();
      final controller = tester.widget<TextField>(field).controller!;
      expect(controller.value, value);

      await tester.tap(find.byKey(const Key('model-button')));
      await tester.pumpAndSettle();
      expect(find.text('Thinking'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final restored = tester.widget<TextField>(field).controller!;
      expect(restored.text, 'ni hao');
      expect(restored.selection, value.selection);
      // The sheet took the focus: the composition ended and its text stays.
      expect(restored.value.composing, TextRange.empty);
      expect(tester.takeException(), isNull);
    });

    appTest('attachments expand the row and keep it open until removed and '
        'blurred', (tester) async {
      final h = _Harness();
      final container = await _pump(
        tester,
        h,
        overrides: [
          filePickerProvider.overrideWithValue(
            () async => AttachmentPick([
              PendingAttachment(
                id: 'a1',
                name: 'note.png',
                mimeType: 'image/png',
                bytes: Uint8List.fromList([1, 2]),
              ),
            ]),
          ),
        ],
      );
      expect(find.byKey(const Key('model-button')), findsNothing);
      await tester.tap(find.byTooltip('Attach files'));
      await tester.pumpAndSettle();
      expect(find.text('note.png'), findsOneWidget);
      expect(find.byKey(const Key('model-button')), findsOneWidget);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(find.byKey(const Key('model-button')), findsOneWidget);

      container.read(composerProvider('s2').notifier).removeAttachment('a1');
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(find.text('note.png'), findsNothing);
      expect(find.byKey(const Key('model-button')), findsNothing);
    });

    appTest('a four-line draft offers the shared larger editor and writes '
        'back to the composer', (tester) async {
      final h = _Harness();
      await _pump(tester, h, width: 700);
      await tester.tap(find.byKey(const Key('composer-field')));
      await tester.pump();
      await _type(tester, 'one\ntwo\nthree');
      expect(find.byKey(const ValueKey('expand-draft')), findsNothing);
      await _type(tester, 'one\ntwo\nthree\nfour');
      final opener = find.byKey(const ValueKey('expand-draft'));
      expect(opener, findsOneWidget);
      expect(find.byTooltip('Expand draft'), findsOneWidget);

      await tester.tap(opener);
      await tester.pumpAndSettle();
      final expandedField = find.byKey(const ValueKey('expanded-draft-field'));
      expect(expandedField, findsOneWidget);
      await tester.enterText(
        expandedField,
        'one\ntwo\nthree\nfour\nchanged in the larger editor',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('expanded-draft-done')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('composer-field')))
            .controller!
            .text,
        'one\ntwo\nthree\nfour\nchanged in the larger editor',
      );
      expect(find.byKey(const ValueKey('expand-draft')), findsOneWidget);
    });

    appTest('compact zh large text keeps attach, warning, stop and send in '
        'bounds', (tester) async {
      final h = _Harness(running: true, approvalMode: 'full-access');
      final container = await _pump(tester, h, width: 320, height: 640);
      container.read(textScaleProvider.notifier).select(1.3);
      container.read(languageProvider.notifier).select('zh-TW');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final l10n = AppLocalizations.of(
        tester.element(find.byKey(const Key('composer-field'))),
      );
      for (final (name, target) in [
        ('attach', find.byTooltip(l10n.attach)),
        ('stop', find.byKey(const Key('stop-button'))),
        ('field', find.byKey(const Key('composer-field'))),
      ]) {
        expect(target.hitTestable(), findsOneWidget, reason: name);
      }
      expect(find.byKey(const Key('send-button')), findsNothing);
      expect(find.byTooltip(l10n.approvalMode), findsOneWidget);
      await tester.tap(find.byKey(const Key('composer-field')));
      await tester.pump();
      await _type(tester, '一\n二\n三\n四\n五');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (final (name, target) in [
        ('attach', find.byTooltip(l10n.attach)),
        ('send', find.byKey(const Key('send-button'))),
        ('field', find.byKey(const Key('composer-field'))),
        ('expand', find.byKey(const ValueKey('expand-draft'))),
      ]) {
        expect(target.hitTestable(), findsOneWidget, reason: name);
      }
      expect(find.byKey(const Key('stop-button')), findsNothing);
    });
  });

  group('approval shield setting', () {
    final shield = find.byTooltip('Approval mode');
    for (final (setting, inAuto, inFull, collapsedFull) in [
      (ApprovalShield.fullAccess, false, true, true),
      (ApprovalShield.always, true, true, true),
      (ApprovalShield.never, false, false, false),
    ]) {
      appTest('${setting.name} shows it where it says', (tester) async {
        for (final (mode, expanded, collapsed) in [
          ('auto', inAuto, false),
          ('full-access', inFull, collapsedFull),
        ]) {
          final h = _Harness(approvalMode: mode);
          final container = await _pump(tester, h);
          container.read(approvalShieldProvider.notifier).select(setting);
          await tester.pumpAndSettle();
          expect(shield, collapsed ? findsOneWidget : findsNothing);
          await tester.tap(find.byKey(const Key('composer-field')));
          await tester.pump();
          expect(shield, expanded ? findsOneWidget : findsNothing);
          await disposeApp(tester);
        }
      });
    }

    appTest('is full access only by default and is kept on the device', (
      tester,
    ) async {
      final container = await _pump(tester, _Harness());
      expect(container.read(approvalShieldProvider), ApprovalShield.fullAccess);
      await disposeApp(tester);
      for (final setting in ApprovalShield.values) {
        final next = await pumpApp(
          tester,
          gateway: _Harness().gateway,
          saved: Saved(
            prefs: {
              PrefKeys.gatewayUrl: 'https://gateway.test/',
              PrefKeys.approvalShield: setting.name,
            },
          ),
        );
        expect(next.read(approvalShieldProvider), setting);
        await disposeApp(tester);
      }
    });

    appTest('is chosen in the General settings', (tester) async {
      final container = await pumpApp(
        tester,
        gateway: _Harness().gateway,
        location: '/settings/general',
      );
      for (final setting in [
        ApprovalShield.never,
        ApprovalShield.always,
        ApprovalShield.fullAccess,
      ]) {
        final row = find.byKey(ValueKey('approval-shield-${setting.name}'));
        await tester.scrollUntilVisible(
          row,
          setting == ApprovalShield.never ? 200 : -50,
          scrollable: find
              .descendant(
                of: find.byType(SettingsPage),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(container.read(approvalShieldProvider), setting);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(PrefKeys.approvalShield), setting.name);
      }
    });
  });

  group('Work settings', () {
    Future<void> open(
      WidgetTester tester,
      _Harness h, {
      double width = 375,
    }) async {
      await _pump(tester, h, width: width);
      await tester.tap(find.byTooltip('Panels'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Work settings'));
      await tester.pumpAndSettle();
    }

    GroupedRow row(WidgetTester tester, String mode) =>
        tester.widget<GroupedRow>(find.byKey(ValueKey('work-approval-$mode')));

    for (final width in [375.0, 1300.0]) {
      appTest('changes the mode at ${width.toInt()} and asks before full '
          'access', (tester) async {
        final h = _Harness(approvalMode: 'auto');
        await open(tester, h, width: width);
        expect(row(tester, 'auto').selected, isTrue);
        await tester.tap(find.byKey(const ValueKey('work-approval-read-only')));
        await tester.pumpAndSettle();
        expect(h.payloads, [
          {'type': 'set_approval_mode', 'mode': 'read-only'},
        ]);

        await tester.tap(
          find.byKey(const ValueKey('work-approval-full-access')),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('change any file'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Cancel'));
        await tester.pumpAndSettle();
        expect(h.payloads, hasLength(1));

        await tester.tap(
          find.byKey(const ValueKey('work-approval-full-access')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Allow full access'));
        await tester.pumpAndSettle();
        expect(h.payloads.last, {
          'type': 'set_approval_mode',
          'mode': 'full-access',
        });
      });
    }

    appTest('is closed to a device without control', (tester) async {
      final h = _Harness(approvalMode: 'auto');
      h.session.lease = {'clientId': 'other-phone', 'generation': 4};
      await open(tester, h);
      expect(row(tester, 'read-only').enabled, isFalse);
      expect(find.textContaining('has control'), findsOneWidget);
    });
  });

  group('one button', () {
    Finder send() => find.byKey(const Key('send-button'));
    Finder stop() => find.byKey(const Key('stop-button'));
    bool enabled(WidgetTester tester, Finder button) =>
        tester.widget<IconButton>(button).onPressed != null;

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      appTest('is Send or Stop in every state, ${mode.name}', (tester) async {
        final h = _Harness(running: true);
        final container = await _pump(tester, h);
        container.read(themeModeProvider.notifier).select(mode);
        await tester.pumpAndSettle();
        // Running with an empty box: Stop.
        expect(stop(), findsOneWidget);
        expect(send(), findsNothing);
        expect(enabled(tester, stop()), isTrue);
        final place = tester.getRect(stop());
        await tester.tap(find.byKey(const Key('composer-field')));
        await tester.pump();
        final expandedPlace = tester.getRect(stop());
        expect(expandedPlace.size, place.size);
        await _type(tester, '   ');
        await tester.pumpAndSettle();
        expect(send(), findsNothing);
        // Running with text: Send, in the same place.
        await _type(tester, 'More');
        await tester.pumpAndSettle();
        expect(stop(), findsNothing);
        expect(enabled(tester, send()), isTrue);
        expect(tester.getRect(send()), expandedPlace);
        expect(tester.takeException(), isNull);
      });

      appTest('idle with an empty box is a disabled Send, ${mode.name}', (
        tester,
      ) async {
        final h = _Harness();
        final container = await _pump(tester, h);
        container.read(themeModeProvider.notifier).select(mode);
        await tester.pumpAndSettle();
        expect(stop(), findsNothing);
        expect(enabled(tester, send()), isFalse);
      });
    }

    appTest('a double tap on Send does not stop the run', (tester) async {
      final h = _Harness(running: true);
      await _pump(tester, h);
      await _type(tester, 'First');
      await tester.tap(send());
      await tester.pumpAndSettle();
      expect(stop(), findsOneWidget);
      await tester.tap(stop());
      await tester.pump(const Duration(milliseconds: 100));
      expect(h.payloads, [
        {'type': 'steer', 'message': 'First'},
      ]);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(stop());
      await tester.pumpAndSettle();
      expect(h.payloads.map((p) => p['type']), ['steer', 'stop']);
    });

    appTest(
      'Enter in an empty box does not stop',
      (tester) async {
        final h = _Harness(running: true);
        await _pump(tester, h, width: 700);
        await tester.tap(find.byKey(const Key('composer-field')));
        await tester.pump(const Duration(seconds: 1));
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(h.payloads, isEmpty);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  });

  group('send while working setting', () {
    Future<void> send(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('send-button')));
      await tester.pumpAndSettle();
    }

    appTest('steers by default', (tester) async {
      final h = _Harness(running: true);
      final container = await _pump(tester, h);
      expect(container.read(sendWhileWorkingProvider), SendWhen.steer);
      await _type(tester, 'Now');
      await send(tester);
      expect(h.payloads.single['type'], 'steer');
    });

    appTest('queue: a tap, Enter and the screen reader action queue, and the '
        'chooser still steers one message', (tester) async {
      final semantics = tester.ensureSemantics();
      final h = _Harness(running: true);
      final container = await _pump(tester, h, width: 700);
      container
          .read(sendWhileWorkingProvider.notifier)
          .select(SendWhen.followUp);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PrefKeys.sendWhileWorking), 'followUp');

      await _type(tester, 'Tapped');
      await send(tester);
      await tester.tap(find.byKey(const Key('composer-field')));
      await _type(tester, 'Entered');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await _type(tester, 'Read out');
      tester.semantics.tap(find.semantics.byLabel('Send'));
      await tester.pumpAndSettle();
      await _type(tester, 'Chosen');
      final gesture = await _startLongPress(tester);
      await gesture.moveTo(tester.getCenter(find.text('Steer')));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(
        [for (final p in h.payloads) (p['type'], p['message'])],
        [
          ('follow_up', 'Tapped'),
          ('follow_up', 'Entered'),
          ('follow_up', 'Read out'),
          ('steer', 'Chosen'),
        ],
      );
      semantics.dispose();
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    appTest('is kept on the device and chosen in the General settings', (
      tester,
    ) async {
      final container = await pumpApp(
        tester,
        gateway: _Harness().gateway,
        location: '/settings/general',
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.sendWhileWorking: 'followUp',
          },
        ),
      );
      expect(container.read(sendWhileWorkingProvider), SendWhen.followUp);
      final row = find.byKey(const ValueKey('send-while-working-steer'));
      await tester.scrollUntilVisible(
        row,
        200,
        scrollable: find
            .descendant(
              of: find.byType(SettingsPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(container.read(sendWhileWorkingProvider), SendWhen.steer);
    });
  });

  group('compact send gestures', () {
    appTest('tap steers immediately; long press drag chooses queue once '
        'without changing the stored preference', (tester) async {
      final h = _Harness(running: true);
      final container = await _pump(tester, h);
      final send = find.byKey(const Key('send-button'));
      expect(find.byKey(const ValueKey('when-toggle')), findsNothing);
      expect(find.text('Steer'), findsNothing);
      expect(find.text('Queue'), findsNothing);

      await _type(tester, 'First');
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(h.payloads, [
        {'type': 'steer', 'message': 'First'},
      ]);
      await _type(tester, 'Second');
      var gesture = await _startLongPress(tester);
      expect(_overlay, findsOneWidget);
      expect(find.text('Steer'), findsOneWidget);
      expect(find.text('Queue'), findsOneWidget);
      await gesture.moveTo(tester.getCenter(find.text('Queue')));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(_overlay, findsNothing);
      expect(h.payloads, [
        {'type': 'steer', 'message': 'First'},
        {'type': 'follow_up', 'message': 'Second'},
      ]);
      expect(
        container.read(sendWhileWorkingProvider),
        SendWhen.steer,
        reason: 'a choice from the chooser is for one message',
      );

      await _type(tester, 'Third');
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(h.payloads.last, {'type': 'steer', 'message': 'Third'});

      await _type(tester, 'Fourth');
      gesture = await _startLongPress(tester);
      await gesture.moveTo(tester.getCenter(find.text('Steer')));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(h.payloads.last, {'type': 'steer', 'message': 'Fourth'});
      expect(h.payloads, hasLength(4));
    });

    appTest('releasing outside the targets cancels without sending', (
      tester,
    ) async {
      final h = _Harness(running: true);
      await _pump(tester, h);
      final send = find.byKey(const Key('send-button'));
      await _type(tester, 'Keep me');
      var gesture = await _startLongPress(tester);
      expect(_overlay, findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(_overlay, findsNothing);
      expect(h.payloads, isEmpty);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('composer-field')))
            .controller!
            .text,
        'Keep me',
      );

      gesture = await _startLongPress(tester);
      await gesture.moveTo(tester.getCenter(find.text('Queue')));
      await tester.pump();
      await gesture.moveTo(const Offset(4, 4));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(_overlay, findsNothing);
      expect(h.payloads, isEmpty);

      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(h.payloads, [
        {'type': 'steer', 'message': 'Keep me'},
      ]);
    });

    appTest('the choice is captured before a delayed upload', (tester) async {
      final h = _Harness(running: true);
      final container = await _pump(
        tester,
        h,
        overrides: [
          filePickerProvider.overrideWithValue(
            () async => AttachmentPick([
              PendingAttachment(
                id: 'a1',
                name: 'note.png',
                mimeType: 'image/png',
                bytes: Uint8List.fromList([1, 2]),
              ),
            ]),
          ),
        ],
      );
      await tester.tap(find.byTooltip('Attach files'));
      await tester.pumpAndSettle();
      await _type(tester, 'Queued upload');

      final upload = Completer<ApiResponse>();
      h.gateway.routes.insert(0, (request) {
        if (request.method == 'POST' &&
            request.path == '/api/sessions/s2/uploads') {
          return upload.future;
        }
        return null;
      });
      final gesture = await _startLongPress(tester);
      await gesture.moveTo(tester.getCenter(find.text('Queue')));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 10));
        if (h.gateway.sent('POST', '/api/sessions/s2/uploads').isNotEmpty) {
          break;
        }
      }
      expect(h.gateway.sent('POST', '/api/sessions/s2/uploads'), hasLength(1));
      // The per-send choice was captured when Send was activated.
      container.read(sendWhileWorkingProvider.notifier).select(SendWhen.steer);
      await tester.pump();
      upload.complete(
        reply(200, {
          'upload': {'id': 'uploaded-1'},
        }),
      );
      await tester.pumpAndSettle();
      expect(h.payloads, [
        {
          'type': 'follow_up',
          'message': 'Queued upload',
          'uploadIds': ['uploaded-1'],
        },
      ]);
    });

    appTest('a wide run has no toggle and offers the same chooser', (
      tester,
    ) async {
      final h = _Harness(running: true);
      await _pump(tester, h, width: 1300);
      await _type(tester, 'Wide');
      expect(find.byType(Segmented<SendWhen>), findsNothing);
      await tester.tap(
        find.byKey(const Key('send-button')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Queue'));
      await tester.pumpAndSettle();
      expect(h.payloads.single, {'type': 'follow_up', 'message': 'Wide'});
      expect(tester.takeException(), isNull);
    });

    appTest('the chooser stays on screen with the keyboard open at text scale '
        '2 and follows the button', (tester) async {
      final h = _Harness(running: true);
      final container = await _pump(tester, h);
      container.read(textScaleProvider.notifier).select(2);
      await tester.pumpAndSettle();
      await _type(tester, 'Room');
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('send-button')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      final track = find.byKey(const ValueKey('hold-chooser-track'));
      final send = find.byKey(const Key('send-button'));
      expect(
        tester.getRect(track).bottom,
        lessThanOrEqualTo(tester.getRect(send).top),
      );
      for (final label in ['Steer', 'Queue']) {
        final rect = tester.getRect(find.text(label));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.top, greaterThanOrEqualTo(0));
        expect(rect.bottom, lessThanOrEqualTo(812 - 320));
      }
      // The keyboard closes under the open chooser.
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(
        tester.getRect(send).top - tester.getRect(track).bottom,
        inInclusiveRange(0, 24),
      );
      expect(
        tester.getCenter(track).dx,
        moreOrLessEquals(tester.getCenter(send).dx, epsilon: 1),
      );
      expect(tester.takeException(), isNull);
    });

    appTest('keyboard opens the compact choices, chooses queue and cancels', (
      tester,
    ) async {
      final h = _Harness(running: true);
      await _pump(tester, h);
      await _type(tester, 'Keyboard');
      final button = tester.widget<IconButton>(
        find.byKey(const Key('send-button')),
      );
      button.focusNode!.requestFocus();
      await tester.pump();
      await _pressShiftF10(tester);
      expect(_overlay, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(_overlay, findsNothing);
      expect(h.payloads, [
        {'type': 'follow_up', 'message': 'Keyboard'},
      ]);

      await _type(tester, 'Cancel me');
      final again = tester.widget<IconButton>(
        find.byKey(const Key('send-button')),
      );
      again.focusNode!.requestFocus();
      await tester.pump();
      await _pressShiftF10(tester);
      expect(_overlay, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_overlay, findsNothing);
      expect(h.payloads, hasLength(1));
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('composer-field')))
            .controller!
            .text,
        'Cancel me',
      );
    });

    appTest('screen reader actions send steer or queue directly', (
      tester,
    ) async {
      final h = _Harness(running: true);
      await _pump(tester, h);
      await _type(tester, 'Accessible');
      final semantics = tester.ensureSemantics();
      final l10n = AppLocalizations.of(
        tester.element(find.byKey(const Key('composer-field'))),
      );
      final send = find.bySemanticsLabel('Send');
      expect(send, findsOneWidget);
      final node = tester.getSemantics(send);
      final data = node.getSemanticsData();
      expect(data.hint, contains('Drag up'));
      final ids = data.customSemanticsActionIds ?? const <int>[];
      final labels = {
        for (final id in ids) CustomSemanticsAction.getAction(id)?.label,
      };
      expect(labels, contains(l10n.sendSteerAction));
      expect(labels, contains(l10n.sendQueueAction));
      final queueId = ids.firstWhere(
        (id) =>
            CustomSemanticsAction.getAction(id)?.label == l10n.sendQueueAction,
      );
      // ignore: deprecated_member_use
      tester.binding.pipelineOwner.semanticsOwner!.performAction(
        node.id,
        SemanticsAction.customAction,
        queueId,
      );
      await tester.pumpAndSettle();
      expect(h.payloads, [
        {'type': 'follow_up', 'message': 'Accessible'},
      ]);
      semantics.dispose();
    });
  });
}
