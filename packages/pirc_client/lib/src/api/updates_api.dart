import 'dart:convert';

import 'package:meta/meta.dart';

import '../api_client.dart';
import '../json.dart';
import '../release_info/index.dart';
import '../release_info/offers.dart' as offers;
import '../release_info/offers.dart'
    show GithubRelease, UpdateFreshness, matchingAdvisories;
import '../release_info/release_file.dart';
import '../release_info/version.dart';

/// What a Gateway or node reported about itself; any field may be missing (a
/// node built before M10 step 1 reports nothing: "version unknown").
@immutable
class HostVersion {
  const HostVersion({
    this.version,
    this.platform,
    this.schema,
    this.installKind,
  });

  /// The reported version, or null when it is missing or not a release version.
  final ReleaseVersion? version;
  final String? platform;
  final int? schema;

  /// `archive`, `nix`, `docker` or `source`; another name is kept as is.
  final String? installKind;

  static HostVersion _fromJson(Object? json) => HostVersion(
    version: _version(str(field(json, 'version'))),
    platform: str(field(json, 'platform')),
    schema: number(field(json, 'schema')),
    installKind: str(field(json, 'installKind')),
  );
}

/// The Gateway's part of `GET /api/updates`.
@immutable
class UpdatesGateway {
  const UpdatesGateway({
    required this.host,
    this.apiVersion,
    this.nodeProtocol,
    this.webService = false,
  });

  final HostVersion host;
  final int? apiVersion;
  final int? nodeProtocol;

  /// The install serves the Web app itself (the Compose `web` service), at the
  /// Gateway's version.
  final bool webService;
}

/// Whether a node's host Chromium meets its release's minimum (P53).
enum ChromiumStatus {
  /// The minimum or newer.
  ok('ok'),

  /// Older: the node's browser tools fail.
  tooOld('too_old'),

  /// The version could not be read; treated as too old.
  unknown('unknown'),

  /// No Chromium was found, or the browser is turned off.
  unavailable('unavailable');

  const ChromiumStatus(this.wire);
  final String wire;
}

/// The host Chromium a node reported (P53).
@immutable
class NodeChromium {
  const NodeChromium({required this.status, this.version, this.minimum});

  final ChromiumStatus status;

  /// The Chromium's version, when it could be read.
  final String? version;

  /// The oldest Chromium the node's release starts.
  final String? minimum;

  /// The browser tools are off on this node for its Chromium.
  bool get blocked =>
      status == ChromiumStatus.tooOld || status == ChromiumStatus.unknown;

  /// Null when the report is missing or of a status this app does not know.
  static NodeChromium? _fromJson(Object? json) {
    final wire = str(field(json, 'status'));
    for (final status in ChromiumStatus.values) {
      if (status.wire == wire) {
        return NodeChromium(
          status: status,
          version: str(field(json, 'version')),
          minimum: str(field(json, 'minimum')),
        );
      }
    }
    return null;
  }
}

/// A connected node and what it reported.
@immutable
class UpdatesNode {
  const UpdatesNode({
    required this.id,
    required this.role,
    required this.host,
    this.chromium,
    this.participant = false,
    this.manualUpdate = false,
  });

  final String id;

  /// `node` or `chat`.
  final String role;
  final HostVersion host;

  /// The node's host Chromium; null from a node that does not report it.
  final NodeChromium? chromium;

  /// An updater on the node's host takes part in the Gateway's plans (P48).
  final bool participant;

  /// The node is updated by hand: nothing on its host takes part, and the
  /// Gateway's plan does not reach it (a chat node on the Gateway's own
  /// host is covered by the plan and is never listed so).
  final bool manualUpdate;

  /// The component advisories name this node by; null for a role this app
  /// does not know, which matches nothing.
  ReleaseComponent? get component => switch (role) {
    'chat' => ReleaseComponent.chat,
    'node' => ReleaseComponent.node,
    _ => null,
  };
}

/// The Gateway-wide settings of update checks.
@immutable
class UpdateSettings {
  const UpdateSettings({
    this.checkForUpdates = true,
    this.alsoOfferPrereleases = false,
    this.revision = 0,
  });

