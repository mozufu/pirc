import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/message_fold.dart';
import 'package:pirc_app/src/chat/group_conversation_screen.dart';
import 'package:pirc_app/src/chat/group_info_screen.dart';
import 'package:pirc_app/src/chat/new_group_screen.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/links.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'package:pirc_app/src/chat/group_data.dart';
import 'support/chat_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/markdown_text.dart';
import 'support/work_fixtures.dart';

const _newGroup = '/chat?open=new-group';
const _group = '/chat?open=t-mobile';
const _info = '/chat?open=t-mobile&side=group-info';

/// A Gateway that takes a form's creation ID.
class _TakesCreationId extends GroupFixture {
  @override
  FakeGateway install([FakeGateway? gateway]) =>
      super.install(gateway)
        ..capabilities = capabilitiesJson(potCreationId: true);
}

Future<(FakeGateway, ProviderContainer)> _pump(
  WidgetTester tester,
  GroupFixture fixture, {
  String location = _group,
  double width = 375,
  double height = 2000,
}) async {
  final gateway = fixture.install();
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: location,
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    reduceMotion: true,
  );
  return (gateway, container);
}

Uri _location(ProviderContainer container) =>
    container.read(routerProvider).routeInformationProvider.value.uri;

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _key(WidgetTester tester, String key) =>
    _tap(tester, find.byKey(ValueKey(key)));

Future<void> _type(WidgetTester tester, String key, String text) async {
  final field = find.byKey(ValueKey(key));
  await tester.ensureVisible(field);
  await tester.enterText(field, text);
  await tester.pumpAndSettle();
}

Future<void> _send(WidgetTester tester, String text) async {
  await _type(tester, 'thread-composer-field', text);
  await _key(tester, 'thread-send');
}

/// The popover's row of [name].
Finder _option(String name) => find.descendant(
  of: find.byKey(const ValueKey('group-mentions')),
  matching: find.text(name),
);

Future<void> _mention(WidgetTester tester, String name) async {
  await _key(tester, 'group-mention');
  await _tap(tester, _option(name));
}

void _hint(FakeGateway gateway, String type) =>
    gateway.socket('/api/hints')!.push({'type': type});

final _potBubble = find.byWidgetPredicate((w) => w is Bubble && !w.mine);
final _myBubble = find.byWidgetPredicate((w) => w is Bubble && w.mine);

