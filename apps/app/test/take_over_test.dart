import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/work/questions.dart';
import 'package:pirc_app/src/work/work_data.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';

late ProviderContainer _container;

Uri _location() =>
    _container.read(routerProvider).routeInformationProvider.value.uri;

/// s2 opened by the pot "Tester", with one pot instruction in its history.
/// Without [potKnown] the pot is missing from `GET /api/pots`.
Future<FixtureSession> _open(
  WidgetTester tester, {
  String state = 'open',
  bool running = true,
  bool potKnown = true,
  String location = '/work?open=s2',
  double width = 1300,
  double height = 900,
  String potName = 'Tester',
  bool withQuestion = false,
  bool withError = false,
  double? textScale,
}) async {
  final s = FixtureSession('joined-mid-stream.json');
  final history = s.snapshot['history']! as List;
  history.add({
    'role': 'custom',
    'customType': 'pot-instruction',
    'content':
        'Instruction from $potName, a pot coordinating this work for the '
        'user:\n\nAdd the iPad keyboard test',
    'details': {
      'potId': 'p-tester',
      'potName': potName,
      'workId': 'w1',
      'instructionId': 'i1',
    },
    'timestamp': 1500,
  });
  if (withError) {
    history.add({
      'role': 'assistant',
      'content': [
        {'type': 'text', 'text': 'The test run stopped early.'},
      ],
      'stopReason': 'error',
      'errorMessage': 'The model stopped: overloaded',
      'timestamp': 1600,
    });
  }
  if (withQuestion) {
    s.snapshot['interactions'] = [
      {
        'id': 'q1',
        'kind': 'confirm',
        'runnerEpoch': 1,
        'status': 'pending',
        'request': {
          'title': 'Retry the failed cases?',
          'confirmLabel': 'Retry',
          'cancelLabel': 'Not now',
        },
      },
    ];
  }
  if (running) s.snapshot['run'] = {'id': 'r1', 'status': 'running'};
  final gateway = s.install();
  s.gateway = gateway;
  gateway.json['GET /api/pots'] = (_) => {
    'pots': [
      if (potKnown)
        {
          'id': 'p-tester',
          'state': 'active',
          'profile': {'name': potName, 'avatarColor': 2},
        },
    ],
  };
  gateway.json['GET /api/pot-works'] = (_) => {
    'works': [
      {
        'id': 'w1',
        'potId': 'p-tester',
        'sessionId': 's2',
        'workspaceId': 'm3air:notes',
        'title': 'iPad tests',
        'state': state,
      },
    ],
  };
  _container = await pumpApp(
    tester,
    gateway: gateway,
    location: location,
    width: width,
    height: height,
  );
  if (textScale != null) {
    _container.read(textScaleProvider.notifier).select(textScale);
    await tester.pumpAndSettle();
  }
  return s;
}

