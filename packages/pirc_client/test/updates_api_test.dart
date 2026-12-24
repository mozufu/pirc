import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

Map<String, Object?> _advisory(
  String id, {
  List<String> components = const ['gateway'],
  String severity = 'medium',
  String action = 'update',
  String state = 'active',
  Map<String, String> range = const {'from': '0.11.0', 'before': '0.12.2'},
}) => {
  'id': id,
  'kind': 'bug',
  'severity': severity,
  'components': components,
  'affected': [range],
  'fixedIn': '0.12.2',
  'publishedAt': '2026-12-20T07:40:00Z',
  'title': {'en': 'Title $id', 'zh-TW': '標題 $id'},
  'summary': {'en': 'Summary $id'},
  'action': action,
  'state': state,
};

Map<String, Object?> _report({
  List<Map<String, Object?>> advisories = const [],
  List<Map<String, Object?>> nodes = const [],
  Object? index = const {},
}) => {
  'gateway': {
    'version': '0.12.0',
    'apiVersion': 2,
    'nodeProtocol': 22,
    'schema': 1135,
    'platform': 'linux-x86_64',
    'installKind': 'nix',
  },
  'nodes': nodes,
  'settings': {
    'checkForUpdates': true,
    'alsoOfferPrereleases': false,
    'revision': 3,
  },
  'check': {
    'lastAttemptAt': 1766216400000,
    'lastGoodAt': 1766216400000,
    'result': 'ok',
    'nextCheckAt': 1766259600000,
    'freshness': 'current',
    'installAllowed': true,
  },
  'index': index == const {}
      ? {
          'format': 1,
          'updatedAt': '2026-12-20T08:00:00Z',
          'releases': [
            {
              'version': '0.12.2',
              'tag': 'v0.12.2',
              'publishedAt': '2026-12-20T07:40:00Z',
              'status': 'supported',
              'prerelease': false,
              'summary': {'en': 'Fixes', 'zh-TW': '修正'},
            },
          ],
          'advisories': advisories,
        }
      : index,
  'needsNewerVersion': false,
  'releases': [
    {
      'tag': 'v0.12.2',
      'file': {'format': 99},
      'github': {
        'immutable': true,
        'prerelease': false,
        'publishedAt': '2026-12-20T07:40:00Z',
      },
    },
  ],
  'offers': [
    {
      'version': '0.12.1',
      'tag': 'v0.12.1',
      'deprecated': true,
      'prerelease': false,
      'publishedAt': '2026-12-10T07:40:00Z',
      'waitHours': 48,
      'readyAt': '2026-12-12T07:40:00Z',
      'ready': true,
    },
    {
      'version': '0.12.2',
      'tag': 'v0.12.2',
      'deprecated': false,
      'prerelease': false,
      'publishedAt': '2026-12-20T07:40:00Z',
      'waitHours': 24,
      'readyAt': '2026-12-21T07:40:00Z',
      'ready': false,
    },
    {'version': 'nope', 'tag': 'v1'},
  ],
  'refused': [],
};

