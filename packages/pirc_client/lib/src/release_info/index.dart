/// The release index (`release/index.json`), read leniently (P43) like the
/// Gateway reads it: unknown fields are ignored, an unknown `kind` is a
/// general notice, an unknown `action` counts as `update`, an unknown
/// `components` value is kept but never matched, and an advisory is never
/// dropped for any of that. [ParsedReleaseIndex.needsNewerVersion] tells the
/// page that something unknown was seen.
library;

import 'dart:convert';

import 'package:meta/meta.dart';

import 'version.dart';

/// A text in several languages; English is always present and the fallback.
@immutable
class LocalizedText {
  const LocalizedText(this.texts);

  final Map<String, String> texts;

  String get english => texts['en']!;

  /// The text in [language] (for example `zh-TW`), or English.
  String operator [](String language) => texts[language] ?? english;
}

/// `status` of a release; `unknown` is one a newer index defines and is never
/// offered.
enum ReleaseStatus { supported, deprecated, withdrawn, unknown }

enum AdvisoryKind {
  security('security'),
  bug('bug'),
  performance('performance'),
  compatibility('compatibility'),

  /// A `kind` this reader does not know, shown as a general notice.
  notice('notice');

  const AdvisoryKind(this.wire);
  final String wire;
}

enum AdvisorySeverity {
  info('info'),
  low('low'),
  medium('medium'),
  high('high'),
  critical('critical'),
  unknown('unknown');

  const AdvisorySeverity(this.wire);
  final String wire;
}

enum AdvisoryAction {
  none('none'),
  update('update'),
  updateNow('update_now'),
  workaround('workaround');

  const AdvisoryAction(this.wire);
  final String wire;
}

enum AdvisoryState {
  active('active'),
  retracted('retracted');

  const AdvisoryState(this.wire);
  final String wire;
}

/// A part of pirc an advisory can name. A name this reader does not know is
/// kept ([isKnown] is false) and never matched.
@immutable
class ReleaseComponent {
  const ReleaseComponent(this.name);

  static const gateway = ReleaseComponent('gateway');
  static const node = ReleaseComponent('node');
  static const chat = ReleaseComponent('chat');
  static const appAndroid = ReleaseComponent('app-android');
  static const appWeb = ReleaseComponent('app-web');
  static const appMacos = ReleaseComponent('app-macos');

  static const _known = {
    'gateway',
    'node',
    'chat',
    'app-android',
    'app-web',
    'app-macos',
  };

  final String name;

  bool get isKnown => _known.contains(name);

  @override
  bool operator ==(Object other) =>
      other is ReleaseComponent && other.name == name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => name;
}

@immutable
class ReleaseEntry {
  const ReleaseEntry({
    required this.version,
    required this.tag,
    required this.publishedAt,
    required this.status,
    required this.prerelease,
    required this.summary,
  });

  final ReleaseVersion version;
  final String tag;

  /// Must equal GitHub's `published_at` for the release.
  final DateTime publishedAt;
  final ReleaseStatus status;

  /// Must equal GitHub's `prerelease` flag for the release (P52), and is true
  /// exactly when the version has a stage (P56).
  final bool prerelease;
  final LocalizedText summary;
}

@immutable
class Advisory {
  const Advisory({
    required this.id,
    required this.kind,
    required this.severity,
    required this.components,
    required this.affected,
    required this.fixedIn,
    required this.publishedAt,
    required this.title,
    required this.summary,
    required this.action,
    required this.workaround,
    required this.state,
  });

  final String id;
  final AdvisoryKind kind;
  final AdvisorySeverity severity;
  final List<ReleaseComponent> components;

  /// Affected when the version is in any range.
  final List<VersionRange> affected;
  final ReleaseVersion? fixedIn;
  final DateTime publishedAt;
  final LocalizedText title;
  final LocalizedText summary;
  final AdvisoryAction action;
  final LocalizedText? workaround;
  final AdvisoryState state;
}

@immutable
class ReleaseIndex {
  const ReleaseIndex({
    required this.updatedAt,
    required this.releases,
    required this.advisories,
  });

  final DateTime updatedAt;
  final List<ReleaseEntry> releases;
  final List<Advisory> advisories;
}

@immutable
class ParsedReleaseIndex {
  const ParsedReleaseIndex(this.index, {required this.needsNewerVersion});

  final ReleaseIndex index;

  /// Something in the index is unknown to this reader (a field, a `kind`, an
  /// `action`, a `components` value, a `status`, a `severity` or a `state`):
  /// the page should say some information needs a newer version.
  final bool needsNewerVersion;
}

