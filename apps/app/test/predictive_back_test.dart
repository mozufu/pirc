import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/back_resolver.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/shell/app_drawer.dart';
import 'package:pirc_app/src/work/panels/panel_container.dart';
import 'package:pirc_app/src/work/project_screen.dart';
import 'package:pirc_app/src/work/work_conversation.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

/// Sends a real platform->Dart message on the engine's back gesture channel
/// (`flutter/backgesture`) and returns the Dart handler's decoded result.
Future<Object?> _sendGesture(
  WidgetTester tester,
  String method, [
  Map<String, Object?>? arguments,
]) async {
  Object? response;
  final message = const StandardMethodCodec().encodeMethodCall(
    MethodCall(method, arguments),
  );
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.backGesture.name,
    message,
    (ByteData? reply) {
      if (reply != null) {
        response = const StandardMethodCodec().decodeEnvelope(reply);
      }
    },
  );
  await tester.pump();
  return response;
}

Future<Object?> _start(WidgetTester tester) =>
    _sendGesture(tester, 'startBackGesture', const {
      'touchOffset': [5.0, 300.0],
      'progress': 0.0,
      'swipeEdge': 0,
    });

Future<Object?> _update(WidgetTester tester, double progress) =>
    _sendGesture(tester, 'updateBackGestureProgress', {
      'touchOffset': [100.0, 300.0],
      'progress': progress,
      'swipeEdge': 0,
    });

Future<Object?> _cancel(WidgetTester tester) =>
    _sendGesture(tester, 'cancelBackGesture');

Future<Object?> _commit(WidgetTester tester) =>
    _sendGesture(tester, 'commitBackGesture');

/// A real [WidgetsBindingObserver] receiving the engine's predictive events.
class _RecordingBackObserver with WidgetsBindingObserver {
  _RecordingBackObserver({this.accept = true});

  final bool accept;
  final events = <String>[];
  final progresses = <double>[];
  final touchOffsets = <Offset?>[];
  final edges = <SwipeEdge>[];
  int popCalls = 0;

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    events.add('start');
    progresses.add(backEvent.progress);
    touchOffsets.add(backEvent.touchOffset);
    edges.add(backEvent.swipeEdge);
    return accept;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    events.add('update');
    progresses.add(backEvent.progress);
  }

  @override
  void handleCancelBackGesture() => events.add('cancel');

  @override
  void handleCommitBackGesture() => events.add('commit');

  @override
  Future<bool> didPopRoute() async {
    popCalls++;
    return true;
  }
}

Uri _location(ProviderContainer container) =>
    container.read(routerProvider).routeInformationProvider.value.uri;

class _RetryGateway extends FakeGateway {
  Completer<ApiResponse>? nextCapabilities;

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (request.method == 'GET' &&
        request.path == '/api/capabilities' &&
        nextCapabilities != null) {
      requests.add(request);
      final pending = nextCapabilities!;
      nextCapabilities = null;
      return pending.future;
    }
    return super.answer(request);
  }
}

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

FakeGateway _sessionGateway({bool composer = false}) {
  final session = FixtureSession('joined-mid-stream.json');
  if (composer) {
    (session.snapshot['session']! as Map)['binding'] = _binding;
    session.snapshot['agent'] = {
      'model': {'provider': 'anthropic', 'id': 'opus'},
      'thinkingLevel': 'medium',
    };
  }
  final gateway = session.install();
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
  gateway.json['GET /api/threads'] = (_) => {'threads': <Object?>[]};
  gateway.json['GET /api/activity'] = (_) => {'activity': <Object?>[]};
  return gateway;
}

double _dx(WidgetTester tester) =>
    tester.getTopLeft(find.byType(WorkConversation)).dx;

