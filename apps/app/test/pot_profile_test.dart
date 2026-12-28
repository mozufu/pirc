import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/pot_conversation_screen.dart';
import 'package:pirc_app/src/chat/pot_form.dart';
import 'package:pirc_app/src/chat/pot_profile_screen.dart';
import 'package:pirc_app/src/chat/pot_settings_screen.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/web_cjk_fonts.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/real_fonts.dart';
import 'support/work_fixtures.dart';

const _profile = '/chat?open=pot:p-butler&side=profile';
const _settings = '/chat?open=settings:p-butler';

const _personality =
    'Brief, conclusion first. Reminds you without pushing. Asks you when '
    'unsure instead of guessing.';

Future<(FakeGateway, ProviderContainer)> _pump(
  WidgetTester tester,
  PotProfileFixture fixture, {
  String location = _profile,
  double width = 375,
  double height = 2400,
  bool settle = true,
  bool reduceMotion = true,
  PircMotionPreference? motion,
}) async {
  final gateway = fixture.install();
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: location,
    settle: settle,
    saved: motion == null
        ? null
        : Saved(
            prefs: {
              PrefKeys.gatewayUrl: 'https://gateway.test/',
              PrefKeys.motion: motion.name,
            },
          ),
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    reduceMotion: reduceMotion,
  );
  return (gateway, container);
}

Uri _location(ProviderContainer container) =>
    container.read(routerProvider).routeInformationProvider.value.uri;

void _hint(FakeGateway gateway, String type) =>
    gateway.socket('/api/hints')!.push({'type': type});

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _tapKey(WidgetTester tester, String key) =>
    _tap(tester, find.byKey(ValueKey(key)));

Finder _in(String key, Finder matching) =>
    find.descendant(of: find.byKey(ValueKey(key)), matching: matching);

Finder _action(String label) =>
    find.descendant(of: find.byType(ProfileHeader), matching: find.text(label));

/// The body every section sends unchanged.
Map<String, Object?> _profileJson({int color = 1, String name = 'Butler'}) => {
  'name': name,
  'avatarColor': color,
  'personality': _personality,
};

Map<String, Object?> _workJson({
  String intro = 'Manager: sorts your to-dos and gives work to the right pots',
}) => {
  'intro': intro,
  'description':
      'Looks at what needs your decision first; picks pots with just enough '
      'permissions; doesn\'t edit files.',
  'responsibilities': [
    {'title': 'Sort your decisions every morning', 'detail': '09:00 · summary'},
    {
      'title': 'Watch for stuck work in pirc mobile',
      'detail': 'Suggests something when one is stuck over 30 minutes',
    },
  ],
};

String _fieldText(WidgetTester tester, String key) =>
    tester.widget<TextField>(find.byKey(ValueKey(key))).controller!.text;

Map<String, Object?> _permissionsJson({
  List<Map<String, Object?>> extraObserve = const [],
}) => {
  'reach': 'observe',
  'observe': [
    {'kind': 'workspace', 'ref': 'laptop:pirc', 'lead': false},
    ...extraObserve,
  ],
  'dm': {
    'send': 'all',
    'receive': 'selected',
    'sendTo': <String>[],
    'receiveFrom': ['p-tester', 'p-research'],
  },
  'workLocations': <Object?>[],
  'maxConcurrentWorks': 2,
  'budgetMoneyMonthMicros': 20000000,
  'budgetTokensDay': 2000000,
};

/// Butler observes a conversation that has been deleted.
PotProfileFixture _withDeletedSource() {
  final fixture = PotProfileFixture();
  fixture.pot = {
    ...fixture.pot,
    'permissions': _permissionsJson(
      extraObserve: [
        {'kind': 'session', 'ref': 's-gone', 'lead': false},
      ],
    ),
  };
  return fixture;
}