void main() {
  appTest('a pot instruction shows From and Not sent by you, from details', (
    tester,
  ) async {
    await _open(tester);
    expect(find.text('From Tester'), findsOneWidget);
    expect(find.text('Not sent by you'), findsOneWidget);
    expect(
      find.textContaining('Add the iPad keyboard test', findRichText: true),
      findsWidgets,
    );
    expect(
      find.textContaining('a pot coordinating', findRichText: true),
      findsNothing,
      reason: 'the preamble for the model is not shown',
    );
  });

  appTest('while the pot coordinates: the bar, and only Stop', (tester) async {
    await _open(tester);
    expect(find.textContaining('Tester coordinates this work'), findsOneWidget);
    final field = tester.widget<TextField>(
      find.byKey(const Key('composer-field')),
    );
    expect(field.enabled, isFalse);
    expect(field.decoration!.hintText, 'Take over to send messages');
    final stop = tester.widget<IconButton>(
      find.byKey(const Key('stop-button')),
    );
    expect(stop.onPressed, isNotNull);
  });

  appTest('at phone width the bar and the locked composer fit', (tester) async {
    await _open(tester, width: 375);
    expect(tester.takeException(), isNull, reason: 'no overflow');
    expect(find.byKey(const Key('pot-bar-avatar')), findsOneWidget);
    expect(find.byTooltip('Stop this work'), findsOneWidget);
    expect(find.byTooltip('Attach files'), findsOneWidget);
    expect(find.byKey(const Key('composer-field')), findsOneWidget);
    expect(find.byKey(const Key('model-button')), findsNothing);
  });

  appTest('coordination is a compact low-contrast row, not a dark card', (
    tester,
  ) async {
    await _open(tester);
    final bar = find.byKey(const Key('pot-bar'));
    expect(bar, findsOneWidget);
    final decoration =
        tester.widget<Container>(bar).decoration! as BoxDecoration;
    final colors = PircColorTokens.of(tester.element(bar));
    expect(decoration.color, colors['surface.subtle']);
    expect(decoration.color, isNot(colors['action.primary']));
    expect(
      find.descendant(of: bar, matching: find.byType(FilledButton)),
      findsNothing,
      reason: 'take over is a quiet text entry, not the main filled action',
    );
    expect(
      find.descendant(
        of: bar,
        matching: find.byKey(const Key('pot-bar-take-over')),
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'Tester coordinates this work. Answer or stop; take over to send.',
      ),
      findsOneWidget,
    );
    expect(tester.getSize(bar).height, lessThan(100));
  });

  for (final width in [375.0, 700.0, 1000.0, 1300.0]) {
    appTest('long pot name and large text fit at $width', (tester) async {
      await _open(
        tester,
        width: width,
        potName: 'Tester with a very long coordination name',
        withQuestion: width > 375,
        textScale: 1.3,
      );
      expect(tester.takeException(), isNull, reason: 'no overflow');
      final rect = tester.getRect(find.byKey(const Key('pot-bar')));
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(width));
      expect(
        find.textContaining(
          'Tester with a very long coordination name coordinates this work',
        ),
        findsOneWidget,
      );
    });
  }

  appTest('at double size the bar folds to one line above the question', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.runAsync(loadReadingFonts);
    await _open(tester, width: 360, height: 640, withQuestion: true);

    expect(tester.takeException(), isNull);
    expect(
      tester.getRect(find.byKey(const Key('pot-bar'))).height,
      lessThan(80),
    );
    expect(find.text('Retry the failed cases?').hitTestable(), findsOneWidget);
    expect(find.textContaining('Tester coordinates this work'), findsOneWidget);
  });

  appTest('pending question and error lead over the quiet coordination row', (
    tester,
  ) async {
    await _open(tester, width: 375, withQuestion: true, withError: true);
    expect(tester.takeException(), isNull);
    final bar = find.byKey(const Key('pot-bar'));
    expect(bar, findsOneWidget);
    expect(
      tester.widget<Container>(bar).decoration,
      isA<BoxDecoration>().having(
        (d) => d.color,
        'color',
        PircColorTokens.of(tester.element(bar))['surface.subtle'],
      ),
    );
    expect(find.byType(QuestionCard), findsOneWidget);
    expect(find.text('Retry the failed cases?'), findsOneWidget);
    expect(find.text('The model stopped: overloaded'), findsOneWidget);
    expect(
      find.descendant(
        of: bar,
        matching: find.textContaining('Retry the failed cases?'),
      ),
      findsNothing,
      reason: 'the question state is not duplicated in the coordination row',
    );
    final question = tester.getRect(find.byType(QuestionCard));
    expect(question.top, greaterThan(tester.getRect(bar).bottom));
  });

  appTest('take over uses the work ID, then a plain banner shows', (
    tester,
  ) async {
    final s = await _open(tester);
    s.gateway!.json['POST /api/pot-works/w1/take-over'] = (_) {
      s.gateway!.json['GET /api/pot-works'] = (_) => {
        'works': [
          {
            'id': 'w1',
            'potId': 'p-tester',
            'sessionId': 's2',
            'workspaceId': 'm3air:notes',
            'title': 'iPad tests',
            'state': 'taken_over',
          },
        ],
      };
      return {
        'work': {'id': 'w1', 'potId': 'p-tester', 'state': 'taken_over'},
      };
    };
    await tester.tap(find.text('Take over'));
    await tester.pumpAndSettle();
    expect(
      s.gateway!.sent('POST', '/api/pot-works/w1/take-over'),
      hasLength(1),
    );
    expect(
      find.text('Tester sends no more instructions here.'),
      findsOneWidget,
    );
    expect(find.text('Take over'), findsNothing);
    expect(
      tester.widget<TextField>(find.byKey(const Key('composer-field'))).enabled,
      isTrue,
    );
  });

  appTest(
    'an unknown take-over stays in the bar, checks again and never repeats',
    (tester) async {
      final s = await _open(tester);
      s.gateway!.json['POST /api/pot-works/w1/take-over'] = (_) =>
          throw const TransportException('response lost');
      await tester.tap(find.text('Take over'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pot-bar-error')), findsOneWidget);
      expect(
        find.text(
          'Not sure the take-over reached the Gateway. Check the work\'s '
          'current state; it was not taken over again.',
        ),
        findsOneWidget,
      );
      expect(find.text('Check status'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      final posts = s.gateway!
          .sent('POST', '/api/pot-works/w1/take-over')
          .length;
      expect(posts, 1);
      final reads = s.gateway!.sent('GET', '/api/pot-works').length;
      await tester.tap(find.byKey(const ValueKey('pot-bar-error-action')));
      await tester.pumpAndSettle();
      expect(
        s.gateway!.sent('GET', '/api/pot-works').length,
        greaterThan(reads),
      );
      expect(
        s.gateway!.sent('POST', '/api/pot-works/w1/take-over').length,
        posts,
      );
    },
  );

  appTest(
    'a delayed or failed take-over check keeps its notice and never repeats',
    (tester) async {
      final s = await _open(tester);
      final gateway = s.gateway!;
      final originalRead = gateway.json.remove('GET /api/pot-works')!;
      Completer<ApiResponse?>? heldRead;
      gateway.routes.insert(0, (request) {
        if (request.method == 'GET' && request.path == '/api/pot-works') {
          final held = heldRead;
          return held != null ? held.future : reply(200, originalRead(request));
        }
        return null;
      });
      gateway.json['POST /api/pot-works/w1/take-over'] = (_) =>
          throw const TransportException('response lost');
      await tester.tap(find.text('Take over'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pot-bar-error')), findsOneWidget);
      final posts = gateway.sent('POST', '/api/pot-works/w1/take-over').length;
      expect(posts, 1);
      final takeOver = find.byKey(const ValueKey('pot-bar-take-over'));
      expect(tester.widget<TextButton>(takeOver).onPressed, isNull);

      final pending = Completer<ApiResponse?>();
      heldRead = pending;
      final reads = gateway.sent('GET', '/api/pot-works').length;
      await tester.tap(find.byKey(const ValueKey('pot-bar-error-action')));
      await tester.pump();
      expect(gateway.sent('GET', '/api/pot-works').length, reads + 1);
      expect(find.byKey(const ValueKey('pot-bar-error')), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('pot-bar-error-action')),
            )
            .onPressed,
        isNull,
      );
      expect(tester.widget<TextButton>(takeOver).onPressed, isNull);

      pending.completeError(const TransportException('still lost'));
      heldRead = null;
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pot-bar-error')), findsOneWidget);
      expect(
        find.text(
          'Not sure the take-over reached the Gateway. Check the work\'s '
          'current state; it was not taken over again.',
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('pot-bar-error-action')),
            )
            .onPressed,
        isNotNull,
      );
      expect(tester.widget<TextButton>(takeOver).onPressed, isNull);
      expect(gateway.sent('POST', '/api/pot-works/w1/take-over').length, posts);

      await tester.tap(find.byKey(const ValueKey('pot-bar-error-action')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pot-bar-error')), findsNothing);
      expect(tester.widget<TextButton>(takeOver).onPressed, isNotNull);
      expect(gateway.sent('POST', '/api/pot-works/w1/take-over').length, posts);
    },
  );

  appTest('a pending take-over ignores another tap and disposal', (
    tester,
  ) async {
    final s = await _open(tester);
    final gateway = s.gateway!;
    final pending = Completer<ApiResponse?>();
    gateway.json.remove('POST /api/pot-works/w1/take-over');
    gateway.routes.insert(0, (request) {
      if (request.method == 'POST' &&
          request.path == '/api/pot-works/w1/take-over') {
        return pending.future;
      }
      return null;
    });
    final takeOver = find.byKey(const ValueKey('pot-bar-take-over'));
    await tester.tap(takeOver);
    await tester.pump();
    expect(gateway.sent('POST', '/api/pot-works/w1/take-over'), hasLength(1));
    await tester.tap(takeOver, warnIfMissed: false);
    await tester.pump();
    expect(gateway.sent('POST', '/api/pot-works/w1/take-over'), hasLength(1));
    await disposeApp(tester);
    pending.completeError(const TransportException('response lost'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(gateway.sent('POST', '/api/pot-works/w1/take-over'), hasLength(1));
  });

  appTest('409 taken_over from a second device counts as success', (
    tester,
  ) async {
    final s = await _open(tester);
    s.gateway!.json['POST /api/pot-works/w1/take-over'] = (_) =>
        apiError(409, 'taken_over', 'This work was already taken over');
    await tester.tap(find.text('Take over'));
    await tester.pumpAndSettle();
    expect(find.textContaining('did not work'), findsNothing);
    // It reads the works again.
    expect(s.gateway!.sent('GET', '/api/pot-works').length, greaterThan(1));
  });

  appTest('a pots_changed hint from another device ends the bar', (
    tester,
  ) async {
    final s = await _open(tester);
    s.gateway!.json['GET /api/pot-works'] = (_) => {
      'works': [
        {
          'id': 'w1',
          'potId': 'p-tester',
          'sessionId': 's2',
          'workspaceId': 'm3air:notes',
          'title': 'iPad tests',
          'state': 'taken_over',
        },
      ],
    };
    s.gateway!.socket('/api/hints')!.push({'type': 'pots_changed'});
    await tester.pumpAndSettle();
    expect(find.textContaining('coordinates this work'), findsNothing);
    expect(
      find.text('Tester sends no more instructions here.'),
      findsOneWidget,
    );
  });

  appTest('an Opened by pots row opens the work with the pot bar', (
    tester,
  ) async {
    await _open(tester, location: '/work');
    final chips = find.byType(FilterChips<WorkFilter>);
    final chip = find.descendant(
      of: chips,
      matching: find.text('Opened by pots'),
    );
    await tester.dragUntilVisible(chip, chips, const Offset(-80, 0));
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(find.textContaining('take it over'), findsOneWidget);
    final row = find.textContaining('From Tester', findRichText: true);
    expect(row, findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(_location().queryParameters['open'], 's2');
    expect(find.textContaining('Tester coordinates this work'), findsOneWidget);
    expect(find.byKey(const Key('pot-bar-avatar')), findsOneWidget);
  });

  appTest('the pot bar links back to the pot conversation', (tester) async {
    await _open(tester);
    await tester.tap(find.byKey(const Key('pot-bar-avatar')));
    await tester.pumpAndSettle();
    expect(_location().toString(), '/chat?open=pot%3Ap-tester');
  });

  appTest('after a take-over the banner still links back to the pot', (
    tester,
  ) async {
    await _open(tester, state: 'taken_over');
    await tester.tap(find.text('Tester sends no more instructions here.'));
    await tester.pumpAndSettle();
    expect(_location().toString(), '/chat?open=pot%3Ap-tester');
  });

  appTest('an unknown pot gives the bar a clear fallback and no link', (
    tester,
  ) async {
    await _open(tester, potKnown: false);
    expect(find.byKey(const Key('pot-bar-avatar')), findsNothing);
    expect(
      find.text(
        'Unknown pot coordinates this work. Answer or stop; take over to send.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.textContaining('coordinates this work'));
    await tester.pumpAndSettle();
    expect(_location().queryParameters['open'], 's2');
    expect(find.textContaining('coordinates this work'), findsOneWidget);
  });

  appTest('an unknown pot after a take-over keeps a clear quiet fallback', (
    tester,
  ) async {
    await _open(tester, state: 'taken_over', potKnown: false);
    expect(find.byKey(const Key('pot-bar-avatar')), findsNothing);
    expect(find.byKey(const Key('pot-bar')), findsNothing);
    expect(
      find.text('Unknown pot sends no more instructions here.'),
      findsOneWidget,
    );
  });
}
