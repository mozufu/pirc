import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/shell/app_drawer.dart';
import 'package:pirc_app/src/work/work_conversation.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';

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

FakeGateway _sessionGateway({bool chat = false}) {
  final gateway = chat ? ConversationFixture().install() : FakeGateway();
  final session = FixtureSession('joined-mid-stream.json');
  final sessionJson = session.snapshot['session']! as Map;
  sessionJson['name'] = 'Registration work';
  sessionJson['binding'] = _binding;
  session.snapshot['agent'] = {
    'model': {'provider': 'anthropic', 'id': 'opus'},
    'thinkingLevel': 'medium',
  };
  session.install(gateway);
  gateway.json['GET /api/models'] = (_) => {
    'models': [
      {
        'provider': 'anthropic',
        'id': 'opus',
        'name': 'Opus',
        'reasoning': true,
        'thinkingLevels': ['low', 'medium', 'high', 'max'],
      },
    ],
  };
  gateway.json['GET /api/workspaces'] = (_) => {
    'workspaces': [
      {
        'id': 'm3air:notes',
        'hostId': 'h',
        'displayName': 'notes',
        'mode': 'default',
        'kind': 'directory',
      },
    ],
  };
  gateway.json['GET /api/modes'] = (_) => {
    'modes': [
      {'id': 'default', 'label': 'Notes', 'project_config': false},
    ],
  };
  gateway.json['GET /api/activity'] = (_) => {'activity': <Object?>[]};
  if (!chat) {
    gateway.json['GET /api/pots'] = (_) => {
      'pots': [
        {
          'id': 'p-butler',
          'state': 'active',
          'profile': {'name': 'Butler', 'avatarColor': 1},
          'contextTrust': 'clean',
        },
      ],
    };
    gateway.json['GET /api/threads'] = (_) => {'threads': <Object?>[]};
  }
  gateway.json['GET /api/budget-requests/b1'] = (_) => {
    'budgetRequest': {
      'id': 'b1',
      'potId': 'p-butler',
      'window': 'month',
      'amountMicros': 10000000,
      'reason': 'Two more runs',
      'state': 'pending',
      'createdAt': 1000,
    },
  };
  return gateway;
}

Uri _location(ProviderContainer container) =>
    container.read(routerProvider).routeInformationProvider.value.uri;

Future<void> _lifecycle(WidgetTester tester, AppLifecycleState state) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/lifecycle',
    const StringCodec().encodeMessage(state.toString()),
    (ByteData? data) {},
  );
}

/// Records Flutter's outbound Android back registration without replacing
/// any platform handler already installed by the app or test harness.
List<bool> _captureRegistration(WidgetTester tester) {
  final calls = <bool>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  final previous = messenger.allMessagesHandler;
  messenger.allMessagesHandler = (channel, handler, message) {
    if (channel == SystemChannels.platform.name && message != null) {
      final call = SystemChannels.platform.codec.decodeMethodCall(message);
      if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
        expect(call.arguments, isA<bool>());
        calls.add(call.arguments as bool);
      }
    }
    if (previous != null) return previous(channel, handler, message);
    if (handler != null) return handler(message);
    return messenger.delegate.send(channel, message);
  };
  addTearDown(() => messenger.allMessagesHandler = previous);
  return calls;
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  required double width,
  required String location,
  bool chat = false,
}) async {
  await _lifecycle(tester, AppLifecycleState.resumed);
  return pumpApp(
    tester,
    gateway: _sessionGateway(chat: chat),
    width: width,
    height: 900,
    location: location,
    reduceMotion: true,
  );
}