void main() {
  test('the engine channel is flutter/backgesture', () {
    expect(SystemChannels.backGesture.name, 'flutter/backgesture');
  });

  testWidgets('a real observer receives start, update, cancel and commit', (
    tester,
  ) async {
    final observer = _RecordingBackObserver();
    WidgetsBinding.instance.addObserver(observer);
    addTearDown(() => WidgetsBinding.instance.removeObserver(observer));

    expect(await _start(tester), isTrue);
    expect(observer.events, ['start']);
    expect(observer.progresses, [0.0]);
    expect(observer.touchOffsets, [const Offset(5.0, 300.0)]);
    expect(observer.edges, [SwipeEdge.left]);

    await _update(tester, 0.35);
    expect(observer.events, ['start', 'update']);
    expect(observer.progresses, [0.0, 0.35]);
    await _cancel(tester);
    expect(observer.events, ['start', 'update', 'cancel']);
    expect(observer.popCalls, 0, reason: 'cancel never pops the route');

    await _start(tester);
    await _update(tester, 0.8);
    await _commit(tester);
    expect(observer.events.last, 'commit');
    expect(observer.popCalls, 0, reason: 'an accepting observer owns commit');
  });

  testWidgets('Flutter notifies every accepting observer in one gesture', (
    tester,
  ) async {
    final first = _RecordingBackObserver();
    final second = _RecordingBackObserver();
    final rejecting = _RecordingBackObserver(accept: false);
    final fallback = _RecordingBackObserver(accept: false);
    for (final observer in [first, second, rejecting, fallback]) {
      WidgetsBinding.instance.addObserver(observer);
    }
    addTearDown(() {
      for (final observer in [first, second, rejecting, fallback]) {
        WidgetsBinding.instance.removeObserver(observer);
      }
    });

    expect(await _start(tester), isTrue);
    await _update(tester, 0.4);
    await _cancel(tester);
    // Both returning true were tracked; the rejecting observers saw only start.
    expect(first.events, ['start', 'update', 'cancel']);
    expect(second.events, ['start', 'update', 'cancel']);
    expect(rejecting.events, ['start']);
    expect(fallback.events, ['start']);
    expect(first.popCalls, 0);
    expect(second.popCalls, 0);
    expect(await _start(tester), isTrue);
    await _update(tester, 0.6);
    await _commit(tester);
    expect(first.events, [
      'start',
      'update',
      'cancel',
      'start',
      'update',
      'commit',
    ]);
    expect(second.events, [
      'start',
      'update',
      'cancel',
      'start',
      'update',
      'commit',
    ]);
    expect(rejecting.events, ['start', 'start']);
    expect(fallback.events, ['start', 'start']);
    expect(first.popCalls, 0);
    expect(second.popCalls, 0);
    expect(fallback.popCalls, 0, reason: 'acceptors suppress fallback pop');
  });

  testWidgets('commit falls back to a normal pop when nobody accepts', (
    tester,
  ) async {
    final fallback = _RecordingBackObserver(accept: false);
    WidgetsBinding.instance.addObserver(fallback);
    addTearDown(() => WidgetsBinding.instance.removeObserver(fallback));

    expect(await _start(tester), isFalse);
    await _update(tester, 0.5);
    await _cancel(tester);
    expect(fallback.events, ['start']);
    expect(fallback.popCalls, 0, reason: 'cancel does not pop');

    expect(await _start(tester), isFalse);
    await _update(tester, 0.5);
    await _commit(tester);
    expect(fallback.events, ['start', 'start']);
    expect(fallback.popCalls, 1, reason: 'no acceptor means handlePopRoute');
  });

  group('real app channel path', () {
    appTest(
      'accepts, moves dx, commits from low progress and cancels cleanly',
      (tester) async {
        final gateway = _sessionGateway();
        final container = await pumpApp(
          tester,
          gateway: gateway,
          width: 375,
          location: '/work?open=s2',
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        );
        expect(_location(container).toString(), '/work?open=s2');
        expect(find.byType(WorkConversation), findsOneWidget);
        final startDx = _dx(tester);
        expect(startDx, closeTo(0, 0.01));

        expect(await _start(tester), isTrue);
        await _update(tester, 0.3);
        expect(_dx(tester), closeTo(0.3 * 375, 0.5));
        expect(_location(container).toString(), '/work?open=s2');

        await _cancel(tester);
        await tester.pumpAndSettle();
        expect(_dx(tester), closeTo(startDx, 0.01));
        expect(_location(container).toString(), '/work?open=s2');
        expect(find.byType(WorkConversation), findsOneWidget);

        expect(await _start(tester), isTrue);
        await _update(tester, 0.08);
        expect(_dx(tester), closeTo(0.08 * 375, 0.5));
        await _commit(tester);
        await tester.pumpAndSettle();
        expect(_location(container).toString(), '/work');
        expect(find.byType(WorkConversation), findsNothing);
        // A repeated commit cannot pop a second time.
        await _commit(tester);
        await tester.pumpAndSettle();
        expect(_location(container).toString(), '/work');
      },
    );

    appTest('restoring while connecting blocks predictive accept and commit', (
      tester,
    ) async {
      final gateway = _RetryGateway();
      final session = FixtureSession('joined-mid-stream.json');
      session.install(gateway);
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        location: '/work?open=s2',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(_location(container).toString(), '/work?open=s2');
      expect(find.byType(WorkConversation), findsOneWidget);

      final pending = Completer<ApiResponse>();
      gateway.nextCapabilities = pending;
      unawaited(container.read(connectionProvider.notifier).start());
      await tester.pump();
      await tester.pump();
      final status = container.read(connectionProvider);
      expect(status.phase, ConnectionPhase.connecting);
      expect(status.restoringSession, isTrue);

      expect(await _start(tester), isFalse);
      await _update(tester, 0.5);
      await _commit(tester);
      await tester.pump();
      expect(_location(container).toString(), '/work?open=s2');
      expect(find.byType(WorkConversation), findsOneWidget);

      pending.complete(reply(200, capabilitiesJson()));
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      expect(await _start(tester), isTrue);
      await _update(tester, 0.5);
      expect(_dx(tester), closeTo(0.5 * 375, 0.5));
      await _commit(tester);
      await tester.pumpAndSettle();
      expect(_location(container).toString(), '/work');
    });

    appTest('branch switch swallows a stale commit and keeps the new URI', (
      tester,
    ) async {
      final fixture = ChatFixture();
      final gateway = fixture.install();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        location: '/work?open=s-fix',
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(await _start(tester), isTrue);
      await _update(tester, 0.3);

      await tester.tap(find.text('Chat'));
      await tester.pumpAndSettle();
      expect(_location(container).path, '/chat');
      container.read(routerProvider).go('/chat?open=t-butler');
      await tester.pumpAndSettle();
      expect(_location(container).queryParameters, {'open': 't-butler'});

      await _commit(tester);
      await tester.pumpAndSettle();
      expect(_location(container).queryParameters, {'open': 't-butler'});
    });

    appTest('a topmost sheet takes precedence and cancels a stale commit', (
      tester,
    ) async {
      final gateway = _sessionGateway();
      gateway.json.putIfAbsent(
        'GET /api/pots',
        () =>
            (_) => {
              'pots': [
                {
                  'id': 'p-butler',
                  'state': 'active',
                  'profile': {'name': 'Butler', 'avatarColor': 1},
                  'contextTrust': 'clean',
                },
              ],
            },
      );
      gateway.json['GET /api/budget-requests/b1'] = (_) => {
        'budgetRequest': {
          'id': 'b1',
          'potId': 'p-butler',
          'window': 'month',
          'amountMicros': 10000000,
          'reason': 'Two more runs',
          'state': 'pending',
          'createdAt': at(10, 50),
        },
      };
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        location: '/work?open=s2&budget=b1',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(_location(container).toString(), '/work?open=s2');
      expect(find.text('Butler asks for more budget'), findsOneWidget);

      // A sheet already on top rejects the pane gesture and commit closes
      // only the sheet through the normal Back path.
      expect(await _start(tester), isFalse);
      await _update(tester, 0.4);
      await _commit(tester);
      await tester.pumpAndSettle();
      expect(find.text('Butler asks for more budget'), findsNothing);
      expect(_location(container).toString(), '/work?open=s2');
      expect(find.byType(WorkConversation), findsOneWidget);

      // Accept a drag, then open a sheet before commit: the stale commit is
      // swallowed, the sheet stays on top and the URI does not pop.
      expect(await _start(tester), isTrue);
      await _update(tester, 0.2);
      container.read(routerProvider).go('/work?open=s2&budget=b1');
      await tester.pumpAndSettle();
      expect(find.text('Butler asks for more budget'), findsOneWidget);
      await _update(tester, 0.5);
      await _commit(tester);
      await tester.pumpAndSettle();
      expect(find.text('Butler asks for more budget'), findsOneWidget);
      expect(_location(container).toString(), '/work?open=s2');
      expect(find.byType(WorkConversation), findsOneWidget);
    });

    appTest('wide, side and drawer states fall back through normal Back once', (
      tester,
    ) async {
      final gateway = _sessionGateway();
      gateway.routes.add((request) {
        if (request.method == 'GET' &&
            request.path == '/api/sessions/s2/files') {
          return reply(200, {
            'path': '',
            'entries': <Object?>[],
            'truncated': false,
          });
        }
        return null;
      });

      final wide = await pumpApp(
        tester,
        gateway: gateway,
        width: 1300,
        location: '/work?open=s2',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(await _start(tester), isFalse);
      await _commit(tester);
      await tester.pumpAndSettle();
      expect(_location(wide).toString(), '/work');

      await disposeApp(tester);
      final side = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        location: '/work?open=s2&side=panel:files',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(find.byType(PanelContainer), findsOneWidget);
      expect(await _start(tester), isFalse);
      await _commit(tester);
      await tester.pumpAndSettle();
      expect(_location(side).queryParameters, {'open': 's2'});
      expect(find.byType(PanelContainer), findsNothing);
      expect(find.byType(WorkConversation), findsOneWidget);

      side.read(drawerOpenProvider.notifier).open();
      await tester.pumpAndSettle();
      expect(side.read(drawerOpenProvider), isTrue);
      expect(await _start(tester), isFalse);
      await _commit(tester);
      await tester.pumpAndSettle();
      expect(side.read(drawerOpenProvider), isFalse);
      expect(_location(side).queryParameters, {'open': 's2'});
    });

    appTest(
      'an open keyboard rejects predictive takeover before closing content',
      (tester) async {
        final gateway = _sessionGateway(composer: true);
        final container = await pumpApp(
          tester,
          gateway: gateway,
          width: 375,
          location: '/work?open=s2',
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        );
        await tester.tap(find.byKey(const Key('composer-field')));
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pumpAndSettle();
        expect(hasEditableFocus(), isTrue);

        expect(await _start(tester), isFalse);
        await _update(tester, 0.4);
        await _commit(tester);
        await tester.pumpAndSettle();
        expect(hasEditableFocus(), isFalse);
        expect(_location(container).toString(), '/work?open=s2');
        expect(find.byType(WorkConversation), findsOneWidget);
      },
    );

    appTest('project preview is lazy, inert and read-only while dragging', (
      tester,
    ) async {
      final fixture = WorkFixture();
      final gateway = fixture.install();
      gateway.json['GET /api/modes'] = (_) => {
        'modes': [
          {'id': 'default', 'label': 'Coding', 'project_config': false},
        ],
      };
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        location: '/work?open=s-fix&from=project%3Alaptop%3Apirc',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(find.byType(ProjectScreen), findsNothing);
      final writesBefore = gateway.requests
          .where((request) => request.method != 'GET')
          .length;
      expect(await _start(tester), isTrue);
      await _update(tester, 0.3);
      expect(find.byType(ProjectScreen), findsOneWidget);
      expect(find.byType(WorkConversation), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byType(ProjectScreen),
          matching: find.byWidgetPredicate(
            (widget) => widget is IgnorePointer && widget.ignoring,
          ),
        ),
        findsWidgets,
      );
      expect(
        gateway.requests.where((request) => request.method != 'GET').length,
        writesBefore,
      );
      await _commit(tester);
      await tester.pumpAndSettle();
      expect(_location(container).queryParameters, {
        'open': 'project:laptop:pirc',
      });
      expect(find.byType(ProjectScreen), findsOneWidget);
      expect(
        gateway.requests.where((request) => request.method != 'GET'),
        isEmpty,
      );
    });
  });
}
