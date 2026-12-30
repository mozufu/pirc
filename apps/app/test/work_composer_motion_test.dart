import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/work/composer/composer_controller.dart';
import 'package:pirc_app/src/work/session_controller.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

void main() {
  group('work composer action motion', () {
    appTest('full motion: Send and Stop cross-fade in 150ms in one place', (
      tester,
    ) async {
      final app = _WorkApp();
      final container = await app.pump(tester);
      expect(find.byKey(const Key('stop-button')), findsNothing);
      final place = tester.getRect(find.byKey(const Key('send-button')));

      await app.setRun(tester, container, 'running');
      expect(find.byKey(const Key('send-button')), findsNothing);
      expect(find.byTooltip('Stop this work'), findsOneWidget);
      final mid = PircMotion.ease.transform(0.5);
      await tester.pump(const Duration(milliseconds: 75));
      expect(_iconOpacity(tester, 'send-stop'), closeTo(mid, 0.02));
      expect(_iconOpacity(tester, 'send-arrow'), closeTo(1 - mid, 0.02));
      await tester.pump(const Duration(milliseconds: 75));
      expect(_iconOpacity(tester, 'send-stop'), 1);
      expect(_iconOpacity(tester, 'send-arrow'), 0);
      expect(tester.getRect(find.byKey(const Key('stop-button'))), place);
      expect(tester.takeException(), isNull);

      await app.setRun(tester, container, null);
      expect(find.byKey(const Key('stop-button')), findsNothing);
      expect(find.byTooltip('Stop this work'), findsNothing);
      await tester.pump(const Duration(milliseconds: 150));
      expect(_iconOpacity(tester, 'send-arrow'), 1);
      expect(_iconOpacity(tester, 'send-stop'), 0);
      expect(app.sentCommands, isEmpty);
    });

    appTest('reduced motion fades the glyphs linearly and off switches at '
        'once', (tester) async {
      final reduced = _WorkApp();
      final reducedContainer = await reduced.pump(tester);
      reducedContainer
          .read(motionPreferenceProvider.notifier)
          .select(PircMotionPreference.reduced);
      await tester.pump();
      await reduced.setRun(tester, reducedContainer, 'running');
      await tester.pump(const Duration(milliseconds: 75));
      expect(_iconOpacity(tester, 'send-stop'), closeTo(0.5, 0.03));
      await tester.pump(const Duration(milliseconds: 75));
      expect(_iconOpacity(tester, 'send-stop'), 1);

      await disposeApp(tester);
      final off = _WorkApp();
      final offContainer = await off.pump(tester);
      offContainer
          .read(motionPreferenceProvider.notifier)
          .select(PircMotionPreference.off);
      await tester.pump();
      await off.setRun(tester, offContainer, 'running');
      expect(_iconOpacity(tester, 'send-stop'), 1);
      await off.setRun(tester, offContainer, null);
      expect(_iconOpacity(tester, 'send-stop'), 0);
      expect(_iconOpacity(tester, 'send-arrow'), 1);
    });

    appTest('system reduced motion wins over full for the stop change', (
      tester,
    ) async {
      final app = _WorkApp();
      final container = await app.pump(tester, reduceMotion: true);
      container
          .read(motionPreferenceProvider.notifier)
          .select(PircMotionPreference.full);
      await tester.pump();
      await app.setRun(tester, container, 'running');
      await tester.pump(const Duration(milliseconds: 75));
      expect(_iconOpacity(tester, 'send-stop'), closeTo(0.5, 0.03));
    });

    appTest('send enabled color and sending icon use fast full motion', (
      tester,
    ) async {
      final app = _WorkApp();
      final container = await app.pump(tester);
      final sendButton = find.byKey(const Key('send-button'));
      final colors = PircColorTokens.of(tester.element(sendButton));
      final disabled = colors['surface.subtle'];
      final enabled = colors['action.primary'];
      expect(_sendBackground(tester), disabled);

      await tester.enterText(
        find.byKey(const Key('composer-field')),
        'Steer this run',
      );
      await tester.pump();
      expect(_sendBackground(tester), disabled);
      final mid = PircMotion.ease.transform(0.5);
      await tester.pump(const Duration(milliseconds: 75));
      final expectedMid = Color.lerp(disabled, enabled, mid)!;
      expect(_sendBackground(tester), expectedMid);
      await tester.pump(const Duration(milliseconds: 75));
      expect(_sendBackground(tester), enabled);
      expect(tester.widget<IconButton>(sendButton).onPressed, isNotNull);

      final pending = Completer<ApiResponse>();
      app.holdCommands(pending.future);
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      for (
        var i = 0;
        i < 10 && !container.read(composerProvider('s2')).sending;
        i++
      ) {
        await tester.pump();
      }
      expect(container.read(composerProvider('s2')).sending, isTrue);
      await tester.pump();
      expect(tester.widget<IconButton>(sendButton).onPressed, isNull);
      expect(_iconOpacity(tester, 'send-arrow'), 1);
      expect(_iconOpacity(tester, 'send-spinner'), 0);

      await tester.pump(const Duration(milliseconds: 75));
      expect(_iconOpacity(tester, 'send-arrow'), closeTo(1 - mid, 0.02));
      await tester.pump(const Duration(milliseconds: 75));
      expect(_iconOpacity(tester, 'send-arrow'), 0);
      expect(_iconOpacity(tester, 'send-spinner'), 1);
      expect(find.byKey(const Key('send-button')), findsOneWidget);

      pending.complete(
        reply(202, {
          'command': {'id': 'c1', 'sessionId': 's2', 'status': 'accepted'},
        }),
      );
      await tester.pump();
      for (
        var i = 0;
        i < 10 && container.read(composerProvider('s2')).sending;
        i++
      ) {
        await tester.pump();
      }
      await tester.pump();
      expect(container.read(composerProvider('s2')).sending, isFalse);
      await tester.pump(const Duration(milliseconds: 75));
      expect(_iconOpacity(tester, 'send-arrow'), closeTo(mid, 0.05));
      await tester.pump(const Duration(milliseconds: 75));
      expect(_iconOpacity(tester, 'send-arrow'), 1);
      expect(_iconOpacity(tester, 'send-spinner'), 0);
      expect(app.sentCommands, hasLength(1));
      expect(app.sentCommands.single['payload'], {
        'type': 'prompt',
        'message': 'Steer this run',
      });
    });

    appTest('reduced and off send transitions keep their motion limits', (
      tester,
    ) async {
      final app = _WorkApp();
      final container = await app.pump(tester);
      container
          .read(motionPreferenceProvider.notifier)
          .select(PircMotionPreference.reduced);
      await tester.pump();
      final sendButton = find.byKey(const Key('send-button'));
      final colors = PircColorTokens.of(tester.element(sendButton));
      final disabled = colors['surface.subtle'];
      final enabled = colors['action.primary'];

      await tester.enterText(
        find.byKey(const Key('composer-field')),
        'Steer this run',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(_sendBackground(tester), Color.lerp(disabled, enabled, 0.5));
      await tester.pump(const Duration(milliseconds: 75));
      expect(_sendBackground(tester), enabled);

      final pending = Completer<ApiResponse>();
      app.holdCommands(pending.future);
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      for (
        var i = 0;
        i < 10 && !container.read(composerProvider('s2')).sending;
        i++
      ) {
        await tester.pump();
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(_iconOpacity(tester, 'send-arrow'), closeTo(0.5, 0.03));
      expect(_iconOpacity(tester, 'send-spinner'), closeTo(0.5, 0.03));
      await tester.pump(const Duration(milliseconds: 75));
      expect(_iconOpacity(tester, 'send-arrow'), 0);
      expect(_iconOpacity(tester, 'send-spinner'), 1);
      pending.complete(
        reply(202, {
          'command': {'id': 'c1', 'sessionId': 's2', 'status': 'accepted'},
        }),
      );
      await tester.pump();
      for (
        var i = 0;
        i < 10 && container.read(composerProvider('s2')).sending;
        i++
      ) {
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 150));
      expect(_iconOpacity(tester, 'send-arrow'), 1);
      expect(_iconOpacity(tester, 'send-spinner'), 0);

      await disposeApp(tester);
      final off = _WorkApp();
      final offContainer = await off.pump(tester);
      offContainer
          .read(motionPreferenceProvider.notifier)
          .select(PircMotionPreference.off);
      await tester.pump();
      final offSend = find.byKey(const Key('send-button'));
      final offColors = PircColorTokens.of(tester.element(offSend));
      await tester.enterText(
        find.byKey(const Key('composer-field')),
        'Steer this run',
      );
      await tester.pump();
      expect(_sendBackground(tester), offColors['action.primary']);
      final offPending = Completer<ApiResponse>();
      off.holdCommands(offPending.future);
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      for (
        var i = 0;
        i < 10 && !offContainer.read(composerProvider('s2')).sending;
        i++
      ) {
        await tester.pump();
      }
      await tester.pump();
      expect(_iconOpacity(tester, 'send-arrow'), 0);
      expect(_iconOpacity(tester, 'send-spinner'), 1);
      offPending.complete(
        reply(202, {
          'command': {'id': 'c2', 'sessionId': 's2', 'status': 'accepted'},
        }),
      );
      await tester.pump();
      for (
        var i = 0;
        i < 10 && offContainer.read(composerProvider('s2')).sending;
        i++
      ) {
        await tester.pump();
      }
      await tester.pump();
      expect(_iconOpacity(tester, 'send-arrow'), 1);
      expect(_iconOpacity(tester, 'send-spinner'), 0);
    });

    appTest('a preference change midway finishes the change without replay', (
      tester,
    ) async {
      final app = _WorkApp();
      final container = await app.pump(tester);
      await app.setRun(tester, container, 'running');
      await tester.pump(const Duration(milliseconds: 75));
      final before = _iconOpacity(tester, 'send-stop');
      expect(before, inExclusiveRange(0, 1));
      container
          .read(motionPreferenceProvider.notifier)
          .select(PircMotionPreference.reduced);
      await tester.pump();
      expect(_iconOpacity(tester, 'send-stop'), closeTo(before, 0.02));
      await tester.pump(const Duration(milliseconds: 150));
      expect(_iconOpacity(tester, 'send-stop'), 1);
    });
  });
}

class _WorkApp {
  _WorkApp() {
    session = FixtureSession('joined-mid-stream.json');
    (session.snapshot['session']! as Map)['binding'] = {
      'version': 1,
      'membership': {'revision': 3, 'legacyWorkspaceId': 'm3air:notes'},
      'execution': {
        'generation': 7,
        'workspaceId': 'm3air:notes',
        'nodeId': null,
        'modeId': 'default',
      },
    };
    gateway = session.install();
    gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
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

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    double width = 375,
    double height = 812,
    bool reduceMotion = false,
  }) async {
    final container = await pumpApp(
      tester,
      gateway: gateway,
      width: width,
      height: height,
      location: '/work?open=s2',
      reduceMotion: reduceMotion,
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    return container;
  }

  List<Map<Object?, Object?>> get sentCommands => [
    for (final request in gateway.sent('POST', '/api/sessions/s2/commands'))
      (request.json! as Map).cast<Object?, Object?>(),
  ];

  void holdCommands(Future<ApiResponse> replyFuture) {
    gateway.json.remove('POST /api/sessions/s2/commands');
    gateway.routes.insert(0, (request) async {
      if (request.method == 'POST' &&
          request.path == '/api/sessions/s2/commands') {
        return replyFuture;
      }
      return null;
    });
  }

  Future<void> setRun(
    WidgetTester tester,
    ProviderContainer container,
    String? status,
  ) async {
    if (status == null) {
      session.snapshot.remove('run');
    } else {
      session.snapshot['run'] = {'id': 'r1', 'status': status};
    }
    await container.read(sessionControllerProvider('s2').notifier).reload();
    await tester.pump();
  }
}

Color _sendBackground(WidgetTester tester) {
  final material = tester.widget<Material>(
    find
        .descendant(
          of: find.byKey(const Key('send-button')),
          matching: find.byType(Material),
        )
        .first,
  );
  return material.color!;
}

double _iconOpacity(WidgetTester tester, String key) {
  final finder = find.byKey(ValueKey(key));
  if (finder.evaluate().isEmpty) return 0;
  return tester.widget<Opacity>(finder).opacity;
}