/// A JSON object read field by field, remembering which fields were asked for
/// so that the rest can be reported as unknown.
class _Fields {
  _Fields(Object? value, this.path) : map = _asObject(value, path);

  final Map<String, Object?> map;
  final String path;
  final _asked = <String>{};

  static Map<String, Object?> _asObject(Object? value, String path) {
    if (value is Map<String, Object?>) return value;
    throw invalidField('$path must be an object');
  }

  Object? take(String key) {
    _asked.add(key);
    return map[key];
  }

  Object required(String key) =>
      take(key) ?? (throw invalidField('$path.$key is missing'));

  String string(String key) {
    final value = required(key);
    if (value is String && value.isNotEmpty) return value;
    throw invalidField('$path.$key must be a non-empty string');
  }

  String? optionalString(String key) {
    final value = take(key);
    if (value == null) return null;
    if (value is String && value.isNotEmpty) return value;
    throw invalidField('$path.$key must be a non-empty string');
  }

  bool boolean(String key) {
    final value = required(key);
    if (value is bool) return value;
    throw invalidField('$path.$key must be true or false');
  }

  List<Object?> array(String key) {
    final value = required(key);
    if (value is List<Object?>) return value;
    throw invalidField('$path.$key must be an array');
  }

  T _parsed<T>(String key, String? text, T Function(String) parse) {
    try {
      return parse(text!);
    } on FormatException catch (error) {
      throw invalidField('$path.$key: ${error.message}');
    }
  }

  DateTime timestamp(String key) =>
      _parsed(key, string(key), parseReleaseTimestamp);

  ReleaseVersion version(String key) =>
      _parsed(key, string(key), ReleaseVersion.parse);

  ReleaseVersion? optionalVersion(String key) {
    final text = optionalString(key);
    return text == null ? null : _parsed(key, text, ReleaseVersion.parse);
  }

  LocalizedText localized(String key) =>
      _localized(required(key), '$path.$key');

  bool get hasUnknownField => map.keys.any((key) => !_asked.contains(key));
}

LocalizedText _localized(Object? value, String path) {
  if (value is! Map<String, Object?>) {
    throw invalidField('$path must be an object of languages');
  }
  final texts = <String, String>{};
  for (final MapEntry(:key, value: text) in value.entries) {
    if (text is! String) throw invalidField('$path.$key must be a string');
    texts[key] = text;
  }
  if ((texts['en'] ?? '').isEmpty) {
    throw invalidField('$path.en must be a non-empty string');
  }
  return LocalizedText(texts);
}

/// `format` must be the integer 1: another integer is a format this reader
/// does not know, anything else is not a format at all. Shared with the
/// release file parser.
void checkFormat(Object? document) {
  final format = document is Map ? document['format'] : null;
  if (format is! int) throw invalidField('format must be the integer 1');
  if (format != 1) {
    throw ReleaseInfoException(
      ReleaseInfoErrorCode.unsupportedFormat,
      'format $format is not supported (this reader knows format 1)',
    );
  }
}

/// Reads the release index text. Throws [ReleaseInfoException].
ParsedReleaseIndex parseReleaseIndex(String text) {
  final Object? document;
  try {
    document = jsonDecode(text);
  } on FormatException catch (error) {
    throw ReleaseInfoException(ReleaseInfoErrorCode.invalidJson, error.message);
  }
  checkFormat(document);
  final root = _Fields(document, 'index')..take('format');
  var unknown = false;
  final updatedAt = root.timestamp('updatedAt');
  final releases = <ReleaseEntry>[];
  final versions = <String>{};
  final releaseItems = root.array('releases');
  for (var position = 0; position < releaseItems.length; position++) {
    final (entry, entryUnknown) = _parseRelease(
      releaseItems[position],
      position,
    );
    unknown |= entryUnknown;
    if (!versions.add(entry.version.toString())) {
      throw ReleaseInfoException(
        ReleaseInfoErrorCode.duplicateVersion,
        'version ${entry.version} is listed twice',
      );
    }
    releases.add(entry);
  }
  final advisories = <Advisory>[];
  final ids = <String>{};
  final advisoryItems = root.array('advisories');
  for (var position = 0; position < advisoryItems.length; position++) {
    final (advisory, advisoryUnknown) = _parseAdvisory(
      advisoryItems[position],
      position,
    );
    unknown |= advisoryUnknown;
    if (!ids.add(advisory.id)) {
      throw ReleaseInfoException(
        ReleaseInfoErrorCode.duplicateAdvisory,
        'advisory ${advisory.id} is listed twice',
      );
    }
    advisories.add(advisory);
  }
  unknown |= root.hasUnknownField;
  return ParsedReleaseIndex(
    ReleaseIndex(
      updatedAt: updatedAt,
      releases: releases,
      advisories: advisories,
    ),
    needsNewerVersion: unknown,
  );
}