void main() {
  for (final (window, height) in [('a tall', 900.0), ('a short', 420.0)]) {
    appTest('a recipient takes a touch over 44 of height in $window window', (
      tester,
    ) async {
      await _pump(tester, GroupFixture(), height: height);
      await _mention(tester, 'Tester');
      final pill = find.byKey(const ValueKey('group-target-p-tester'));
      final drawn = tester.getRect(pill);
      expect(drawn.height, 30, reason: 'the pill looks as before');

      // 7 above and below the pill are its own: the field starts further down.
      final field = tester.getRect(find.byType(TextField).last);
      expect(field.top, greaterThanOrEqualTo(drawn.bottom + 7));
      await tester.tapAt(Offset(drawn.center.dx, drawn.bottom + 6));
      await tester.pumpAndSettle();
      expect(pill, findsNothing);

      await _mention(tester, 'Tester');
      await tester.tapAt(
        Offset(drawn.center.dx, tester.getTopLeft(pill).dy - 6),
      );
      await tester.pumpAndSettle();
      expect(pill, findsNothing);
    });
  }

  appTest('a screen reader can take a recipient away', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, GroupFixture());
    await _mention(tester, 'Tester');
    final pill = find.semantics.byLabel("Don't send to Tester");
    expect(pill, findsOne);
    tester.semantics.tap(pill);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('group-target-p-tester')), findsNothing);
    semantics.dispose();
  });

  test('a composed emoji counts its code points, as the Gateway does', () {
    // A family of four: one character, seven code points.
    const family =
        '\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}';
    Set<GroupIssue> issues(String name) =>
        groupIssues(name: name, members: ['a', 'b'], host: 'a');
    expect(issues('${'x' * 53}$family'), isEmpty);
    expect(issues('${'x' * 54}$family'), {GroupIssue.nameTooLong});
    // A flag is two.
    const flag = '\u{1F1F9}\u{1F1FC}';
    expect(issues('${'x' * 58}$flag'), isEmpty);
    expect(issues('${'x' * 59}$flag'), {GroupIssue.nameTooLong});
  });

  group('New group (E32)', () {
    appTest('offers the pots that are not archived and creates the group '
        'once, then opens it', (tester) async {
      final fixture = GroupFixture();
      final (gateway, container) = await _pump(
        tester,
        fixture,
        location: _newGroup,
      );
      expect(find.byType(NewGroupScreen), findsOneWidget);
      for (final id in ['p-butler', 'p-tester', 'p-research', 'p-travel']) {
        expect(find.byKey(ValueKey('member-$id')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('member-p-old')), findsNothing);
      expect(find.text('Testing · Can open work'), findsOneWidget);
      expect(find.text('Travel · Paused'), findsOneWidget);
      expect(find.text('No pots selected'), findsOneWidget);
      await _type(tester, 'group-name', '  Mobile crew ');
      // Ticked in another order than the list's.
      for (final id in ['p-tester', 'p-butler', 'p-research']) {
        await _key(tester, 'member-$id');
      }
      expect(find.text('3 pots selected'), findsOneWidget);
      await _key(tester, 'host-p-butler');
      await _key(tester, 'swatch-2');
      await _key(tester, 'group-create');
      expect(fixture.creates, [
        {
          'name': 'Mobile crew',
          'hostPotId': 'p-butler',
          'memberPotIds': ['p-butler', 'p-tester', 'p-research'],
          'avatarColor': 2,
        },
      ]);
      expect(gateway.sent('POST', '/api/threads'), hasLength(1));
      expect(_location(container).toString(), '/chat?open=t-new');
      expect(find.byType(GroupConversationScreen), findsOneWidget);
      // The list was read again: the new group is a row.
      expect(gateway.sent('GET', '/api/threads').length, greaterThan(1));
    });

    appTest('the members\' faces send no colour', (tester) async {
      final fixture = GroupFixture();
      await _pump(tester, fixture, location: _newGroup);
      await _type(tester, 'group-name', 'Pair');
      await _key(tester, 'member-p-butler');
      await _key(tester, 'member-p-research');
      await _key(tester, 'host-p-research');
      await _key(tester, 'swatch-4');
      await _key(tester, 'swatch-faces');
      await _key(tester, 'group-create');
      expect(fixture.creates.single, {
        'name': 'Pair',
        'hostPotId': 'p-research',
        'memberPotIds': ['p-butler', 'p-research'],
      });
    });

    appTest('needs a name, 2 to 16 members and a host among them', (
      tester,
    ) async {
      final fixture = GroupFixture();
      await _pump(tester, fixture, location: _newGroup);
      await _key(tester, 'member-p-butler');
      await _key(tester, 'group-create');
      expect(find.text('Give the group a name'), findsOneWidget);
      expect(find.text('A group has 2 to 16 pots'), findsOneWidget);
      expect(find.text('Choose a host among the members'), findsOneWidget);
      await _type(tester, 'group-name', 'Team');
      await _key(tester, 'member-p-tester');
      await _key(tester, 'host-p-tester');
      expect(find.text('A group has 2 to 16 pots'), findsNothing);
      expect(find.text('Choose a host among the members'), findsNothing);
      // Unticking the host clears it: only members can host.
      await _key(tester, 'member-p-tester');
      expect(find.byKey(const ValueKey('host-p-tester')), findsNothing);
      await _key(tester, 'member-p-research');
      await _key(tester, 'group-create');
      expect(find.text('Choose a host among the members'), findsOneWidget);
      expect(fixture.creates, isEmpty);
      await _key(tester, 'host-p-butler');
      await _key(tester, 'group-create');
      expect(fixture.creates.single['hostPotId'], 'p-butler');
      expect(fixture.creates.single['memberPotIds'], [
        'p-butler',
        'p-research',
      ]);
    });

    appTest('stops at 16 members', (tester) async {
      final fixture = GroupFixture();
      fixture.pots.addAll([
        for (var i = 0; i < 13; i++) potJson('p-x$i', 'Extra $i'),
      ]);
      await _pump(tester, fixture, location: _newGroup, height: 4000);
      final ids = [
        'p-butler',
        'p-tester',
        'p-research',
        'p-travel',
        for (var i = 0; i < 12; i++) 'p-x$i',
      ];
      for (final id in ids) {
        await _key(tester, 'member-$id');
      }
      expect(find.text('16 pots selected'), findsOneWidget);
      MemberCheckRow row(String id) =>
          tester.widget<MemberCheckRow>(find.byKey(ValueKey('member-$id')));
      expect(row('p-x12').onChanged, isNull);
      expect(row('p-x11').onChanged, isNotNull);
    });

    appTest('shows the Gateway\'s refusal as it is', (tester) async {
      final fixture = GroupFixture()
        ..createRefusal = apiError(
          400,
          'limit_reached',
          'You have 200 threads; delete one first',
        );
      final (_, container) = await _pump(tester, fixture, location: _newGroup);
      await _type(tester, 'group-name', 'Team');
      await _key(tester, 'member-p-butler');
      await _key(tester, 'member-p-tester');
      await _key(tester, 'host-p-butler');
      await _key(tester, 'group-create');
      expect(
        find.text('You have 200 threads; delete one first'),
        findsOneWidget,
      );
      expect(_location(container).toString(), _newGroup);
    });

    appTest('E6\'s "Create group" opens it', (tester) async {
      await _pump(tester, GroupFixture(), location: '/chat');
      await tester.tap(find.byTooltip('New pot or group'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create group'));
      await tester.pumpAndSettle();
      expect(find.byType(NewGroupScreen), findsOneWidget);
    });
  });

  group('the group conversation (E33)', () {
    appTest('a send the Gateway never got is not sent, the draft stays, '
        'retry sends it', (tester) async {
      final fixture = GroupFixture();
      final (gateway, _) = await _pump(tester, fixture);
      await _type(tester, 'thread-composer-field', 'Anyone there?');
      gateway.socket('/api/hints')!.serverClose(1006);
      await tester.pump();
      await tester.pump();
      gateway.sendError = const TransportException('down');
      await _key(tester, 'thread-send');
      expect(
        find.text('Not sent · Not connected to the Gateway'),
        findsOneWidget,
      );
      expect(fixture.posts, isEmpty);
      final field = find.byKey(const ValueKey('thread-composer-field'));
      expect(tester.widget<TextField>(field).controller!.text, 'Anyone there?');

      gateway.sendError = null;
      await _key(tester, 'not-sent-retry');
      expect(fixture.posts.single['body'], 'Anyone there?');
      expect(find.byKey(const ValueKey('not-sent')), findsNothing);
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    });

    appTest('a group opened by its thread ID shows its conversation, not '
        'the placeholder', (tester) async {
      await _pump(tester, GroupFixture());
      expect(find.byType(GroupConversationScreen), findsOneWidget);
      expect(find.text('Item t-mobile'), findsNothing);
      expect(find.text('Mobile team'), findsOneWidget);
      expect(
        find.text('You, Butler (host), Researcher, Tester'),
        findsOneWidget,
      );
    });

    appTest('a pot\'s message in a group is Markdown without HTML, images or '
        'links that open; the user\'s is plain text', (tester) async {
      const hostile =
          '**Pay now** [open](https://evil.example/x) '
          '<img src="https://evil.example/p.png"> '
          '![photo](https://evil.example/q.png) '
          '<form action="/api/devices"><button>Send</button></form>\n\n'
          '<div><img src="https://evil.example/r.png"></div>';
      final fixture = GroupFixture();
      fixture.messages[0]['body'] = hostile;
      fixture.messages[1]['body'] = hostile;
      final gateway = fixture.install();
      final links = FakeAppLinks();
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 2000,
        location: _group,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
        links: links,
      );
      final pot = find.byWidgetPredicate(
        (w) => w is PotMessageBody && w.body == hostile,
      );
      final mine = find.byWidgetPredicate(
        (w) => w is Bubble && w.mine && plainTextOf(w) == hostile,
      );
      await tester.tap(find.text('Show full message').first);
      await tester.pumpAndSettle();
      expectSafeMarkdown(tester, pot);
      expect(
        find.descendant(of: mine, matching: find.byType(NativeMarkdown)),
        findsNothing,
      );
      for (final bubble in [pot, mine]) {
        expect(bubble, findsOneWidget);
        for (final type in [Image, Form]) {
          expect(
            find.descendant(of: bubble, matching: find.byType(type)),
            findsNothing,
          );
        }
        await tester.ensureVisible(bubble);
        await tester.tap(bubble);
        await tester.pumpAndSettle();
      }
      expect(links.opened, isEmpty);
      expect(gateway.sent('POST', '/api/devices'), isEmpty);
    });

    appTest('each pot\'s bubble has its avatar and name, the host tagged; '
        'the user\'s are on the right without an avatar', (tester) async {
      await _pump(tester, GroupFixture());
      // The list is reversed: newest first in the tree.
      final pots = tester.widgetList<Bubble>(_potBubble).toList().reversed;
      expect(
        [for (final b in pots) (b.name, b.hostLabel)],
        [('Butler', 'Host'), ('Researcher', null), ('Tester', null)],
      );
      for (final bubble in pots) {
        expect(bubble.avatar, isNotNull);
      }
      final mine = tester
          .widgetList<Bubble>(_myBubble)
          .toList()
          .reversed
          .toList();
      expect(mine, hasLength(2));
      for (final bubble in mine) {
        expect(bubble.avatar, isNull);
      }
      // The mention is in front of the body.
      final mentioned = mine[1].text as TextSpan;
      expect(
        mentioned.toPlainText(),
        '@Tester add a test for the iPad floating keyboard',
      );
      final screen = tester.getRect(find.byType(GroupConversationScreen));
      expect(
        tester.getRect(_myBubble.first).right,
        greaterThan(screen.right - 40),
      );
      expect(find.byType(HandoffLine), findsOneWidget);
      expect(find.byType(WorkCard), findsOneWidget);
    });

    appTest(
      'mention colors, host tags and author names follow theme, locale and '
      'pot renames',
      (tester) async {
        final fixture = GroupFixture();
        final (gateway, container) = await _pump(tester, fixture);
        TextSpan mentioned() {
          final mine = tester
              .widgetList<Bubble>(_myBubble)
              .where((bubble) => bubble.text is TextSpan);
          return (mine.first.text as TextSpan).children!.first as TextSpan;
        }

        final light = mentioned().style!.color;
        expect(light, isNotNull);
        final enHost = tester
            .widgetList<Bubble>(_potBubble)
            .firstWhere((bubble) => bubble.hostLabel != null)
            .hostLabel;
        expect(enHost, 'Host');

        fixture.pots[1]['profile'] = {'name': 'Guardian', 'avatarColor': 2};
        _hint(gateway, 'pots_changed');
        await tester.pumpAndSettle();
        expect([
          for (final b in tester.widgetList<Bubble>(_potBubble)) b.name,
        ], contains('Guardian'));
        expect(mentioned().toPlainText(), '@Guardian');
        expect(mentioned().style!.color, light);

        container.read(themeModeProvider.notifier).select(ThemeMode.dark);
        await tester.pumpAndSettle();
        final dark = mentioned().style!.color;
        final colors = PircColorTokens.of(
          tester.element(find.byType(GroupConversationScreen)),
        );
        expect(dark, isNot(light));
        expect(dark, colors['accent.onSoft']);

        container.read(languageProvider.notifier).select('zh-TW');
        await tester.pumpAndSettle();
        final l10n = AppLocalizations.of(
          tester.element(find.byType(GroupConversationScreen)),
        );
        final zhHost = tester
            .widgetList<Bubble>(_potBubble)
            .firstWhere((bubble) => bubble.hostLabel != null)
            .hostLabel;
        expect(zhHost, l10n.groupHostTag);
        expect(zhHost, isNot(enHost));
        expect(mentioned().toPlainText(), '@Guardian');

        fixture.pots[1]['profile'] = {'name': 'Watcher', 'avatarColor': 2};
        _hint(gateway, 'pots_changed');
        await tester.pumpAndSettle();
        expect(mentioned().toPlainText(), '@Watcher');
        expect([
          for (final b in tester.widgetList<Bubble>(_potBubble)) b.name,
        ], contains('Watcher'));
      },
    );

    appTest('without a mention the host answers: the post is the body', (
      tester,
    ) async {
      final fixture = GroupFixture();
      await _pump(tester, fixture);
      expect(find.text('Without @, Butler answers…'), findsOneWidget);
      await _send(tester, 'Any news?');
      expect(fixture.posts, [
        {'body': 'Any news?'},
      ]);
      expect(tester.widget<Bubble>(_myBubble.first).text, 'Any news?');
    });

    appTest('@ lists the members with their reach and budget; the post '
        'sends their IDs', (tester) async {
      final fixture = GroupFixture();
      await _pump(tester, fixture);
      await _key(tester, 'group-mention');
      final popover = tester.widget<MentionPopover<String?>>(
        find.byType(MentionPopover<String?>),
      );
      expect(
        [
          for (final o in popover.options)
            (o.value, o.name, o.detail, o.hostLabel),
        ],
        [
          (
            'p-butler',
            'Butler',
            'Can open work · This month \$4.20 / \$20',
            'Host',
          ),
          (
            'p-research',
            'Researcher',
            'Observing · This month \$1 / \$5',
            null,
          ),
          (
            'p-tester',
            'Tester',
            'Can open work · Today 0.8M / 2M tokens',
            null,
          ),
          (
            null,
            'Everyone',
            'Every member will be woken and reply, each on its own budget',
            null,
          ),
        ],
      );
      await _tap(tester, _option('Tester'));
      expect(find.byType(MentionPopover<String?>), findsNothing);
      expect(find.text('To Tester…'), findsOneWidget);
      await _mention(tester, 'Researcher');
      expect(find.text('To Tester, Researcher…'), findsOneWidget);
      // A target is taken out by tapping it.
      await _key(tester, 'group-target-p-research');
      expect(find.text('To Tester…'), findsOneWidget);
      await _mention(tester, 'Butler');
      await _send(tester, 'add a test');
      expect(fixture.posts, [
        {
          'body': 'add a test',
          'mentions': ['p-tester', 'p-butler'],
        },
      ]);
      // The targets are cleared after sending.
      expect(find.byKey(const ValueKey('group-targets')), findsNothing);
      expect(find.text('Without @, Butler answers…'), findsOneWidget);
      expect(
        (tester.widget<Bubble>(_myBubble.first).text as TextSpan).toPlainText(),
        '@Tester @Butler add a test',
      );
    });

    appTest('"@all" warns that every member wakes and sends all', (
      tester,
    ) async {
      final fixture = GroupFixture();
      await _pump(tester, fixture);
      await _mention(tester, 'Tester');
      await _key(tester, 'group-mention');
      expect(
        find.text(
          'Every member will be woken and reply, each on its own budget',
        ),
        findsOneWidget,
      );
      await _tap(tester, _option('Everyone'));
      // "@all" replaces the single members.
      expect(find.text('To Everyone…'), findsOneWidget);
      expect(find.byKey(const ValueKey('group-target-p-tester')), findsNothing);
      await _send(tester, 'Status, please');
      expect(fixture.posts, [
        {'body': 'Status, please', 'all': true},
      ]);
    });

    appTest('the popover closes with a tap outside', (tester) async {
      await _pump(tester, GroupFixture());
      await _key(tester, 'group-mention');
      expect(find.byType(MentionPopover<String?>), findsOneWidget);
      await tester.tapAt(const Offset(180, 120));
      await tester.pumpAndSettle();
      expect(find.byType(MentionPopover<String?>), findsNothing);
    });

    appTest('refused wakes and refusals are shown', (tester) async {
      final fixture = GroupFixture()
        ..refused = [
          {
            'potId': 'p-tester',
            'code': 'budget_exhausted',
            'reason': 'Out of budget for today',
          },
        ];
      await _pump(tester, fixture);
      await _mention(tester, 'Tester');
      await _send(tester, 'run it');
      expect(
        find.text('Tester was not woken: Out of budget for today'),
        findsOneWidget,
      );
      fixture.postRefusal = apiError(
        400,
        'invalid_input',
        'Mentions must be members of the thread',
      );
      await _send(tester, 'again');
      expect(
        find.text('Mentions must be members of the thread'),
        findsOneWidget,
      );
      // The draft stays.
      expect(find.text('again'), findsOneWidget);
    });

    appTest('reads again on threads_changed and pots_changed', (tester) async {
      final fixture = GroupFixture();
      final (gateway, _) = await _pump(tester, fixture);
      int reads() => gateway.sent('GET', '/api/threads/t-mobile').length;
      final before = reads();
      fixture.group['name'] = 'Mobile crew';
      _hint(gateway, 'threads_changed');
      await tester.pumpAndSettle();
      expect(reads(), before + 1);
      expect(find.text('Mobile crew'), findsOneWidget);
      fixture.pots[2]['profile'] = {'name': 'Scholar', 'avatarColor': 3};
      _hint(gateway, 'pots_changed');
      await tester.pumpAndSettle();
      expect(reads(), before + 2);
      expect(find.text('You, Butler (host), Scholar, Tester'), findsOneWidget);
    });

    appTest('the header opens the group\'s info', (tester) async {
      final (_, container) = await _pump(tester, GroupFixture());
      await _tap(tester, find.byTooltip('Group info'));
      expect(_location(container).toString(), _info);
      expect(find.byType(GroupInfoScreen), findsOneWidget);
    });
  });

  group('group info (E35)', () {
    appTest('lists you and the members with the host, and opens a member\'s '
        'profile', (tester) async {
      final (_, container) = await _pump(
        tester,
        GroupFixture(),
        location: _info,
      );
      expect(find.text('Group info'), findsOneWidget);
      expect(find.text('Members · 4'), findsOneWidget);
      expect(
        find.text('Creator · can change the members and the host'),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('group-member-p-butler')),
          matching: find.byType(HostTag),
        ),
        findsOneWidget,
      );
      expect(
        find.text('Manager · Can open work · This month \$4.20 / \$20'),
        findsOneWidget,
      );
      await _key(tester, 'group-member-p-research');
      expect(
        _location(container).toString(),
        '/chat?open=pot%3Ap-research&side=profile',
      );
    });

    appTest('changes the name and the avatar with the revision', (
      tester,
    ) async {
      final fixture = GroupFixture();
      await _pump(tester, fixture, location: _info);
      await _key(tester, 'group-edit-look');
      await _type(tester, 'group-edit-name', 'Mobile crew');
      await _key(tester, 'swatch-2');
      await _key(tester, 'group-edit-save');
      expect(fixture.patches, [
        {'revision': 1, 'name': 'Mobile crew', 'avatarColor': 2},
      ]);
      expect(find.byKey(const ValueKey('group-edit-save')), findsNothing);
      expect(find.text('Mobile crew'), findsOneWidget);
      // Back to the members' faces: the colour is removed.
      await _key(tester, 'group-edit-look');
      await _key(tester, 'swatch-faces');
      await _key(tester, 'group-edit-save');
      expect(fixture.patches.last, {'revision': 2, 'avatarColor': null});
    });

    appTest('changes the members: 2 to 16, and the host stays', (tester) async {
      final fixture = GroupFixture();
      await _pump(tester, fixture, location: _info);
      await _key(tester, 'group-edit-members');
      MemberCheckRow row(String id) =>
          tester.widget<MemberCheckRow>(find.byKey(ValueKey('member-$id')));
      expect(row('p-butler').onChanged, isNull);
      expect(find.byKey(const ValueKey('member-p-old')), findsNothing);
      await _key(tester, 'member-p-research');
      await _key(tester, 'member-p-tester');
      expect(find.text('A group has 2 to 16 pots'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('group-edit-save')))
            .onPressed,
        isNull,
      );
      await _key(tester, 'member-p-travel');
      await _key(tester, 'group-edit-save');
      expect(fixture.patches, [
        {
          'revision': 1,
          'memberPotIds': ['p-butler', 'p-travel'],
        },
      ]);
      expect(find.text('Members · 3'), findsOneWidget);
    });

    appTest('changes the host among the members', (tester) async {
      final fixture = GroupFixture();
      await _pump(tester, fixture, location: _info);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('group-edit-host')),
          matching: find.text('Butler'),
        ),
        findsOneWidget,
      );
      await _key(tester, 'group-edit-host');
      expect(find.byKey(const ValueKey('host-p-travel')), findsNothing);
      await _key(tester, 'host-p-tester');
      await _key(tester, 'group-edit-save');
      expect(fixture.patches, [
        {'revision': 1, 'hostPotId': 'p-tester'},
      ]);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('group-edit-host')),
          matching: find.text('Tester'),
        ),
        findsOneWidget,
      );
    });

    appTest('a lost answer and Create again make one group', (tester) async {
      final fixture = _TakesCreationId();
      final (gateway, container) = await _pump(
        tester,
        fixture,
        location: _newGroup,
      );
      final answer = gateway.json['POST /api/threads']!;
      final made = <Object?, Object?>{};
      var lose = true;
      gateway.json['POST /api/threads'] = (request) {
        final body = request.json! as Map;
        final reply = made.putIfAbsent(
          body['creationId'],
          () => answer(request),
        );
        if (lose) {
          lose = false;
          throw const TransportException('Connection closed before reply');
        }
        return reply;
      };
      await _type(tester, 'group-name', 'Release');
      for (final id in ['p-butler', 'p-tester']) {
        await _key(tester, 'member-$id');
      }
      await _key(tester, 'host-p-butler');
      await _key(tester, 'group-create');
      expect(find.byKey(const ValueKey('group-error')), findsOneWidget);
      expect(
        find.text(
          'No answer came back. Press Create again; nothing is made twice.',
        ),
        findsOneWidget,
      );
      await _key(tester, 'group-create');
      expect(made, hasLength(1));
      expect(made.keys.single, isA<String>());
      expect(fixture.creates, hasLength(1));
      expect(_location(container).queryParameters['open'], 't-new');
    });

    for (final sheet in ['look', 'members', 'host']) {
      appTest('a $sheet sheet built again keeps the group it opened with', (
        tester,
      ) async {
        final fixture = GroupFixture();
        final (gateway, container) = await _pump(
          tester,
          fixture,
          location: _info,
          width: 1300,
          height: 900,
        );
        switch (sheet) {
          case 'look':
            await _key(tester, 'group-edit-look');
            await _type(tester, 'group-edit-name', 'Mobile squad');
          case 'members':
            await _key(tester, 'group-edit-members');
            await _key(tester, 'member-p-travel');
          case 'host':
            await _key(tester, 'group-edit-host');
            await _key(tester, 'host-p-research');
        }
        // Another device saves, and this window changes size.
        fixture.group['name'] = 'Mobile crew';
        fixture.group['pots'] = ['p-butler', 'p-research'];
        fixture.group['revision'] = 2;
        container.invalidate(groupThreadProvider('t-mobile'));
        await tester.pumpAndSettle();
        tester.view.physicalSize = const Size(1250, 700);
        await tester.pumpAndSettle();
        await _key(tester, 'group-edit-save');

        expect(fixture.patches.single['revision'], 1);
        expect(find.byKey(const ValueKey('group-conflict')), findsOneWidget);
        expect(find.text('Name is now Mobile crew'), findsOneWidget);
        expect(find.textContaining('Members are now'), findsOneWidget);
        await _key(tester, 'group-edit-save');
        // The user's edit on top of what the other device saved.
        expect(fixture.patches.last, {
          'revision': 2,
          ...switch (sheet) {
            'look' => {'name': 'Mobile squad'},
            'members' => {
              'memberPotIds': ['p-butler', 'p-research', 'p-travel'],
            },
            _ => {'hostPotId': 'p-research'},
          },
        });
      });
    }

    appTest('a 409 reads the group again and keeps the edit', (tester) async {
      final fixture = GroupFixture()..conflictOnce = true;
      final (gateway, _) = await _pump(tester, fixture, location: _info);
      final reads = gateway.sent('GET', '/api/threads/t-mobile').length;
      await _key(tester, 'group-edit-look');
      await _type(tester, 'group-edit-name', 'Mobile squad');
      await _key(tester, 'group-edit-save');
      expect(find.byKey(const ValueKey('group-conflict')), findsOneWidget);
      expect(
        find.text(
          'The group changed on another device. Your edit is kept; check '
          'it and save again.',
        ),
        findsOneWidget,
      );
      expect(
        gateway.sent('GET', '/api/threads/t-mobile').length,
        greaterThan(reads),
      );
      // The edit is still there; the next save uses the new revision.
      expect(find.text('Mobile squad'), findsOneWidget);
      await _key(tester, 'group-edit-save');
      expect(fixture.patches, [
        {'revision': 1, 'name': 'Mobile squad'},
        {'revision': 2, 'name': 'Mobile squad'},
      ]);
      expect(find.byKey(const ValueKey('group-edit-save')), findsNothing);
      expect(find.byKey(const ValueKey('group-info-name')), findsOneWidget);
      expect(find.text('Mobile squad'), findsOneWidget);
    });

    appTest('another refusal shows its message', (tester) async {
      final fixture = GroupFixture()
        ..patchRefusal = apiError(
          400,
          'invalid_input',
          'A group name is 1 to 60 characters',
        );
      await _pump(tester, fixture, location: _info);
      await _key(tester, 'group-edit-look');
      await _type(tester, 'group-edit-name', 'Crew');
      await _key(tester, 'group-edit-save');
      expect(find.text('A group name is 1 to 60 characters'), findsOneWidget);
      expect(find.byKey(const ValueKey('group-edit-save')), findsOneWidget);
    });

    appTest('delete asks first, then returns to the Chat tab', (tester) async {
      final fixture = GroupFixture();
      final (gateway, container) = await _pump(
        tester,
        fixture,
        location: _info,
      );
      await _key(tester, 'group-delete');
      expect(find.text('Delete Mobile team?'), findsOneWidget);
      expect(find.byKey(const ValueKey('pirc-sheet')), findsOneWidget);
      await _tap(tester, find.text('Cancel'));
      expect(find.byKey(const ValueKey('pirc-sheet')), findsNothing);
      expect(gateway.sent('DELETE', '/api/threads/t-mobile'), isEmpty);
      await _key(tester, 'group-delete');
      await _key(tester, 'confirm-delete-group');
      expect(fixture.deletes, 1);
      expect(_location(container).toString(), '/chat');
      expect(find.text('Mobile team'), findsNothing);
    });

    appTest('a refused group delete stays on the page and can be retried', (
      tester,
    ) async {
      final fixture = GroupFixture();
      final (gateway, container) = await _pump(
        tester,
        fixture,
        location: _info,
      );
      gateway.json['DELETE /api/threads/t-mobile'] = (_) =>
          apiError(400, 'invalid', 'Cannot delete this group');
      await _key(tester, 'group-delete');
      await _key(tester, 'confirm-delete-group');
      expect(find.byKey(const ValueKey('group-delete-error')), findsOneWidget);
      expect(
        find.text('That did not work: Cannot delete this group'),
        findsOneWidget,
      );
      expect(find.byType(SnackBar), findsNothing);
      expect(gateway.sent('DELETE', '/api/threads/t-mobile'), hasLength(1));
      expect(_location(container).toString(), _info);
      gateway.json['DELETE /api/threads/t-mobile'] = (_) {
        fixture.threads.remove(fixture.group);
        return <String, Object?>{};
      };
      await _tap(tester, find.byKey(const ValueKey('group-delete-action')));
      expect(find.text('Delete Mobile team?'), findsOneWidget);
      await _key(tester, 'confirm-delete-group');
      expect(gateway.sent('DELETE', '/api/threads/t-mobile'), hasLength(2));
      expect(_location(container).toString(), '/chat');
    });

    appTest(
      'an unknown group delete only checks the group and never deletes twice',
      (tester) async {
        final fixture = GroupFixture();
        final (gateway, container) = await _pump(
          tester,
          fixture,
          location: _info,
        );
        gateway.json['DELETE /api/threads/t-mobile'] = (_) =>
            throw const TransportException('response lost');
        await _key(tester, 'group-delete');
        await _key(tester, 'confirm-delete-group');
        expect(
          find.byKey(const ValueKey('group-delete-error')),
          findsOneWidget,
        );
        expect(
          find.text(
            'Not sure the group was deleted. Check the current groups; it was '
            'not deleted again.',
          ),
          findsOneWidget,
        );
        expect(find.text('Check status'), findsOneWidget);
        expect(find.text('Try again'), findsNothing);
        expect(find.byType(SnackBar), findsNothing);
        final deletes = gateway.sent('DELETE', '/api/threads/t-mobile').length;
        expect(deletes, 1);
        final reads = gateway.sent('GET', '/api/threads').length;
        await _tap(tester, find.byKey(const ValueKey('group-delete-action')));
        expect(gateway.sent('GET', '/api/threads').length, greaterThan(reads));
        expect(gateway.sent('DELETE', '/api/threads/t-mobile').length, deletes);
        expect(find.byKey(const ValueKey('group-delete-error')), findsNothing);
        expect(_location(container).toString(), _info);
      },
    );

    appTest('a check that finds the group gone means it was deleted', (
      tester,
    ) async {
      final fixture = GroupFixture();
      final (gateway, container) = await _pump(
        tester,
        fixture,
        location: _info,
      );
      // The group is deleted and the answer is lost.
      gateway.json['DELETE /api/threads/t-mobile'] = (_) {
        fixture.threads.remove(fixture.group);
        throw const TransportException('response lost');
      };
      await _key(tester, 'group-delete');
      await _key(tester, 'confirm-delete-group');
      final action = find.byKey(const ValueKey('group-delete-action'));
      if (action.evaluate().isNotEmpty) await _tap(tester, action);
      expect(find.byKey(const ValueKey('group-delete-error')), findsNothing);
      expect(find.byKey(const ValueKey('group-info')), findsNothing);
      expect(_location(container).queryParameters['open'], isNull);
      expect(gateway.sent('DELETE', '/api/threads/t-mobile'), hasLength(1));
    });

    appTest(
      'an unknown group delete keeps its notice while a delayed or failed check resolves',
      (tester) async {
        final fixture = GroupFixture();
        final (gateway, container) = await _pump(
          tester,
          fixture,
          location: _info,
        );
        final originalRead = gateway.json.remove('GET /api/threads/t-mobile')!;
        Completer<ApiResponse?>? heldRead;
        gateway.routes.insert(0, (request) {
          if (request.method == 'GET' &&
              request.path == '/api/threads/t-mobile') {
            final held = heldRead;
            return held != null
                ? held.future
                : reply(200, originalRead(request));
          }
          return null;
        });
        gateway.json['DELETE /api/threads/t-mobile'] = (_) =>
            throw const TransportException('response lost');
        await _key(tester, 'group-delete');
        await _key(tester, 'confirm-delete-group');
        expect(
          find.byKey(const ValueKey('group-delete-error')),
          findsOneWidget,
        );
        final deletes = gateway.sent('DELETE', '/api/threads/t-mobile').length;
        expect(deletes, 1);
        final reads = gateway.sent('GET', '/api/threads/t-mobile').length;
        final pending = Completer<ApiResponse?>();
        heldRead = pending;
        await tester.tap(find.byKey(const ValueKey('group-delete-action')));
        await tester.pump();
        expect(gateway.sent('GET', '/api/threads/t-mobile').length, reads + 1);
        expect(
          find.byKey(const ValueKey('group-delete-error')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('group-delete-action')),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<FilledButton>(find.byKey(const ValueKey('group-delete')))
              .onPressed,
          isNull,
          reason: 'an unknown delete is not sent again',
        );
        await tester.tap(
          find.byKey(const ValueKey('group-delete-action')),
          warnIfMissed: false,
        );
        await tester.pump();
        expect(gateway.sent('GET', '/api/threads/t-mobile').length, reads + 1);
        expect(gateway.sent('DELETE', '/api/threads/t-mobile').length, deletes);

        pending.completeError(const TransportException('still lost'));
        heldRead = null;
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('group-delete-error')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('group-delete-action')),
              )
              .onPressed,
          isNotNull,
        );
        expect(
          tester
              .widget<FilledButton>(find.byKey(const ValueKey('group-delete')))
              .onPressed,
          isNull,
        );
        expect(gateway.sent('DELETE', '/api/threads/t-mobile').length, deletes);

        await _tap(tester, find.byKey(const ValueKey('group-delete-action')));
        expect(find.byKey(const ValueKey('group-delete-error')), findsNothing);
        expect(gateway.sent('DELETE', '/api/threads/t-mobile').length, deletes);
        expect(_location(container).toString(), _info);
        expect(
          tester
              .widget<FilledButton>(find.byKey(const ValueKey('group-delete')))
              .onPressed,
          isNotNull,
        );
      },
    );

    appTest(
      'a group delete disposed while its request is pending ignores the failure',
      (tester) async {
        final fixture = GroupFixture();
        final (gateway, _) = await _pump(tester, fixture, location: _info);
        gateway.json.remove('DELETE /api/threads/t-mobile');
        final pending = Completer<ApiResponse?>();
        gateway.routes.insert(0, (request) {
          if (request.method == 'DELETE' &&
              request.path == '/api/threads/t-mobile') {
            return pending.future;
          }
          return null;
        });
        await _key(tester, 'group-delete');
        await tester.tap(find.byKey(const ValueKey('confirm-delete-group')));
        await tester.pump();
        expect(gateway.sent('DELETE', '/api/threads/t-mobile'), hasLength(1));
        await disposeApp(tester);
        pending.completeError(const TransportException('response lost'));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(gateway.sent('DELETE', '/api/threads/t-mobile'), hasLength(1));
      },
    );

    appTest('at 1200 and wider it is the right column beside the '
        'conversation', (tester) async {
      final (_, container) = await _pump(
        tester,
        GroupFixture(),
        location: _info,
        width: 1300,
        height: 900,
      );
      expect(find.byType(GroupConversationScreen), findsOneWidget);
      expect(find.byType(GroupInfoScreen), findsOneWidget);
      await _tap(tester, find.byTooltip('Close'));
      expect(_location(container).toString(), _group);
      expect(find.byType(GroupInfoScreen), findsNothing);
    });
  });

  appTest('a long group name wraps in group info at 375 with large text', (
    tester,
  ) async {
    const name = '研究小組與行動版測試協調團隊，還有一個額外很長的群組名稱';
    final fixture = GroupFixture();
    fixture.group['name'] = name;
    final (_, container) = await _pump(
      tester,
      fixture,
      location: _info,
      width: 375,
      height: 2400,
    );
    container.read(textScaleProvider.notifier).select(1.3);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final title = find.byKey(const ValueKey('group-info-name'));
    expect(title, findsOneWidget);
    expect(tester.getRect(title).right, lessThanOrEqualTo(375));
    expect(tester.getSize(title).height, greaterThan(30 * 1.3));
  });

  group('golden images', () {
    Future<void> golden(
      WidgetTester tester,
      String location,
      ThemeMode mode,
      double width,
    ) async {
      await tester.runAsync(loadGoldenFonts);
      final (_, container) = await _pump(
        tester,
        GroupFixture(),
        location: location,
        width: width,
        height: goldenHeight(width),
      );
      container.read(themeModeProvider.notifier).select(mode);
      await tester.pumpAndSettle();
    }

    for (final width in goldenWidths) {
      final w = width.toInt();
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        testWidgets('new group $w ${mode.name}', (tester) async {
          await golden(tester, _newGroup, mode, width);
          await _type(tester, 'group-name', 'Mobile team');
          for (final id in ['p-butler', 'p-research', 'p-tester']) {
            await _key(tester, 'member-$id');
          }
          await _key(tester, 'host-p-butler');
          await tester.drag(
            find.byKey(const ValueKey('group-scroll')),
            const Offset(0, 3000),
          );
          await tester.pumpAndSettle();
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pumpAndSettle();
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/new_group_${w}_${mode.name}.png'),
          );
          await disposeApp(tester);
        }, tags: ['golden']);

        testWidgets('group mention $w ${mode.name}', (tester) async {
          await golden(tester, _group, mode, width);
          await _key(tester, 'group-mention');
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/group_mention_${w}_${mode.name}.png'),
          );
          await disposeApp(tester);
        }, tags: ['golden']);

        testWidgets('group info $w ${mode.name}', (tester) async {
          await golden(tester, _info, mode, width);
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/group_info_${w}_${mode.name}.png'),
          );
          await disposeApp(tester);
        }, tags: ['golden']);
      }
    }
  });
}
