import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/work/work_conversation.dart';
import 'package:pirc_client/pirc_client.dart';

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
    appTest('cancel leaves the URL; commit goes through the resolver once', (
      tester,
    ) async {
      final session = FixtureSession('joined-mid-stream.json');
      final gateway = session.install();
      gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        location: '/work?open=s2',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(_location(container).toString(), '/work?open=s2');
      expect(find.byType(WorkConversation), findsOneWidget);

      expect(await _start(tester), isFalse);
      await _update(tester, 0.5);
      await tester.pumpAndSettle();
      expect(_location(container).toString(), '/work?open=s2');
      await _cancel(tester);
      await tester.pumpAndSettle();
      expect(_location(container).toString(), '/work?open=s2');
      expect(find.byType(WorkConversation), findsOneWidget);

      expect(await _start(tester), isFalse);
      await _update(tester, 0.7);
      await _commit(tester);
      await tester.pumpAndSettle();
      expect(_location(container).toString(), '/work');
      expect(find.byType(WorkConversation), findsNothing);
    });

    appTest('restoring while connecting blocks a predictive commit', (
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
      expect(await _start(tester), isFalse);
      await _update(tester, 0.5);
      await _commit(tester);
      await tester.pumpAndSettle();
      expect(_location(container).toString(), '/work');
    });
  });
}
