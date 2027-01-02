import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/chat/reply_presentation.dart';
import 'package:pirc_app/src/chat/thread_data.dart';
import 'package:pirc_app/src/chat/thread_view.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/work_fixtures.dart';

/// [sender] is `me`, `system` or a pot; [second] is the time of day.
ThreadMessage _message(
  int seq,
  String sender,
  int second, {
  String? body,
  bool cut = false,
  List<MessageHandover> handovers = const [],
}) => ThreadMessage(
  id: 'm$seq',
  threadId: 't',
  seq: seq,
  authorKind: switch (sender) {
    'me' => 'user',
    'system' => 'system',
    _ => 'pot',
  },
  authorId: sender == 'me' || sender == 'system' ? null : sender,
  body: body ?? 'Message $seq',
  cut: cut,
  handovers: handovers,
  createdAt: at(9) + second * 1000,
);

Future<void> _pump(
  WidgetTester tester,
  List<ThreadMessage> messages, {
  ReplyPresentation replies = const ReplyPresentation(),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(375, 1400);
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        clockProvider.overrideWithValue(() => fixedNow),
        sharedPreferencesProvider.overrideWithValue(preferences),
      ],
      child: MaterialApp(
        theme: appTheme(Brightness.light),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: ThreadMessageList(
            view: ThreadView(messages: messages),
            replies: replies,
            avatarOf: (message) => SizedBox.square(
              key: ValueKey('avatar-${message.seq}'),
              dimension: AvatarSize.sm.diameter,
            ),
            nameOf: (message) => 'Name ${message.seq}',
            onLoadOlder: () {},
            onNewestShown: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Rect _bubble(WidgetTester tester, int seq) => tester.getRect(_frame(seq));

Finder _frame(int seq) => find
    .ancestor(
      of: find.textContaining('Message $seq', findRichText: true).first,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.decoration is BoxDecoration &&
            (widget.decoration! as BoxDecoration).borderRadius is BorderRadius,
      ),
    )
    .first;

/// Top left, top right, bottom right and bottom left.
List<double> _corners(WidgetTester tester, int seq) {
  final radius =
      (tester.widget<Container>(_frame(seq)).decoration! as BoxDecoration)
              .borderRadius!
          as BorderRadius;
  return [
    radius.topLeft.x,
    radius.topRight.x,
    radius.bottomRight.x,
    radius.bottomLeft.x,
  ];
}

Finder _avatar(int seq) => find.byKey(ValueKey('avatar-$seq'));
Finder _name(int seq) => find.text('Name $seq');

void main() {
  testWidgets('a message on its own is round and has its avatar and name', (
    tester,
  ) async {
    await _pump(tester, [_message(1, 'a', 0), _message(2, 'me', 1)]);
    expect(_corners(tester, 1), [18, 18, 18, 18]);
    expect(_corners(tester, 2), [18, 18, 18, 18]);
    expect(_avatar(1), findsOneWidget);
    expect(_name(1), findsOneWidget);
    expect(_bubble(tester, 2).top - _bubble(tester, 1).bottom, 10);
  });

  testWidgets('messages of one pot in a row share an avatar and a name', (
    tester,
  ) async {
    await _pump(tester, [
      _message(1, 'a', 0),
      _message(2, 'a', 60),
      _message(3, 'a', 120),
    ]);
    expect(_avatar(1), findsNothing);
    expect(_avatar(2), findsNothing);
    expect(_avatar(3), findsOneWidget);
    expect(_name(1), findsOneWidget);
    expect(_name(2), findsNothing);
    expect(_name(3), findsNothing);
    expect(_corners(tester, 1), [18, 18, 18, 6]);
    expect(_corners(tester, 2), [6, 18, 18, 6]);
    expect(_corners(tester, 3), [6, 18, 18, 18]);
    final bubbles = [for (var seq = 1; seq <= 3; seq++) _bubble(tester, seq)];
    expect(bubbles[1].top - bubbles[0].bottom, 3);
    expect(bubbles[2].top - bubbles[1].bottom, 3);
    expect({for (final bubble in bubbles) bubble.left}, hasLength(1));
    expect(tester.getRect(_avatar(3)).bottom, bubbles[2].bottom - 2);
  });

  testWidgets('messages of the user in a row are close too', (tester) async {
    await _pump(tester, [_message(1, 'me', 0), _message(2, 'me', 60)]);
    expect(_corners(tester, 1), [18, 18, 6, 18]);
    expect(_corners(tester, 2), [18, 6, 18, 18]);
    expect(_bubble(tester, 2).top - _bubble(tester, 1).bottom, 3);
  });

  testWidgets('the avatar moves on to a message that arrives', (tester) async {
    final first = _message(1, 'a', 0);
    await _pump(tester, [first]);
    expect(_avatar(1), findsOneWidget);
    await _pump(tester, [first, _message(2, 'a', 10)]);
    expect(_avatar(1), findsNothing);
    expect(_avatar(2), findsOneWidget);
    expect(_corners(tester, 1), [18, 18, 18, 6]);
  });

  testWidgets('a picture in a message takes the corners of its place', (
    tester,
  ) async {
    await _pump(tester, [
      _message(
        1,
        'a',
        0,
        body:
            'Message 1\n\n```svg\n<svg xmlns="http://www.w3.org/2000/svg" '
            'viewBox="0 0 40 20"><rect width="40" height="20" fill="#24478f"/>'
            '</svg>\n```',
      ),
      _message(2, 'a', 10),
    ]);
    expect(_corners(tester, 1), [18, 18, 18, 6]);
    final picture = find.byKey(const ValueKey('message-picture'));
    final clip = tester.widget<ClipRRect>(
      find.descendant(of: picture, matching: find.byType(ClipRRect)).first,
    );
    expect(
      clip.borderRadius,
      const BorderRadius.only(
        topLeft: Radius.circular(6),
        topRight: Radius.circular(18),
        bottomRight: Radius.circular(18),
        bottomLeft: Radius.circular(6),
      ),
    );
    expect(_avatar(1), findsNothing);
    expect(_avatar(2), findsOneWidget);
  });

  group('a row ends', () {
    Future<void> expectEnd(
      WidgetTester tester,
      List<ThreadMessage> messages, {
      ReplyPresentation replies = const ReplyPresentation(),
    }) async {
      await _pump(tester, messages, replies: replies);
      final last = messages.last.seq;
      for (final seq in [1, last]) {
        expect(_avatar(seq), findsOneWidget, reason: 'avatar $seq');
        expect(_name(seq), findsOneWidget, reason: 'name $seq');
        expect(_corners(tester, seq), [18, 18, 18, 18]);
      }
    }

    testWidgets('at another sender', (tester) async {
      await expectEnd(tester, [_message(1, 'a', 0), _message(2, 'b', 1)]);
      await expectEnd(tester, [
        _message(1, 'a', 0),
        _message(2, 'me', 1),
        _message(3, 'a', 2),
      ]);
    });

    testWidgets('after five minutes', (tester) async {
      await expectEnd(tester, [_message(1, 'a', 0), _message(2, 'a', 300)]);
      await _pump(tester, [_message(1, 'a', 0), _message(2, 'a', 299)]);
      expect(_avatar(1), findsNothing);
    });

    testWidgets('at a new day', (tester) async {
      final day = 15 * 3600;
      await expectEnd(tester, [
        _message(1, 'a', day - 60),
        _message(2, 'a', day + 60),
      ]);
    });

    testWidgets('at a line of the system', (tester) async {
      await expectEnd(tester, [
        _message(1, 'a', 0),
        _message(2, 'system', 1),
        _message(3, 'a', 2),
      ]);
    });

    testWidgets('at something said under a message', (tester) async {
      await expectEnd(tester, [
        _message(1, 'a', 0, cut: true),
        _message(2, 'a', 1),
      ]);
      await expectEnd(tester, [
        _message(1, 'a', 0, handovers: const [MessageHandover(id: 'h')]),
        _message(2, 'a', 1),
      ]);
      await expectEnd(
        tester,
        [_message(1, 'a', 0), _message(2, 'a', 1)],
        replies: const ReplyPresentation(
          notices: {
            'm1': ['Not answered'],
          },
        ),
      );
      await _pump(
        tester,
        [_message(1, 'me', 0), _message(2, 'me', 1)],
        replies: const ReplyPresentation(
          waiting: {
            'm1': (text: 'Waiting', canTakeBack: false, notSent: false),
          },
        ),
      );
      expect(_corners(tester, 1), [18, 18, 18, 18]);
    });
  });
}
