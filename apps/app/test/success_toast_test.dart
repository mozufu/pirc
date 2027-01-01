import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/work/project_screen.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';

Map<String, Object?> _device(String name) => {
  'id': 'd1',
  'name': name,
  'createdAt': 1000,
  'expiresAt': 2000,
  'lastUsedAt': 1500,
};

String _block(Map<String, Object?> data) =>
    '```pirc-artifact\n${jsonEncode(data)}\n```';

Map<String, Object?> _report(int version) => {
  'id': 'report',
  'version': version,
  'title': 'API report',
  'type': 'markdown',
  'summary': 'Three specs compared',
  'status': 'complete',
  'content': 'A short report.',
};

void main() {
  appTest('a saved device name is one success toast, never a second prompt', (
    tester,
  ) async {
    final gateway = FakeGateway();
    gateway.json['GET /api/device'] = (_) => {'device': _device('Pixel 9')};
    gateway.json['PATCH /api/device'] = (request) {
      final name = (request.json! as Map)['name'] as String;
      return {'device': _device(name)};
    };
    await pumpApp(tester, gateway: gateway, location: '/settings/device');
    await tester.enterText(
      find.byKey(const Key('this-device-name')),
      'Studio Pixel',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('this-device-save')));
    await tester.pumpAndSettle();
    expect(find.byType(PircToast), findsOneWidget);
    expect(find.text('Device name saved.'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });

  appTest('a refused device name shows its error and no success toast', (
    tester,
  ) async {
    final gateway = FakeGateway();
    gateway.json['GET /api/device'] = (_) => {'device': _device('Pixel 9')};
    gateway.json['PATCH /api/device'] = (_) =>
        apiError(500, 'internal', 'Storage is read-only.');
    await pumpApp(tester, gateway: gateway, location: '/settings/device');
    await tester.enterText(
      find.byKey(const Key('this-device-name')),
      'Studio Pixel',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('this-device-save')));
    await tester.pumpAndSettle();
    expect(find.byType(PircToast), findsNothing);
    expect(
      find.text('That did not work: Storage is read-only.'),
      findsOneWidget,
    );
  });

  appTest('a test push shows one success toast', (tester) async {
    final gateway = FakeGateway();
    gateway.json['GET /api/push'] = (_) => {
      'publicKey': 'KEY',
      'subscriptions': [
        {'id': 'sub1', 'kind': 'web', 'name': 'Firefox', 'failing': false},
      ],
    };
    gateway.json['POST /api/push/test'] = (_) => {'delivered': 1};
    await pumpApp(
      tester,
      gateway: gateway,
      location: '/settings/notifications',
    );
    await tester.tap(find.text('Send a test'));
    await tester.pumpAndSettle();
    expect(find.byType(PircToast), findsOneWidget);
    expect(find.text('Sent to 1 targets.'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });

  appTest('a failed test push stays a failure notice, not a success toast', (
    tester,
  ) async {
    final gateway = FakeGateway();
    gateway.json['GET /api/push'] = (_) => {
      'publicKey': 'KEY',
      'subscriptions': [
        {'id': 'sub1', 'kind': 'web', 'name': 'Firefox', 'failing': false},
      ],
    };
    gateway.json['POST /api/push/test'] = (_) =>
        apiError(500, 'internal', 'Push is unavailable.');
    await pumpApp(
      tester,
      gateway: gateway,
      location: '/settings/notifications',
    );
    await tester.tap(find.text('Send a test'));
    await tester.pumpAndSettle();
    expect(find.byType(PircToast), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byKey(const ValueKey('notifications-error')), findsOneWidget);
    expect(
      find.text('The test notification could not be sent. Try again.'),
      findsOneWidget,
    );
  });

  appTest('copying a result shows one success toast', (tester) async {
    final messages = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          messages.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final s = FixtureSession('joined-mid-stream.json');
    (s.snapshot['history']! as List).add({
      'role': 'assistant',
      'content': [
        {'type': 'text', 'text': 'Here it is.\n\n${_block(_report(1))}'},
      ],
      'stopReason': 'stop',
      'timestamp': 2000,
    });
    s.gateway = s.install();
    await pumpApp(
      tester,
      gateway: s.gateway!,
      width: 1300,
      height: 1200,
      location: '/work?open=s2',
    );
    final copy = find.byTooltip('Copy').first;
    await tester.ensureVisible(copy);
    await tester.pumpAndSettle();
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(messages, hasLength(1));
    expect(find.byType(PircToast), findsOneWidget);
    expect(find.text('Copied'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });

  appTest('creating a project opens it with one success toast', (tester) async {
    final gateway = FakeGateway();
    gateway.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
    gateway.json['GET /api/nodes'] = (_) => {
      'nodes': [
        {'id': 'laptop', 'workspaces': <Object?>[]},
      ],
    };
    gateway.json['POST /api/workspaces'] = (_) => reply(201, {
      'workspace': {
        'id': 'laptop:app',
        'hostId': 'h',
        'displayName': 'app',
        'mode': 'directory',
      },
    });
    await pumpApp(tester, gateway: gateway, location: '/work');
    await tester.tap(find.byTooltip('New project'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('project-host')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('laptop').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('project-name')), 'app');
    await tester.enterText(find.byKey(const Key('project-path')), '~/code/app');
    await tester.pump();
    await tester.tap(find.byKey(const Key('project-create')));
    await tester.pumpAndSettle();
    expect(find.byType(ProjectScreen), findsOneWidget);
    expect(find.byType(PircToast), findsOneWidget);
    expect(find.text('app was added.'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });

  appTest(
    'copying a chat message shows one shared toast, not a second prompt',
    (tester) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final fixture = ConversationFixture()
        ..messages = [
          messageJson(1, 'What should we check?', authorKind: 'user'),
          messageJson(
            2,
            'Release checklist\nShare the report',
            authorId: 'p-butler',
          ),
        ];
      await pumpApp(
        tester,
        gateway: fixture.install(),
        location: '/chat?open=pot:p-butler',
        width: 375,
        height: 812,
        reduceMotion: true,
      );
      final preview = find.textContaining('Release checklist');
      await tester.longPressAt(
        tester.getTopLeft(preview) + const Offset(18, 10),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copy whole message'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(copied, hasLength(1));
      expect(find.byType(PircToast), findsOneWidget);
      expect(find.text('Copied'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Copied'), findsNothing);
    },
  );
}
