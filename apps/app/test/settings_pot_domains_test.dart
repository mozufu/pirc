import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/settings/pot_domains_page.dart';
import 'package:pirc_app/src/settings/settings_widgets.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'settings_pots_test.dart' show PotsSettingsFixture;
import 'support/harness.dart';
import 'support/pot_domains_fixtures.dart';
import 'support/work_fixtures.dart';

const _page = '/settings/pots/domains';

class _Connection extends Notifier<AppConnectionState> {
  @override
  AppConnectionState build() => AppConnectionState.online;

  void set(AppConnectionState next) => state = next;
}

final _connection = NotifierProvider<_Connection, AppConnectionState>(
  _Connection.new,
);

Future<(FakeGateway, ProviderContainer)> _pump(
  WidgetTester tester,
  PotsSettingsFixture fixture, {
  String location = _page,
  double width = 375,
  FakeGateway? gateway,
}) async {
  final installed = gateway ?? fixture.install();
  final container = await pumpApp(
    tester,
    gateway: installed,
    width: width,
    height: 1800,
    location: location,
    overrides: [
      clockProvider.overrideWithValue(() => fixedNow),
      appConnectionStateProvider.overrideWith((ref) => ref.watch(_connection)),
    ],
    reduceMotion: true,
  );
  return (installed, container);
}

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pumpAndSettle();
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(_key('pot-domains-field'), text);
  await tester.pump();
}

String _typed(WidgetTester tester) =>
    tester.widget<TextField>(_key('pot-domains-field')).controller!.text;

List<Object?> _puts(FakeGateway gateway) => [
  for (final request in gateway.sent('PUT', domainsPath)) request.json,
];