void main() {
  final app = ReleaseVersion.parse('0.12.0');

  test('the report reads every part', () {
    final report = UpdatesReport.fromJson(_report());
    expect(report.gateway.host.version, ReleaseVersion.parse('0.12.0'));
    expect(report.gateway.host.installKind, 'nix');
    expect(report.gateway.apiVersion, 2);
    expect(report.settings.revision, 3);
    expect(report.check.result, 'ok');
    expect(report.check.failed, isFalse);
    expect(report.check.freshness, UpdateFreshness.current);
    expect(
      report.check.lastGoodAt,
      DateTime.fromMillisecondsSinceEpoch(1766216400000, isUtc: true),
    );
    expect(report.index!.index.releases.single.tag, 'v0.12.2');
    // Newest first; an offer that does not read is left out.
    expect(
      [for (final offer in report.offers) offer.tag],
      ['v0.12.2', 'v0.12.1'],
    );
    expect(
      report.offers.first.url,
      'https://github.com/mozufu/pirc/releases/tag/v0.12.2',
    );
    // A release file of an unknown format is not kept, and nothing throws.
    expect(report.releaseFiles, isEmpty);
    expect(report.releaseGithub, isEmpty);
  });

  test('a document from another Gateway version reads as no data', () {
    for (final json in <Object?>[
      null,
      'text',
      <String, Object?>{},
      {'gateway': 'x', 'nodes': 'x', 'check': 7, 'offers': 'x', 'index': 'x'},
      _report(index: {'format': 2}),
    ]) {
      final report = UpdatesReport.fromJson(json);
      expect(report.index, isNull);
      expect(
        report.offers,
        json is Map && json['offers'] is List ? isNotEmpty : isEmpty,
      );
      expect(
        report.matches(app: ReleaseComponent.appWeb, appVersion: app),
        isEmpty,
      );
    }
  });

  test('advisories match this app, the Gateway and each node', () {
    final report = UpdatesReport.fromJson(
      _report(
        advisories: [
          _advisory('A', components: ['app-web'], severity: 'high'),
          _advisory('G', action: 'update_now'),
          _advisory('N', components: ['node', 'chat']),
          _advisory('R', state: 'retracted'),
          _advisory('O', components: ['app-android']),
          _advisory('X', range: {'before': '0.11.0'}),
        ],
        nodes: [
          {'id': 'chat', 'role': 'chat', 'version': '0.12.0'},
          {'id': 'work', 'role': 'node', 'version': '0.11.5'},
          {'id': 'old', 'role': 'node', 'version': null},
        ],
      ),
    );
    final matches = report.matches(
      app: ReleaseComponent.appWeb,
      appVersion: app,
    );
    expect([for (final match in matches) match.advisory.id], ['A', 'G', 'N']);
    expect(matches[0].subjects, [const Subject.app()]);
    expect(matches[1].subjects, [const Subject.gateway()]);
    expect(matches[2].subjects, [
      const Subject.node('chat'),
      const Subject.node('work'),
    ]);
    expect([for (final match in matches) match.urgent], [true, true, false]);
    // A node that reported nothing is "version unknown".
    expect(report.nodes.last.host.version, isNull);
  });

  test('advisories for the Web app an install serves apply to it', () {
    final json = _report(
      advisories: [
        _advisory('A', components: ['app-web']),
      ],
    );
    List<List<Subject>> matched(ReleaseComponent client) => [
      for (final match in UpdatesReport.fromJson(
        json,
      ).matches(app: client, appVersion: app))
        match.subjects,
    ];
    // Without the Web service only the Web app itself is concerned.
    expect(matched(ReleaseComponent.appAndroid), isEmpty);
    (json['gateway']! as Map)['webService'] = true;
    expect(matched(ReleaseComponent.appAndroid), [
      [const Subject.webApp()],
    ]);
    // Named once when this app is that Web app.
    expect(matched(ReleaseComponent.appWeb), [
      [const Subject.app()],
    ]);
  });

  test('a node\'s host Chromium is read, and a bad report is no report', () {
    final report = UpdatesReport.fromJson(
      _report(
        nodes: [
          {
            'id': 'ok',
            'role': 'node',
            'chromium': {
              'minimum': '131.0.6778.0',
              'version': '131.0.6778.85',
              'status': 'ok',
            },
          },
          {
            'id': 'old',
            'role': 'node',
            'chromium': {
              'minimum': '131.0.6778.0',
              'version': '120.0.6099.109',
              'status': 'too_old',
            },
          },
          {
            'id': 'unread',
            'role': 'node',
            'chromium': {'minimum': '131.0.6778.0', 'status': 'unknown'},
          },
          {
            'id': 'none',
            'role': 'node',
            'chromium': {'minimum': '131.0.6778.0', 'status': 'unavailable'},
          },
          {'id': 'silent', 'role': 'node', 'chromium': null},
          {
            'id': 'future',
            'role': 'node',
            'chromium': {'status': 'sandboxed'},
          },
          {'id': 'odd', 'role': 'node', 'chromium': 'x'},
        ],
      ),
    );
    final byId = {for (final node in report.nodes) node.id: node.chromium};
    expect(byId['ok']!.status, ChromiumStatus.ok);
    expect(byId['ok']!.version, '131.0.6778.85');
    expect(byId['ok']!.minimum, '131.0.6778.0');
    expect(byId['ok']!.blocked, isFalse);
    expect(byId['old']!.status, ChromiumStatus.tooOld);
    expect(byId['old']!.version, '120.0.6099.109');
    expect(byId['old']!.blocked, isTrue);
    expect(byId['unread']!.status, ChromiumStatus.unknown);
    expect(byId['unread']!.version, isNull);
    expect(byId['unread']!.blocked, isTrue);
    expect(byId['none']!.status, ChromiumStatus.unavailable);
    expect(byId['none']!.blocked, isFalse);
    for (final id in ['silent', 'future', 'odd']) {
      expect(byId[id], isNull, reason: id);
    }
  });

  test('an index this app cannot read needs a newer app', () {
    final report = UpdatesReport.fromJson(
      _report(index: {'format': 2, 'updatedAt': '2026-12-20T08:00:00Z'}),
    );
    expect(report.index, isNull);
    expect(report.needsNewerVersion, isTrue);
  });

  test('a node of an unknown role matches nothing', () {
    final report = UpdatesReport.fromJson(
      _report(
        advisories: [
          _advisory('N', components: ['node', 'chat']),
        ],
        nodes: [
          {'id': 'x', 'role': 'robot', 'version': '0.12.0'},
        ],
      ),
    );
    expect(report.nodes.single.component, isNull);
    expect(
      report.matches(app: ReleaseComponent.appWeb, appVersion: app),
      isEmpty,
    );
  });

  test('a check time no date can hold counts as none', () {
    final json = _report();
    (json['check']! as Map)['lastGoodAt'] = 9e18.toInt();
    expect(UpdatesReport.fromJson(json).check.lastGoodAt, isNull);
  });

  test('the settings and Check now are sent', () async {
    final sent = <ApiRequest>[];
    final api = UpdatesApi(
      ApiClient(
        FakeTransport(
          onSend: (request) async {
            sent.add(request);
            return request.method == 'PATCH'
                ? reply(200, {
                    'settings': {
                      'checkForUpdates': false,
                      'alsoOfferPrereleases': false,
                      'revision': 4,
                    },
                  })
                : reply(200, _report());
          },
        ),
      ),
    );
    final settings = await api.updateSettings(
      revision: 3,
      checkForUpdates: false,
    );
    expect(settings.checkForUpdates, isFalse);
    expect(settings.revision, 4);
    expect(sent.single.path, '/api/updates/settings');
    expect(sent.single.json, {'revision': 3, 'checkForUpdates': false});
    final report = await api.checkNow();
    expect(sent.last.method, 'POST');
    expect(sent.last.path, '/api/updates/check');
    expect(report.offers, hasLength(2));
  });
}
