/// Pure decisions over parsed release information: which versions are offered,
/// which advisories apply, how a fetched index is kept, how fresh a check is.
/// Nothing here reads a clock: the time arrives as an argument. Mirrors
/// `crates/pirc-release-info/src/decide.rs`.
library;

import 'package:meta/meta.dart';

import 'index.dart';
import 'release_file.dart';
import 'version.dart';

/// Hours an update waits after the release became public (P28).
const waitHours = 48;

/// The wait for a release that fixes an active `security` advisory affecting
/// the installed version.
const securityWaitHours = 24;

/// Install offers need a good check at most this old.
const installCheckMaxAgeHours = 24;

/// Data from a check older than this is marked stale.
const staleAfterDays = 7;

/// What the GitHub Releases API reports for one release: the reference the
/// index is checked against, never the other way round.
@immutable
class GithubRelease {
  const GithubRelease({
    required this.immutable,
    required this.prerelease,
    required this.publishedAt,
  });

  final bool immutable;
  final bool prerelease;
  final DateTime publishedAt;
}

/// The facts gathered for one index entry: the release file fetched for [tag]
/// and the API's answer for it.
@immutable
class ReleaseFacts {
  const ReleaseFacts({
    required this.tag,
    required this.file,
    required this.github,
  });

  final String tag;
  final ReleaseFile file;
  final GithubRelease github;
}

/// Why a version is refused. The first failing check wins.
enum OfferRefusal {
  /// No release file or API answer for the entry.
  missingReleaseInfo('missing_release_info'),
  notImmutable('not_immutable'),
  versionMismatch('version_mismatch'),
  tagMismatch('tag_mismatch'),
  urlMismatch('url_mismatch'),
  publishedAtMismatch('published_at_mismatch'),
  prereleaseMismatch('prerelease_mismatch');

  const OfferRefusal(this.wire);
  final String wire;
}

/// The release file's `version`, `tag` and `url` must match the index entry.
OfferRefusal? checkFileMatchesEntry(ReleaseEntry entry, ReleaseFile file) {
  if (file.version != entry.version) return OfferRefusal.versionMismatch;
  if (file.tag != entry.tag) return OfferRefusal.tagMismatch;
  if (file.url != releasePageUrl(entry.tag)) return OfferRefusal.urlMismatch;
  return null;
}

/// Consistency of an index entry with its release file and the GitHub API
/// facts: the release is immutable, the file matches the entry, and the entry's
/// `publishedAt` and `prerelease` equal GitHub's. Null when consistent.
OfferRefusal? checkConsistency(ReleaseEntry entry, ReleaseFacts facts) {
  if (!facts.github.immutable) return OfferRefusal.notImmutable;
  final fileProblem = checkFileMatchesEntry(entry, facts.file);
  if (fileProblem != null) return fileProblem;
  if (facts.github.publishedAt != entry.publishedAt) {
    return OfferRefusal.publishedAtMismatch;
  }
  if (facts.github.prerelease != entry.prerelease) {
    return OfferRefusal.prereleaseMismatch;
  }
  return null;
}

/// The active advisories that apply to [version] of any of [components].
/// Retracted advisories and components this reader does not know never match.
List<Advisory> matchingAdvisories(
  ReleaseIndex index,
  List<ReleaseComponent> components,
  ReleaseVersion version,
) => [
  for (final advisory in index.advisories)
    if (advisory.state == AdvisoryState.active &&
        advisory.components.any(
          (component) => component.isKnown && components.contains(component),
        ) &&
        advisory.affected.any((range) => range.contains(version)))
      advisory,
];

/// The installation an offer is computed for, and the moment.
@immutable
class OfferContext {
  const OfferContext({
    required this.installed,
    required this.components,
    required this.allowPrereleases,
    required this.now,
    this.lastGoodCheck,
  });

  final ReleaseVersion installed;

  /// What this installation runs, for example Gateway and Node.
  final List<ReleaseComponent> components;

  /// The setting **Also offer pre-releases** (P52).
  final bool allowPrereleases;
  final DateTime now;

  /// The time of the last successful check, if any.
  final DateTime? lastGoodCheck;
}

@immutable
class VersionOffer {
  const VersionOffer({
    required this.version,
    required this.tag,
    required this.deprecated,
    required this.prerelease,
    required this.publishedAt,
    required this.waitHours,
    required this.readyAt,
    required this.ready,
  });

  final ReleaseVersion version;
  final String tag;
  final bool deprecated;
  final bool prerelease;

  /// GitHub's `published_at`, never the index's own claim.
  final DateTime publishedAt;
  final int waitHours;
  final DateTime readyAt;

  /// The waiting period is over at `now`.
  final bool ready;
}

@immutable
class RefusedVersion {
  const RefusedVersion(this.version, this.reason);

  final ReleaseVersion version;
  final OfferRefusal reason;
}

@immutable
class Offers {
  const Offers({
    required this.versions,
    required this.refused,
    required this.installAllowed,
  });

  /// Newer versions that passed every check, lowest first, ready or waiting.
  final List<VersionOffer> versions;
  final List<RefusedVersion> refused;