  final bool checkForUpdates;

  /// **Also offer pre-releases** (P52).
  final bool alsoOfferPrereleases;
  final int revision;

  static UpdateSettings _fromJson(Object? json) => UpdateSettings(
    checkForUpdates: field(json, 'checkForUpdates') != false,
    alsoOfferPrereleases: field(json, 'alsoOfferPrereleases') == true,
    revision: number(field(json, 'revision')) ?? 0,
  );
}

/// The state of the Gateway's checks.
@immutable
class UpdateCheck {
  const UpdateCheck({
    this.lastAttemptAt,
    this.lastGoodAt,
    this.result,
    this.nextCheckAt,
    this.freshness = UpdateFreshness.noData,
    this.installAllowed = false,
  });

  final DateTime? lastAttemptAt;
  final DateTime? lastGoodAt;

  /// `ok`, or why the last check could not be used (`unreachable`,
  /// `http_error`, …); null before the first check.
  final String? result;

  /// Null while checks are off.
  final DateTime? nextCheckAt;
  final UpdateFreshness freshness;
  final bool installAllowed;

  /// The last check could not be used.
  bool get failed => result != null && result != 'ok';

  static UpdateCheck _fromJson(Object? json) => UpdateCheck(
    lastAttemptAt: _time(field(json, 'lastAttemptAt')),
    lastGoodAt: _time(field(json, 'lastGoodAt')),
    result: str(field(json, 'result')),
    nextCheckAt: _time(field(json, 'nextCheckAt')),
    freshness: UpdateFreshness.values.firstWhere(
      (freshness) => freshness.wire == str(field(json, 'freshness')),
      orElse: () => UpdateFreshness.noData,
    ),
    installAllowed: field(json, 'installAllowed') == true,
  );
}

/// A newer version the Gateway's check found consistent.
@immutable
class UpdateOffer {
  const UpdateOffer({
    required this.version,
    required this.tag,
    required this.publishedAt,
    required this.readyAt,
    this.deprecated = false,
    this.prerelease = false,
    this.waitHours = offers.waitHours,
    this.ready = false,
  });

  final ReleaseVersion version;
  final String tag;
  final bool deprecated;
  final bool prerelease;

  /// GitHub's `published_at`.
  final DateTime publishedAt;
  final int waitHours;

  /// When the waiting period ends.
  final DateTime readyAt;

  /// The waiting period is over.
  final bool ready;

  /// The exact release page; always under the repository's releases.
  String get url => releasePageUrl(tag);

  static UpdateOffer? _fromJson(Object? json) {
    final version = _version(str(field(json, 'version')));
    final tag = str(field(json, 'tag'));
    final publishedAt = _timestamp(str(field(json, 'publishedAt')));
    final readyAt = _timestamp(str(field(json, 'readyAt')));
    if (version == null ||
        tag == null ||
        !_tag.hasMatch(tag) ||
        publishedAt == null ||
        readyAt == null) {
      return null;
    }
    return UpdateOffer(
      version: version,
      tag: tag,
      deprecated: field(json, 'deprecated') == true,
      prerelease: field(json, 'prerelease') == true,
      publishedAt: publishedAt,
      waitHours: number(field(json, 'waitHours')) ?? offers.waitHours,
      readyAt: readyAt,
      ready: field(json, 'ready') == true,
    );
  }
}

/// `GET /api/updates`: what this installation runs and what the Gateway's
/// update checks found (plans/updates.md step 1). The route is exempt from
/// the client version check, so an app of another API version reads it too:
/// a field that is missing or does not read counts as no data, never as an
/// error.
@immutable
class UpdatesReport {
  const UpdatesReport({
    required this.gateway,
    this.nodes = const [],
    this.settings = const UpdateSettings(),
    this.check = const UpdateCheck(),
    this.index,
    this.needsNewerVersion = false,
    this.releaseFiles = const {},
    this.releaseGithub = const {},
    this.offers = const [],
    this.notInstallable = const [],
  });