(ReleaseEntry, bool) _parseRelease(Object? item, int position) {
  final path = 'releases[$position]';
  final fields = _Fields(item, path);
  var unknown = false;
  final versionText = fields.string('version');
  final version = fields.version('version');
  final tag = fields.string('tag');
  if (tag != 'v$versionText') {
    throw invalidField('$path.tag must be v$versionText');
  }
  final publishedAt = fields.timestamp('publishedAt');
  final status = switch (fields.string('status')) {
    'supported' => ReleaseStatus.supported,
    'deprecated' => ReleaseStatus.deprecated,
    'withdrawn' => ReleaseStatus.withdrawn,
    _ => () {
      unknown = true;
      return ReleaseStatus.unknown;
    }(),
  };
  final prerelease = fields.boolean('prerelease');
  if (prerelease != version.isPrerelease) {
    throw invalidField(
      '$path.prerelease must be ${version.isPrerelease} for version '
      '$versionText',
    );
  }
  final summary = fields.localized('summary');
  unknown |= fields.hasUnknownField;
  return (
    ReleaseEntry(
      version: version,
      tag: tag,
      publishedAt: publishedAt,
      status: status,
      prerelease: prerelease,
      summary: summary,
    ),
    unknown,
  );
}

(Advisory, bool) _parseAdvisory(Object? item, int position) {
  final path = 'advisories[$position]';
  final fields = _Fields(item, path);
  var unknown = false;
  final id = fields.string('id');
  // One without a kind, or with one unknown here, is a general notice: it
  // must not keep the rest of the index from being read.
  final kind = switch (fields.optionalString('kind')) {
    'security' => AdvisoryKind.security,
    'bug' => AdvisoryKind.bug,
    'performance' => AdvisoryKind.performance,
    'compatibility' => AdvisoryKind.compatibility,
    _ => () {
      unknown = true;
      return AdvisoryKind.notice;
    }(),
  };
  final severity = switch (fields.string('severity')) {
    'info' => AdvisorySeverity.info,
    'low' => AdvisorySeverity.low,
    'medium' => AdvisorySeverity.medium,
    'high' => AdvisorySeverity.high,
    'critical' => AdvisorySeverity.critical,
    _ => () {
      unknown = true;
      return AdvisorySeverity.unknown;
    }(),
  };
  final components = <ReleaseComponent>[];
  for (final name in fields.array('components')) {
    if (name is! String) {
      throw invalidField('$path.components must hold strings');
    }
    final component = ReleaseComponent(name);
    unknown |= !component.isKnown;
    components.add(component);
  }
  final affected = <VersionRange>[];
  final ranges = fields.array('affected');
  for (var rangePosition = 0; rangePosition < ranges.length; rangePosition++) {
    final range = _Fields(
      ranges[rangePosition],
      '$path.affected[$rangePosition]',
    );
    final from = range.optionalVersion('from');
    final before = range.optionalVersion('before');
    unknown |= range.hasUnknownField;
    affected.add(VersionRange(from: from, before: before));
  }
  final fixedIn = fields.optionalVersion('fixedIn');
  final publishedAt = fields.timestamp('publishedAt');
  final title = fields.localized('title');
  final summary = fields.localized('summary');
  final action = switch (fields.string('action')) {
    'none' => AdvisoryAction.none,
    'update' => AdvisoryAction.update,
    'update_now' => AdvisoryAction.updateNow,
    'workaround' => AdvisoryAction.workaround,
    _ => () {
      unknown = true;
      return AdvisoryAction.update;
    }(),
  };
  final workaroundValue = fields.take('workaround');
  final workaround = workaroundValue == null
      ? null
      : _localized(workaroundValue, '$path.workaround');
  if (action == AdvisoryAction.workaround && workaround == null) {
    throw invalidField('$path.workaround is missing');
  }
  final state = switch (fields.string('state')) {
    'active' => AdvisoryState.active,
    'retracted' => AdvisoryState.retracted,
    _ => () {
      unknown = true;
      return AdvisoryState.active;
    }(),
  };
  unknown |= fields.hasUnknownField;
  return (
    Advisory(
      id: id,
      kind: kind,
      severity: severity,
      components: components,
      affected: affected,
      fixedIn: fixedIn,
      publishedAt: publishedAt,
      title: title,
      summary: summary,
      action: action,
      workaround: workaround,
      state: state,
    ),
    unknown,
  );
}
