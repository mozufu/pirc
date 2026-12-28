import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_app/src/shell/hosts.dart';
import 'package:pirc_app/src/work/new_conversation/new_conversation_screen.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';

final _machine = 'ab' * 32;
final _other = 'cd' * 32;

Map<String, Object?> _node(String id, String role, [String? machine]) => {
  'id': id,
  'role': role,
  'workspaces': <Object?>[],
  'machine': ?machine,
};

/// What a Gateway that lists offline nodes sends for one that is not
/// connected: no modes, workspaces or connection time.
Map<String, Object?> _offline(String id, String role, [String? machine]) => {
  'id': id,
  'role': role,
  'online': false,
  'lastSeenAt': 1,
  'machine': ?machine,
};

/// The answer of `GET /api/nodes`: like the real Gateway, the offline nodes
/// only for a request that asks with `includeOffline=1`.
Object? Function(ApiRequest) _listing(List<Map<String, Object?>> nodes) =>
    (request) => {
      'nodes': [
        for (final node in nodes)
          if (node['online'] != false || request.query['includeOffline'] == '1')
            node,
      ],
    };

FakeGateway _gateway(List<Map<String, Object?>> nodes, {bool lists = false}) {
  final gateway = FakeGateway(
    capabilities: capabilitiesJson(offlineNodes: lists),
  );
  gateway.json['GET /api/nodes'] = _listing(nodes);
  gateway.json['GET /api/sessions'] = (_) => {
    'sessions': [
      for (final id in ['a', 'b'])
        {
          'id': id,
          'workspaceId': 'Laptop:w',
          'nodeId': 'Laptop',
          'name': id,
          'runStatus': 'running',
        },
    ],
  };
  return gateway;
}

Future<ProviderContainer> _open(
  WidgetTester tester,
  FakeGateway gateway, {
  double width = 375,
}) async {
  final container = await pumpApp(tester, gateway: gateway, width: width);
  await tester.tap(find.byTooltip('Open the menu'));
  await tester.pumpAndSettle();
  return container;
}

/// The nodes change while the drawer is open (the Gateway sends a hint).
Future<void> _change(
  WidgetTester tester,
  ProviderContainer container,
  FakeGateway gateway,
  List<Map<String, Object?>> nodes,
) async {
  gateway.json['GET /api/nodes'] = _listing(nodes);
  container.read(hintRevisionsProvider.notifier).bump('directory_changed');
  await tester.pumpAndSettle();
}

final _silent = find.byKey(const ValueKey('drawer-pots-cannot-reply'));

