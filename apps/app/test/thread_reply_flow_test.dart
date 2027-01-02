import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/chat/chat_list_screen.dart';
import 'package:pirc_app/src/chat/reply_indicator.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

const _stoppedNotice = "You stopped Butler's reply.";

Future<void> _reveal(WidgetTester tester) async {
  // ReplyIndicator owns the 250 ms first-round threshold; pump past it and
  // settle the resulting frame.
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}

AppLocalizations _l10n(WidgetTester tester) =>
    AppLocalizations.of(tester.element(find.byType(Scaffold).first));

void _supportReplies(FakeGateway gateway) {
  final features = Map<String, Object?>.from(
    gateway.capabilities['features']! as Map,
  );
  features['threadReplies'] = {
    'supported': true,
    'enabled': true,
    'version': 1,
  };
  final hintKinds = <String>{
    ...(gateway.capabilities['hintKinds']! as List).cast<String>(),
    'threadReplies',
  };
  gateway.capabilities = {
    ...gateway.capabilities,
    'features': features,
    'hintKinds': hintKinds.toList(),
  };
}

Map<String, Object?> _replyJson({
  String id = 'r1',
  String threadId = 't-butler',
  String potId = 'p-butler',
  String phase = 'replying',
  int version = 2,
  String? triggerMessageId = 'm1',
  List<String> messageIds = const [],
  int? expiresAt,
  int? startedAt,
  int? settledAt,
  String? reason,
  bool asking = false,
}) {
  final open = const {
    'received',
    'thinking',
    'replying',
    'stopping',
  }.contains(phase);
  return {
    'id': id,
    'threadId': threadId,
    'potId': potId,
    'triggerMessageId': triggerMessageId,
    'phase': phase,
    'version': version,
    'createdAt': at(10, 50),
    'startedAt': startedAt ?? (phase == 'received' ? null : at(10, 51)),
    'expiresAt': open ? (expiresAt ?? at(11, 30)) : null,
    'settledAt': settledAt ?? (open ? null : at(11)),
    'messageIds': messageIds,
    'reason': reason,
    if (asking) 'asking': true,
  };
}

/// Butler's DM with a mutable reply snapshot, for the flow tests.
class _DmReplyFixture extends ConversationFixture {
  _DmReplyFixture({this.supportsReplies = true});

  final bool supportsReplies;
  final List<Map<String, Object?>> replies = [];
  int gatewayNow = at(11);

  @override
  FakeGateway install([FakeGateway? gateway]) {
    final g = super.install(gateway);
    if (supportsReplies) {
      _supportReplies(g);
    } else {
      final features = Map<String, Object?>.from(
        g.capabilities['features']! as Map,
      );
      final hintKinds = [
        for (final kind
            in (g.capabilities['hintKinds']! as List).cast<String>())
          if (kind != 'threadReplies') kind,
      ];
      g.capabilities = {
        ...g.capabilities,
        'features': features,
        'hintKinds': hintKinds,
      };
    }
    g.json['GET /api/threads/t-butler/replies'] = (_) => {
      'replies': replies,
      'now': gatewayNow,
    };
    g.json['POST /api/threads/t-butler/replies/r1/stop'] = (request) {
      final body = request.json! as Map;
      final current = replies.firstWhere((reply) => reply['id'] == 'r1');
      if (body['version'] != current['version']) {
        return apiError(409, 'stale_reply', 'The reply changed');
      }
      final next = {
        ...current,
        'phase': 'stopping',
        'version': (current['version']! as int) + 1,
      };
      replies[0] = next;
      return {'reply': next, 'result': 'stopping', 'now': gatewayNow};
    };
    return g;
  }
}

/// Mobile team group with mutable replies.
class _GroupReplyFixture extends GroupFixture {
  final List<Map<String, Object?>> replies = [];
  int gatewayNow = at(11);

  @override
  FakeGateway install([FakeGateway? gateway]) {
    final g = super.install(gateway);
    _supportReplies(g);
    g.json['GET /api/threads/t-mobile/replies'] = (_) => {
      'replies': replies,
      'now': gatewayNow,
    };
    return g;
  }
}

