import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/expanded_draft.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/work/composer/attachments.dart';
import 'package:pirc_app/src/work/composer/composer_controller.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

FakeGateway _runningWork() {
  final session = FixtureSession('joined-mid-stream.json');
  (session.snapshot['session'] as Map)['binding'] = {
    'version': 1,
    'membership': {'revision': 3, 'legacyWorkspaceId': 'm3air:notes'},
    'execution': {
      'generation': 7,
      'workspaceId': 'm3air:notes',
      'nodeId': null,
      'modeId': 'default',
    },
  };
  session.snapshot['agent'] = {'approvalMode': 'full-access'};
  session.snapshot['run'] = {'id': 'r1', 'status': 'running'};
  final gateway = WorkFixture().install(session.install());
  gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
  return gateway;
}

void main() {
  appTest('long file names leave room for a landscape draft and Send', (
    tester,
  ) async {
    final container = await pumpApp(
      tester,
      gateway: _runningWork(),
      width: 375,
      height: 812,
      location: '/work?open=s2',
      reduceMotion: true,
    );
    container.read(textScaleProvider.notifier).select(1.3);
    final field = find.byKey(const Key('composer-field'));
    await tester.enterText(field, 'one\ntwo\nthree\nfour\nfive\nsix\nseven');
    container
        .read(composerProvider('s2').notifier)
        .addAttachments(
          AttachmentPick([
            for (final id in ['left', 'right'])
              PendingAttachment(
                id: id,
                name: 'integration-report-very-long-filename-$id.txt',
                mimeType: 'text/plain',
                bytes: Uint8List(1),
              ),
          ]),
        );
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(812, 375);
    tester.view.viewInsets = const FakeViewPadding(bottom: 150);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final target in [field, find.byTooltip('Send')]) {
      expect(target.hitTestable(), findsOneWidget);
      expect(tester.getRect(target).bottom, lessThanOrEqualTo(225));
    }
    final last = find.byKey(const Key('attachment-right'));
    await tester.ensureVisible(last);
    await tester.pumpAndSettle();
    expect(last.hitTestable(), findsOneWidget);
  });

  appTest('long file names leave room for a landscape new conversation draft', (
    tester,
  ) async {
    final gateway = WorkFixture().install();
    gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
    final container = await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 812,
      location: '/work?open=new',
      overrides: [
        filePickerProvider.overrideWithValue(
          () async => AttachmentPick([
            for (final id in ['left', 'right'])
              PendingAttachment(
                id: id,
                name: 'integration-report-very-long-filename-$id.txt',
                mimeType: 'text/plain',
                bytes: Uint8List(1),
              ),
          ]),
        ),
      ],
      reduceMotion: true,
    );
    container.read(textScaleProvider.notifier).select(1.3);
    final field = find.byKey(const Key('new-conversation-field'));
    await tester.enterText(field, 'one\ntwo\nthree\nfour\nfive\nsix\nseven');
    await tester.tap(find.byTooltip('Attach files'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(812, 375);
    tester.view.viewInsets = const FakeViewPadding(bottom: 150);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final target in [
      field,
      find.byTooltip('Send'),
      find.byKey(expandDraftButtonKey),
    ]) {
      expect(target.hitTestable(), findsOneWidget);
      expect(tester.getRect(target).bottom, lessThanOrEqualTo(225));
    }
    final last = find.byKey(const Key('attachment-right'));
    await tester.ensureVisible(last);
    await tester.pumpAndSettle();
    expect(last.hitTestable(), findsOneWidget);
  });

  for (final location in ['/work?open=s2', '/work?open=new']) {
    appTest('at double text size the top bar gives way to the keyboard in a '
        'low window and comes back: $location', (tester) async {
      final created = location.endsWith('new');
      final gateway = created ? WorkFixture().install() : _runningWork();
      gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      AttachmentPick pick() => AttachmentPick([
        PendingAttachment(
          id: 'a',
          name: 'report.txt',
          mimeType: 'text/plain',
          bytes: Uint8List(1),
        ),
      ]);
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 812,
        height: 375,
        location: location,
        overrides: [filePickerProvider.overrideWithValue(() async => pick())],
        reduceMotion: true,
      );
      final field = find.byKey(
        Key(created ? 'new-conversation-field' : 'composer-field'),
      );
      await tester.enterText(field, 'one\ntwo\nthree');
      if (created) {
        await tester.tap(find.byTooltip('Attach files'));
      } else {
        container.read(composerProvider('s2').notifier).addAttachments(pick());
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(PircTopBar), findsOneWidget);

      tester.view.viewInsets = const FakeViewPadding(bottom: 150);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(PircTopBar), findsNothing);
      for (final target in [
        field,
        find.byTooltip('Send'),
        find.byKey(const Key('attachment-a')),
      ]) {
        expect(target.hitTestable(), findsOneWidget);
        expect(tester.getRect(target).top, greaterThanOrEqualTo(0));
        expect(tester.getRect(target).bottom, lessThanOrEqualTo(225));
      }

      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      expect(find.byType(PircTopBar), findsOneWidget);
      expect(
        tester.widget<TextField>(field).controller!.text,
        'one\ntwo\nthree',
      );
    });
  }

  for (final work in [false, true]) {
    appTest('${work ? 'Work' : 'Chat'} keeps editing and sending reachable '
        'through keyboard, large text and rotation', (tester) async {
      final container = await pumpApp(
        tester,
        gateway: work ? _runningWork() : ConversationFixture().install(),
        width: 375,
        height: 812,
        location: work ? '/work?open=s2' : '/chat?open=pot:p-butler',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      container.read(textScaleProvider.notifier).select(1.3);
      container.read(languageProvider.notifier).select('zh-TW');
      await tester.pumpAndSettle();
      final field = find.byKey(
        Key(work ? 'composer-field' : 'thread-composer-field'),
      );
      final l10n = AppLocalizations.of(tester.element(field));
      final send = work
          ? find.byTooltip(l10n.send)
          : find.byKey(const Key('thread-send'));
      // An empty box while the run works: the one button is Stop.
      final stop = find.byKey(const Key('stop-button'));
      if (work) expect(stop.hitTestable(), findsOneWidget);
      const value = TextEditingValue(
        text: '第一行\n第二行\n第三行\n第四行\n第五行\n第六行\n最後一行',
        selection: TextSelection(baseOffset: 4, extentOffset: 7),
      );
      await tester.showKeyboard(field);
      tester.testTextInput.updateEditingValue(value);
      await tester.pumpAndSettle();
      for (final (width, height, inset) in [
        (375.0, 812.0, 300.0),
        (320.0, 640.0, 260.0),
        (812.0, 375.0, 150.0),
        (1000.0, 760.0, 280.0),
        (1300.0, 760.0, 0.0),
        (375.0, 812.0, 0.0),
      ]) {
        tester.view.physicalSize = Size(width, height);
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pumpAndSettle();
        final reason = '$width x $height with $inset keyboard';
        expect(tester.takeException(), isNull, reason: reason);
        expect(
          tester.widget<TextField>(field).controller!.value,
          value,
          reason: reason,
        );
        expect(stop, findsNothing, reason: reason);
        for (final target in [field, send]) {
          expect(target.hitTestable(), findsOneWidget, reason: reason);
          expect(
            tester.getRect(target).bottom,
            lessThanOrEqualTo(height - inset + 0.5),
            reason: reason,
          );
        }
      }
    });
  }
}