  /// A good check within the last 24 hours exists: installing may be offered.
  final bool installAllowed;

  /// Versions that may be offered for installation now.
  Iterable<VersionOffer> get offered =>
      versions.where((offer) => installAllowed && offer.ready);

  /// Versions still inside their waiting period.
  Iterable<VersionOffer> get waiting => versions.where((offer) => !offer.ready);
}

bool _fixesActiveSecurityAdvisory(
  ReleaseIndex index,
  ReleaseEntry entry,
  OfferContext context,
) => matchingAdvisories(index, context.components, context.installed).any(
  (advisory) =>
      advisory.kind == AdvisoryKind.security &&
      advisory.fixedIn != null &&
      entry.version >= advisory.fixedIn! &&
      !advisory.affected.any((range) => range.contains(entry.version)),
);

/// Which versions an installation is offered. For each index entry that is
/// newer than the installed version and not withdrawn: it must be consistent
/// with its facts (otherwise it is refused), then pre-releases are left out
/// unless the setting is on, and the waiting period counted from GitHub's
/// `published_at` decides whether it is ready.
Offers evaluateOffers(
  ReleaseIndex index,
  List<ReleaseFacts> facts,
  OfferContext context,
) {
  final versions = <VersionOffer>[];
  final refused = <RefusedVersion>[];
  for (final entry in index.releases) {
    if (entry.status == ReleaseStatus.withdrawn ||
        entry.status == ReleaseStatus.unknown) {
      continue;
    }
    if (entry.version <= context.installed) continue;
    final entryFacts = facts.where((item) => item.tag == entry.tag).firstOrNull;
    final problem = entryFacts == null
        ? OfferRefusal.missingReleaseInfo
        : checkConsistency(entry, entryFacts);
    if (entryFacts == null || problem != null) {
      refused.add(RefusedVersion(entry.version, problem!));
      continue;
    }
    if (entry.prerelease && !context.allowPrereleases) continue;
    final wait = _fixesActiveSecurityAdvisory(index, entry, context)
        ? securityWaitHours
        : waitHours;
    final readyAt = entryFacts.github.publishedAt.add(Duration(hours: wait));
    versions.add(
      VersionOffer(
        version: entry.version,
        tag: entry.tag,
        deprecated: entry.status == ReleaseStatus.deprecated,
        prerelease: entry.prerelease,
        publishedAt: entryFacts.github.publishedAt,
        waitHours: wait,
        readyAt: readyAt,
        ready: !context.now.isBefore(readyAt),
      ),
    );
  }
  versions.sort((a, b) => a.version.compareTo(b.version));
  refused.sort((a, b) => a.version.compareTo(b.version));
  return Offers(
    versions: versions,
    refused: refused,
    installAllowed: staleness(
      context.lastGoodCheck,
      context.now,
    ).installAllowed,
  );
}

/// The result of accepting a fetched index: [index] is what to keep (the new
/// one, plus every advisory seen earlier that it no longer lists), or null
/// when the fetched index has a lower `updatedAt` than the one kept and is
/// ignored.
@immutable
class IndexAcceptance {
  const IndexAcceptance(this.index);

  final ReleaseIndex? index;

  bool get ignoredOlder => index == null;
}

/// Index rollback: keeps the highest `updatedAt` accepted, and every advisory
/// seen stays until the index marks it `retracted`.
IndexAcceptance acceptIndex(ReleaseIndex? kept, ReleaseIndex fetched) {
  if (kept == null) return IndexAcceptance(fetched);
  if (fetched.updatedAt.isBefore(kept.updatedAt)) {
    return const IndexAcceptance(null);
  }
  return IndexAcceptance(
    ReleaseIndex(
      updatedAt: fetched.updatedAt,
      releases: fetched.releases,
      advisories: [
        ...fetched.advisories,
        for (final advisory in kept.advisories)
          if (!fetched.advisories.any((listed) => listed.id == advisory.id))
            advisory,
      ],
    ),
  );
}

enum UpdateFreshness {
  /// No good check yet.
  noData('no_data'),
  current('current'),

  /// The last good check is older than 7 days. The data may still be shown,
  /// marked stale, and is never shown as "up to date".
  stale('stale');

  const UpdateFreshness(this.wire);
  final String wire;
}

@immutable
class Staleness {
  const Staleness(this.freshness, {required this.installAllowed});

  final UpdateFreshness freshness;

  /// The last good check is at most 24 hours old.
  final bool installAllowed;
}

/// How old the last good check is, and what that allows. A check dated after
/// [now] (a clock that moved back) counts as just made.
Staleness staleness(DateTime? lastGoodCheck, DateTime now) {
  if (lastGoodCheck == null) {
    return const Staleness(UpdateFreshness.noData, installAllowed: false);
  }
  final age = now.difference(lastGoodCheck);
  final seconds = age.isNegative ? 0 : age.inSeconds;
  return Staleness(
    seconds > staleAfterDays * 24 * 3600
        ? UpdateFreshness.stale
        : UpdateFreshness.current,
    installAllowed: seconds <= installCheckMaxAgeHours * 3600,
  );
}
