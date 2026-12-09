// Runs the shared cases in `fixtures/release-info/cases.json`: the Rust crate
// `pirc-release-info` and the script tests read the same file, so the Gateway,
// the clients and the owner's validator cannot disagree on a case.
import 'dart:convert';
import 'dart:io';

import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

final _dir = Directory('../../fixtures/release-info');

Object? _load(String name) =>
    jsonDecode(File('${_dir.path}/$name').readAsStringSync());

final _cases = _load('cases.json') as Map<String, Object?>;

List<Map<String, Object?>> _list(Object? value) =>
    (value! as List).cast<Map<String, Object?>>();

List<String> _strings(Object? value) => (value! as List).cast<String>();

DateTime _time(Object? text) => parseReleaseTimestamp(text! as String);

ReleaseVersion _version(Object? text) => ReleaseVersion.parse(text! as String);

/// `set` and `remove` edits of a parse case: dotted paths, list segments are
/// numbers and the next free index appends, a null value removes the field.
void _setPath(Object? root, String path, Object? value) {
  final segments = path.split('.');
  final last = segments.removeLast();
  var node = root;
  for (final segment in segments) {
    node = node is List ? node[int.parse(segment)] : (node! as Map)[segment];
  }
  if (node is List) {
    final at = int.parse(last);
    if (at == node.length) {
      node.add(value);
    } else {
      node[at] = value;
    }
  } else if (value == null) {
    (node! as Map).remove(last);
  } else {
    (node! as Map)[last] = value;
  }
}

String _documentText(Map<String, Object?> testCase) {
  if (testCase['text'] case final String text) return text;
  final documents = _cases['documents']! as Map;
  final document = _load(documents[testCase['document']]! as String);
  for (final MapEntry(:key, :value)
      in ((testCase['set'] ?? const <String, Object?>{}) as Map).entries) {
    _setPath(document, key as String, value);
  }
  for (final path in (testCase['remove'] ?? const []) as List) {
    _setPath(document, path as String, null);
  }
  return jsonEncode(document);
}

