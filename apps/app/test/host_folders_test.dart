import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/work/project_screen.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';
import 'support/host_folders.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

const _folders = '/api/nodes/laptop/folders';

FakeGateway _gateway({
  bool hostFolders = true,
  List<Map<String, Object?>>? nodes,
}) {
  final g = FakeGateway(
    capabilities: capabilitiesJson(hostFolders: hostFolders),
  );
  g.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
  g.json['GET /api/nodes'] = (_) => {
    'nodes':
        nodes ??
        [
          {
            'id': 'chat',
            'role': 'chat',
            'modes': ['chat'],
            'workspaces': <Object?>[],
          },
          {
            'id': 'laptop',
            'role': 'node',
            'modes': ['directory'],
            'workspaces': <Object?>[],
          },
        ],
  };
  g.json['POST /api/workspaces'] = (_) => reply(201, {
    'workspace': {
      'id': 'laptop:app',
      'hostId': 'h',
      'displayName': 'app',
      'mode': 'directory',
    },
  });
  return g;
}

Future<void> _form(
  WidgetTester tester,
  FakeGateway gateway, {
  double width = 375,
}) async {
  await pumpApp(tester, gateway: gateway, location: '/work', width: width);
  await tester.tap(find.byTooltip('New project'));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

String _path(WidgetTester tester) =>
    tester.widget<Text>(_key('host-folder-path')).data!;

void main() {
  appTest('a new project gets a folder that pirc makes, without a question '
      'about the host', (tester) async {
    final g = _gateway();
    FakeHostFolders(g);
    await _form(tester, g);
    // The chat node takes no projects, so one host is left.
    expect(find.byKey(const Key('project-host')), findsNothing);
    expect(find.text('On laptop'), findsOneWidget);
    expect(find.byKey(const Key('project-path')), findsNothing);
    await tester.enterText(find.byKey(const Key('project-name')), 'My app');
    await tester.pump();
    await tester.tap(find.byKey(const Key('project-create')));
    await tester.pumpAndSettle();
    expect(g.sent('POST', '/api/workspaces').single.json, {
      'nodeId': 'laptop',
      'displayName': 'My app',
      'createFolder': true,
    });
    expect(find.byType(ProjectScreen), findsOneWidget);
  });

  for (final width in [375.0, 1300.0]) {
    appTest('a folder is chosen instead of typed at $width', (tester) async {
      final g = _gateway();
      FakeHostFolders(g);
      await _form(tester, g, width: width);
      await tester.enterText(find.byKey(const Key('project-name')), 'app');
      await _tap(tester, _key('project-folder-own'));
      // No folder is named yet.
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('project-create')))
            .onPressed,
        isNull,
      );
      await _tap(tester, _key('host-folder-browse'));
      expect(_path(tester), '~');
      // The home folder itself is no project.
      expect(
        tester.widget<FilledButton>(_key('host-folder-choose')).onPressed,
        isNull,
      );
      expect(find.textContaining('This folder itself cannot'), findsOneWidget);
      await _tap(tester, _key('host-folder-code'));
      expect(_path(tester), '~/code');
      expect(_key('host-folder-website'), findsOneWidget);
      expect(_key('host-folder-Documents'), findsNothing);
      await _tap(tester, _key('host-folder-up'));
      expect(_path(tester), '~');
      await _tap(tester, _key('host-folder-code'));
      await _tap(tester, _key('host-folder-app'));
      expect(find.text('No folders in here.'), findsOneWidget);
      await _tap(tester, _key('host-folder-choose'));
      expect(_key('host-folder-chooser'), findsNothing);
      expect(find.text('~/code/app'), findsOneWidget);
      await tester.tap(find.byKey(const Key('project-create')));
      await tester.pumpAndSettle();
      expect(g.sent('POST', '/api/workspaces').single.json, {
        'nodeId': 'laptop',
        'displayName': 'app',
        'path': '~/code/app',
      });
    });
  }

  appTest('a typed path opens there, and the home folder when it is none', (
    tester,
  ) async {
    final g = _gateway();
    FakeHostFolders(g);
    await _form(tester, g);
    await _tap(tester, _key('project-folder-own'));
    final field = find.byKey(const Key('project-path'));
    await tester.enterText(field, '~/code');
    await _tap(tester, _key('host-folder-browse'));
    expect(_path(tester), '~/code');
    await _tap(tester, _key('host-folder-cancel'));
    expect(find.text('~/code'), findsOneWidget);
    await tester.enterText(field, '~/nowhere');
    await _tap(tester, _key('host-folder-browse'));
    expect(_path(tester), '~');
    expect(_key('host-folder-error'), findsNothing);
  });

  appTest('search, hidden folders and a new folder', (tester) async {
    final g = _gateway();
    FakeHostFolders(g).tree['']!.insert(0, '.config');
    await _form(tester, g);
    await _tap(tester, _key('project-folder-own'));
    await _tap(tester, _key('host-folder-browse'));
    expect(_key('host-folder-.config'), findsNothing);
    await _tap(tester, _key('host-folder-hidden'));
    expect(_key('host-folder-.config'), findsOneWidget);

    await tester.enterText(_key('host-folder-search'), 'NOT');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(_key('host-folder-notes'), findsOneWidget);
    expect(_key('host-folder-code'), findsNothing);
    await tester.enterText(_key('host-folder-search'), 'zzz');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('No folder matches.'), findsOneWidget);
    await tester.enterText(_key('host-folder-search'), '');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    await _tap(tester, _key('host-folder-new'));
    await tester.enterText(_key('host-folder-name'), 'code');
    await tester.pump();
    await _tap(tester, _key('host-folder-create'));
    expect(
      find.text('There is already a file or folder with this name'),
      findsOneWidget,
    );
    await tester.enterText(_key('host-folder-name'), '我的 app');
    await tester.pump();
    await _tap(tester, _key('host-folder-create'));
    expect(g.sent('POST', _folders).last.json, {
      'parent': FakeHostFolders.home,
      'name': '我的 app',
    });
    // It is open, ready to be chosen.
    expect(_path(tester), '~/我的 app');
    expect(_key('host-folder-error'), findsNothing);
    await _tap(tester, _key('host-folder-choose'));
    expect(find.text('~/我的 app'), findsOneWidget);
  });

  appTest('a long folder comes in pages as it is scrolled', (tester) async {
    final g = _gateway();
    final names = [for (var i = 100; i < 200; i++) 'f$i'];
    FakeHostFolders(g, tree: {'': names}, page: 40);
    await _form(tester, g);
    await _tap(tester, _key('project-folder-own'));
    await _tap(tester, _key('host-folder-browse'));
    int pages() => g
        .sent('GET', _folders)
        .where((request) => request.query.containsKey('after'))
        .length;
    expect(pages(), 0);
    await tester.scrollUntilVisible(
      _key('host-folder-f199'),
      400,
      scrollable: find
          .descendant(
            of: _key('pirc-form-scroll').last,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(pages(), 2);
  });

  appTest('a host that fails to answer can be asked again', (tester) async {
    final g = _gateway();
    final folders = FakeHostFolders(g);
    await _form(tester, g);
    await _tap(tester, _key('project-folder-own'));
    await _tap(tester, _key('host-folder-browse'));
    final answer = g.json['GET $_folders']!;
    g.json['GET $_folders'] = (_) =>
        apiError(504, 'node_timeout', 'The node did not answer in time');
    await _tap(tester, _key('host-folder-code'));
    expect(find.text('The node did not answer in time'), findsOneWidget);
    expect(_path(tester), '~');
    g.json['GET $_folders'] = answer;
    await _tap(tester, find.text('Try again'));
    expect(_path(tester), '~/code');
    expect(folders.tree, isNotEmpty);
  });

  appTest('an older host or Gateway asks for the path', (tester) async {
    for (final gateway in [_gateway(hostFolders: false), _gateway()]) {
      gateway.json['GET $_folders'] = (_) => apiError(
        409,
        'folders_unsupported',
        'This node is too old to show its folders',
      );
      await _form(tester, gateway);
      expect(_key('project-folder-made'), findsNothing);
      expect(_key('host-folder-browse'), findsNothing);
      await tester.enterText(find.byKey(const Key('project-name')), 'app');
      await tester.enterText(
        find.byKey(const Key('project-path')),
        '~/code/app',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('project-create')));
      await tester.pumpAndSettle();
      expect(
        (gateway.sent('POST', '/api/workspaces').single.json! as Map)['path'],
        '~/code/app',
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  appTest('with the chat node only, the form says how to add a host', (
    tester,
  ) async {
    final g = _gateway(
      nodes: [
        {'id': 'chat', 'role': 'chat', 'workspaces': <Object?>[]},
      ],
    );
    await _form(tester, g);
    expect(_key('project-no-host'), findsOneWidget);
    expect(find.textContaining('set up a pirc node'), findsOneWidget);
    expect(find.byKey(const Key('project-host')), findsNothing);
    await tester.enterText(find.byKey(const Key('project-name')), 'app');
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('project-create')))
          .onPressed,
      isNull,
    );
  });

  appTest('the chooser fits large text on a small phone', (tester) async {
    final g = _gateway();
    FakeHostFolders(
      g,
      tree: {
        '': ['a-folder-with-a-rather-long-name-that-has-to-wrap'],
      },
    );
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _form(tester, g);
    await _tap(tester, _key('project-folder-own'));
    await _tap(tester, _key('host-folder-browse'));
    await _tap(tester, _key('host-folder-new'));
    expect(tester.takeException(), isNull);
    expect(find.byType(PircFormDialog), findsNWidgets(2));
  });

  test('which nodes take projects', () {
    bool takes(Map<String, Object?> json) =>
        NodeInfo.fromJson({'id': 'n', ...json}).takesProjects;
    expect(takes({'role': 'node'}), isTrue);
    expect(takes({'role': 'chat'}), isFalse);
    expect(
      takes({
        'role': 'chat',
        'modes': ['chat'],
      }),
      isFalse,
    );
    expect(
      takes({
        'role': 'node',
        'modes': ['review'],
      }),
      isFalse,
    );
    expect(
      takes({
        'role': 'chat',
        'modes': ['chat', 'directory'],
      }),
      isTrue,
    );
  });
}