void main() {
  group('Hosts in the drawer (P77)', () {
    testWidgets('the app does not ask an older Gateway for offline nodes', (
      tester,
    ) async {
      final gateway = _gateway([_node('Laptop', 'node')]);
      await _open(tester, gateway);
      final asked = gateway.sent('GET', '/api/nodes').map((r) => r.query);
      expect(asked, isNotEmpty);
      expect(asked, everyElement(isEmpty));
    });

    testWidgets('a chat node and a work node on one machine are one row', (
      tester,
    ) async {
      await _open(
        tester,
        _gateway([
          _node('pirc-chat', 'chat', _machine),
          _node('Laptop', 'node', _machine),
          _node('CI-runner', 'node', _other),
        ]),
      );
      expect(find.text('pirc · Laptop'), findsOneWidget);
      expect(find.text('2 sessions running'), findsOneWidget);
      // The chat node is no row of its own, and the work node is not listed
      // twice.
      expect(find.text('pirc-chat'), findsNothing);
      expect(find.text('Laptop'), findsNothing);
      // The other work node is listed as before.
      expect(find.text('CI-runner'), findsOneWidget);
      expect(find.text('No work running'), findsOneWidget);
      expect(_silent, findsNothing);
      expect(find.text('Pots cannot reply right now'), findsNothing);
    });

    testWidgets(
      'a chat node on another machine than the work nodes is not listed; '
      'its status is silent while it is connected',
      (tester) async {
        await _open(
          tester,
          _gateway([
            _node('pirc-chat', 'chat', _machine),
            _node('CI-runner', 'node', _other),
          ]),
        );
        expect(find.text('pirc-chat'), findsNothing);
        expect(find.textContaining('pirc ·'), findsNothing);
        expect(find.text('CI-runner'), findsOneWidget);
        expect(_silent, findsNothing);
      },
    );

    testWidgets('only a chat node: no host, and the chat node is not one', (
      tester,
    ) async {
      await _open(tester, _gateway([_node('pirc-chat', 'chat', _machine)]));
      expect(find.text('pirc-chat'), findsNothing);
      expect(find.text('No host is connected.'), findsOneWidget);
      expect(_silent, findsNothing);
    });

    testWidgets('chat node offline: the row and the status say pots cannot '
        'reply', (tester) async {
      final nodes = [
        _node('pirc-chat', 'chat', _machine),
        _node('Laptop', 'node', _machine),
      ];
      final gateway = _gateway(nodes);
      final container = await _open(tester, gateway);
      expect(find.text('Pots cannot reply right now'), findsNothing);
      await _change(tester, container, gateway, [nodes[1]]);
      expect(find.text('pirc · Laptop'), findsOneWidget);
      // Said once: by the row, not again by the status at the top.
      expect(find.text('Pots cannot reply right now'), findsOneWidget);
      expect(_silent, findsNothing);
      expect(find.text('Gateway connected'), findsOneWidget);
      expect(find.text('2 sessions running'), findsNothing);
    });

    testWidgets('work node offline: the row says this machine\'s Work is '
        'offline', (tester) async {
      final nodes = [
        _node('pirc-chat', 'chat', _machine),
        _node('Laptop', 'node', _machine),
      ];
      final gateway = _gateway(nodes);
      final container = await _open(tester, gateway);
      await _change(tester, container, gateway, [nodes[0]]);
      expect(find.text('pirc · Laptop'), findsOneWidget);
      expect(find.text("This machine's Work is offline"), findsOneWidget);
      // The chat node is there, so pots can reply.
      expect(find.text('Pots cannot reply right now'), findsNothing);
      expect(_silent, findsNothing);
    });

    testWidgets('both offline: the row says offline', (tester) async {
      final nodes = [
        _node('pirc-chat', 'chat', _machine),
        _node('Laptop', 'node', _machine),
        _node('CI-runner', 'node', _other),
      ];
      final gateway = _gateway(nodes);
      final container = await _open(tester, gateway);
      await _change(tester, container, gateway, [nodes[2]]);
      expect(find.text('pirc · Laptop'), findsOneWidget);
      expect(find.text('Offline'), findsOneWidget);
      expect(find.text('CI-runner'), findsOneWidget);
      // The merged row names the chat node, so the top says nothing more.
      expect(find.text('Pots cannot reply right now'), findsNothing);
      expect(_silent, findsNothing);
    });

    testWidgets('the nodes come back: the row is whole again', (tester) async {
      final nodes = [
        _node('pirc-chat', 'chat', _machine),
        _node('Laptop', 'node', _machine),
      ];
      final gateway = _gateway(nodes);
      final container = await _open(tester, gateway);
      await _change(tester, container, gateway, const []);
      expect(find.text('Offline'), findsOneWidget);
      await _change(tester, container, gateway, nodes);
      expect(find.text('Offline'), findsNothing);
      expect(find.text('2 sessions running'), findsOneWidget);
      expect(_silent, findsNothing);
    });

    testWidgets('no machine, no merge: the work node is listed alone and the '
        'chat node is only a status', (tester) async {
      await _open(
        tester,
        _gateway([
          _node('pirc-chat', 'chat'),
          _node('Laptop', 'node'),
          _node('Mac', 'node', _machine),
        ]),
      );
      expect(find.text('Laptop'), findsOneWidget);
      expect(find.text('Mac'), findsOneWidget);
      expect(find.textContaining('pirc ·'), findsNothing);
      expect(find.text('pirc-chat'), findsNothing);
      // The chat node is connected, so the status says nothing.
      expect(_silent, findsNothing);
    });

    testWidgets('no chat node in the listing: the status says pots cannot '
        'reply and the work nodes are listed', (tester) async {
      await _open(tester, _gateway([_node('Laptop', 'node', _machine)]));
      expect(find.text('Laptop'), findsOneWidget);
      expect(_silent, findsOneWidget);
      expect(find.text('Pots cannot reply right now'), findsOneWidget);
    });

    testWidgets('chat node gone, no merged row names it: the top line shows', (
      tester,
    ) async {
      final nodes = [
        _node('pirc-chat', 'chat', _machine),
        _node('CI-runner', 'node', _other),
      ];
      final gateway = _gateway(nodes);
      final container = await _open(tester, gateway);
      expect(_silent, findsNothing);
      await _change(tester, container, gateway, [nodes[1]]);
      expect(find.text('CI-runner'), findsOneWidget);
      expect(find.textContaining('pirc ·'), findsNothing);
      expect(_silent, findsOneWidget);
      expect(find.text('Pots cannot reply right now'), findsOneWidget);
    });

    testWidgets('several work nodes on the machine: one is merged, the rest '
        'are listed', (tester) async {
      await _open(
        tester,
        _gateway([
          _node('pirc-chat', 'chat', _machine),
          _node('zed', 'node', _machine),
          _node('alpha', 'node', _machine),
          _node('mid', 'node', _machine),
        ]),
      );
      expect(find.text('pirc · alpha'), findsOneWidget);
      expect(find.text('alpha'), findsNothing);
      expect(find.text('mid'), findsOneWidget);
      expect(find.text('zed'), findsOneWidget);
      expect(find.textContaining('pirc ·'), findsOneWidget);
    });

    testWidgets('a host whose identity a second machine tried says so', (
      tester,
    ) async {
      const said =
          'A second machine with this identity was refused. Stop the one you '
          'no longer use.';
      final gateway = _gateway([
        {..._node('Laptop', 'node', _machine), 'duplicateRefused': true},
      ]);
      final container = await _open(tester, gateway);
      expect(find.text(said), findsOneWidget);
      await _change(tester, container, gateway, [
        _node('Laptop', 'node', _machine),
      ]);
      expect(find.text(said), findsNothing);
      // The chat node is no row: the section says it on its own.
      await _change(tester, container, gateway, [
        {..._node('pirc-chat', 'chat', _other), 'duplicateRefused': true},
      ]);
      expect(find.text(said), findsOneWidget);
    });

    testWidgets('the Chinese catalog says the same in words', (tester) async {
      tester.platformDispatcher.localesTestValue = const [Locale('zh', 'TW')];
      tester.platformDispatcher.localeTestValue = const Locale('zh', 'TW');
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      final nodes = [
        _node('pirc-chat', 'chat', _machine),
        _node('Laptop', 'node', _machine),
      ];
      final gateway = _gateway(nodes);
      final container = await pumpApp(tester, gateway: gateway, width: 375);
      await tester.tap(find.byTooltip('開啟選單'));
      await tester.pumpAndSettle();
      expect(find.text('pirc · Laptop'), findsOneWidget);
      await _change(tester, container, gateway, [nodes[1]]);
      expect(find.text('pots 暫時無法回覆'), findsOneWidget);
      await _change(tester, container, gateway, [nodes[0]]);
      expect(find.text('這台機器的工作已離線'), findsOneWidget);
      await _change(tester, container, gateway, const []);
      expect(find.text('離線'), findsOneWidget);
    });
  });

  group('Hosts of a Gateway that lists offline nodes (P77)', () {
    // The nodes the Gateway knows are in its listing from the first read,
    // also when the app has just started: it has seen nothing before.
    testWidgets('the app asks such a Gateway for the offline nodes', (
      tester,
    ) async {
      final gateway = _gateway([_node('Laptop', 'node')], lists: true);
      await _open(tester, gateway);
      final asked = gateway.sent('GET', '/api/nodes').map((r) => r.query);
      expect(asked, isNotEmpty);
      expect(asked, everyElement({'includeOffline': '1'}));
    });

    testWidgets('an offline work node after a restart is an offline row of '
        'its own', (tester) async {
      await _open(
        tester,
        _gateway([
          _node('pirc-chat', 'chat', _machine),
          _node('CI-runner', 'node', _other),
          _offline('Laptop', 'node', _other),
        ], lists: true),
      );
      expect(find.text('CI-runner'), findsOneWidget);
      expect(find.text('Laptop'), findsOneWidget);
      expect(find.text('Offline'), findsOneWidget);
      expect(_silent, findsNothing);
    });

    testWidgets('an offline work node on the chat node\'s machine after a '
        'restart: the merged row says the Work is offline', (tester) async {
      await _open(
        tester,
        _gateway([
          _node('pirc-chat', 'chat', _machine),
          _offline('Laptop', 'node', _machine),
        ], lists: true),
      );
      expect(find.text('pirc · Laptop'), findsOneWidget);
      expect(find.text("This machine's Work is offline"), findsOneWidget);
      expect(find.text('Pots cannot reply right now'), findsNothing);
      expect(_silent, findsNothing);
    });

    testWidgets('an offline chat node after a restart: the work node on its '
        'machine says pots cannot reply', (tester) async {
      await _open(
        tester,
        _gateway([
          _offline('pirc-chat', 'chat', _machine),
          _node('Laptop', 'node', _machine),
        ], lists: true),
      );
      expect(find.text('pirc · Laptop'), findsOneWidget);
      // Said once, by the merged row.
      expect(find.text('Pots cannot reply right now'), findsOneWidget);
      expect(_silent, findsNothing);
      // The chat node is not a row of its own, online or not.
      expect(find.text('pirc-chat'), findsNothing);
    });

    testWidgets('an offline chat node alone: the status says pots cannot '
        'reply and no host is listed', (tester) async {
      await _open(
        tester,
        _gateway([_offline('pirc-chat', 'chat', _machine)], lists: true),
      );
      expect(find.text('pirc-chat'), findsNothing);
      expect(find.text('No host is connected.'), findsOneWidget);
      expect(_silent, findsOneWidget);
    });

    testWidgets('both offline after a restart: the row says offline', (
      tester,
    ) async {
      await _open(
        tester,
        _gateway([
          _offline('pirc-chat', 'chat', _machine),
          _offline('Laptop', 'node', _machine),
        ], lists: true),
      );
      expect(find.text('pirc · Laptop'), findsOneWidget);
      expect(find.text('Offline'), findsOneWidget);
      expect(find.text('Pots cannot reply right now'), findsNothing);
      expect(_silent, findsNothing);
    });

    testWidgets('a node that goes offline and comes back follows the '
        'listing', (tester) async {
      final chat = _node('pirc-chat', 'chat', _machine);
      final work = _node('Laptop', 'node', _machine);
      final gateway = _gateway([chat, work], lists: true);
      final container = await _open(tester, gateway);
      expect(find.text('2 sessions running'), findsOneWidget);
      await _change(tester, container, gateway, [
        chat,
        _offline('Laptop', 'node', _machine),
      ]);
      expect(find.text("This machine's Work is offline"), findsOneWidget);
      await _change(tester, container, gateway, [chat, work]);
      expect(find.text("This machine's Work is offline"), findsNothing);
      expect(find.text('2 sessions running'), findsOneWidget);
    });

    testWidgets('the project of an offline host is not offered as a place to '
        'work', (tester) async {
      final gateway = _gateway([
        _node('Laptop', 'node', _machine),
        _offline('Desk', 'node', _other),
      ], lists: true);
      gateway.json['GET /api/workspaces'] = (_) => {
        'workspaces': [
          for (final host in ['Laptop', 'Desk'])
            {
              'id': '$host:w',
              'hostId': host,
              'displayName': 'w',
              'mode': 'directory',
            },
        ],
      };
      final container = await _open(tester, gateway);
      final keep = container.listen(workspaceChoicesProvider, (_, _) {});
      addTearDown(keep.close);
      await tester.pumpAndSettle();
      final choices = container.read(workspaceChoicesProvider).requireValue;
      expect(choices['Laptop']!.single.pickable, isTrue);
      expect(choices['Desk']!.single.offline, isTrue);
      expect(choices['Desk']!.single.pickable, isFalse);
    });

    testWidgets('a node the Gateway no longer lists is not remembered by the '
        'app', (tester) async {
      final nodes = [
        _node('pirc-chat', 'chat', _machine),
        _node('Laptop', 'node', _machine),
      ];
      final gateway = _gateway(nodes, lists: true);
      final container = await _open(tester, gateway);
      expect(find.text('pirc · Laptop'), findsOneWidget);
      // The Gateway restarted and forgot them.
      await _change(tester, container, gateway, const []);
      expect(find.textContaining('pirc ·'), findsNothing);
      expect(find.text('Laptop'), findsNothing);
      expect(find.text('No host is connected.'), findsOneWidget);
    });
  });

  group('hostsView', () {
    NodeInfo node(
      String id,
      String? role, [
      String? machine,
      bool online = true,
    ]) => NodeInfo(id: id, role: role, machine: machine, online: online);

    test('says nothing before the nodes are read', () {
      final view = hostsView(null, const SeenNodes());
      expect(view.loaded, isFalse);
      expect(view.potsCannotReply, isFalse);
      expect(view.rows, isEmpty);
    });

    test('merges the first work node by id among several, online first', () {
      final listing = [
        node('chat', 'chat', _machine),
        node('b', 'node', _machine),
        node('a', 'node', _machine),
      ];
      var seen = SeenNodes.of(listing);
      var view = hostsView(listing, seen);
      expect([for (final row in view.rows) row.nodeId], ['a', 'b']);
      expect(view.rows.first.merged, isTrue);
      expect(view.rows.last.merged, isFalse);
      // "a" goes offline: "b" is online on the machine, so it is merged
      // instead of the row saying that Work is offline.
      view = hostsView([listing[0], listing[1]], seen);
      expect(view.rows.single.nodeId, 'b');
      expect(view.rows.single.workOnline, isTrue);
      // Both go offline: the first by id names the row.
      seen = SeenNodes.of(listing);
      view = hostsView([listing[0]], seen);
      expect(view.rows.single.nodeId, 'a');
      expect(view.rows.single.workOnline, isFalse);
    });

    test('a node seen on another machine is not merged', () {
      final seen = SeenNodes.of([
        node('chat', 'chat', _machine),
        node('a', 'node', _other),
      ]);
      final view = hostsView([node('chat', 'chat', _machine)], seen);
      expect(view.rows, isEmpty);
      expect(view.chatOnline, isTrue);
    });

    test('listed offline nodes are rows without the app having seen them', () {
      final listing = [
        node('chat', 'chat', _machine, false),
        node('b', 'node', _machine, false),
        node('a', 'node', _machine),
        node('c', 'node', _other, false),
      ];
      final view = hostsView(listing, const SeenNodes());
      expect(view.chatOnline, isFalse);
      // The online work node on the machine is merged before an offline one.
      expect([for (final row in view.rows) row.nodeId], ['a', 'b', 'c']);
      expect(view.rows.first.merged, isTrue);
      expect(view.rows.first.workOnline, isTrue);
      expect(view.rows.first.chatOnline, isFalse);
      expect(
        [for (final row in view.rows) row.workOnline],
        [true, false, false],
      );
      expect(view.potsCannotReply, isFalse);
    });

    test('an offline chat node alone is a status, not a row', () {
      final view = hostsView([
        node('chat', 'chat', _machine, false),
      ], const SeenNodes());
      expect(view.rows, isEmpty);
      expect(view.chatOnline, isFalse);
      expect(view.potsCannotReply, isTrue);
    });

    test('a node without a role is a plain host and is never merged', () {
      final listing = [node('chat', 'chat', _machine), node('old', null)];
      final view = hostsView(listing, SeenNodes.of(listing));
      expect(view.rows.single.nodeId, 'old');
      expect(view.rows.single.merged, isFalse);
    });
  });
}