void main() {
  group('parse cases', () {
    for (final testCase in _list(_cases['parse'])) {
      test('${testCase['document']}: ${testCase['name']}', () {
        final text = _documentText(testCase);
        final wanted_ = testCase['expect']! as Map<String, Object?>;
        if (wanted_.containsKey('error')) {
          expect(
            () => testCase['document'] == 'index'
                ? parseReleaseIndex(text)
                : parseReleaseFile(text),
            throwsA(
              isA<ReleaseInfoException>().having(
                (error) => error.code.wire,
                'code',
                wanted_['error'],
              ),
            ),
          );
        } else if (testCase['document'] == 'index') {
          final parsed = parseReleaseIndex(text);
          expect(parsed.needsNewerVersion, wanted_['needsNewerVersion']);
          expect(parsed.index.releases, hasLength(wanted_['releases']! as int));
          expect(
            parsed.index.advisories,
            hasLength(wanted_['advisories']! as int),
          );
          final wanted = _list(wanted_['advisoryList'] ?? const []);
          for (var i = 0; i < wanted.length; i++) {
            final advisory = parsed.index.advisories[i];
            expect({
              'id': advisory.id,
              'kind': advisory.kind.wire,
              'action': advisory.action.wire,
              'state': advisory.state.wire,
              'components': [for (final c in advisory.components) c.name],
            }, wanted[i]);
          }
        } else {
          final file = parseReleaseFile(text);
          expect(file.version.toString(), wanted_['version']);
          expect(file.chromiumMinimum, wanted_['chromiumMinimum']);
          expect(file.assets, hasLength(wanted_['assets']! as int));
          expect(file.images, hasLength(wanted_['images']! as int));
          expect([
            for (final rewrite in file.rewrites) rewrite.name,
          ], _strings(wanted_['rewrites']));
        }
      });
    }
  });

  test('timestamp cases', () {
    final timestamps = _cases['timestamps']! as Map<String, Object?>;
    for (final pair in (timestamps['valid']! as List).cast<List<Object?>>()) {
      expect(
        _time(pair[0]).millisecondsSinceEpoch ~/ 1000,
        pair[1],
        reason: '${pair[0]}',
      );
    }
    for (final text in _strings(timestamps['invalid'])) {
      expect(
        () => parseReleaseTimestamp(text),
        throwsFormatException,
        reason: text,
      );
    }
  });

  test('precedence cases', () {
    final precedence = _cases['precedence']! as Map<String, Object?>;
    final ordered = _strings(precedence['ordered']);
    for (var i = 0; i < ordered.length; i++) {
      for (var j = i + 1; j < ordered.length; j++) {
        expect(
          _version(ordered[i]) < _version(ordered[j]),
          isTrue,
          reason: '${ordered[i]} < ${ordered[j]}',
        );
        expect(_version(ordered[j]) > _version(ordered[i]), isTrue);
      }
    }
    for (final pair in (precedence['equal']! as List).cast<List<Object?>>()) {
      expect(_version(pair[0]), _version(pair[1]), reason: '$pair');
      expect(_version(pair[0]).hashCode, _version(pair[1]).hashCode);
    }
    for (final text in _strings(precedence['valid'])) {
      expect(() => ReleaseVersion.parse(text), returnsNormally, reason: text);
    }
    for (final text in _strings(precedence['invalid'])) {
      expect(
        () => ReleaseVersion.parse(text),
        throwsFormatException,
        reason: text,
      );
    }
    final flags = precedence['prerelease']! as Map<String, Object?>;
    flags.forEach((text, flag) {
      expect(_version(text).isPrerelease, flag, reason: text);
    });
    expect(_version('0.11.0-rc.4').stage, ReleaseStage.rc);
    expect(_version('0.11.0-rc.4').stageNumber, 4);
    expect(_version('0.11.0').stage, isNull);
  });

  test('range cases', () {
    for (final testCase in _list(_cases['ranges'])) {
      final range = VersionRange(
        from: testCase['from'] == null ? null : _version(testCase['from']),
        before: testCase['before'] == null
            ? null
            : _version(testCase['before']),
      );
      expect(
        range.contains(_version(testCase['version'])),
        testCase['affected'],
        reason: '$testCase',
      );
    }
  });

  const published = '2026-12-20T07:40:00Z';

  Map<String, Object?> expandAdvisory(Map<String, Object?> short) => {
    'kind': 'security',
    'severity': 'high',
    'affected': <Object?>[],
    'publishedAt': published,
    'title': {'en': short['id']},
    'summary': {'en': short['id']},
    'action': 'update',
    'state': 'active',
    ...short,
  };

  Map<String, Object?> expandRelease(Map<String, Object?> row) => {
    'version': row['version'],
    'tag': 'v${row['version']}',
    'publishedAt': row['publishedAt'],
    'status': row['status'] ?? 'supported',
    'prerelease': row['prerelease'] ?? false,
    'summary': {'en': row['version']},
  };

  ReleaseIndex expandIndex(
    String updatedAt,
    List<Map<String, Object?>> releases,
    List<Map<String, Object?>> advisories,
  ) => parseReleaseIndex(
    jsonEncode({
      'format': 1,
      'updatedAt': updatedAt,
      'releases': releases.map(expandRelease).toList(),
      'advisories': advisories.map(expandAdvisory).toList(),
    }),
  ).index;

  List<ReleaseComponent> components(Object? names) => [
    for (final name in _strings(names)) ReleaseComponent(name),
  ];

  test('advisory cases', () {
    for (final testCase in _list(_cases['advisories'])) {
      final index = expandIndex(published, [], _list(testCase['advisories']));
      final found = matchingAdvisories(
        index,
        components(testCase['components']),
        _version(testCase['version']),
      );
      expect(
        [for (final advisory in found) advisory.id],
        _strings(testCase['expect']),
        reason: '${testCase['name']}',
      );
    }
  });

  ReleaseFacts? factsFor(Map<String, Object?> row) {
    if (row['noFacts'] == true) return null;
    final version = row['version']! as String;
    final file = _load('release/valid.json')! as Map<String, Object?>;
    file['version'] = version;
    file['tag'] = 'v$version';
    file['url'] = 'https://github.com/mozufu/pirc/releases/tag/v$version';
    file.addAll(
      (row['file'] ?? const <String, Object?>{}) as Map<String, Object?>,
    );
    final ReleaseFile parsed;
    try {
      parsed = parseReleaseFile(jsonEncode(file));
    } on ReleaseInfoException {
      return null;
    }
    final github = (row['github'] ?? const <String, Object?>{}) as Map;
    return ReleaseFacts(
      tag: 'v$version',
      file: parsed,
      github: GithubRelease(
        immutable: github['immutable'] as bool? ?? true,
        prerelease:
            github['prerelease'] as bool? ??
            row['prerelease'] as bool? ??
            false,
        publishedAt: _time(github['publishedAt'] ?? row['publishedAt']),
      ),
    );
  }

  test('offer cases', () {
    for (final testCase in _list(_cases['offers'])) {
      final label = testCase['name'];
      final rows = _list(testCase['releases']);
      final index = expandIndex(
        published,
        rows,
        _list(testCase['advisories'] ?? const []),
      );
      final offers = evaluateOffers(
        index,
        [for (final row in rows) ?factsFor(row)],
        OfferContext(
          installed: _version(testCase['installed']),
          components: testCase['components'] == null
              ? [ReleaseComponent.gateway, ReleaseComponent.node]
              : components(testCase['components']),
          allowPrereleases: testCase['allowPrereleases']! as bool,
          now: _time(testCase['now']),
          lastGoodCheck: testCase['lastGoodCheck'] == null
              ? null
              : _time(testCase['lastGoodCheck']),
        ),
      );
      final want = testCase['expect']! as Map<String, Object?>;
      expect(offers.installAllowed, want['installAllowed'], reason: '$label');
      expect(
        [for (final offer in offers.offered) offer.version.toString()],
        _strings(want['offered']),
        reason: '$label: offered',
      );
      expect(
        [
          for (final offer in offers.waiting)
            {
              'version': offer.version.toString(),
              'readyAt': formatReleaseTimestamp(offer.readyAt),
            },
        ],
        want['waiting'],
        reason: '$label: waiting',
      );
      expect(
        [
          for (final refused in offers.refused)
            {
              'version': refused.version.toString(),
              'reason': refused.reason.wire,
            },
        ],
        want['refused'],
        reason: '$label: refused',
      );
    }
  });

  test('rollback cases', () {
    for (final testCase in _list(_cases['rollback'])) {
      final label = testCase['name'];
      ReleaseIndex indexOf(Map<String, Object?> side) => expandIndex(
        side['updatedAt']! as String,
        [],
        _list(side['advisories']),
      );
      final kept = testCase['kept'] == null
          ? null
          : indexOf(testCase['kept']! as Map<String, Object?>);
      final result = acceptIndex(
        kept,
        indexOf(testCase['fetched']! as Map<String, Object?>),
      );
      final want = testCase['expect']! as Map<String, Object?>;
      if (want['result'] == 'ignored_older') {
        expect(result.ignoredOlder, isTrue, reason: '$label');
        continue;
      }
      expect(want['result'], 'accepted', reason: '$label');
      final index = result.index!;
      expect(formatReleaseTimestamp(index.updatedAt), want['updatedAt']);
      expect(
        [
          for (final advisory in index.advisories)
            {'id': advisory.id, 'state': advisory.state.wire},
        ],
        want['advisories'],
        reason: '$label',
      );
    }
  });

  test('staleness cases', () {
    for (final testCase in _list(_cases['staleness'])) {
      final got = staleness(
        testCase['lastGoodCheck'] == null
            ? null
            : _time(testCase['lastGoodCheck']),
        _time(testCase['now']),
      );
      final want = testCase['expect']! as Map<String, Object?>;
      expect(
        got.freshness.wire,
        want['freshness'],
        reason: '${testCase['name']}',
      );
      expect(
        got.installAllowed,
        want['installAllowed'],
        reason: '${testCase['name']}',
      );
    }
  });

  test('every case file the tests need exists and is not empty', () {
    for (final key in [
      'parse',
      'advisories',
      'offers',
      'rollback',
      'staleness',
      'ranges',
    ]) {
      expect(_list(_cases[key]), isNotEmpty, reason: key);
    }
  });
}
