/// SemVer 2.0 precedence, `affected` ranges, RFC 3339 timestamps and the error
/// type shared by the release-information parsers.
///
/// Mirrors `crates/pirc-release-info`; both read
/// `fixtures/release-info/cases.json`. `pub_semver` is not a dependency of
/// this package, so precedence is implemented here.
library;

import 'package:meta/meta.dart';

/// Why release information was refused. The wire names are the contract the
/// shared fixtures use.
enum ReleaseInfoErrorCode {
  /// Not JSON.
  invalidJson('invalid_json'),

  /// A `format` this reader does not know.
  unsupportedFormat('unsupported_format'),

  /// A missing field, a field of the wrong type or an invalid value.
  invalidField('invalid_field'),

  /// A field the strict release file does not define.
  unknownField('unknown_field'),

  /// A link that is not the release's own page under the repository's GitHub
  /// Releases.
  foreignUrl('foreign_url'),
  duplicateVersion('duplicate_version'),
  duplicateAdvisory('duplicate_advisory');

  const ReleaseInfoErrorCode(this.wire);
  final String wire;
}

/// A refused release index or release file.
class ReleaseInfoException implements Exception {
  const ReleaseInfoException(this.code, this.message);

  final ReleaseInfoErrorCode code;
  final String message;

  @override
  String toString() => '${code.wire}: $message';
}

ReleaseInfoException invalidField(String message) =>
    ReleaseInfoException(ReleaseInfoErrorCode.invalidField, message);

final _semver = RegExp(
  r'^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)'
  r'(?:-((?:0|[1-9]\d*|\d*[a-zA-Z-][0-9a-zA-Z-]*)'
  r'(?:\.(?:0|[1-9]\d*|\d*[a-zA-Z-][0-9a-zA-Z-]*))*))?'
  r'(?:\+[0-9a-zA-Z-]+(?:\.[0-9a-zA-Z-]+)*)?$',
);
final _numeric = RegExp(r'^\d+$');

/// A SemVer 2.0 version compared by precedence: build metadata is ignored, so
/// `1.0.0+a` equals `1.0.0`, and `0.12.0-rc.1` is lower than `0.12.0`.
@immutable
class ReleaseVersion implements Comparable<ReleaseVersion> {
  const ReleaseVersion._(
    this.text,
    this.major,
    this.minor,
    this.patch,
    this.pre,
  );

  /// The version as written, build metadata included.
  final String text;
  final int major;
  final int minor;
  final int patch;

  /// Pre-release identifiers (`rc`, `1` of `0.12.0-rc.1`); empty for a
  /// release.
  final List<String> pre;

  /// Throws [FormatException] when [text] is not SemVer 2.0.
  factory ReleaseVersion.parse(String text) {
    final match = _semver.firstMatch(text);
    final major = match == null ? null : int.tryParse(match[1]!);
    final minor = match == null ? null : int.tryParse(match[2]!);
    final patch = match == null ? null : int.tryParse(match[3]!);
    if (match == null || major == null || minor == null || patch == null) {
      throw FormatException('`$text` is not a SemVer version');
    }
    return ReleaseVersion._(
      text,
      major,
      minor,
      patch,
      match[4]?.split('.') ?? const [],
    );
  }

  /// True for a version with a pre-release part (`0.12.0-rc.1`).
  bool get isPrerelease => pre.isNotEmpty;

  @override
  int compareTo(ReleaseVersion other) {
    final core = [
      major.compareTo(other.major),
      minor.compareTo(other.minor),
      patch.compareTo(other.patch),
    ].firstWhere((order) => order != 0, orElse: () => 0);
    if (core != 0) return core;
    if (pre.isEmpty || other.pre.isEmpty) {
      // A release is higher than any pre-release of the same version.
      return (pre.isEmpty ? 1 : 0).compareTo(other.pre.isEmpty ? 1 : 0);
    }
    for (var i = 0; i < pre.length && i < other.pre.length; i++) {
      final order = _compareIdentifier(pre[i], other.pre[i]);
      if (order != 0) return order;
    }
    return pre.length.compareTo(other.pre.length);
  }

  static int _compareIdentifier(String a, String b) {
    final aNumber = _numeric.hasMatch(a);
    final bNumber = _numeric.hasMatch(b);
    if (aNumber && bNumber) {
      // No leading zeros, so a longer number is larger.
      return a.length != b.length
          ? a.length.compareTo(b.length)
          : a.compareTo(b);
    }
    if (aNumber != bNumber) return aNumber ? -1 : 1;
    return a.compareTo(b);
  }

  bool operator <(ReleaseVersion other) => compareTo(other) < 0;
  bool operator <=(ReleaseVersion other) => compareTo(other) <= 0;
  bool operator >(ReleaseVersion other) => compareTo(other) > 0;
  bool operator >=(ReleaseVersion other) => compareTo(other) >= 0;

  @override
  bool operator ==(Object other) =>
      other is ReleaseVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch, pre.join('.'));

  @override
  String toString() => text;
}

/// One `affected` range: [from] is included, [before] is excluded, and either
/// may be absent. Compared by precedence alone, so a pre-release inside the
/// range is affected.
@immutable
class VersionRange {
  const VersionRange({this.from, this.before});

  final ReleaseVersion? from;
  final ReleaseVersion? before;

  bool contains(ReleaseVersion version) =>
      (from == null || version >= from!) &&
      (before == null || version < before!);
}

final _timestamp = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(Z|[+-]\d{2}:\d{2})$',
);

/// `YYYY-MM-DDTHH:MM:SS` followed by `Z` or `+HH:MM` / `-HH:MM`, as a UTC
/// instant. Fractional seconds, leap seconds and lower-case letters are
/// refused: GitHub reports whole seconds and the index must compare equal to
/// it. Throws [FormatException].
DateTime parseReleaseTimestamp(String text) {
  final match = _timestamp.firstMatch(text);
  final bad = FormatException(
    '`$text` is not a timestamp like 2026-12-20T07:40:00Z',
  );
  if (match == null) throw bad;
  final parts = [for (var i = 1; i <= 6; i++) int.parse(match[i]!)];
  final [year, month, day, hour, minute, second] = parts;
  final date = DateTime.utc(year, month, day, hour, minute, second);
  // DateTime.utc rolls an impossible date over (February 30th): compare back.
  if (date.year != year ||
      date.month != month ||
      date.day != day ||
      hour > 23 ||
      minute > 59 ||
      second > 59) {
    throw bad;
  }
  final zone = match[7]!;
  if (zone == 'Z') return date;
  final offsetHours = int.parse(zone.substring(1, 3));
  final offsetMinutes = int.parse(zone.substring(4, 6));
  if (offsetHours > 23 || offsetMinutes > 59) throw bad;
  final offset = Duration(hours: offsetHours, minutes: offsetMinutes);
  return zone.startsWith('-') ? date.add(offset) : date.subtract(offset);
}

/// `YYYY-MM-DDTHH:MM:SSZ`.
String formatReleaseTimestamp(DateTime time) =>
    time.toUtc().toIso8601String().replaceFirst('.000Z', 'Z');
