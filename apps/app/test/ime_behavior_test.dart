import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/back_resolver.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/work/timeline.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';
import 'support/jump_button.dart';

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

void _addThreadMessages(
  List<Map<String, Object?>> messages,
  String threadId,
  int count,
) {
  final start = (messages.last['seq']! as int) + 1;
  for (var i = 0; i < count; i++) {
    final user = i.isEven;
    messages.add(
      messageJson(
        start + i,
        user
            ? 'Message $i about a draft and the scroll position while the '
                  'keyboard moves up and down on a phone.'
            : 'Reply $i keeps the visible anchor steady while the composer '
                  'grows and shrinks. ${'More words. ' * (i % 3 + 1)}',
        authorKind: user ? 'user' : 'pot',
        authorId: user ? null : 'p-butler',
        createdAt: at(9, start + i),
        threadId: threadId,
      ),
    );
  }
}

class _WorkFixture {
  _WorkFixture() {
    final session = FixtureSession('joined-mid-stream.json');
    this.session = session;
    final sessionJson = session.snapshot['session']! as Map;
    sessionJson['name'] = 'Keyboard work';
    sessionJson['binding'] = _binding;
    session.snapshot['agent'] = {
      'model': {'provider': 'anthropic', 'id': 'opus'},
      'thinkingLevel': 'medium',
    };
    final history = session.snapshot['history']! as List;
    for (var i = 0; i < 60; i++) {
      history.add({
        'role': i.isEven ? 'user' : 'assistant',
        'content':
            'Question $i about the keyboard animation and the timeline. '
            '${'More detail. ' * (i % 3 + 1)}',
        'timestamp': 1000 + i,
        if (i.isOdd) 'stopReason': 'stop',
      });
    }
    final gateway = session.install();
    this.gateway = gateway;
    gateway.json['GET /api/models'] = (_) => {'models': _models};
    gateway.json['GET /api/workspaces'] = (_) => {
      'workspaces': [
        {
          'id': 'm3air:notes',
          'hostId': 'h',
          'displayName': 'Notes',
          'mode': 'default',
          'kind': 'directory',
        },
      ],
    };
    gateway.json['GET /api/modes'] = (_) => {
      'modes': [
        {'id': 'default', 'label': 'Coding', 'project_config': false},
      ],
    };
    gateway.json['GET /api/nodes'] = (_) => {
      'nodes': [
        {'id': 'h', 'workspaces': <Object?>[]},
      ],
    };
    gateway.json['GET /api/pots'] = (_) => {'pots': <Object?>[]};
    gateway.json['GET /api/pot-works'] = (_) => {'works': <Object?>[]};
    gateway.json['GET /api/model-approvals'] = (_) => {
      'approvals': <Object?>[],
    };
    gateway.json['GET /api/effect-approvals'] = (_) => {
      'effectApprovals': <Object?>[],
    };
  }

  late final FixtureSession session;
  late final FakeGateway gateway;
}

Widget _testHost(Widget child) => ProviderScope(
  overrides: [clockProvider.overrideWithValue(() => fixedNow)],
  child: MaterialApp(
    theme: appTheme(Brightness.light),
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: Scaffold(body: child),
  ),
);

List<double> _rise(double height, {int frames = 18}) => [
  for (var i = 1; i <= frames; i++)
    height * Curves.easeOutCubic.transform(i / frames),
];

Future<void> _animate(
  WidgetTester tester,
  List<double> insets, {
  void Function()? afterFrame,
}) async {
  for (final inset in insets) {
    tester.view.viewInsets = FakeViewPadding(bottom: inset);
    await tester.pump(const Duration(milliseconds: 16));
    afterFrame?.call();
  }
}

Future<void> _rememberDraft(
  WidgetTester tester,
  Finder field,
  String draft,
) async {
  await tester.tap(field);
  await tester.pump();
  await tester.enterText(field, draft);
  await tester.pump();
}

bool _focused() => hasEditableFocus();

String _draft(WidgetTester tester, Finder field) =>
    tester.widget<TextField>(field).controller!.text;

String _location(ProviderContainer container) => container
    .read(routerProvider)
    .routeInformationProvider
    .value
    .uri
    .toString();

Future<void> _imeRoundTrip(
  WidgetTester tester, {
  void Function()? afterFrame,
}) async {
  await _animate(tester, _rise(300), afterFrame: afterFrame);
  await _animate(tester, _rise(300).reversed.toList(), afterFrame: afterFrame);
  // Rapid reversal: reopen, reverse partway, then rise again.
  await _animate(tester, [
    ..._rise(300, frames: 9),
    ..._rise(300, frames: 6).reversed.skip(1),
    ..._rise(300, frames: 12),
  ], afterFrame: afterFrame);
  tester.view.viewInsets = const FakeViewPadding(bottom: 0);
  await tester.pump(const Duration(milliseconds: 16));
  afterFrame?.call();
}

