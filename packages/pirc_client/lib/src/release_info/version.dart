/// Release version precedence (P56), `affected` ranges, RFC 3339 timestamps
/// and the error type shared by the release-information parsers.
///
/// Mirrors `crates/pirc-release-info`; both read
/// `fixtures/release-info/cases.json`. The order of the stages (`dev` <
/// `alpha` < `beta` < `rc`) is not SemVer's alphabetical one, so precedence is
/// implemented here.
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

/// `MAJOR.MINOR.PATCH`, optionally `-dev.N`, `-alpha.N`, `-beta.N` or `-rc.N`
/// (P56). Numbers have no leading zeros and at most nine digits (so they are
/// exact on every platform); `N` is positive. `$` without `multiLine` matches
/// only at the very end of the text.
final _version = RegExp(
  r'^(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})'
  r'(?:-(dev|alpha|beta|rc)\.([1-9]\d{0,8}))?$',
);

/// The pre-release stage of a version, in order of precedence.
enum ReleaseStage {
  dev,
  alpha,
  beta,
  rc;

  /// The name as it is written in a version (`rc`).
  String get label => name;
}

/// A release version compared by precedence (P56): `MAJOR.MINOR.PATCH`
/// numerically, a release above any staged version of the same numbers, then
/// the stage (`dev` < `alpha` < `beta` < `rc`, an explicit order, not an
/// alphabetical one), then the stage number.
///
/// `0.11.0-dev.128` < `0.11.0-alpha.1` < `0.11.0-beta.1` < `0.11.0-rc.1` <
/// `0.11.0`.
@immutable
class ReleaseVersion implements Comparable<ReleaseVersion> {
  const ReleaseVersion._(
    this.text,
    this.major,
    this.minor,
    this.patch,
    this.stage,
    this.stageNumber,
  );

  /// The version as written.
  final String text;
  final int major;
  final int minor;
  final int patch;

  /// The stage of a pre-release; `null` for a release.
  final ReleaseStage? stage;

  /// The positive number after the stage (`1` of `0.12.0-rc.1`); `0` for a
  /// release.
  final int stageNumber;

  /// Throws [FormatException] when [text] is not a release version.
  factory ReleaseVersion.parse(String text) {
    final match = _version.firstMatch(text);
    if (match == null) {
      throw FormatException(
        '`$text` is not a version: expected MAJOR.MINOR.PATCH, optionally '
        'followed by -dev.N, -alpha.N, -beta.N or -rc.N',
      );
    }
    final stage = match[4];
    return ReleaseVersion._(
      text,
      int.parse(match[1]!),
      int.parse(match[2]!),
      int.parse(match[3]!),
      stage == null ? null : ReleaseStage.values.byName(stage),
      stage == null ? 0 : int.parse(match[5]!),
    );
  }

  /// True for a version with a stage (`0.12.0-rc.1`). The release's
  /// `prerelease` flag, GitHub's and the index's, is exactly this.
  bool get isPrerelease => stage != null;

  @override
  int compareTo(ReleaseVersion other) {
    final core = [
      major.compareTo(other.major),
      minor.compareTo(other.minor),
      patch.compareTo(other.patch),
    ].firstWhere((order) => order != 0, orElse: () => 0);
    if (core != 0) return core;
    final mine = stage;
    final theirs = other.stage;
    // A release is higher than any pre-release of the same numbers.
    if (mine == null || theirs == null) {
      return (mine == null ? 1 : 0).compareTo(theirs == null ? 1 : 0);
    }
    final order = mine.index.compareTo(theirs.index);
    return order != 0 ? order : stageNumber.compareTo(other.stageNumber);
  }

  bool operator <(ReleaseVersion other) => compareTo(other) < 0;
  bool operator <=(ReleaseVersion other) => compareTo(other) <= 0;
  bool operator >(ReleaseVersion other) => compareTo(other) > 0;
  bool operator >=(ReleaseVersion other) => compareTo(other) >= 0;

  @override
  bool operator ==(Object other) =>
      other is ReleaseVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch, stage, stageNumber);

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