void main() {
  void androidAppTest(
    String description,
    Future<void> Function(WidgetTester tester) body,
  ) {
    testWidgets(description, (tester) async {
      await body(tester);
      await disposeApp(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  for (final (width, layout) in [(375.0, 'compact'), (700.0, 'portrait')]) {
    androidAppTest(
      '$width $layout: cold work content enables back registration',
      (tester) async {
        final calls = _captureRegistration(tester);
        await _pump(tester, width: width, location: '/work?open=s2');
        expect(find.byType(WorkConversation), findsOneWidget);
        expect(calls, isNotEmpty, reason: 'no back registration call');
        expect(calls.last, isTrue, reason: 'calls=$calls');
      },
    );

    androidAppTest(
      '$width $layout: list to content to list never leaves stale enabling',
      (tester) async {
        final calls = _captureRegistration(tester);
        final container = await _pump(tester, width: width, location: '/work');
        expect(_location(container).toString(), '/work');
        expect(find.byType(WorkConversation), findsNothing);
        expect(calls, isNotEmpty, reason: 'no initial registration call');
        expect(calls.last, isFalse, reason: 'calls=$calls');

        await tester.tap(
          find.textContaining('Registration work', findRichText: true),
        );
        await tester.pumpAndSettle();
        expect(_location(container).toString(), '/work?open=s2');
        expect(find.byType(WorkConversation), findsOneWidget);
        expect(calls.last, isTrue, reason: 'calls=$calls');

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(_location(container).toString(), '/work');
        expect(find.byType(WorkConversation), findsNothing);
        expect(calls.last, isFalse, reason: 'calls=$calls');

        await tester.pumpAndSettle();
        expect(calls.last, isFalse, reason: 'calls=$calls');
      },
    );

    androidAppTest(
      '$width $layout: hidden open branch does not keep a visible list enabled',
      (tester) async {
        final calls = _captureRegistration(tester);
        final container = await _pump(
          tester,
          width: width,
          location: '/work?open=s2',
        );
        expect(find.byType(WorkConversation), findsOneWidget);
        expect(calls.last, isTrue, reason: 'calls=$calls');

        await tester.tap(find.text('Chat'));
        await tester.pumpAndSettle();
        expect(_location(container).toString(), '/chat');
        expect(calls.last, isFalse, reason: 'calls=$calls');
        await tester.pumpAndSettle();
        expect(calls.last, isFalse, reason: 'calls=$calls');
      },
    );

    androidAppTest(
      '$width $layout: returning to a hidden open branch re-enables registration',
      (tester) async {
        final calls = _captureRegistration(tester);
        final container = await _pump(
          tester,
          width: width,
          location: '/work?open=s2',
        );
        expect(find.byType(WorkConversation), findsOneWidget);
        expect(calls.last, isTrue, reason: 'calls=$calls');

        await tester.tap(find.text('Chat'));
        await tester.pumpAndSettle();
        expect(_location(container).toString(), '/chat');
        expect(calls.last, isFalse, reason: 'calls=$calls');

        await tester.tap(find.text('Work'));
        await tester.pumpAndSettle();
        expect(_location(container).toString(), '/work?open=s2');
        expect(find.byType(WorkConversation), findsOneWidget);
        expect(calls.last, isTrue, reason: 'calls=$calls');
      },
    );

    androidAppTest(
      '$width $layout: returning to a previously visited list disables registration',
      (tester) async {
        final calls = _captureRegistration(tester);
        final container = await _pump(tester, width: width, location: '/chat');
        expect(_location(container).toString(), '/chat');
        expect(calls.last, isFalse, reason: 'calls=$calls');

        await tester.tap(find.text('Work'));
        await tester.pumpAndSettle();
        expect(_location(container).toString(), '/work');
        expect(calls.last, isFalse, reason: 'calls=$calls');

        await tester.tap(
          find.textContaining('Registration work', findRichText: true),
        );
        await tester.pumpAndSettle();
        expect(_location(container).toString(), '/work?open=s2');
        expect(find.byType(WorkConversation), findsOneWidget);
        expect(calls.last, isTrue, reason: 'calls=$calls');

        await tester.tap(find.text('Chat'));
        await tester.pumpAndSettle();
        expect(_location(container).toString(), '/chat');
        expect(calls.last, isFalse, reason: 'calls=$calls');
      },
    );

    androidAppTest(
      '$width $layout: open to open keeps registration and ignores hidden focus changes',
      (tester) async {
        final calls = _captureRegistration(tester);
        final container = await _pump(
          tester,
          width: width,
          location: '/chat?open=t-butler',
          chat: true,
        );
        expect(_location(container).toString(), '/chat?open=t-butler');
        expect(calls.last, isTrue, reason: 'calls=$calls');

        await tester.tap(find.text('Work'));
        await tester.pumpAndSettle();
        expect(_location(container).toString(), '/work');
        expect(calls.last, isFalse, reason: 'calls=$calls');

        await tester.tap(
          find.textContaining('Registration work', findRichText: true),
        );
        await tester.pumpAndSettle();
        expect(_location(container).toString(), '/work?open=s2');
        expect(find.byType(WorkConversation), findsOneWidget);
        expect(calls.last, isTrue, reason: 'calls=$calls');

        await tester.tap(find.text('Chat'));
        await tester.pumpAndSettle();
        expect(_location(container).toString(), '/chat?open=t-butler');
        expect(calls.last, isTrue, reason: 'calls=$calls');
        await tester.pumpAndSettle();
        expect(calls.last, isTrue, reason: 'calls=$calls');

        await tester.tap(find.text('Work'));
        await tester.pumpAndSettle();
        expect(_location(container).toString(), '/work?open=s2');
        expect(calls.last, isTrue, reason: 'calls=$calls');
        final beforeFocus = calls.length;
        await tester.tap(find.byKey(const Key('composer-field')));
        await tester.pump();
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(_location(container).toString(), '/work?open=s2');
        expect(find.byType(WorkConversation), findsOneWidget);
        expect(calls.last, isTrue, reason: 'calls=$calls');
        expect(
          calls.skip(beforeFocus),
          isNot(contains(false)),
          reason: 'hidden branch focus change overwrote visible branch: $calls',
        );
      },
    );

    androidAppTest(
      '$width $layout: local work actions sheet registers and dismisses once',
      (tester) async {
        final calls = _captureRegistration(tester);
        final container = await _pump(tester, width: width, location: '/work');
        expect(_location(container).toString(), '/work');
        expect(calls.last, isFalse, reason: 'calls=$calls');

        await tester.longPress(
          find.textContaining('Registration work', findRichText: true),
        );
        await tester.pumpAndSettle();
        expect(find.text('Rename'), findsOneWidget);
        expect(calls.last, isTrue, reason: 'calls=$calls');

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Rename'), findsNothing);
        expect(_location(container).toString(), '/work');
        expect(find.byType(WorkConversation), findsNothing);
        expect(calls.last, isFalse, reason: 'calls=$calls');
      },
    );

    androidAppTest(
      '$width $layout: reactivating a branch keeps its local sheet registered',
      (tester) async {
        final calls = _captureRegistration(tester);
        final container = await _pump(tester, width: width, location: '/work');
        expect(calls.last, isFalse, reason: 'calls=$calls');

        await tester.longPress(
          find.textContaining('Registration work', findRichText: true),
        );
        await tester.pumpAndSettle();
        expect(find.text('Rename'), findsOneWidget);
        expect(calls.last, isTrue, reason: 'calls=$calls');

        container.read(routerProvider).go('/chat');
        await tester.pumpAndSettle();
        expect(_location(container).toString(), '/chat');
        expect(calls.last, isFalse, reason: 'calls=$calls');

        container.read(routerProvider).go('/work');
        await tester.pumpAndSettle();
        expect(_location(container).toString(), '/work');
        expect(find.text('Rename'), findsOneWidget);
        expect(calls.last, isTrue, reason: 'calls=$calls');

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Rename'), findsNothing);
        expect(_location(container).toString(), '/work');
        expect(calls.last, isFalse, reason: 'calls=$calls');
      },
    );

    androidAppTest(
      '$width $layout: root settings push and pop over open Work restores registration',
      (tester) async {
        final calls = _captureRegistration(tester);
        final container = await _pump(
          tester,
          width: width,
          location: '/work?open=s2',
        );
        expect(find.byType(WorkConversation), findsOneWidget);
        expect(calls.last, isTrue, reason: 'calls=$calls');

        unawaited(container.read(routerProvider).push('/settings'));
        await tester.pumpAndSettle();
        expect(container.read(routerProvider).state.uri.path, '/settings');
        expect(find.text('General'), findsOneWidget);
        expect(calls.last, isTrue, reason: 'calls=$calls');

        final beforePop = calls.length;
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(_location(container).toString(), '/work?open=s2');
        expect(find.byType(WorkConversation), findsOneWidget);
        expect(calls.last, isTrue, reason: 'calls=$calls');
        expect(
          calls.skip(beforePop),
          contains(true),
          reason: 'root pop did not restore registration: $calls',
        );
      },
    );

    androidAppTest(
      '$width $layout: root sheet closes before open Work and keeps registration',
      (tester) async {
        final calls = _captureRegistration(tester);
        final container = await _pump(
          tester,
          width: width,
          location: '/work?open=s2',
        );
        expect(find.byType(WorkConversation), findsOneWidget);
        expect(calls.last, isTrue, reason: 'calls=$calls');

        container.read(routerProvider).go('/work?open=s2&budget=b1');
        await tester.pumpAndSettle();
        expect(_location(container).toString(), '/work?open=s2');
        expect(find.text('Butler asks for more budget'), findsOneWidget);
        expect(calls.last, isTrue, reason: 'calls=$calls');

        final beforePop = calls.length;
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Butler asks for more budget'), findsNothing);
        expect(_location(container).toString(), '/work?open=s2');
        expect(find.byType(WorkConversation), findsOneWidget);
        expect(calls.last, isTrue, reason: 'calls=$calls');
        expect(
          calls.skip(beforePop),
          everyElement(isTrue),
          reason: 'sheet pop left a stale false: $calls',
        );
      },
    );

    androidAppTest(
      '$width $layout: drawer closes before open Work and keeps registration',
      (tester) async {
        final calls = _captureRegistration(tester);
        final container = await _pump(
          tester,
          width: width,
          location: '/work?open=s2',
        );
        expect(find.byType(WorkConversation), findsOneWidget);
        expect(calls.last, isTrue, reason: 'calls=$calls');

        container.read(drawerOpenProvider.notifier).open();
        await tester.pumpAndSettle();
        expect(find.text('Hosts'), findsOneWidget);
        expect(calls.last, isTrue, reason: 'calls=$calls');

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Hosts'), findsNothing);
        expect(_location(container).toString(), '/work?open=s2');
        expect(find.byType(WorkConversation), findsOneWidget);
        expect(calls.last, isTrue, reason: 'calls=$calls');

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(_location(container).toString(), '/work');
        expect(find.byType(WorkConversation), findsNothing);
        expect(calls.last, isFalse, reason: 'calls=$calls');
      },
    );
  }
}