({String text, double top}) _readingAnchor(
  WidgetTester tester,
  Finder scrollable,
  List<String> candidates,
) {
  final bounds = tester.getRect(scrollable);
  for (final candidate in candidates) {
    final finder = find.textContaining(candidate, findRichText: true);
    final matches = finder.evaluate();
    for (var i = 0; i < matches.length; i++) {
      final rect = tester.getRect(finder.at(i));
      if (rect.top >= bounds.top + 8 && rect.bottom <= bounds.bottom - 8) {
        return (text: candidate, top: rect.top);
      }
    }
  }
  throw TestFailure('no reading message is visible in $bounds');
}

double _anchorTop(WidgetTester tester, String text) {
  final finder = find.textContaining(text, findRichText: true);
  expect(finder, findsOneWidget);
  return tester.getRect(finder).top;
}

Future<void> _checkRoute(
  WidgetTester tester, {
  required ProviderContainer container,
  required Finder field,
  required Finder scrollable,
  required String draft,
  required List<String> anchors,
}) async {
  await _rememberDraft(tester, field, draft);
  double pixels() => tester.state<ScrollableState>(scrollable).position.pixels;
  expect(pixels(), 0);
  // At the bottom the list keeps following at offset 0 on every IME frame.
  await _imeRoundTrip(
    tester,
    afterFrame: () =>
        expect(pixels(), 0, reason: 'stays at the bottom while typing'),
  );
  expect(_draft(tester, field), draft);
  expect(_focused(), isTrue);
  expect(pixels(), 0, reason: 'stays at the bottom while typing');

  // Scroll away, then animate the keyboard opening, closing and reversing
  // rapidly. The visible reading message must keep its screen position while
  // the offset compensates for the viewport change.
  await tester.drag(scrollable, const Offset(0, 300));
  await tester.pumpAndSettle();
  expect(pixels(), greaterThan(50));
  final away = pixels();
  final anchor = _readingAnchor(tester, scrollable, anchors);
  var moved = false;
  await _imeRoundTrip(
    tester,
    afterFrame: () {
      expect(
        _anchorTop(tester, anchor.text),
        closeTo(anchor.top, 2.0),
        reason: 'reading message stays on screen',
      );
      if (pixels() != away) moved = true;
    },
  );
  expect(moved, isTrue, reason: 'offset compensates the viewport change');
  expect(pixels(), closeTo(away, 1.0));
  expect(_anchorTop(tester, anchor.text), closeTo(anchor.top, 2.0));
  expect(_draft(tester, field), draft);
  expect(_focused(), isTrue);

  // Back clears editable focus first, stays on the item and keeps the draft.
  // The keyboard opening with focus also preserves the reading anchor.
  tester.view.viewInsets = const FakeViewPadding(bottom: 300);
  await tester.pump();
  expect(_anchorTop(tester, anchor.text), closeTo(anchor.top, 2.0));
  final beforeBack = _location(container);
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  expect(_focused(), isFalse);
  expect(_draft(tester, field), draft);
  expect(_anchorTop(tester, anchor.text), closeTo(anchor.top, 2.0));
  expect(_location(container), beforeBack);
  tester.view.viewInsets = const FakeViewPadding(bottom: 0);
  await tester.pump();
}