  factory UpdatesReport.fromJson(Object? json) {
    final gateway = field(json, 'gateway');
    ParsedReleaseIndex? index;
    // The Gateway accepted the index; one this app cannot read (a newer
    // format) needs a newer app.
    var unreadable = false;
    final rawIndex = field(json, 'index');
    if (rawIndex is Map) {
      try {
        index = parseReleaseIndex(jsonEncode(rawIndex));
      } on ReleaseInfoException {
        unreadable = true;
      }
    }
    final files = <String, ReleaseFile>{};
    final github = <String, GithubRelease>{};
    for (final release in array(field(json, 'releases')) ?? const []) {
      final tag = str(field(release, 'tag'));
      final file = field(release, 'file');
      if (tag == null || file is! Map) continue;
      try {
        files[tag] = parseReleaseFile(jsonEncode(file));
      } on ReleaseInfoException {
        // A release file of a newer format: its version is still listed by
        // the index, only its details are unknown here.
        continue;
      }
      final published = _timestamp(
        str(field(field(release, 'github'), 'publishedAt')),
      );
      if (published != null) {
        github[tag] = GithubRelease(
          immutable: field(field(release, 'github'), 'immutable') == true,
          prerelease: field(field(release, 'github'), 'prerelease') == true,
          publishedAt: published,
        );
      }
    }
    return UpdatesReport(
      gateway: UpdatesGateway(
        host: HostVersion._fromJson(gateway),
        apiVersion: number(field(gateway, 'apiVersion')),
        nodeProtocol: number(field(gateway, 'nodeProtocol')),
        webService: field(gateway, 'webService') == true,
      ),
      nodes: [
        for (final node in array(field(json, 'nodes')) ?? const [])
          if (str(field(node, 'id')) case final id?)
            UpdatesNode(
              id: id,
              role: str(field(node, 'role')) ?? 'node',
              host: HostVersion._fromJson(node),
              chromium: NodeChromium._fromJson(field(node, 'chromium')),
              participant: field(node, 'participant') == true,
              manualUpdate: field(node, 'manualUpdate') == true,
            ),
      ],
      settings: UpdateSettings._fromJson(field(json, 'settings')),
      check: UpdateCheck._fromJson(field(json, 'check')),
      index: index,
      needsNewerVersion:
          unreadable ||
          field(json, 'needsNewerVersion') == true ||
          (index?.needsNewerVersion ?? false),
      releaseFiles: files,
      releaseGithub: github,
      offers: [
        for (final offer in array(field(json, 'offers')) ?? const [])
          ?UpdateOffer._fromJson(offer),
      ]..sort((a, b) => b.version.compareTo(a.version)),
      notInstallable: [
        for (final refused in array(field(json, 'refused')) ?? const [])
          if (str(field(refused, 'reason')) == 'no_upgrade_path')
            ?str(field(refused, 'version')),
      ],
    );
  }

  /// Newer versions this installation cannot upgrade to from its database.
  final List<String> notInstallable;

  final UpdatesGateway gateway;
  final List<UpdatesNode> nodes;
  final UpdateSettings settings;
  final UpdateCheck check;

  /// The accepted index; null before the first good check.
  final ParsedReleaseIndex? index;

  /// The index holds something the Gateway or this app does not know.
  final bool needsNewerVersion;

  /// The release files of newer versions and of the Gateway's own version
  /// (P71), by tag.
  final Map<String, ReleaseFile> releaseFiles;

  /// What GitHub's API reported for each of [releaseFiles], by tag; a release
  /// without a readable answer has none.
  final Map<String, GithubRelease> releaseGithub;

  /// Consistent newer versions, newest first.
  final List<UpdateOffer> offers;

  /// The index entry of [version], if the index lists it.
  ReleaseEntry? entryFor(ReleaseVersion version) {
    for (final entry in index?.index.releases ?? const <ReleaseEntry>[]) {
      if (entry.version.compareTo(version) == 0) return entry;
    }
    return null;
  }

