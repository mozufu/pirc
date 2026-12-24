/// `GET /api/updates` documents for the update tests and goldens
/// (plans/updates.md step 2).
library;

import 'package:crypto/crypto.dart' show sha256;
import 'package:pirc_app/src/settings/settings_widgets.dart' show appVersion;

/// The moment the update tests run at.
final updatesNow = DateTime.utc(2026, 12, 20, 12);

int _ms(DateTime time) => time.millisecondsSinceEpoch;

Map<String, Object?> advisoryJson(
  String id, {
  List<String> components = const ['gateway'],
  String severity = 'high',
  String action = 'update',
  String? fixedIn = '0.12.2',
  Map<String, String>? range,
  String? kind = 'security',
}) => {
  'id': id,
  'kind': ?kind,
  'severity': severity,
  'components': components,
  'affected': [
    range ?? {'from': '0.10.0', 'before': '0.12.2'},
  ],
  'fixedIn': ?fixedIn,
  'publishedAt': '2026-12-19T07:40:00Z',
  'title': {'en': 'The agent sandbox can be left', 'zh-TW': '代理沙箱可能被跳出'},
  'summary': {
    'en': 'A pot run could reach files outside its workspace.',
    'zh-TW': '一次 pot 執行可能讀到工作區以外的檔案。',
  },
  'action': action,
  'state': 'active',
};

/// A report from a Gateway on the app's version that offers
/// 0.12.2.
Map<String, Object?> updatesJson({
  List<Map<String, Object?>> advisories = const [],
  List<Map<String, Object?>>? nodes,
  String? result = 'ok',
  String freshness = 'current',
  DateTime? lastGoodAt,
  bool offers = true,
  bool ready = false,
  int? waitHours = 24,
  String installKind = 'nix',
  bool webService = false,
  String gatewayVersion = appVersion,
  bool checkForUpdates = true,
  String latestStatus = 'supported',
  List<Map<String, Object?>> releases = const [],
}) {
  final good = lastGoodAt ?? updatesNow.subtract(const Duration(hours: 2));
  return {
    'gateway': {
      'version': gatewayVersion,
      'apiVersion': 2,
      'nodeProtocol': 22,
      'schema': 1135,
      'platform': 'linux-x86_64',
      'installKind': installKind,
      if (webService) 'webService': true,
    },
    'nodes':
        nodes ??
        [
          {
            'id': 'chat',
            'role': 'chat',
            'version': appVersion,
            'platform': 'linux-x86_64',
            'schema': 2102,
            'installKind': installKind,
          },
          {
            'id': 'old',
            'role': 'node',
            'version': null,
            'platform': null,
            'schema': null,
            'installKind': null,
          },
        ],
    'settings': {
      'checkForUpdates': checkForUpdates,
      'alsoOfferPrereleases': false,
      'revision': 4,
    },
    'check': {
      'lastAttemptAt': _ms(good),
      'lastGoodAt': freshness == 'no_data' ? null : _ms(good),
      'result': result,
      'nextCheckAt': _ms(good.add(const Duration(hours: 12))),
      'freshness': freshness,
      'installAllowed': freshness == 'current',
    },
    'index': {
      'format': 1,
      'updatedAt': '2026-12-20T08:00:00Z',
      'releases': [
        {
          'version': appVersion,
          'tag': 'v$appVersion',
          'publishedAt': '2026-11-01T07:40:00Z',
          'status': 'supported',
          'prerelease': appVersion.contains('-'),
          'summary': {'en': 'The first release.', 'zh-TW': '第一個發行版。'},
        },
        {
          'version': '0.12.2',
          'tag': 'v0.12.2',
          'publishedAt': '2026-12-19T07:40:00Z',
          'status': latestStatus,
          'prerelease': false,
          'summary': {'en': 'Fixes the agent sandbox.', 'zh-TW': '修正代理沙箱。'},
        },
      ],
      'advisories': advisories,
    },
    'needsNewerVersion': false,
    'releases': releases,
    'offers': [
      if (offers)
        {
          'version': '0.12.2',
          'tag': 'v0.12.2',
          'deprecated': false,
          'prerelease': false,
          'publishedAt': '2026-12-19T07:40:00Z',
          'waitHours': ?waitHours,
          'readyAt': '2026-12-20T07:40:00Z',
          'ready': ready,
        },
    ],
    'refused': <Object?>[],
  };
}

/// The release file of 0.12.2 as the Gateway relays it, speaking
/// [apiVersion].
Map<String, Object?> releaseFileJson({
  int apiVersion = 2,

  /// Replaces the release's asset list.
  List<Map<String, Object?>>? assets,
}) => {
  'tag': 'v0.12.2',
  'file': {
    'format': 1,
    'version': '0.12.2',
    'tag': 'v0.12.2',
    'commit': '0123456789abcdef0123456789abcdef01234567',
    'url': 'https://github.com/mozufu/pirc/releases/tag/v0.12.2',
    'apiVersion': apiVersion,
    'nodeProtocol': 22,
    'schema': {
      'gateway': {
        'target': 1135,
        'from': [1135],
      },
      'node': {
        'target': 2104,
        'from': [2104],
      },
    },
    'rewrites': <Object?>[],
    'chromiumMinimum': '131.0.6778.0',
    'assets':
        assets ??
        [
          {
            'name': 'pirc-v0.12.2-linux-x86_64.tar.gz',
            'platform': 'linux-x86_64',
            'sha256':
                '00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff',
            'size': 12345678,
          },
        ],
    'images': <Object?>[],
  },
  'github': {
    'immutable': true,
    'prerelease': false,
    'publishedAt': '2026-12-19T07:40:00Z',
  },
};

/// Nodes that all run the app's version.
const sameVersionNodes = [
  {
    'id': 'chat',
    'role': 'chat',
    'version': appVersion,
    'platform': 'linux-x86_64',
    'schema': 2104,
    'installKind': 'nix',
  },
];

/// The APK asset of a release file: [name] of [bytes] (a stand-in for the
/// real file), with its true size and SHA-256.
Map<String, Object?> apkAssetJson(
  List<int> bytes, {
  String name = 'pirc-0.12.2-beta.apk',
  String platform = 'android',
}) => {
  'name': name,
  'platform': platform,
  'sha256': sha256.convert(bytes).toString(),
  'size': bytes.length,
};