void main() {
  group('entry on the pots page', () {
    appTest('is absent on a Gateway without command domains', (tester) async {
      final (gateway, _) = await _pump(
        tester,
        PotsSettingsFixture(),
        location: '/settings/pots',
      );
      expect(_key('pots-command-domains'), findsNothing);
      expect(gateway.sent('GET', domainsPath), isEmpty);
    });

    appTest('counts the added domains and opens their page', (tester) async {
      await _pump(tester, PotDomainsFixture(), location: '/settings/pots');
      final row = _key('pots-command-domains');
      expect(
        find.descendant(of: row, matching: find.text('2 added')),
        findsOneWidget,
      );
      await _tap(tester, 'pots-command-domains');
      expect(_key('pot-domains'), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(_key('pot-domains'), findsNothing);
      expect(row, findsOneWidget);
    });
  });

  appTest('the built-in list is folded and opens in place', (tester) async {
    await _pump(tester, PotDomainsFixture());
    expect(find.text('7 domains'), findsOneWidget);
    expect(find.text('github.com'), findsNothing);
    expect(
      find.text(
        "Commands in a pot's work reach these. A pot's own commands reach "
        'none of them, only the domains you add, so add one below if they '
        'need it.',
      ),
      findsOneWidget,
    );
    await _tap(tester, 'pot-domains-built-in');
    expect(find.text('github.com'), findsOneWidget);
    // A built-in host has nothing to remove.
    expect(_key('pot-domain-remove-github.com'), findsNothing);
    await tester.tap(find.text('7 domains'));
    await tester.pumpAndSettle();
    expect(find.text('github.com'), findsNothing);
    // The keyboard opens it too.
    Focus.of(tester.element(find.text('7 domains'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('github.com'), findsOneWidget);
  });

  appTest('says what adding and removing do', (tester) async {
    await _pump(tester, PotDomainsFixture());
    for (final note in [
      'A pot can also send data to a domain added here.',
      'Removing takes effect at once, also for running agents, and closes '
          'their open connections. Adding takes effect the next time an '
          'agent starts.',
      'Port 443 only. *.example.com covers the names under example.com, not '
          'example.com itself.',
      "A machine's own configuration can allow or block more. This page does "
          'not show that.',
      'This is not “Addresses it may read” in a pot\'s settings, which is '
          'for reading web pages.',
    ]) {
      expect(find.text(note), findsOneWidget);
    }
  });

  appTest('adding sends the whole list with the revision', (tester) async {
    final (gateway, _) = await _pump(tester, PotDomainsFixture());
    await _type(tester, '  API.Example.com. ');
    await _tap(tester, 'pot-domains-add');
    expect(_puts(gateway), [
      {
        'domains': [
          'docs.example.com',
          '*.packages.example.org',
          'API.Example.com.',
        ],
        'revision': 3,
      },
    ]);
    // What the Gateway made of it.
    expect(_key('pot-domain-api.example.com'), findsOneWidget);
    expect(_typed(tester), isEmpty);
    // The keyboard adds too, at the new revision.
    await _type(tester, 'second.example.com');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect((_puts(gateway).last! as Map)['revision'], 4);
    expect(_key('pot-domain-second.example.com'), findsOneWidget);
  });

  appTest('a built-in host can be added for a pot\'s own commands', (
    tester,
  ) async {
    final (gateway, _) = await _pump(tester, PotDomainsFixture());
    await _type(tester, 'github.com');
    await _tap(tester, 'pot-domains-add');
    expect((_puts(gateway).single! as Map)['domains'], contains('github.com'));
    expect(_key('pot-domain-github.com'), findsOneWidget);
    expect(_key('pot-domains-error'), findsNothing);
  });

  appTest('nothing is sent for an empty field', (tester) async {
    final (gateway, _) = await _pump(tester, PotDomainsFixture());
    await _tap(tester, 'pot-domains-add');
    expect(_puts(gateway), isEmpty);
  });

  appTest('a pasted address offers its host instead of adding it', (
    tester,
  ) async {
    final (gateway, _) = await _pump(tester, PotDomainsFixture());
    await _type(tester, 'https://files.example.com/a/b?c=1');
    await _tap(tester, 'pot-domains-add');
    expect(_puts(gateway), isEmpty);
    expect(
      find.text('Enter the domain name only, without https:// or a path.'),
      findsOneWidget,
    );
    expect(find.text('Use files.example.com'), findsOneWidget);
    await _tap(tester, 'pot-domains-use-host');
    expect(_typed(tester), 'files.example.com');
    expect(_key('pot-domains-error'), findsNothing);
    expect(_puts(gateway), isEmpty);
    await _tap(tester, 'pot-domains-add');
    expect(_key('pot-domain-files.example.com'), findsOneWidget);
  });

  test('the host of an address', () {
    expect(hostOfAddress('example.com'), isNull);
    expect(hostOfAddress('*.example.com'), isNull);
    expect(hostOfAddress('bücher.example'), isNull);
    expect(hostOfAddress('example.com/path'), 'example.com');
    expect(hostOfAddress('https://user@example.com:8443/'), 'example.com');
    expect(hostOfAddress('https:///'), '');
  });

  for (final (code, message) in [
    ('domain_port', 'Leave out the port. Domains are reached on port 443.'),
    ('domain_address', 'An IP address cannot be added.'),
    ('domain_local', 'localhost and local network names cannot be added.'),
    ('domain_single_label', 'Enter a full domain name, such as example.com.'),
    (
      'domain_wildcard',
      '*. goes only in front of a domain such as example.com.',
    ),
    ('domain_invalid', 'That is not a domain name.'),
    ('domain_duplicate', 'That domain is already in the list.'),
    (
      'domain_limit',
      'The list holds 100 domains at most. Remove one to add another.',
    ),
  ]) {
    appTest('a refusal $code is said in words and keeps what was typed', (
      tester,
    ) async {
      final fixture = PotDomainsFixture()..refuse = code;
      await _pump(tester, fixture);
      await _type(tester, 'something');
      await _tap(tester, 'pot-domains-add');
      expect(find.text(message), findsOneWidget);
      expect(_typed(tester), 'something');
      await _type(tester, 'something.example.com');
      expect(_key('pot-domains-error'), findsNothing);
    });
  }

  appTest('removing sends the list without the entry', (tester) async {
    final (gateway, _) = await _pump(tester, PotDomainsFixture());
    expect(find.byTooltip('Remove docs.example.com'), findsOneWidget);
    await _tap(tester, 'pot-domain-remove-docs.example.com');
    expect(_puts(gateway), [
      {
        'domains': ['*.packages.example.org'],
        'revision': 3,
      },
    ]);
    expect(_key('pot-domain-docs.example.com'), findsNothing);
    await _tap(tester, 'pot-domain-remove-*.packages.example.org');
    expect(find.text('No domains added'), findsOneWidget);
  });

  appTest('a change on another device is read and said, the typed text kept', (
    tester,
  ) async {
    final fixture = PotDomainsFixture()..domainsConflictNext = true;
    await _pump(tester, fixture);
    await _type(tester, 'mine.example.com');
    await _tap(tester, 'pot-domains-add');
    expect(
      find.text(
        'The list was changed on another device. This is the current list.',
      ),
      findsOneWidget,
    );
    expect(_key('pot-domain-other.example.net'), findsOneWidget);
    expect(_typed(tester), 'mine.example.com');
    await _tap(tester, 'pot-domains-add');
    expect(_key('pot-domains-conflict'), findsNothing);
    expect(fixture.domains, contains('mine.example.com'));
    expect(fixture.domains, contains('other.example.net'));
  });

  appTest('the list is read again on pots_changed', (tester) async {
    final fixture = PotDomainsFixture();
    final (gateway, _) = await _pump(tester, fixture);
    fixture
      ..domains = ['elsewhere.example.com']
      ..domainsRevision = 9;
    gateway.socket('/api/hints')!.push({'type': 'pots_changed'});
    await tester.pumpAndSettle();
    expect(_key('pot-domain-elsewhere.example.com'), findsOneWidget);
    expect(_key('pot-domain-docs.example.com'), findsNothing);
  });

  appTest('saving holds further changes until the new revision is read', (
    tester,
  ) async {
    final fixture = PotDomainsFixture();
    final gateway = fixture.install();
    gateway.json.remove('PUT $domainsPath');
    final answer = Completer<void>();
    gateway.routes.insert(0, (request) async {
      if (request.method != 'PUT' || request.path != domainsPath) return null;
      await answer.future;
      return reply(200, fixture.put(request));
    });
    await _pump(tester, fixture, gateway: gateway);
    await _type(tester, 'slow.example.com');
    await tester.tap(_key('pot-domains-add'));
    await tester.pump();
    expect(find.text('Saving'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(_key('pot-domain-remove-docs.example.com'))
          .onPressed,
      isNull,
    );
    answer.complete();
    await tester.pumpAndSettle();
    expect(find.text('Saving'), findsNothing);
    expect(_key('pot-domain-slow.example.com'), findsOneWidget);
    expect(_puts(gateway), hasLength(1));
  });

  appTest('a full list takes no more, and can still shrink', (tester) async {
    final fixture = PotDomainsFixture()..maximum = 2;
    await _pump(tester, fixture);
    expect(
      find.text('The list holds 2 domains at most. Remove one to add another.'),
      findsOneWidget,
    );
    expect(_key('pot-domains-field'), findsNothing);
    expect(_key('pot-domains-add'), findsNothing);
    await _tap(tester, 'pot-domain-remove-docs.example.com');
    expect(_key('pot-domains-field'), findsOneWidget);
  });

  appTest('offline shows the list as read and changes nothing', (tester) async {
    final (gateway, container) = await _pump(tester, PotDomainsFixture());
    container.read(_connection.notifier).set(AppConnectionState.offline);
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Offline. This is the list as last read, and it cannot be changed.',
      ),
      findsOneWidget,
    );
    expect(_key('pot-domain-docs.example.com'), findsOneWidget);
    expect(
      tester.widget<TextField>(_key('pot-domains-field')).enabled,
      isFalse,
    );
    await tester.tap(_key('pot-domain-remove-docs.example.com'));
    await tester.tap(_key('pot-domains-add'));
    await tester.pumpAndSettle();
    expect(_puts(gateway), isEmpty);
  });

  appTest('names the machines that may not hold the list', (tester) async {
    final fixture = PotDomainsFixture()
      ..nodes = [
        {'id': 'laptop', 'reason': 'offline'},
        {'id': 'build', 'reason': 'outdated'},
        {'id': 'spare', 'reason': 'unconfirmed'},
      ];
    await _pump(tester, fixture);
    for (final note in [
      'laptop is offline. It takes the list when it reconnects, and keeps the '
          'one it has until then.',
      'build runs a version that does not use this list. Update it.',
      'spare has not confirmed the list.',
    ]) {
      expect(find.text(note), findsOneWidget);
    }
    // An offline machine is a normal state; the others are not.
    bool error(String id) =>
        tester.widget<GroupNote>(_key('pot-domains-node-$id')).error;
    expect(error('laptop'), isFalse);
    expect(error('build'), isTrue);
    expect(error('spare'), isTrue);
  });

  appTest('a failed read offers a retry', (tester) async {
    final fixture = PotDomainsFixture();
    final gateway = fixture.install();
    var fail = true;
    gateway.json['GET $domainsPath'] = (_) =>
        fail ? apiError(500, 'internal') : fixture.document;
    await _pump(tester, fixture, gateway: gateway);
    expect(find.byType(SettingsErrorState), findsOneWidget);
    fail = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(_key('pot-domain-docs.example.com'), findsOneWidget);
  });

  appTest('nothing overflows on a narrow phone at large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final fixture = PotDomainsFixture()
      ..domains = ['a-very-long-subdomain-name.of-a-long-domain.example.com']
      ..nodes = [
        {'id': 'laptop', 'reason': 'offline'},
      ];
    await _pump(tester, fixture, width: 320);
    await _tap(tester, 'pot-domains-built-in');
    expect(tester.takeException(), isNull);
  });
}