void main() {
  testWidgets('reading position survives a nonmonotonic Gboard viewport', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(1280, 2856);
    addTearDown(tester.view.reset);
    final messages = [
      for (var i = 0; i < 40; i++)
        Message(id: 'm$i', role: 'user', content: 'Message $i', createdAt: i),
    ];
    final timeline = WorkTimeline(
      messages: messages,
      messageBuilder: (_, message) =>
          SizedBox(height: 60, child: Text('row ${message.id}:')),
    );
    Future<void> frame(int inset, int viewport) async {
      tester.view.viewInsets = FakeViewPadding(bottom: inset.toDouble());
      await tester.pumpWidget(
        _testHost(
          Align(
            alignment: Alignment.topCenter,
            child: SizedBox(height: viewport / 3, child: timeline),
          ),
        ),
      );
    }

    // Physical pixels recorded on Android 16. As the navigation bar hands
    // off to Gboard the viewport first grows, then shrinks, and vice versa.
    await frame(0, 1944);
    final list = find.byType(Scrollable);
    tester.state<ScrollableState>(list).position.jumpTo(400);
    await tester.pump();
    final anchor = _readingAnchor(tester, list, [
      for (final message in messages) 'row ${message.id}:',
    ]);
    for (final (inset, viewport) in [
      (43, 1987),
      (220, 1964),
      (1008, 1176),
      (190, 1994),
      (146, 2016),
      (55, 1999),
      (12, 1956),
      (0, 1944),
    ]) {
      await frame(inset, viewport);
      expect(
        _anchorTop(tester, anchor.text),
        closeTo(anchor.top, 1),
        reason: 'inset $inset, viewport $viewport',
      );
    }
  });

  appTest('compact Chat DM keeps focus, draft and scroll anchors through IME', (
    tester,
  ) async {
    final fixture = ConversationFixture();
    _addThreadMessages(fixture.messages, 't-butler', 80);
    final gateway = fixture.install();
    final container = await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 812,
      location: '/chat?open=pot:p-butler',
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    await _checkRoute(
      tester,
      container: container,
      field: find.byKey(const ValueKey('thread-composer-field')),
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('thread-list')),
            matching: find.byType(Scrollable),
          )
          .first,
      draft: 'DM draft',
      anchors: [
        for (var i = 0; i < 80; i++)
          i.isEven ? 'Message $i about' : 'Reply $i keeps',
      ],
    );
  });

  appTest('compact group keeps focus, draft and scroll anchors through IME', (
    tester,
  ) async {
    final fixture = GroupFixture();
    _addThreadMessages(fixture.messages, 't-mobile', 80);
    final gateway = fixture.install();
    final container = await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 812,
      location: '/chat?open=t-mobile',
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    await _checkRoute(
      tester,
      container: container,
      field: find.byKey(const ValueKey('thread-composer-field')),
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('thread-list')),
            matching: find.byType(Scrollable),
          )
          .first,
      draft: 'Group draft',
      anchors: [
        for (var i = 0; i < 80; i++)
          i.isEven ? 'Message $i about' : 'Reply $i keeps',
      ],
    );
  });

  appTest('compact Work keeps focus, draft and scroll anchors through IME', (
    tester,
  ) async {
    final fixture = _WorkFixture();
    final container = await pumpApp(
      tester,
      gateway: fixture.gateway,
      width: 375,
      height: 812,
      location: '/work?open=s2',
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    await _checkRoute(
      tester,
      container: container,
      field: find.byKey(const Key('composer-field')),
      scrollable: find
          .descendant(
            of: find.byType(WorkTimeline),
            matching: find.byType(Scrollable),
          )
          .first,
      draft: 'Work draft',
      anchors: [for (var i = 0; i < 60; i++) 'Question $i about'],
    );
  });

  testWidgets('reduced motion jumps Work timeline to new content at once', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 700);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    Widget builder(BuildContext context, Message message) =>
        SizedBox(height: 50, child: Text('row ${message.id}'));
    var messages = [
      for (var i = 0; i < 60; i++)
        Message(
          id: 'm$i',
          role: i.isEven ? 'user' : 'assistant',
          content: 'Message $i',
          createdAt: i,
        ),
    ];
    Widget build() => ProviderScope(
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      child: MaterialApp(
        theme: appTheme(Brightness.light),
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: WorkTimeline(messages: messages, messageBuilder: builder),
        ),
      ),
    );
    await tester.pumpWidget(build());
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position;
    position.jumpTo(500);
    await tester.pump();
    messages = [
      ...messages,
      Message(
        id: 'm60',
        role: 'assistant',
        content: 'Message 60',
        createdAt: 60,
      ),
    ];
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));
    expect(newMessages(1), findsOneWidget);
    await tester.tap(jumpButton);
    await tester.pump();
    expect(position.pixels, 0);
  });

  testWidgets('Work timeline keeps its reading anchor while messages stream '
      'with the IME open', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 700);
    addTearDown(tester.view.reset);
    var messages = [
      for (var i = 0; i < 40; i++)
        Message(
          id: 'm$i',
          role: i.isEven ? 'user' : 'assistant',
          content: 'Message $i',
          createdAt: i,
        ),
    ];
    Widget build() => _testHost(
      WorkTimeline(
        messages: messages,
        messageBuilder: (_, message) =>
            SizedBox(height: 60, child: Text('row ${message.id}:')),
      ),
    );
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();
    final scrollable = find.byType(Scrollable);
    final position = tester.state<ScrollableState>(scrollable).position;
    // At the bottom, a streamed addition keeps following at offset 0.
    messages = [
      ...messages,
      Message(
        id: 'm40',
        role: 'assistant',
        content: 'Message 40',
        createdAt: 40,
      ),
    ];
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();
    expect(position.pixels, 0);
    expect(find.text('row m40:'), findsOneWidget);

    position.jumpTo(500);
    await tester.pump();
    final anchor = _readingAnchor(tester, scrollable, [
      for (var i = 0; i < messages.length; i++) 'row m$i:',
    ]);
    void expectAnchor() => expect(
      _anchorTop(tester, anchor.text),
      closeTo(anchor.top, 2.0),
      reason: 'streamed addition keeps the visible message steady',
    );

    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
    await tester.pump();
    expectAnchor();

    messages = [
      ...messages,
      Message(
        id: 'm41',
        role: 'assistant',
        content: 'Message 41',
        createdAt: 41,
      ),
    ];
    await tester.pumpWidget(build());
    await tester.pump();
    expectAnchor();

    // A reply and a keyboard frame can reach layout together. Count the
    // viewport change once and the growing history separately.
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    messages = [
      ...messages,
      Message(id: 'm42', role: 'user', content: 'Message 42', createdAt: 42),
    ];
    await tester.pumpWidget(build());
    await tester.pump();
    expectAnchor();

    tester.view.viewInsets = FakeViewPadding.zero;
    messages = [
      ...messages,
      Message(
        id: 'm43',
        role: 'assistant',
        content: 'Message 43',
        createdAt: 43,
      ),
    ];
    await tester.pumpWidget(build());
    await tester.pump();
    expectAnchor();
  });
}