  /// The active advisories that apply to this app ([app] at [appVersion]),
  /// the Gateway, the Web app the install serves and each connected node, each
  /// with what it applies to. A host whose version is unknown matches nothing.
  List<AdvisoryMatch> matches({
    required ReleaseComponent app,
    required ReleaseVersion appVersion,
  }) {
    final index = this.index?.index;
    if (index == null) return const [];
    final found = <AdvisoryMatch>[];
    void add(ReleaseComponent component, ReleaseVersion? version, Subject s) {
      if (version == null) return;
      for (final advisory in matchingAdvisories(index, [component], version)) {
        final known = found.where((match) => match.advisory.id == advisory.id);
        if (known.isEmpty) {
          found.add(AdvisoryMatch(advisory, [s]));
        } else {
          known.first.subjects.add(s);
        }
      }
    }

    add(app, appVersion, const Subject.app());
    add(
      ReleaseComponent.gateway,
      gateway.host.version,
      const Subject.gateway(),
    );
    // Seen from the Web app itself, that is "this app", matched above.
    if (gateway.webService && app != ReleaseComponent.appWeb) {
      add(
        ReleaseComponent.appWeb,
        gateway.host.version,
        const Subject.webApp(),
      );
    }
    for (final node in nodes) {
      if (node.component case final component?) {
        add(component, node.host.version, Subject.node(node.id));
      }
    }
    return found;
  }
}

/// What an advisory applies to: this app, the Gateway, the Web app the install
/// serves or a node.
@immutable
class Subject {
  const Subject.app() : kind = SubjectKind.app, nodeId = null;
  const Subject.gateway() : kind = SubjectKind.gateway, nodeId = null;
  const Subject.webApp() : kind = SubjectKind.webApp, nodeId = null;
  const Subject.node(String this.nodeId) : kind = SubjectKind.node;

  final SubjectKind kind;
  final String? nodeId;

  @override
  bool operator ==(Object other) =>
      other is Subject && other.kind == kind && other.nodeId == nodeId;

  @override
  int get hashCode => Object.hash(kind, nodeId);
}

enum SubjectKind { app, gateway, webApp, node }

/// An advisory and the hosts it applies to.
class AdvisoryMatch {
  AdvisoryMatch(this.advisory, this.subjects);

  final Advisory advisory;
  final List<Subject> subjects;

  /// Shown as a banner on the Chat and Work tabs.
  bool get urgent =>
      advisory.action == AdvisoryAction.updateNow ||
      advisory.severity == AdvisorySeverity.high ||
      advisory.severity == AdvisorySeverity.critical;
}

/// `GET /api/updates`, `PATCH /api/updates/settings`, `POST
/// /api/updates/check`.
class UpdatesApi {
  const UpdatesApi(this.api);
  final ApiClient api;

  Future<UpdatesReport> read() async =>
      UpdatesReport.fromJson(await api.get('/api/updates'));

  /// Changes the given settings; a stale [revision] is answered 409.
  Future<UpdateSettings> updateSettings({
    required int revision,
    bool? checkForUpdates,
    bool? alsoOfferPrereleases,
  }) async => UpdateSettings._fromJson(
    field(
      await api.patch('/api/updates/settings', {
        'revision': revision,
        'checkForUpdates': ?checkForUpdates,
        'alsoOfferPrereleases': ?alsoOfferPrereleases,
      }),
      'settings',
    ),
  );

  /// Checks now; at most once a minute (429 otherwise).
  Future<UpdatesReport> checkNow() async =>
      UpdatesReport.fromJson(await api.post('/api/updates/check'));
}

final _tag = RegExp(r'^v[0-9A-Za-z.+-]+$');

ReleaseVersion? _version(String? text) {
  if (text == null) return null;
  try {
    return ReleaseVersion.parse(text);
  } on FormatException {
    return null;
  }
}

/// Milliseconds since the epoch; a value no date can hold counts as none.
DateTime? _time(Object? millis) => switch (number(millis)) {
  final ms? when ms >= -8640000000000000 && ms <= 8640000000000000 =>
    DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
  _ => null,
};

DateTime? _timestamp(String? text) {
  if (text == null) return null;
  try {
    return parseReleaseTimestamp(text);
  } on FormatException {
    return null;
  }
}