Future<FakeGateway> _pumpDm(
  WidgetTester tester,
  _DmReplyFixture fixture,
) async {
  final gateway = fixture.install();
  await pumpApp(
    tester,
    gateway: gateway,
    width: 375,
    height: 2000,
    location: '/chat?open=pot:p-butler',
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    reduceMotion: true,
  );
  return gateway;
}

ReplyIndicator _indicator(WidgetTester tester) =>
    tester.widget<ReplyIndicator>(find.byType(ReplyIndicator));

PotAvatar _headerAvatar(WidgetTester tester) => tester
    .widgetList<PotAvatar>(
      find.byWidgetPredicate(
        (widget) => widget is PotAvatar && widget.surface == PotSurface.dm,
      ),
    )
    .single;

List<HandoffLine> _stoppedNotices(WidgetTester tester) => tester
    .widgetList<HandoffLine>(
      find.byWidgetPredicate(
        (widget) =>
            widget is HandoffLine &&
            widget.parts.any((part) => part.text.contains('stopped')),
      ),
    )
    .toList();

void main() {
  appTest('an unknown delivery says it is being checked', (tester) async {
    final fixture = _DmReplyFixture()
      ..messages = [messageJson(1, 'Ship it', authorKind: 'user')];
    fixture.replies.add({
      ..._replyJson(phase: 'thinking', triggerMessageId: 'm1'),
      'checking': true,
    });
    await _pumpDm(tester, fixture);
    await _reveal(tester);
    final l10n = _l10n(tester);
    expect(find.textContaining(l10n.threadChecking), findsOneWidget);
    // Not yet known to have arrived: nothing to take back.
    expect(find.text(l10n.threadTakeBack), findsNothing);
  });

  appTest('a message waiting for the chat node says so and can be taken back', (
    tester,
  ) async {
    final fixture = _DmReplyFixture()
      ..messages = [messageJson(1, 'Ship it', authorKind: 'user')];
    fixture.replies.add({
      ..._replyJson(phase: 'received', version: 1, triggerMessageId: 'm1'),
      'waiting': 'host_away',
    });
    final gateway = fixture.install();
    gateway.json['POST /api/threads/t-butler/messages/m1/take-back'] = (_) {
      fixture.messages.clear();
      fixture.replies.clear();
      return {'removed': true};
    };
    await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 800,
      location: '/chat?open=pot:p-butler',
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      reduceMotion: true,
    );
    await _reveal(tester);
    final l10n = _l10n(tester);
    expect(find.textContaining(l10n.threadWaitingHost), findsOneWidget);
    // Nothing is running: no dots and nothing to stop.
    expect(_indicator(tester).replies, isEmpty);

    await tester.tap(find.text(l10n.threadTakeBack));
    await tester.pumpAndSettle();

    expect(find.textContaining('Ship it'), findsNothing);
    expect(find.textContaining(l10n.threadWaitingHost), findsNothing);
  });

  for (final putBack in [true, false]) {
    appTest('a message a stop left not sent is '
        '${putBack ? 'put back into the message box' : 'removed'}', (
      tester,
    ) async {
      final fixture = _DmReplyFixture()
        ..messages = [
          messageJson(1, 'Ship it', authorKind: 'user'),
          messageJson(2, 'And the notes', authorKind: 'user'),
        ];
      fixture.replies
        ..add(_replyJson(phase: 'stopped', triggerMessageId: 'm1'))
        ..add({
          ..._replyJson(phase: 'stopped', triggerMessageId: 'm2'),
          'id': 'second',
          'notSent': true,
        });
      final gateway = fixture.install();
      gateway.json['POST /api/threads/t-butler/messages/m2/take-back'] = (_) {
        fixture.messages.removeLast();
        fixture.replies.removeLast();
        return {'removed': true};
      };
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 800,
        location: '/chat?open=pot:p-butler',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      await _reveal(tester);
      final l10n = _l10n(tester);
      expect(find.textContaining(l10n.sendNotSent), findsOneWidget);
      expect(_indicator(tester).replies, isEmpty);
      final field = find.byType(EditableText);
      await tester.enterText(field, 'Wait');

      await tester.tap(
        find.text(putBack ? l10n.notSentPutBack : l10n.queueRemove),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining(l10n.sendNotSent), findsNothing);
      expect(
        tester.widget<EditableText>(field).controller.text,
        putBack ? 'Wait\n\nAnd the notes' : 'Wait',
      );
    });
  }

  appTest('a message that joined the running reply says so', (tester) async {
    final fixture = _DmReplyFixture()
      ..messages = [
        messageJson(1, 'Ship it', authorKind: 'user'),
        messageJson(2, 'And the notes', authorKind: 'user'),
      ];
    Map<String, Object?> second(String phase, int version) => {
      ..._replyJson(phase: phase, version: version, triggerMessageId: 'm2'),
      'id': 'second',
      'joined': phase != 'done',
    };
    fixture.replies
      ..add(_replyJson(phase: 'replying', triggerMessageId: 'm1'))
      ..add(second('received', 1));
    final gateway = await _pumpDm(tester, fixture);
    await _reveal(tester);
    final l10n = _l10n(tester);
    expect(find.textContaining(l10n.threadJoined), findsOneWidget);
    expect(find.text(l10n.threadTakeBack), findsNothing);
    // The running reply goes on.
    expect(_indicator(tester).replies, hasLength(1));

    fixture.replies
      ..clear()
      ..add(second('done', 4));
    gateway.socket('/api/hints')!.push({
      'type': 'thread_replies_changed',
      'threadId': 't-butler',
    });
    await tester.pumpAndSettle();
    await _reveal(tester);
    expect(find.textContaining(l10n.threadJoined), findsNothing);
  });

  appTest('a message waiting for other work of the pot says so', (
    tester,
  ) async {
    final fixture = _DmReplyFixture()
      ..messages = [messageJson(1, 'Ship it', authorKind: 'user')];
    fixture.replies.add({
      ..._replyJson(phase: 'received', version: 1, triggerMessageId: 'm1'),
      'busyElsewhere': true,
    });
    await _pumpDm(tester, fixture);
    await _reveal(tester);
    final l10n = _l10n(tester);
    expect(find.textContaining('is working on something else'), findsOneWidget);
    expect(find.text(l10n.threadTakeBack), findsOneWidget);
    expect(_indicator(tester).replies, isEmpty);
  });

  appTest('the dots stay from the message until its answer, through a restart '
      'of the Gateway, and make room for a question', (tester) async {
    final fixture = _DmReplyFixture();
    final gateway = await _pumpDm(tester, fixture);
    Future<void> show(Map<String, Object?> reply) async {
      fixture.replies
        ..clear()
        ..add(reply);
      gateway.socket('/api/hints')!.push({
        'type': 'thread_replies_changed',
        'threadId': 't-butler',
      });
      await tester.pumpAndSettle();
      await _reveal(tester);
    }

    final dots = find.byKey(const ValueKey('reply-bubble'));
    await show(_replyJson(phase: 'received', version: 1));
    expect(dots, findsOneWidget);
    await show(_replyJson(phase: 'thinking', version: 2));
    expect(dots, findsOneWidget);
    await show(_replyJson(phase: 'thinking', version: 2, asking: true));
    expect(dots, findsNothing);
    await show(_replyJson(phase: 'thinking', version: 2));
    expect(dots, findsOneWidget);

    gateway.socket('/api/hints')!.serverClose(1006);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    await _reveal(tester);
    expect(dots, findsOneWidget);
    await show(_replyJson(phase: 'replying', version: 3));
    expect(dots, findsOneWidget);
    await show(_replyJson(phase: 'done', version: 4, messageIds: ['m6']));
    expect(dots, findsNothing);
  });

  appTest('the dots of a reply that is not renewed go away', (tester) async {
    final fixture = _DmReplyFixture();
    final gateway = await _pumpDm(tester, fixture);
    final dots = find.byKey(const ValueKey('reply-bubble'));
    fixture.replies.add(
      _replyJson(phase: 'thinking', expiresAt: fixture.gatewayNow + 5000),
    );
    gateway.socket('/api/hints')!.push({
      'type': 'thread_replies_changed',
      'threadId': 't-butler',
    });
    await tester.pumpAndSettle();
    await _reveal(tester);
    expect(dots, findsOneWidget);
    fixture.gatewayNow += 6000;
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(dots, findsNothing);
  });

  appTest('dots appearing and ending below history keep the reading position', (
    tester,
  ) async {
    final fixture = _DmReplyFixture()
      ..messages = [
        for (var i = 1; i < 50; i++)
          messageJson(i, 'Message $i', authorKind: 'user'),
      ];
    final gateway = await _pumpDm(tester, fixture);
    final list = find.byKey(const ValueKey('thread-list'));
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: list, matching: find.byType(Scrollable)),
        )
        .position;
    position.jumpTo(260);
    await tester.pumpAndSettle();
    final anchor = find.text('Message 30');
    final before = tester.getTopLeft(anchor);
    for (final phase in ['replying', 'done']) {
      fixture.replies
        ..clear()
        ..add(_replyJson(phase: phase, version: phase == 'done' ? 3 : 2));
      gateway.socket('/api/hints')!.push({
        'type': 'thread_replies_changed',
        'threadId': 't-butler',
      });
      await tester.pumpAndSettle();
      await _reveal(tester);
      expect(position.pixels, phase == 'done' ? 260 : greaterThan(260));
      expect(tester.getTopLeft(anchor), before);
    }
  });

  appTest(
    'DM: a real reply hint drives the dots, header PotTypingEvent and stop; '
    'the exact reply and version are sent once, draft and messages stay, and '
    'the Gateway stop notice appears once',
    (tester) async {
      final fixture = _DmReplyFixture();
      final gateway = await _pumpDm(tester, fixture);
      final hints = gateway.socket('/api/hints')!;
      expect(hints.target.queryParameters, contains('threadReplies'));
      final field = find.byKey(const ValueKey('thread-composer-field'));
      final send = find.byKey(const ValueKey('thread-send'));
      final l10n = _l10n(tester);

      // With messages loaded and no replies, the indicator is already in the
      // list, empty, and there is nothing to stop.
      expect(find.byType(ReplyIndicator), findsOneWidget);
      expect(_indicator(tester).replies, isEmpty);
      expect(_indicator(tester).group, isFalse);
      expect(_headerAvatar(tester).events, isEmpty);
      expect(find.byTooltip(l10n.send), findsOneWidget);
      expect(find.byTooltip(l10n.stopThisReply), findsNothing);

      final readsBefore = gateway
          .sent('GET', '/api/threads/t-butler/replies')
          .length;

      // A hint for another thread does not read this thread's replies.
      hints.push({'type': 'thread_replies_changed', 'threadId': 't-elsewhere'});
      await tester.pumpAndSettle();
      expect(
        gateway.sent('GET', '/api/threads/t-butler/replies'),
        hasLength(readsBefore),
      );

      fixture.replies.add(
        _replyJson(
          id: 'r1',
          threadId: 't-butler',
          potId: 'p-butler',
          phase: 'replying',
          version: 2,
          triggerMessageId: 'm1',
        ),
      );
      hints.push({'type': 'thread_replies_changed', 'threadId': 't-butler'});
      await tester.pumpAndSettle();
      expect(
        gateway.sent('GET', '/api/threads/t-butler/replies'),
        hasLength(readsBefore + 1),
      );
      await _reveal(tester);

      expect(_indicator(tester).replies.map((reply) => reply.id), ['r1']);
      expect(find.byKey(const ValueKey('reply-bubble')), findsOneWidget);
      expect(find.byTooltip(l10n.stopThisReply), findsOneWidget);
      expect(find.byTooltip(l10n.send), findsNothing);
      final typing = _headerAvatar(tester).events.single as PotTypingEvent;
      expect(typing.threadId, 't-butler');
      expect(typing.potId, 'p-butler');
      expect(typing.replyId, 'r1');
      expect(typing.version, 2);
      expect(typing.stage, PotTypingStage.replying);

      // The button takes no stop for half a second after it turned.
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(send);
      await tester.pumpAndSettle();

      final stopRequests = gateway.sent(
        'POST',
        '/api/threads/t-butler/replies/r1/stop',
      );
      expect(stopRequests, hasLength(1));
      expect(stopRequests.single.json, {'version': 2});
      expect(
        gateway.requests.where(
          (request) =>
              request.method == 'POST' && request.path.endsWith('/stop'),
        ),
        hasLength(1),
      );
      expect(gateway.sent('POST', '/api/threads/t-butler/messages'), isEmpty);
      expect(gateway.sent('POST', '/api/pots/p-butler/pause'), isEmpty);

      // Locked while the host confirms: no dots, no header reply state, a
      // disabled stop control and the same draft.
      expect(find.byTooltip(l10n.replyStopping), findsOneWidget);
      expect(find.text(l10n.replyStopping), findsOneWidget);
      expect(find.byTooltip(l10n.stopThisReply), findsNothing);
      expect(tester.widget<IconButton>(send).onPressed, isNull);
      expect(tester.widget<TextField>(field).enabled, isTrue);
      expect(find.byType(ReplyIndicator), findsOneWidget);
      expect(_indicator(tester).replies, isEmpty);
      expect(find.byKey(const ValueKey('reply-bubble')), findsNothing);
      expect(_headerAvatar(tester).events, isEmpty);
      await tester.tap(send);
      await tester.pump();
      expect(stopRequests, hasLength(1));
      // A draft typed now stays through the confirmation.
      await tester.enterText(field, 'Keep this draft');
      await tester.pump();

      // The Gateway settles the round, posts its system message and hints
      // both lists; the app renders that message once and keeps the history.
      fixture.replies
        ..clear()
        ..add(
          _replyJson(
            id: 'r1',
            threadId: 't-butler',
            potId: 'p-butler',
            phase: 'stopped',
            version: 4,
            triggerMessageId: 'm1',
            settledAt: at(11),
          ),
        );
      fixture.messages.add(
        messageJson(6, _stoppedNotice, authorKind: 'system', createdAt: at(11)),
      );
      hints.push({'type': 'threads_changed'});
      hints.push({'type': 'thread_replies_changed', 'threadId': 't-butler'});
      await tester.pumpAndSettle();
      await _reveal(tester);

      final notices = _stoppedNotices(tester);
      expect(find.text(l10n.replyStopping), findsNothing);
      expect(notices, hasLength(1));
      expect(
        [for (final part in notices.single.parts) (part.text, part.strong)],
        [('You stopped', false), ('Butler', true), ("'s reply.", false)],
      );
      expect(find.text('Anything from last night?'), findsOneWidget);
      expect(
        find.text(
          "Good morning. Last night's nightly had 3 failures; Tester is "
          'already looking. One thing needs your decision.',
        ),
        findsOneWidget,
      );
      expect(find.byType(ReplyIndicator), findsOneWidget);
      expect(_indicator(tester).replies, isEmpty);
      expect(find.byKey(const ValueKey('reply-bubble')), findsNothing);
      expect(_headerAvatar(tester).events, isEmpty);
      expect(find.byTooltip(l10n.send), findsOneWidget);
      expect(
        tester.widget<TextField>(field).controller!.text,
        'Keep this draft',
      );

      // Reading the same history again does not duplicate the notice.
      hints.push({'type': 'threads_changed'});
      await tester.pumpAndSettle();
      expect(_stoppedNotices(tester), hasLength(1));
    },
  );

  appTest('the pot of a direct chat shows a question mark when it asks and an '
      'exclamation mark when its reply fails, once each', (tester) async {
    final fixture = _DmReplyFixture();
    final gateway = await _pumpDm(tester, fixture);
    final hints = gateway.socket('/api/hints')!;
    Future<void> round(
      String phase,
      int version, {
      bool asking = false,
      int? settledAt,
    }) async {
      fixture.replies
        ..clear()
        ..add({
          ..._replyJson(
            id: 'r1',
            threadId: 't-butler',
            potId: 'p-butler',
            phase: phase,
            version: version,
            triggerMessageId: 'm1',
            settledAt: settledAt,
          ),
          'asking': asking,
        });
      hints.push({'type': 'thread_replies_changed', 'threadId': 't-butler'});
      await tester.pump();
      await tester.pump();
    }

    Iterable<PotExpressionTrigger> shown() => _headerAvatar(
      tester,
    ).events.whereType<PotExpressionEvent>().map((event) => event.trigger);

    await round('replying', 2);
    expect(shown(), isEmpty);
    await round('replying', 3, asking: true);
    expect(shown(), [PotExpressionTrigger.asksYou]);
    await tester.pump(const Duration(seconds: 2));
    expect(shown(), isEmpty);
    await round('replying', 4, asking: true);
    expect(shown(), isEmpty, reason: 'the same question');
    await round('failed', 5, settledAt: at(11));
    expect(shown(), [PotExpressionTrigger.failedNeedsYou]);
    await tester.pump(const Duration(seconds: 2));
    expect(shown(), isEmpty);
  });

  appTest('a reply that failed before the chat was opened shows nothing', (
    tester,
  ) async {
    final fixture = _DmReplyFixture()
      ..replies.add(
        _replyJson(
          id: 'r1',
          threadId: 't-butler',
          potId: 'p-butler',
          phase: 'failed',
          version: 5,
          triggerMessageId: 'm1',
          settledAt: at(11),
        ),
      );
    await _pumpDm(tester, fixture);
    expect(_headerAvatar(tester).events, isEmpty);
  });

  appTest('DM: a formal message that arrives before the reply snapshot '
      'suppresses the dots while keeping the message', (tester) async {
    final fixture = _DmReplyFixture();
    final gateway = await _pumpDm(tester, fixture);
    final hints = gateway.socket('/api/hints')!;

    expect(_indicator(tester).replies, isEmpty);
    expect(_headerAvatar(tester).events, isEmpty);

    final posted = {
      ...messageJson(
        6,
        'The reply is already here.',
        authorId: 'p-butler',
        createdAt: at(10, 56),
      ),
      'wakeId': 'r1',
    };
    fixture.messages.add(posted);
    hints.push({'type': 'threads_changed'});
    await tester.pumpAndSettle();
    expect(find.text('The reply is already here.'), findsOneWidget);

    // The reply snapshot still says replying, without messageIds, and its
    // formal message has wakeId r1: no three-dot bubble or header typing.
    fixture.replies.add(
      _replyJson(
        id: 'r1',
        phase: 'replying',
        version: 2,
        triggerMessageId: 'm1',
      ),
    );
    hints.push({'type': 'thread_replies_changed', 'threadId': 't-butler'});
    await tester.pumpAndSettle();
    await _reveal(tester);

    expect(find.byType(ReplyIndicator), findsOneWidget);
    expect(_indicator(tester).replies, isEmpty);
    expect(find.byKey(const ValueKey('reply-bubble')), findsNothing);
    expect(_headerAvatar(tester).events, isEmpty);
    expect(find.text('The reply is already here.'), findsOneWidget);

    // A snapshot of the open round that names the message: it was sent on the
    // way, and the answer is still to come.
    fixture.replies
      ..clear()
      ..add(
        _replyJson(
          id: 'r1',
          phase: 'replying',
          version: 3,
          triggerMessageId: 'm1',
          messageIds: const ['m6'],
        ),
      );
    hints.push({'type': 'thread_replies_changed', 'threadId': 't-butler'});
    await tester.pumpAndSettle();
    await _reveal(tester);
    expect(_indicator(tester).replies, hasLength(1));
    expect(find.byKey(const ValueKey('reply-bubble')), findsOneWidget);
    expect(_headerAvatar(tester).events, hasLength(1));
  });

  appTest('DM: without features.threadReplies the app reads no replies, '
      'shows no dots and hides the stop action', (tester) async {
    final fixture = _DmReplyFixture(supportsReplies: false);
    fixture.replies.add(_replyJson(id: 'r1', phase: 'replying', version: 2));
    final gateway = await _pumpDm(tester, fixture);
    final l10n = _l10n(tester);
    final hints = gateway.socket('/api/hints')!;

    expect(hints.target.queryParameters, isNot(contains('threadReplies')));
    expect(gateway.sent('GET', '/api/threads/t-butler/replies'), isEmpty);
    expect(find.byType(ReplyIndicator), findsOneWidget);
    expect(_indicator(tester).replies, isEmpty);
    expect(find.byKey(const ValueKey('reply-bubble')), findsNothing);
    expect(_headerAvatar(tester).events, isEmpty);
    expect(find.byTooltip(l10n.stopThisReply), findsNothing);
    expect(find.byTooltip(l10n.replyStopping), findsNothing);
    expect(find.byTooltip(l10n.send), findsOneWidget);

    // Even a reply hint cannot turn the unavailable feature on.
    hints.push({'type': 'thread_replies_changed', 'threadId': 't-butler'});
    await tester.pumpAndSettle();
    expect(gateway.sent('GET', '/api/threads/t-butler/replies'), isEmpty);
    expect(find.byTooltip(l10n.stopThisReply), findsNothing);
  });

  appTest('group: replying members show the shared dots and avatars, but a '
      'group has no stop action', (tester) async {
    final fixture = _GroupReplyFixture();
    final gateway = fixture.install();
    await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 2000,
      location: '/chat?open=t-mobile',
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      reduceMotion: true,
    );
    final l10n = _l10n(tester);
    final hints = gateway.socket('/api/hints')!;
    final field = find.byKey(const ValueKey('thread-composer-field'));

    expect(find.byType(ReplyIndicator), findsOneWidget);
    expect(_indicator(tester).group, isTrue);
    expect(_indicator(tester).replies, isEmpty);

    fixture.replies.addAll([
      _replyJson(
        id: 'g1',
        threadId: 't-mobile',
        potId: 'p-butler',
        phase: 'replying',
        version: 2,
        triggerMessageId: 'm1',
      ),
      _replyJson(
        id: 'g2',
        threadId: 't-mobile',
        potId: 'p-tester',
        phase: 'replying',
        version: 2,
        triggerMessageId: 'm5',
      ),
    ]);
    hints.push({'type': 'thread_replies_changed', 'threadId': 't-mobile'});
    await tester.pumpAndSettle();
    await _reveal(tester);

    expect(_indicator(tester).group, isTrue);
    expect(_indicator(tester).replies.map((reply) => reply.id), ['g1', 'g2']);
    expect(find.byKey(const ValueKey('reply-bubble')), findsOneWidget);
    expect(find.byKey(const ValueKey('reply-avatars')), findsOneWidget);
    expect(find.byKey(const ValueKey('reply-avatar-p-butler')), findsOneWidget);
    expect(find.byKey(const ValueKey('reply-avatar-p-tester')), findsOneWidget);

    await tester.enterText(field, 'Group draft');
    await tester.pump();
    expect(find.byTooltip(l10n.send), findsOneWidget);
    expect(find.byTooltip(l10n.stopThisReply), findsNothing);
    expect(find.byTooltip(l10n.replyStopping), findsNothing);
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('thread-send')))
          .onPressed,
      isNotNull,
    );
    expect(
      gateway.requests.where(
        (request) => request.method == 'POST' && request.path.endsWith('/stop'),
      ),
      isEmpty,
    );
  });
}