void main() {
  group('the profile', () {
    appTest('shows the header, the actions, the responsibilities, what it '
        'may do, its recent activity and its memory', (tester) async {
      final (gateway, _) = await _pump(tester, PotProfileFixture());
      expect(find.byType(PotProfileScreen), findsOneWidget);
      final header = tester.widget<ProfileHeader>(find.byType(ProfileHeader));
      expect(header.name, 'Butler');
      expect(
        header.intro,
        'Manager: sorts your to-dos and gives work to the right pots',
      );
      expect(
        [for (final chip in header.chips) (chip.label, chip.dot)],
        [('Observing', 'accent.default'), ('Hosts 1 group', null)],
      );
      expect(
        [for (final action in header.actions) action.label],
        ['Message', 'Pause', 'Hand over', 'Activity'],
      );
      expect(
        find.descendant(
          of: find.byType(ProfileHeader),
          matching: find.byWidgetPredicate(
            (w) => w is PircPotAvatar && w.diameter == AvatarSize.lg.diameter,
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('Sort your decisions every morning'), findsOneWidget);
      expect(find.text('09:00 · summary'), findsOneWidget);
      // What it may do, in plain words.
      expect(_in('may-do-reach', find.text('Watch and suggest')), findsOne);
      expect(_in('may-do-observe', find.text('pirc mobile')), findsOne);
      expect(_in('may-do-dm-send', find.text('All pots')), findsOne);
      expect(
        _in('may-do-dm-receive', find.text('Tester, Researcher')),
        findsOne,
      );
      expect(
        _in(
          'may-do-budget',
          find.text('\$20 a month · 2,000,000 tokens a day'),
        ),
        findsOne,
      );
      expect(_in('may-do-review', find.text('Every 2 days')), findsOne);
      // Only answering or observing: no places to open work.
      expect(find.byKey(const ValueKey('may-do-places')), findsNothing);
      // The five newest activity rows of this pot.
      final read = gateway.sent('GET', '/api/activity').single;
      expect(read.query, {'potId': 'p-butler', 'limit': '5'});
      final rows = tester.widgetList<LogRow>(find.byType(LogRow)).toList();
      expect(rows, hasLength(5));
      expect(
        [for (final row in rows) (row.tag.label, row.tag.tone, row.target)],
        [
          ('Needs approval', LogTagTone.attention, null),
          ('Handed over', LogTagTone.plain, '→ Tester'),
          ('Handed over', LogTagTone.plain, '→ Researcher'),
          ('Needs your OK', LogTagTone.attention, null),
          ('Message', LogTagTone.direct, '→ You'),
        ],
      );
      expect(rows.first.time, '10:45');
      // Its memory.
      expect(
        find.text('The user reads summaries at 09:00 and prefers lists.'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('forget-n1')), findsOneWidget);
      expect(find.byKey(const ValueKey('forget-n2')), findsOneWidget);
    });

    for (final (seconds, shown) in [
      (3600, 'Every hour'),
      (129600, 'Every 36 hours'),
      (5400, 'Every 90 minutes'),
      (259200, 'Every 3 days'),
    ]) {
      appTest('a review interval of $seconds s reads "$shown"', (tester) async {
        final fixture = PotProfileFixture();
        fixture.pot = {
          ...fixture.pot,
          'autonomy': {'intervalS': seconds},
        };
        final (_, container) = await _pump(tester, fixture);
        expect(_in('may-do-review', find.text(shown)), findsOne);
        // The settings form says it too: no choice there stands for it.
        container.read(routerProvider).go(_settings);
        await tester.pumpAndSettle();
        final current = find.byKey(const ValueKey('review-current'));
        await tester.scrollUntilVisible(
          current,
          300,
          scrollable: find.byType(Scrollable).last,
        );
        expect(tester.widget<GroupNote>(current).text, shown);
      });
    }

    appTest('a pot that may start work lists where and how many', (
      tester,
    ) async {
      final fixture = PotProfileFixture();
      final permissions = {
        ...fixture.pot['permissions']! as Map<String, Object?>,
        'reach': 'work',
        'workLocations': [
          {'workspaceId': 'laptop:pirc', 'access': 'write'},
        ],
        'budgetMoneyMonthMicros': null,
      };
      fixture.pot = {...fixture.pot, 'permissions': permissions};
      await _pump(tester, fixture);
      expect(_in('may-do-reach', find.text('Can start work')), findsOne);
      expect(
        _in('may-do-places', find.text('pirc mobile (Read and write)')),
        findsOne,
      );
      expect(_in('may-do-works', find.text('At most 2')), findsOne);
      expect(
        _in('may-do-budget', find.text('2,000,000 tokens a day')),
        findsOne,
      );
    });

    appTest('See all and Activity open the Activity tab filtered to the '
        'pot', (tester) async {
      final (_, container) = await _pump(tester, PotProfileFixture());
      await _tapKey(tester, 'profile-see-all');
      expect(_location(container).toString(), '/activity?pot=p-butler');

      container.read(routerProvider).go(_profile);
      await tester.pumpAndSettle();
      await _tap(tester, _action('Activity'));
      expect(_location(container).toString(), '/activity?pot=p-butler');
    });

    appTest('Message opens the conversation, Settings the settings and '
        'Hand over the handover', (tester) async {
      final (_, container) = await _pump(tester, PotProfileFixture());
      await _tap(tester, _action('Message'));
      expect(_location(container).queryParameters, {'open': 'pot:p-butler'});
      expect(find.byType(PotConversationScreen), findsOneWidget);

      container.read(routerProvider).go(_profile);
      await tester.pumpAndSettle();
      await _tapKey(tester, 'profile-settings');
      expect(_location(container).queryParameters, {
        'open': 'settings:p-butler',
      });
      expect(find.byType(PotSettingsScreen), findsOneWidget);

      container.read(routerProvider).go(_profile);
      await tester.pumpAndSettle();
      await _tap(tester, _action('Hand over'));
      expect(_location(container).queryParameters, {
        'open': 'handover-new:p-butler',
      });
    });

    appTest('at tablet width tapping outside the 440 pane closes it', (
      tester,
    ) async {
      final (_, container) = await _pump(
        tester,
        PotProfileFixture(),
        width: 700,
        height: 812,
      );
      expect(find.byType(PotProfileScreen), findsOneWidget);
      // The pane is 440 wide at the right; this point is outside it.
      await tester.tapAt(const Offset(100, 300));
      await tester.pumpAndSettle();
      expect(_location(container).toString(), '/chat?open=pot%3Ap-butler');
      expect(find.byType(PotProfileScreen), findsNothing);
      expect(find.byType(PotConversationScreen), findsOneWidget);
    });

    appTest('Back on a phone returns to the conversation', (tester) async {
      final (_, container) = await _pump(tester, PotProfileFixture());
      await _tap(tester, find.byTooltip('Back').last);
      expect(_location(container).queryParameters, {'open': 'pot:p-butler'});
    });

    appTest('at 1300 it is the right column beside the conversation; ✕ '
        'closes it', (tester) async {
      final (_, container) = await _pump(
        tester,
        PotProfileFixture(),
        width: 1300,
        height: 900,
      );
      expect(find.byType(PotConversationScreen), findsOneWidget);
      expect(find.byType(PotProfileScreen), findsOneWidget);
      final profile = tester.getRect(find.byType(PotProfileScreen));
      expect(profile.right, 1300);
      expect(profile.width, lessThanOrEqualTo(401));
      await _tap(tester, find.byTooltip('Close'));
      expect(_location(container).queryParameters, {'open': 'pot:p-butler'});
      expect(find.byType(PotProfileScreen), findsNothing);
    });

    appTest('reads the activity again on activity_changed and the memory '
        'on pots_changed', (tester) async {
      final fixture = PotProfileFixture();
      final (gateway, _) = await _pump(tester, fixture);
      fixture.activity = fixture.activity.sublist(1);
      _hint(gateway, 'activity_changed');
      await tester.pumpAndSettle();
      expect(gateway.sent('GET', '/api/activity'), hasLength(2));
      expect(find.byType(LogRow), findsNWidgets(4));

      fixture.notes = [
        ...fixture.notes,
        {'id': 'n3', 'content': 'Researcher is out on Fridays.'},
      ];
      _hint(gateway, 'pots_changed');
      await tester.pumpAndSettle();
      expect(find.text('Researcher is out on Fridays.'), findsOneWidget);
    });

    appTest('Forget removes a note and reads the memory again', (tester) async {
      final fixture = PotProfileFixture();
      final (gateway, _) = await _pump(tester, fixture);
      final reads = gateway.sent('GET', '/api/pots/p-butler/memory').length;
      await _tapKey(tester, 'forget-n1');
      expect(
        [
          for (final r in gateway.sent(
            'DELETE',
            '/api/pots/p-butler/memory/n1',
          ))
            r.query,
        ],
        [
          {'baseRevision': '1'},
        ],
      );
      expect(
        gateway.sent('GET', '/api/pots/p-butler/memory').length,
        greaterThan(reads),
      );
      expect(
        find.text('The user reads summaries at 09:00 and prefers lists.'),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('note-n2')), findsOneWidget);
    });

    appTest('empty responsibilities, activity and memory say so', (
      tester,
    ) async {
      final fixture = PotProfileFixture()
        ..activity = []
        ..notes = [];
      fixture.pot = {
        ...fixture.pot,
        'work': {'intro': 'Manager'},
      };
      await _pump(tester, fixture);
      expect(find.text('No responsibilities yet.'), findsOneWidget);
      expect(find.text('Nothing yet.'), findsOneWidget);
      expect(find.text('No notes yet.'), findsOneWidget);
    });
  });

  group('memory provenance', () {
    String meta(WidgetTester tester, String id) =>
        tester.widget<Text>(find.byKey(ValueKey('note-meta-$id'))).data!;

    List<Object?> bodies(FakeGateway gateway, String method, String path) => [
      for (final r in gateway.sent(method, path)) r.json,
    ];

    appTest('each note shows its origin, trust and time, and whether it '
        'is confirmed', (tester) async {
      await _pump(tester, PotProfileFixture());
      expect(
        find.text(
          'Only confirmed notes are given to Butler at the start of each '
          'run; it finds the others by searching.',
        ),
        findsOneWidget,
      );
      expect(
        meta(tester, 'n0'),
        'Origin unknown · Had not read outside content · Nov 22 16:00',
      );
      expect(
        meta(tester, 'n1'),
        'Written in a run you started · Had not read outside content · 08:00',
      );
      expect(
        meta(tester, 'n2'),
        'Written in an event run · Had read outside content · 09:15',
      );
      expect(find.byKey(const ValueKey('note-confirmed-n1')), findsOneWidget);
      expect(find.byKey(const ValueKey('note-confirmed-n0')), findsNothing);
      expect(find.byKey(const ValueKey('note-confirmed-n2')), findsNothing);
      expect(_in('promote-n1', find.text('Unpromote')), findsOne);
      expect(_in('promote-n2', find.text('Promote')), findsOne);
      for (final id in ['n0', 'n1', 'n2']) {
        expect(find.byKey(ValueKey('edit-$id')), findsOneWidget);
        expect(find.byKey(ValueKey('forget-$id')), findsOneWidget);
      }
    });

    appTest('Promote and Unpromote send the choice with the base '
        'revision', (tester) async {
      final (gateway, _) = await _pump(tester, PotProfileFixture());
      await _tapKey(tester, 'promote-n0');
      expect(find.byType(AlertDialog), findsNothing);
      expect(bodies(gateway, 'POST', '/api/pots/p-butler/memory/n0/promote'), [
        {'promoted': true, 'baseRevision': 1},
      ]);
      expect(find.byKey(const ValueKey('note-confirmed-n0')), findsOneWidget);
      expect(_in('promote-n0', find.text('Unpromote')), findsOne);

      await _tapKey(tester, 'promote-n1');
      expect(bodies(gateway, 'POST', '/api/pots/p-butler/memory/n1/promote'), [
        {'promoted': false, 'baseRevision': 1},
      ]);
      expect(find.byKey(const ValueKey('note-confirmed-n1')), findsNothing);
    });

    appTest('promoting an external note asks first', (tester) async {
      final (gateway, _) = await _pump(tester, PotProfileFixture());
      const path = '/api/pots/p-butler/memory/n2/promote';
      await _tapKey(tester, 'promote-n2');
      expect(find.text('Promote this note?'), findsOneWidget);
      expect(
        find.text(
          'Butler wrote this note after it had read outside content. If you '
          'promote it, it is confirmed: Butler gets it at the start of each '
          'run, and its context then counts as having read outside content.',
        ),
        findsOneWidget,
      );
      await _tap(tester, find.text('Cancel'));
      expect(gateway.sent('POST', path), isEmpty);
      expect(find.byKey(const ValueKey('note-confirmed-n2')), findsNothing);

      await _tapKey(tester, 'promote-n2');
      await _tapKey(tester, 'promote-confirm');
      expect(bodies(gateway, 'POST', path), [
        {'promoted': true, 'baseRevision': 1},
      ]);
      expect(find.byKey(const ValueKey('note-confirmed-n2')), findsOneWidget);
      expect(
        meta(tester, 'n2'),
        'Written in an event run · Had read outside content · 09:15',
      );
    });

    appTest('Edit sends the new text with the base revision', (tester) async {
      final (gateway, _) = await _pump(tester, PotProfileFixture());
      const path = '/api/pots/p-butler/memory/n1';
      await _tapKey(tester, 'edit-n1');
      expect(find.text('Edit note'), findsOneWidget);
      final field = find.byKey(const ValueKey('note-edit-field'));
      expect(tester.widget<TextField>(field).maxLength, 2000);
      expect(
        _fieldText(tester, 'note-edit-field'),
        'The user reads summaries at 09:00 and prefers lists.',
      );
      // Unchanged text sends nothing.
      await _tapKey(tester, 'note-edit-save');
      expect(gateway.sent('PUT', path), isEmpty);

      await _tapKey(tester, 'edit-n1');
      await tester.enterText(field, '  Reads summaries at 08:30.  ');
      await _tapKey(tester, 'note-edit-save');
      expect(bodies(gateway, 'PUT', path), [
        {'content': 'Reads summaries at 08:30.', 'baseRevision': 1},
      ]);
      // A text over 2,000 code points keeps the dialog open with the text.
      await _tapKey(tester, 'edit-n2');
      // 1,001 flags: 1,001 characters on screen, 2,002 code points.
      final long = '\u{1F1F9}\u{1F1FC}' * 1001;
      await tester.enterText(field, long);
      await _tapKey(tester, 'note-edit-save');
      expect(find.text('A note is at most 2,000 characters.'), findsOneWidget);
      expect(_fieldText(tester, 'note-edit-field'), long);
      expect(gateway.sent('PUT', '/api/pots/p-butler/memory/n2'), isEmpty);
      await _tap(tester, find.text('Cancel'));
      expect(find.text('Reads summaries at 08:30.'), findsOneWidget);
      // The edit keeps where the note came from.
      expect(
        meta(tester, 'n1'),
        'Written in a run you started · Had not read outside content · 08:00',
      );
    });

    appTest('a note changed elsewhere says so and is read again', (
      tester,
    ) async {
      final fixture = PotProfileFixture();
      final (gateway, _) = await _pump(tester, fixture);
      final reads = gateway.sent('GET', '/api/pots/p-butler/memory').length;
      fixture.memoryConflictOnce = true;
      await _tapKey(tester, 'promote-n0');
      expect(
        find.text('This note changed elsewhere and was read again. Try again.'),
        findsOneWidget,
      );
      expect(
        gateway.sent('GET', '/api/pots/p-butler/memory').length,
        greaterThan(reads),
      );
      expect(find.byKey(const ValueKey('note-confirmed-n0')), findsNothing);

      // The note read again carries the new revision.
      await _tapKey(tester, 'forget-n0');
      expect(
        [
          for (final r in gateway.sent(
            'DELETE',
            '/api/pots/p-butler/memory/n0',
          ))
            r.query,
        ],
        [
          {'baseRevision': '2'},
        ],
      );
      expect(find.byKey(const ValueKey('note-n0')), findsNothing);
    });

    appTest(
      'an unknown note change stays on the note, checks again and never resends',
      (tester) async {
        final fixture = PotProfileFixture();
        final (gateway, _) = await _pump(tester, fixture);
        gateway.json['POST /api/pots/p-butler/memory/n0/promote'] = (_) =>
            throw const TransportException('response lost');
        await _tapKey(tester, 'promote-n0');
        expect(find.byKey(const ValueKey('note-error-n0')), findsOneWidget);
        expect(
          find.text(
            'Not sure the note change reached the Gateway. The notes were read '
            'again.',
          ),
          findsOneWidget,
        );
        expect(find.text('Check status'), findsOneWidget);
        expect(find.text('Try again'), findsNothing);
        expect(find.byType(SnackBar), findsNothing);
        final posts = gateway
            .sent('POST', '/api/pots/p-butler/memory/n0/promote')
            .length;
        expect(posts, 1);
        final reads = gateway.sent('GET', '/api/pots/p-butler/memory').length;
        await _tapKey(tester, 'note-check-n0');
        expect(
          gateway.sent('GET', '/api/pots/p-butler/memory').length,
          greaterThan(reads),
        );
        expect(
          gateway.sent('POST', '/api/pots/p-butler/memory/n0/promote').length,
          posts,
        );
        expect(find.byKey(const ValueKey('note-error-n0')), findsNothing);
      },
    );

    appTest(
      'an unknown note change keeps its notice while a delayed or failed check resolves',
      (tester) async {
        final fixture = PotProfileFixture();
        final (gateway, _) = await _pump(tester, fixture);
        final originalRead = gateway.json.remove(
          'GET /api/pots/p-butler/memory',
        )!;
        Completer<ApiResponse?>? heldRead;
        gateway.routes.insert(0, (request) {
          if (request.method == 'GET' &&
              request.path == '/api/pots/p-butler/memory') {
            final held = heldRead;
            return held != null
                ? held.future
                : reply(200, originalRead(request));
          }
          return null;
        });
        gateway.json['POST /api/pots/p-butler/memory/n0/promote'] = (_) =>
            throw const TransportException('response lost');
        await _tapKey(tester, 'promote-n0');
        expect(find.byKey(const ValueKey('note-error-n0')), findsOneWidget);
        final posts = gateway
            .sent('POST', '/api/pots/p-butler/memory/n0/promote')
            .length;
        expect(posts, 1);
        final reads = gateway.sent('GET', '/api/pots/p-butler/memory').length;
        final pending = Completer<ApiResponse?>();
        heldRead = pending;
        await tester.tap(find.byKey(const ValueKey('note-check-n0')));
        await tester.pump();
        expect(
          gateway.sent('GET', '/api/pots/p-butler/memory').length,
          reads + 1,
        );
        expect(find.byKey(const ValueKey('note-error-n0')), findsOneWidget);
        expect(
          tester
              .widget<TextButton>(find.byKey(const ValueKey('note-check-n0')))
              .onPressed,
          isNull,
          reason: 'a check in flight is not started again',
        );
        expect(
          tester
              .widget<TextButton>(find.byKey(const ValueKey('promote-n0')))
              .onPressed,
          isNull,
          reason: 'the note waits while its state is read',
        );
        await tester.tap(
          find.byKey(const ValueKey('note-check-n0')),
          warnIfMissed: false,
        );
        await tester.pump();
        expect(
          gateway.sent('GET', '/api/pots/p-butler/memory').length,
          reads + 1,
        );
        expect(
          gateway.sent('POST', '/api/pots/p-butler/memory/n0/promote').length,
          posts,
        );

        pending.completeError(const TransportException('still lost'));
        heldRead = null;
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('note-error-n0')), findsOneWidget);
        expect(
          tester
              .widget<TextButton>(find.byKey(const ValueKey('note-check-n0')))
              .onPressed,
          isNotNull,
        );
        expect(
          tester
              .widget<TextButton>(find.byKey(const ValueKey('promote-n0')))
              .onPressed,
          isNull,
        );
        expect(
          gateway.sent('POST', '/api/pots/p-butler/memory/n0/promote').length,
          posts,
        );

        await _tapKey(tester, 'note-check-n0');
        expect(find.byKey(const ValueKey('note-error-n0')), findsNothing);
        expect(
          gateway.sent('POST', '/api/pots/p-butler/memory/n0/promote').length,
          posts,
        );
      },
    );

    appTest('a refused note change stays on the note with its reason', (
      tester,
    ) async {
      final fixture = PotProfileFixture();
      final (gateway, _) = await _pump(tester, fixture);
      gateway.json['POST /api/pots/p-butler/memory/n0/promote'] = (_) =>
          apiError(409, 'revision_conflict', 'The note changed');
      await _tapKey(tester, 'promote-n0');
      expect(
        _in(
          'note-error-n0',
          find.text(
            'This note changed elsewhere and was read again. Try again.',
          ),
        ),
        findsOne,
      );
      expect(find.byType(SnackBar), findsNothing);
      expect(
        gateway.sent('POST', '/api/pots/p-butler/memory/n0/promote'),
        hasLength(1),
      );
      expect(
        gateway.sent('GET', '/api/pots/p-butler/memory').length,
        greaterThan(1),
      );
    });
  });

  group('pause and resume', () {
    appTest('Pause opens the sheet with the settled text; Pause there '
        'pauses with the revision and the profile follows', (tester) async {
      final fixture = PotProfileFixture();
      final (gateway, _) = await _pump(tester, fixture);
      await _tap(tester, _action('Pause'));
      expect(find.text('Pause Butler?'), findsOneWidget);
      for (final line in [
        'While paused',
        'No new messages or events reach it',
        'Its reviews and reminders wait',
        'It starts no work',
        'Goes on',
        'Works it already opened keep running',
        'Its conversations stay readable',
        'Nothing is handed over',
      ]) {
        expect(find.text(line), findsOneWidget, reason: line);
      }
      await _tapKey(tester, 'pause-confirm');
      expect(
        [
          for (final r in gateway.sent('POST', '/api/pots/p-butler/pause'))
            r.json,
        ],
        [
          {'revision': 7},
        ],
      );
      expect(find.byKey(const ValueKey('pause-sheet')), findsNothing);
      final header = tester.widget<ProfileHeader>(find.byType(ProfileHeader));
      expect(header.chips.first.label, 'Paused');
      expect(
        [for (final action in header.actions) action.label],
        ['Message', 'Resume', 'Hand over', 'Activity'],
      );
      expect(find.byKey(const ValueKey('profile-paused')), findsOneWidget);
    });

    appTest('Cancel leaves the pot as it is', (tester) async {
      final (gateway, _) = await _pump(tester, PotProfileFixture());
      await _tap(tester, _action('Pause'));
      await _tap(tester, find.text('Cancel'));
      expect(gateway.sent('POST', '/api/pots/p-butler/pause'), isEmpty);
      expect(find.byKey(const ValueKey('pause-sheet')), findsNothing);
    });

    appTest('a refused pause shows its message in the sheet', (tester) async {
      final fixture = PotProfileFixture();
      final gateway = fixture.install();
      gateway.json['POST /api/pots/p-butler/pause'] = (_) => apiError(
        409,
        'invalid_transition',
        'The pot cannot change to that state',
      );
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 2400,
        location: _profile,
        reduceMotion: true,
      );
      await _tap(tester, _action('Pause'));
      await _tapKey(tester, 'pause-confirm');
      expect(find.text('The pot cannot change to that state'), findsOneWidget);
      expect(find.byKey(const ValueKey('pause-sheet')), findsOneWidget);
    });

    appTest(
      'an unknown pause stays in the sheet, checks status and never pauses twice',
      (tester) async {
        final fixture = PotProfileFixture();
        final gateway = fixture.install();
        gateway.json['POST /api/pots/p-butler/pause'] = (_) =>
            throw const TransportException('response lost');
        await pumpApp(
          tester,
          gateway: gateway,
          width: 375,
          height: 2400,
          location: _profile,
          reduceMotion: true,
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        );
        await _tap(tester, _action('Pause'));
        await _tapKey(tester, 'pause-confirm');
        expect(find.byKey(const ValueKey('pause-error')), findsOneWidget);
        expect(
          find.text(
            'Not sure the pot paused. Check its current state; it was not '
            'paused again.',
          ),
          findsOneWidget,
        );
        expect(find.text('Check status'), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);
        expect(
          tester
              .widget<FilledButton>(find.byKey(const ValueKey('pause-confirm')))
              .onPressed,
          isNull,
          reason: 'an unknown pause is not sent again',
        );
        final posts = gateway.sent('POST', '/api/pots/p-butler/pause').length;
        expect(posts, 1);
        final reads = gateway.sent('GET', '/api/pots/p-butler').length;
        await _tapKey(tester, 'pause-error-check');
        expect(
          gateway.sent('GET', '/api/pots/p-butler').length,
          greaterThan(reads),
        );
        expect(gateway.sent('POST', '/api/pots/p-butler/pause').length, posts);
      },
    );

    appTest(
      'an unknown pause keeps its notice while a delayed or failed check resolves',
      (tester) async {
        final fixture = PotProfileFixture();
        final gateway = fixture.install();
        final originalRead = gateway.json.remove('GET /api/pots/p-butler')!;
        Completer<ApiResponse?>? heldRead;
        gateway.routes.insert(0, (request) {
          if (request.method == 'GET' && request.path == '/api/pots/p-butler') {
            final held = heldRead;
            return held != null
                ? held.future
                : reply(200, originalRead(request));
          }
          return null;
        });
        gateway.json['POST /api/pots/p-butler/pause'] = (_) =>
            throw const TransportException('response lost');
        await pumpApp(
          tester,
          gateway: gateway,
          width: 375,
          height: 2400,
          location: _profile,
          reduceMotion: true,
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        );
        await _tap(tester, _action('Pause'));
        await _tapKey(tester, 'pause-confirm');
        expect(find.byKey(const ValueKey('pause-error')), findsOneWidget);
        final posts = gateway.sent('POST', '/api/pots/p-butler/pause').length;
        expect(posts, 1);
        final reads = gateway.sent('GET', '/api/pots/p-butler').length;

        // A delayed check stays unresolved, keeps the warning and cannot be
        // started again or repeat the pause.
        final pending = Completer<ApiResponse?>();
        heldRead = pending;
        await tester.tap(find.byKey(const ValueKey('pause-error-check')));
        await tester.pump();
        expect(gateway.sent('GET', '/api/pots/p-butler').length, reads + 1);
        expect(find.byKey(const ValueKey('pause-error')), findsOneWidget);
        expect(
          find.text(
            'Not sure the pot paused. Check its current state; it was not '
            'paused again.',
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('pause-error-check')),
              )
              .onPressed,
          isNull,
          reason: 'a check in flight is not started again',
        );
        expect(
          tester
              .widget<FilledButton>(find.byKey(const ValueKey('pause-confirm')))
              .onPressed,
          isNull,
        );
        await tester.tap(
          find.byKey(const ValueKey('pause-error-check')),
          warnIfMissed: false,
        );
        await tester.pump();
        expect(gateway.sent('GET', '/api/pots/p-butler').length, reads + 1);
        expect(gateway.sent('POST', '/api/pots/p-butler/pause').length, posts);

        // A failed check keeps the unknown outcome and offers the check
        // again; the pause is never sent a second time.
        pending.completeError(const TransportException('still lost'));
        heldRead = null;
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('pause-error')), findsOneWidget);
        expect(
          find.text(
            'Not sure the pot paused. Check its current state; it was not '
            'paused again.',
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('pause-error-check')),
              )
              .onPressed,
          isNotNull,
        );
        expect(
          tester
              .widget<FilledButton>(find.byKey(const ValueKey('pause-confirm')))
              .onPressed,
          isNull,
        );
        expect(gateway.sent('POST', '/api/pots/p-butler/pause').length, posts);

        // A successful check that finds the pot not paused clears the notice
        // without sending another pause.
        await tester.tap(find.byKey(const ValueKey('pause-error-check')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('pause-error')), findsNothing);
        expect(gateway.sent('POST', '/api/pots/p-butler/pause').length, posts);
      },
    );

    appTest('an unknown pause does not buzz', (tester) async {
      final calls = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') calls.add(call);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final fixture = PotProfileFixture();
      final gateway = fixture.install();
      gateway.json['POST /api/pots/p-butler/pause'] = (_) =>
          throw const TransportException('response lost');
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 2400,
        location: _profile,
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      await _tap(tester, _action('Pause'));
      await _tapKey(tester, 'pause-confirm');
      expect(find.byKey(const ValueKey('pause-error')), findsOneWidget);
      expect(calls, isEmpty);
    });

    for (final fails in [false, true]) {
      appTest('a pause sheet disposed while its request is pending ignores the '
          '${fails ? 'failure' : 'success'} safely', (tester) async {
        final fixture = PotProfileFixture();
        final gateway = fixture.install();
        gateway.json.remove('POST /api/pots/p-butler/pause');
        final pending = Completer<ApiResponse?>();
        gateway.routes.insert(0, (request) {
          if (request.method == 'POST' &&
              request.path == '/api/pots/p-butler/pause') {
            return pending.future;
          }
          return null;
        });
        await pumpApp(
          tester,
          gateway: gateway,
          width: 375,
          height: 2400,
          location: _profile,
          reduceMotion: true,
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        );
        await _tap(tester, _action('Pause'));
        await _tapKey(tester, 'pause-confirm');
        expect(gateway.sent('POST', '/api/pots/p-butler/pause'), hasLength(1));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('pause-sheet')), findsNothing);
        if (fails) {
          pending.completeError(const TransportException('response lost'));
        } else {
          pending.complete(
            reply(200, {
              'pot': {...fixture.pot, 'state': 'paused', 'revision': 8},
            }),
          );
        }
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(gateway.sent('POST', '/api/pots/p-butler/pause'), hasLength(1));
      });
    }

    appTest(
      'a pause status check disposed while reading leaves no pending update',
      (tester) async {
        final fixture = PotProfileFixture();
        final gateway = fixture.install();
        final originalRead = gateway.json.remove('GET /api/pots/p-butler')!;
        final pending = Completer<ApiResponse?>();
        var hold = false;
        gateway.routes.insert(0, (request) {
          if (request.method == 'GET' && request.path == '/api/pots/p-butler') {
            return hold ? pending.future : reply(200, originalRead(request));
          }
          return null;
        });
        gateway.json['POST /api/pots/p-butler/pause'] = (_) =>
            throw const TransportException('response lost');
        await pumpApp(
          tester,
          gateway: gateway,
          width: 375,
          height: 2400,
          location: _profile,
          reduceMotion: true,
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        );
        await _tap(tester, _action('Pause'));
        await _tapKey(tester, 'pause-confirm');
        hold = true;
        await tester.tap(find.byKey(const ValueKey('pause-error-check')));
        await tester.pump();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('pause-sheet')), findsNothing);
        pending.completeError(const TransportException('still lost'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(gateway.sent('POST', '/api/pots/p-butler/pause'), hasLength(1));
      },
    );

    appTest('Resume resumes a paused pot with the revision', (tester) async {
      final fixture = PotProfileFixture();
      fixture.pot = {...fixture.pot, 'state': 'paused'};
      fixture.pots[0]['state'] = 'paused';
      final (gateway, _) = await _pump(tester, fixture);
      expect(find.byKey(const ValueKey('profile-paused')), findsOneWidget);
      expect(
        find.textContaining(
          'It does not observe, suggest or start new work; its '
          'responsibilities and follow-ups stay.',
        ),
        findsOneWidget,
      );
      await _tap(tester, _action('Resume'));
      expect(
        [
          for (final r in gateway.sent('POST', '/api/pots/p-butler/resume'))
            r.json,
        ],
        [
          {'revision': 7},
        ],
      );
      final header = tester.widget<ProfileHeader>(find.byType(ProfileHeader));
      expect(header.actions[1].label, 'Pause');
      expect(find.byKey(const ValueKey('profile-paused')), findsNothing);
    });
  });

  appTest(
    'an unknown resume stays on the profile, checks again and never resumes twice',
    (tester) async {
      final calls = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') calls.add(call);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final fixture = PotProfileFixture();
      fixture.pot = {...fixture.pot, 'state': 'paused'};
      fixture.pots[0]['state'] = 'paused';
      final (gateway, _) = await _pump(tester, fixture);
      gateway.json['POST /api/pots/p-butler/resume'] = (_) =>
          throw const TransportException('response lost');
      await _tap(tester, _action('Resume'));
      expect(calls, isEmpty);
      expect(
        find.byKey(const ValueKey('profile-resume-error')),
        findsOneWidget,
      );
      expect(
        find.text(
          'Not sure the pot resumed. Check its current state; it was not '
          'resumed again.',
        ),
        findsOneWidget,
      );
      expect(find.text('Check status'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      final posts = gateway.sent('POST', '/api/pots/p-butler/resume').length;
      expect(posts, 1);
      final reads = gateway.sent('GET', '/api/pots/p-butler').length;
      await _tap(tester, find.byKey(const ValueKey('profile-resume-action')));
      expect(
        gateway.sent('GET', '/api/pots/p-butler').length,
        greaterThan(reads),
      );
      expect(gateway.sent('POST', '/api/pots/p-butler/resume').length, posts);
      expect(find.byKey(const ValueKey('profile-resume-error')), findsNothing);
    },
  );

  appTest(
    'an unknown resume keeps its notice while a delayed or failed check resolves',
    (tester) async {
      final fixture = PotProfileFixture();
      fixture.pot = {...fixture.pot, 'state': 'paused'};
      fixture.pots[0]['state'] = 'paused';
      final (gateway, _) = await _pump(tester, fixture);
      final originalRead = gateway.json.remove('GET /api/pots/p-butler')!;
      Completer<ApiResponse?>? heldRead;
      gateway.routes.insert(0, (request) {
        if (request.method == 'GET' && request.path == '/api/pots/p-butler') {
          final held = heldRead;
          return held != null ? held.future : reply(200, originalRead(request));
        }
        return null;
      });
      gateway.json['POST /api/pots/p-butler/resume'] = (_) =>
          throw const TransportException('response lost');
      await _tap(tester, _action('Resume'));
      expect(
        find.byKey(const ValueKey('profile-resume-error')),
        findsOneWidget,
      );
      final posts = gateway.sent('POST', '/api/pots/p-butler/resume').length;
      expect(posts, 1);
      final reads = gateway.sent('GET', '/api/pots/p-butler').length;
      final pending = Completer<ApiResponse?>();
      heldRead = pending;
      await tester.tap(find.byKey(const ValueKey('profile-resume-action')));
      await tester.pump();
      expect(gateway.sent('GET', '/api/pots/p-butler').length, reads + 1);
      expect(
        find.byKey(const ValueKey('profile-resume-error')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('profile-resume-action')),
            )
            .onPressed,
        isNull,
      );
      final header = tester.widget<ProfileHeader>(find.byType(ProfileHeader));
      expect(
        header.actions.firstWhere((a) => a.label == 'Resume').onTap,
        isNull,
        reason: 'an unknown resume is not sent again',
      );
      await tester.tap(
        find.byKey(const ValueKey('profile-resume-action')),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(gateway.sent('GET', '/api/pots/p-butler').length, reads + 1);
      expect(gateway.sent('POST', '/api/pots/p-butler/resume').length, posts);

      pending.completeError(const TransportException('still lost'));
      heldRead = null;
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('profile-resume-error')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('profile-resume-action')),
            )
            .onPressed,
        isNotNull,
      );
      expect(
        tester
            .widget<ProfileHeader>(find.byType(ProfileHeader))
            .actions
            .firstWhere((a) => a.label == 'Resume')
            .onTap,
        isNull,
      );
      expect(gateway.sent('POST', '/api/pots/p-butler/resume').length, posts);

      await _tap(tester, find.byKey(const ValueKey('profile-resume-action')));
      expect(find.byKey(const ValueKey('profile-resume-error')), findsNothing);
      expect(gateway.sent('POST', '/api/pots/p-butler/resume').length, posts);
    },
  );

  appTest(
    'a resume page disposed while its request is pending ignores the failure',
    (tester) async {
      final fixture = PotProfileFixture();
      fixture.pot = {...fixture.pot, 'state': 'paused'};
      fixture.pots[0]['state'] = 'paused';
      final (gateway, _) = await _pump(tester, fixture);
      gateway.json.remove('POST /api/pots/p-butler/resume');
      final pending = Completer<ApiResponse?>();
      gateway.routes.insert(0, (request) {
        if (request.method == 'POST' &&
            request.path == '/api/pots/p-butler/resume') {
          return pending.future;
        }
        return null;
      });
      await _tap(tester, _action('Resume'));
      expect(gateway.sent('POST', '/api/pots/p-butler/resume'), hasLength(1));
      await disposeApp(tester);
      pending.completeError(const TransportException('response lost'));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(gateway.sent('POST', '/api/pots/p-butler/resume'), hasLength(1));
    },
  );

  group('settings', () {
    appTest('each section saves on its own with the revision (exact '
        'bodies)', (tester) async {
      final fixture = PotProfileFixture();
      final (gateway, _) = await _pump(tester, fixture, location: _settings);
      expect(find.byType(PotSettingsScreen), findsOneWidget);
      expect(find.text("Butler's settings"), findsOneWidget);
      // Nothing changed: nothing to save.
      for (final section in potSettingsSections) {
        final save = tester.widget<FilledButton>(
          find.byKey(ValueKey('save-$section')),
        );
        expect(save.onPressed, isNull, reason: section);
      }

      // ① the colour.
      await _tapKey(tester, 'swatch-3');
      await _tapKey(tester, 'save-look');
      expect(fixture.patches.last, {
        'revision': 7,
        'profile': _profileJson(color: 3),
      });
      expect(find.byKey(const ValueKey('saved-look')), findsOneWidget);

      // ② the intro, with the next revision.
      await tester.enterText(
        find.byKey(const ValueKey('pot-intro')),
        'Sorts your to-dos',
      );
      await tester.pumpAndSettle();
      await _tapKey(tester, 'save-work');
      expect(fixture.patches.last, {
        'revision': 8,
        'work': _workJson(intro: 'Sorts your to-dos'),
      });

      // ③ the calendar and a weekly review: permissions and autonomy.
      await _tap(tester, _in('observe-calendar', find.byType(PircSwitch)));
      await _tap(tester, _in('review', find.text('1 week')));
      await _tapKey(tester, 'save-reach');
      expect(fixture.patches.last, {
        'revision': 9,
        'permissions': {
          'reach': 'observe',
          'observe': [
            {'kind': 'workspace', 'ref': 'laptop:pirc', 'lead': false},
            {'kind': 'calendar', 'ref': '', 'lead': false},
          ],
          'dm': {
            'send': 'all',
            'receive': 'selected',
            'sendTo': <String>[],
            'receiveFrom': ['p-tester', 'p-research'],
          },
          'workLocations': <Object?>[],
          'maxConcurrentWorks': 2,
          'budgetMoneyMonthMicros': 20000000,
          'budgetTokensDay': 2000000,
        },
        'autonomy': {'intervalS': 604800},
        'trust': {
          'preset': 'standard',
          'outboundAllowlist': <Object?>[],
          'keepBrowserLogins': false,
        },
      });

      // ④ "adjust by itself" off.
      await _tapKey(tester, 'thinking-auto');
      await _tapKey(tester, 'save-models');
      expect(fixture.patches.last, {
        'revision': 10,
        'models': {
          'main': {'provider': 'anthropic', 'model': 'claude-sonnet'},
          'fallbacks': <Object?>[],
          'thinking': 'medium',
          'thinkingAuto': false,
          'workModels': <Object?>[],
        },
      });
      expect(fixture.patches, hasLength(4));
      expect(gateway.sent('PATCH', '/api/pots/p-butler'), hasLength(4));
    });

    appTest('an unsaved edit of one section survives saving another', (
      tester,
    ) async {
      final fixture = PotProfileFixture();
      await _pump(tester, fixture, location: _settings);
      await _tapKey(tester, 'swatch-4');
      await tester.enterText(
        find.byKey(const ValueKey('pot-intro')),
        'Sorts your to-dos',
      );
      await tester.pumpAndSettle();
      await _tapKey(tester, 'save-work');
      expect(fixture.patches.single.keys, {'revision', 'work'});
      // ① still has its edit and can be saved with the new revision.
      await _tapKey(tester, 'save-look');
      expect(fixture.patches.last, {
        'revision': 8,
        'profile': _profileJson(color: 4),
      });
    });

    appTest('a problem in a section stops its save', (tester) async {
      final fixture = PotProfileFixture();
      await _pump(tester, fixture, location: _settings);
      await tester.enterText(find.byKey(const ValueKey('pot-name')), ' ');
      await tester.pumpAndSettle();
      await _tapKey(tester, 'save-look');
      expect(fixture.patches, isEmpty);
      expect(find.byKey(const ValueKey('issue-nameMissing')), findsOneWidget);
    });

    Map<String, Object?> models({bool auto = false}) => {
      'models': {
        'main': {'provider': 'anthropic', 'model': 'claude-sonnet'},
        'fallbacks': <Object?>[],
        'thinking': 'medium',
        'thinkingAuto': auto,
        'workModels': <Object?>[],
      },
    };
    final edits =
        <String, (Future<void> Function(WidgetTester), Map<String, Object?>)>{
          'look': (
            (tester) => _tapKey(tester, 'swatch-3'),
            {'profile': _profileJson(color: 3)},
          ),
          'work': (
            (tester) async {
              await tester.enterText(
                find.byKey(const ValueKey('pot-intro')),
                'Sorts your to-dos',
              );
              await tester.pumpAndSettle();
            },
            {'work': _workJson(intro: 'Sorts your to-dos')},
          ),
          'reach': (
            (tester) => _tap(tester, _in('review', find.text('1 week'))),
            {
              'permissions': _permissionsJson(),
              'autonomy': {'intervalS': 604800},
              'trust': {
                'preset': 'standard',
                'outboundAllowlist': <Object?>[],
                'keepBrowserLogins': false,
              },
            },
          ),
          'models': ((tester) => _tapKey(tester, 'thinking-auto'), models()),
        };
    for (final MapEntry(key: section, value: (edit, body)) in edits.entries) {
      appTest('a 409 on $section reads the pot again, keeps the edit and '
          'saves with the new revision', (tester) async {
        final fixture = PotProfileFixture()..conflictOnce = true;
        final (gateway, _) = await _pump(tester, fixture, location: _settings);
        final reads = gateway.sent('GET', '/api/pots/p-butler').length;
        await edit(tester);
        // Another device changed a section the user did not touch: the
        // name while ② is edited, else the intro.
        final (field, changed) = section == 'work'
            ? ('pot-name', 'Head butler')
            : ('pot-intro', 'Changed on the phone');
        fixture.pot = section == 'work'
            ? {
                ...fixture.pot,
                'profile': {
                  ...fixture.pot['profile']! as Map<String, Object?>,
                  'name': changed,
                },
              }
            : {
                ...fixture.pot,
                'work': {
                  ...fixture.pot['work']! as Map<String, Object?>,
                  'intro': changed,
                },
              };
        await _tapKey(tester, 'save-$section');
        expect(fixture.patches.single, {'revision': 7, ...body});
        expect(
          gateway.sent('GET', '/api/pots/p-butler').length,
          greaterThan(reads),
        );
        expect(find.byKey(ValueKey('conflict-$section')), findsOneWidget);
        // The section the user did not touch follows the pot.
        expect(_fieldText(tester, field), changed);
        // The edit is still there and saves with the new revision.
        await _tapKey(tester, 'save-$section');
        expect(fixture.patches.last, {'revision': 8, ...body});
        expect(find.byKey(ValueKey('saved-$section')), findsOneWidget);
        expect(find.byKey(ValueKey('conflict-$section')), findsNothing);
      });
    }

    appTest('after a 409, another edited section the pot changed under '
        'says so too and keeps the user\'s value', (tester) async {
      final fixture = PotProfileFixture()..conflictOnce = true;
      await _pump(tester, fixture, location: _settings);
      await _tapKey(tester, 'swatch-3');
      await tester.enterText(find.byKey(const ValueKey('pot-intro')), 'Mine');
      await tester.pumpAndSettle();
      fixture.pot = {
        ...fixture.pot,
        'work': {
          ...fixture.pot['work']! as Map<String, Object?>,
          'intro': 'Changed on the phone',
        },
      };
      await _tapKey(tester, 'save-look');
      expect(find.byKey(const ValueKey('conflict-look')), findsOneWidget);
      expect(find.byKey(const ValueKey('conflict-work')), findsOneWidget);
      expect(_fieldText(tester, 'pot-intro'), 'Mine');
      await _tapKey(tester, 'save-work');
      expect(fixture.patches.last, {
        'revision': 8,
        'work': _workJson(intro: 'Mine'),
      });
    });

    appTest('the other sections take a change from elsewhere; an edited '
        'one keeps the user\'s value', (tester) async {
      final fixture = PotProfileFixture();
      final (gateway, _) = await _pump(tester, fixture, location: _settings);
      await _tapKey(tester, 'swatch-2');
      fixture.pot = {
        ...fixture.pot,
        'revision': 8,
        'work': {
          ...fixture.pot['work']! as Map<String, Object?>,
          'intro': 'Changed on the phone',
        },
      };
      _hint(gateway, 'pots_changed');
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('pot-intro')))
            .controller!
            .text,
        'Changed on the phone',
      );
      expect(
        tester.widget<PotLookForm>(find.byType(PotLookForm)).draft.avatarColor,
        2,
      );
      // Only the work changed, so ① saves with the new revision.
      await _tapKey(tester, 'save-look');
      expect(fixture.patches.last['revision'], 8);
    });

    appTest('a section the pot changed under its own settings, at the same '
        'revision, shows the pot\'s value before the user saves over it', (
      tester,
    ) async {
      final fixture = PotProfileFixture();
      final (gateway, _) = await _pump(tester, fixture, location: _settings);
      await _tapKey(tester, 'thinking-auto');
      // The pot chose its own thinking level; its revision stays.
      fixture.pot = {
        ...fixture.pot,
        'models': {
          ...fixture.pot['models']! as Map<String, Object?>,
          'thinking': 'high',
        },
      };
      _hint(gateway, 'pots_changed');
      await tester.pumpAndSettle();
      await _tapKey(tester, 'save-models');
      expect(fixture.patches, isEmpty);
      expect(find.byKey(const ValueKey('conflict-models')), findsOneWidget);
      // Saving again sends the edit at the pot's revision.
      await _tapKey(tester, 'save-models');
      expect(fixture.patches.single['revision'], 7);
      expect(find.byKey(const ValueKey('saved-models')), findsOneWidget);
    });

    appTest('a refused save shows the message on its section', (tester) async {
      final fixture = PotProfileFixture();
      final gateway = fixture.install();
      gateway.json['PATCH /api/pots/p-butler'] = (_) =>
          apiError(400, 'invalid_input', 'name is too long');
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 2400,
        location: _settings,
        reduceMotion: true,
      );
      await _tapKey(tester, 'swatch-3');
      await _tapKey(tester, 'save-look');
      expect(_in('error-look', find.text('name is too long')), findsOne);
    });

    appTest('the actions at the bottom: pause, hand over, archive or '
        'delete; Back goes to the profile', (tester) async {
      final (gateway, container) = await _pump(
        tester,
        PotProfileFixture(),
        location: _settings,
      );
      await _tapKey(tester, 'settings-pause');
      expect(find.byKey(const ValueKey('pause-sheet')), findsOneWidget);
      await _tapKey(tester, 'pause-confirm');
      expect(gateway.sent('POST', '/api/pots/p-butler/pause'), hasLength(1));
      expect(_in('settings-pause', find.text('Resume')), findsOne);
      await _tapKey(tester, 'settings-pause');
      expect(gateway.sent('POST', '/api/pots/p-butler/resume'), hasLength(1));
      expect(_in('settings-pause', find.text('Pause…')), findsOne);

      await _tapKey(tester, 'settings-handover');
      expect(_location(container).queryParameters, {
        'open': 'handover-new:p-butler',
      });

      container.read(routerProvider).go(_settings);
      await tester.pumpAndSettle();
      await _tapKey(tester, 'settings-retire');
      expect(_location(container).queryParameters, {'open': 'retire:p-butler'});

      container.read(routerProvider).go(_settings);
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('Back'));
      expect(_location(container).queryParameters, {
        'open': 'pot:p-butler',
        'side': 'profile',
      });
    });

    appTest('an observed conversation that was deleted is named as deleted', (
      tester,
    ) async {
      final fixture = _withDeletedSource();
      await _pump(tester, fixture, location: '$_settings&section=reach');
      final row = find.byKey(const ValueKey('scope-session-s-gone'));
      expect(
        find.descendant(of: row, matching: find.text('Deleted')),
        findsOne,
      );
      expect(find.textContaining('s-gone'), findsNothing);
    });

    appTest('section=reach opens the settings at step ③', (tester) async {
      await _pump(
        tester,
        PotProfileFixture(),
        location: '$_settings&section=reach',
        height: 800,
      );
      final top = tester.getTopLeft(
        find.byKey(const ValueKey('section-reach')),
      );
      expect(top.dy, lessThan(120));
    });

    appTest(
      'an unknown reset trust stays on settings, checks again and never resends',
      (tester) async {
        final fixture = PotProfileFixture();
        fixture.pot['contextTrust'] = 'external';
        fixture.pot['contextExternalSince'] = at(9, 30);
        final (gateway, _) = await _pump(tester, fixture, location: _settings);
        gateway.json['POST /api/pots/p-butler/reset-trust'] = (_) =>
            throw const TransportException('response lost');
        await _tapKey(tester, 'settings-reset-trust');
        await _tapKey(tester, 'confirm-reset-trust');
        expect(
          find.byKey(const ValueKey('settings-reset-trust-error')),
          findsOneWidget,
        );
        expect(
          find.text(
            'Not sure trust was reset. The pot was read again; check its '
            'current trust.',
          ),
          findsOneWidget,
        );
        expect(find.text('Check status'), findsOneWidget);
        expect(find.text('Try again'), findsNothing);
        expect(find.byType(SnackBar), findsNothing);
        final posts = gateway
            .sent('POST', '/api/pots/p-butler/reset-trust')
            .length;
        expect(posts, 1);
        final reads = gateway.sent('GET', '/api/pots/p-butler').length;
        await _tapKey(tester, 'settings-reset-trust-action');
        expect(
          gateway.sent('GET', '/api/pots/p-butler').length,
          greaterThan(reads),
        );
        expect(
          gateway.sent('POST', '/api/pots/p-butler/reset-trust').length,
          posts,
        );
        expect(
          find.byKey(const ValueKey('settings-reset-trust-error')),
          findsNothing,
        );
      },
    );
    Future<ScrollPosition> settingsScroll(
      WidgetTester tester, {
      required PircMotionPreference motion,
      required bool off,
    }) async {
      await _pump(
        tester,
        PotProfileFixture(),
        location: '$_settings&section=reach',
        height: 600,
        settle: false,
        reduceMotion: false,
        motion: motion,
      );
      for (
        var i = 0;
        i < 40 &&
            find.byKey(const ValueKey('section-reach')).evaluate().isEmpty;
        i++
      ) {
        await tester.pump();
      }
      expect(find.byKey(const ValueKey('section-reach')), findsOneWidget);
      await tester.pump();
      await tester.pump();
      return tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byKey(const ValueKey('settings-scroll')),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
    }

    appTest('section=reach scrolls into view with standard ease', (
      tester,
    ) async {
      final position = await settingsScroll(
        tester,
        motion: PircMotionPreference.system,
        off: false,
      );
      expect(position.pixels, lessThan(50));
      await tester.pump(PircMotion.standard ~/ 2);
      final half = position.pixels;
      expect(half, greaterThan(0));
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(half));
      final top = tester.getTopLeft(
        find.byKey(const ValueKey('section-reach')),
      );
      expect(top.dy, greaterThanOrEqualTo(0));
      expect(top.dy, lessThan(120));
    });

    appTest('section=reach uses fast linear under reduced motion', (
      tester,
    ) async {
      final position = await settingsScroll(
        tester,
        motion: PircMotionPreference.reduced,
        off: false,
      );
      await tester.pump(PircMotion.fast ~/ 2);
      final half = position.pixels;
      expect(half, greaterThan(0));
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(half));
    });

    appTest('section=reach jumps directly when motion is off', (tester) async {
      final position = await settingsScroll(
        tester,
        motion: PircMotionPreference.off,
        off: true,
      );
      expect(position.pixels, greaterThan(0));
      final jumped = position.pixels;
      await tester.pump(PircMotion.standard);
      expect(position.pixels, jumped);
    });

    appTest(
      'an unknown reset trust keeps its notice while a delayed or failed check resolves',
      (tester) async {
        final calls = <MethodCall>[];
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'HapticFeedback.vibrate') calls.add(call);
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        final fixture = PotProfileFixture();
        fixture.pot['contextTrust'] = 'external';
        fixture.pot['contextExternalSince'] = at(9, 30);
        final (gateway, _) = await _pump(tester, fixture, location: _settings);
        final originalRead = gateway.json.remove('GET /api/pots/p-butler')!;
        Completer<ApiResponse?>? heldRead;
        gateway.routes.insert(0, (request) {
          if (request.method == 'GET' && request.path == '/api/pots/p-butler') {
            final held = heldRead;
            return held != null
                ? held.future
                : reply(200, originalRead(request));
          }
          return null;
        });
        gateway.json['POST /api/pots/p-butler/reset-trust'] = (_) =>
            throw const TransportException('response lost');
        await _tapKey(tester, 'settings-reset-trust');
        await _tapKey(tester, 'confirm-reset-trust');
        expect(
          find.byKey(const ValueKey('settings-reset-trust-error')),
          findsOneWidget,
        );
        expect(calls, isEmpty, reason: 'an unknown reset trust does not buzz');
        final posts = gateway
            .sent('POST', '/api/pots/p-butler/reset-trust')
            .length;
        expect(posts, 1);
        final reads = gateway.sent('GET', '/api/pots/p-butler').length;
        final pending = Completer<ApiResponse?>();
        heldRead = pending;
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings-reset-trust-action')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('settings-reset-trust-action')),
        );
        await tester.pump();
        expect(gateway.sent('GET', '/api/pots/p-butler').length, reads + 1);
        expect(
          find.byKey(const ValueKey('settings-reset-trust-error')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('settings-reset-trust-action')),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<GroupedRow>(
                find.byKey(const ValueKey('settings-reset-trust')),
              )
              .enabled,
          isFalse,
        );
        await tester.tap(
          find.byKey(const ValueKey('settings-reset-trust-action')),
          warnIfMissed: false,
        );
        await tester.pump();
        expect(gateway.sent('GET', '/api/pots/p-butler').length, reads + 1);
        expect(
          gateway.sent('POST', '/api/pots/p-butler/reset-trust').length,
          posts,
        );

        pending.completeError(const TransportException('still lost'));
        heldRead = null;
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('settings-reset-trust-error')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('settings-reset-trust-action')),
              )
              .onPressed,
          isNotNull,
        );
        expect(
          tester
              .widget<GroupedRow>(
                find.byKey(const ValueKey('settings-reset-trust')),
              )
              .enabled,
          isFalse,
        );
        expect(
          gateway.sent('POST', '/api/pots/p-butler/reset-trust').length,
          posts,
        );

        await _tapKey(tester, 'settings-reset-trust-action');
        expect(
          find.byKey(const ValueKey('settings-reset-trust-error')),
          findsNothing,
        );
        expect(
          gateway.sent('POST', '/api/pots/p-butler/reset-trust').length,
          posts,
        );
        expect(calls, isEmpty);
      },
    );

    appTest('desktop keeps the settings 720 wide, centred', (tester) async {
      await _pump(
        tester,
        PotProfileFixture(),
        location: _settings,
        width: 1300,
        height: 900,
      );
      final save = tester.getRect(find.byKey(const ValueKey('save-look')));
      final pane = tester.getRect(find.byType(PotSettingsScreen));
      expect(pane.right - save.right, greaterThan(16));
      final section = tester.getRect(
        find.byKey(const ValueKey('section-look')),
      );
      expect(section.width, 720);
      expect(
        (section.left - pane.left - (pane.right - section.right)).abs(),
        lessThan(1),
      );
    });
  });

  appTest('a long profile name and intro wrap at 375 with large text', (
    tester,
  ) async {
    const name = 'Operations coordinator with a very long display name';
    const intro =
        'A very long intro that wraps over several lines in a narrow pane '
        'without pushing the actions out of the window.';
    final fixture = PotProfileFixture();
    fixture.pot['profile'] = {
      ...(fixture.pot['profile']! as Map<String, Object?>),
      'name': name,
    };
    fixture.pot['work'] = {
      ...(fixture.pot['work']! as Map<String, Object?>),
      'intro': intro,
    };
    final (_, container) = await _pump(
      tester,
      fixture,
      width: 375,
      height: 3200,
    );
    container.read(textScaleProvider.notifier).select(1.3);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final title = find.text(name);
    expect(title, findsOneWidget);
    expect(tester.getRect(title).right, lessThanOrEqualTo(375));
    expect(tester.getSize(title).height, greaterThan(30 * 1.3));
    final body = find.text(intro);
    expect(body, findsOneWidget);
    expect(tester.getRect(body).right, lessThanOrEqualTo(375));
    expect(tester.getSize(body).height, greaterThan(20 * 1.3));
  });

  appTest('large text at 320 keeps the profile rows in bounds', (tester) async {
    final (_, container) = await _pump(
      tester,
      PotProfileFixture(),
      width: 320,
      height: 3200,
    );
    container.read(textScaleProvider.notifier).select(1.3);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final header = tester.getRect(find.byType(ProfileHeader));
    expect(header.left, greaterThanOrEqualTo(0));
    expect(header.right, lessThanOrEqualTo(320));
    for (final row in tester.widgetList<LogRow>(find.byType(LogRow))) {
      final rect = tester.getRect(find.byWidget(row));
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(320));
    }
  });

  for (final language in ['en', 'zh-TW']) {
    appTest(
      '320 large text with real fonts keeps a long profile name and rows in '
      'bounds ($language)',
      (tester) async {
        await loadRealFonts(tester);
        final name = language == 'zh-TW'
            ? '負責整理決策與追蹤工作的協調者，名字非常長'
            : 'Operations coordinator with a very long display name';
        final fixture = PotProfileFixture();
        fixture.pots[0]['profile'] = {
          ...(fixture.pots[0]['profile']! as Map<String, Object?>),
          'name': name,
        };
        fixture.pot['profile'] = {
          ...(fixture.pot['profile']! as Map<String, Object?>),
          'name': name,
        };
        final gateway = fixture.install();
        await pumpApp(
          tester,
          gateway: gateway,
          saved: narrowSaved(language),
          width: 320,
          height: 3200,
          location: _profile,
          reduceMotion: true,
          overrides: [
            clockProvider.overrideWithValue(() => fixedNow),
            webCjkFontsProvider.overrideWith(() => TestCjkFonts()),
          ],
        );
        expect(tester.takeException(), isNull);
        final header = find.byType(ProfileHeader);
        final title = find.descendant(of: header, matching: find.text(name));
        expect(title, findsOneWidget);
        expect(tester.getRect(title).right, lessThanOrEqualTo(320));
        expect(tester.getSize(title).height, greaterThan(30 * 1.3));
        final logRows = find.byType(LogRow);
        expect(logRows, findsWidgets);
        final who = find.descendant(
          of: logRows.first,
          matching: find.text(name),
        );
        expect(who, findsOneWidget);
        final whoText = tester.widget<Text>(who);
        expect(whoText.maxLines, 1);
        expect(whoText.overflow, TextOverflow.ellipsis);
        for (final element in logRows.evaluate()) {
          final rect = tester.getRect(find.byWidget(element.widget));
          expect(rect.right, lessThanOrEqualTo(320));
        }
      },
      tags: ['fonts'],
    );
  }

  group('golden images', () {
    for (final width in [375.0, 1300.0]) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final name = '${width.toInt()}_${mode.name}';
        testWidgets('pot deleted source $name', (tester) async {
          await tester.runAsync(loadGoldenFonts);
          final (_, container) = await _pump(
            tester,
            _withDeletedSource(),
            location: '$_settings&section=reach',
            width: width,
            height: goldenHeight(width),
          );
          container.read(themeModeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/pot_deleted_source_$name.png'),
          );
          await disposeApp(tester);
        }, tags: ['golden']);
      }
    }

    for (final name in ['pot_settings', 'pot_pause']) {
      for (final width in goldenWidths) {
        for (final mode in [ThemeMode.light, ThemeMode.dark]) {
          testWidgets('$name ${width.toInt()} ${mode.name}', (tester) async {
            await tester.runAsync(loadGoldenFonts);
            final (_, container) = await _pump(
              tester,
              PotProfileFixture(),
              location: name == 'pot_settings' ? _settings : _profile,
              width: width,
              height: goldenHeight(width),
            );
            container.read(themeModeProvider.notifier).select(mode);
            await tester.pumpAndSettle();
            if (name == 'pot_pause') {
              // As E13: the profile stays at its top under the sheet.
              await tester.tap(_action('Pause'));
              await tester.pumpAndSettle();
            }
            await expectLater(
              find.byType(MaterialApp),
              matchesGoldenFile(
                'goldens/${name}_${width.toInt()}_${mode.name}.png',
              ),
            );
            await disposeApp(tester);
          }, tags: ['golden']);
        }
      }
    }
  });
}
