import 'package:meta/meta.dart';

import '../events/hint_stream.dart' show baseHintKinds;
import '../json.dart';

/// One optional gateway feature (`features.<name>`).
@immutable
class Feature {
  const Feature({
    this.supported = false,
    this.enabled = false,
    this.version,
    this.extra = const {},
  });

  factory Feature.fromJson(Object? json) {
    final map = object(json) ?? const {};
    return Feature(
      supported: map['supported'] == true,
      enabled: map['enabled'] == true,
      version: _version(map['version']),
      extra: {
        for (final entry in map.entries)
          if (!const {'supported', 'enabled', 'version'}.contains(entry.key))
            entry.key: entry.value,
      },
    );
  }

  final bool supported;
  final bool enabled;
  final int? version;

  /// Feature-specific fields, e.g. `attachmentRetentionDays` for first send.
  final Map<String, Object?> extra;

  bool get usable => supported && enabled;
}

/// A feature version is a whole number; anything else is malformed and counts
/// as absent.
int? _version(Object? value) => switch (value) {
  int() => value,
  double() when value.isFinite && value == value.truncateToDouble() =>
    value.toInt(),
  _ => null,
};

/// `GET /api/capabilities`.
@immutable
class Capabilities {
  const Capabilities({
    required this.apiVersion,
    this.serverVersion,
    this.accountUser,
    this.features = const {},
    this.hintKinds,
  });

  factory Capabilities.fromJson(Object? json) => Capabilities(
    apiVersion: number(field(json, 'apiVersion')) ?? 0,
    serverVersion: text(field(field(json, 'server'), 'version')),
    accountUser: str(field(field(json, 'account'), 'user')),
    features: {
      for (final entry in (object(field(json, 'features')) ?? const {}).entries)
        entry.key: Feature.fromJson(entry.value),
    },
    hintKinds: array(field(json, 'hintKinds'))?.whereType<String>().toSet(),
  );

  final int apiVersion;
  final String? serverVersion;

  /// The signed-in account; sent back as `x-pirc-account`.
  final String? accountUser;
  final Map<String, Feature> features;

  /// The kinds `/api/hints` takes as flags, or `null` when the Gateway does
  /// not say (one older than the field).
  final Set<String>? hintKinds;

  /// The part of [wanted] this Gateway takes. A Gateway refuses a kind it
  /// does not know, so a newer app asks only for what the Gateway lists, or,
  /// when it lists nothing, for the kinds every Gateway knows
  /// ([baseHintKinds]).
  Set<String> hintKindsFor(Set<String> wanted) {
    final known = hintKinds ?? baseHintKinds;
    final asked = wanted.intersection(known);
    return asked.isEmpty ? wanted.intersection(baseHintKinds) : asked;
  }

  Feature get firstSend => features['firstSend'] ?? const Feature();
  Feature get pots => features['pots'] ?? const Feature();

  /// The notes of each repository (`/api/memory/projects`).
  Feature get projectMemory => features['projectMemory'] ?? const Feature();

  /// Replies of a pot in a thread: their phases, the stop of a direct
  /// thread's reply and the `thread_replies_changed` hint. Without it, show
  /// only the messages and hide the stop.
  Feature get threadReplies => features['threadReplies'] ?? const Feature();

  /// Verification checks (P79): a project's declared checks, the rounds of a
  /// run, `run.verification` of a snapshot, checking again and the
  /// `run_checks_changed` hint. Without it, a run shows no verification and
  /// the app offers no checks. A host without checks (an older node) is
  /// reported by the Gateway as `unknown` with the reason `hostUnsupported`.
  Feature get runChecks => features['runChecks'] ?? const Feature();

  /// Whether the Gateway has verification checks (`features.runChecks`
  /// version 1 or later). A missing, below 1 or malformed version counts as
  /// no.
  bool get supportsRunChecks {
    final version = runChecks.version;
    return runChecks.usable && version != null && version >= 1;
  }

  /// Going on in a conversation whose transcript is missing
  /// (`POST /api/sessions/{id}/transcript`).
  Feature get transcriptRecovery =>
      features['transcriptRecovery'] ?? const Feature();

  /// Whether the Gateway has that request (`features.transcriptRecovery`
  /// version 1 or later). A missing, below 1 or malformed version counts as
  /// no.
  bool get recoversTranscripts {
    final version = transcriptRecovery.version;
    return transcriptRecovery.usable && version != null && version >= 1;
  }

  /// `keepalive=1` on an event socket: the Gateway then sends a frame at least
  /// every 30 seconds, so a connection with none is dead
  /// (`features.socketKeepalive`).
  Feature get socketKeepalive => features['socketKeepalive'] ?? const Feature();

  /// Whether the Gateway sends those frames. A missing, below 1 or malformed
  /// version counts as no.
  bool get sendsKeepalives {
    final version = socketKeepalive.version;
    return socketKeepalive.usable && version != null && version >= 1;
  }

  /// `remove_queued`, and the messages a session reports as not sent.
  Feature get queueActions => features['queueActions'] ?? const Feature();

  /// A message of `GET /api/threads/{id}/messages` carries `handovers`, the
  /// confirmed handovers made from it. Without it, no message shows a handoff
  /// label.
  Feature get messageTakeBack => features['messageTakeBack'] ?? const Feature();
  Feature get messageHandovers =>
      features['messageHandovers'] ?? const Feature();

  /// `GET /api/nodes` also lists the nodes that went offline since the Gateway
  /// started, with `online: false` (P77). Without it, only connected nodes are
  /// listed and an app that wants to name an offline one keeps its own record.
  Feature get offlineNodes => features['offlineNodes'] ?? const Feature();

  /// Whether the Gateway lists offline nodes (`features.offlineNodes`
  /// version 1 or later). A missing, below 1 or malformed version counts as
  /// no.
  bool get listsOfflineNodes {
    final version = offlineNodes.version;
    return offlineNodes.usable && version != null && version >= 1;
  }

  /// Whether `GET /api/activity` lists the entries about updates of pirc
  /// when asked with `includeUpdates=1` (`features.updateActivity` version 1
  /// or later).
  bool get listsUpdateActivity {
    final feature = features['updateActivity'] ?? const Feature();
    final version = feature.version;
    return feature.usable && version != null && version >= 1;
  }

  /// `GET /api/pending-proposals`, the Gateway's own waiting confirmations,
  /// and the `proposals_changed` hint.
  Feature get pendingProposals =>
      features['pendingProposals'] ?? const Feature();

  /// Whether the Gateway lists its waiting confirmations
  /// (`features.pendingProposals` version 1 or later). A missing, below 1 or
  /// malformed version counts as no.
  bool get listsPendingProposals {
    final version = pendingProposals.version;
    return pendingProposals.usable && version != null && version >= 1;
  }

  /// Work conversations that run the user's own, installed Claude Code: the
  /// switch (`/api/claude-code`, which `enabled` reports) and each node's
  /// state. Without it, the app shows nothing of it.
  Feature get claudeCode => features['claudeCode'] ?? const Feature();

  /// Whether the Gateway has Claude Code conversations
  /// (`features.claudeCode` version 1 or later), whether switched on or not.
  /// A missing, below 1 or malformed version counts as no.
  bool get supportsClaudeCode {
    final version = claudeCode.version;
    return claudeCode.supported && version != null && version >= 1;
  }

  /// Work conversations that run the user's own, installed Antigravity CLI:
  /// the switch (`/api/antigravity`) and each node's state. Without it, the
  /// app shows nothing of it.
  Feature get antigravity => features['antigravity'] ?? const Feature();

  /// Whether the Gateway has Antigravity conversations
  /// (`features.antigravity` version 1 or later), whether switched on or not.
  bool get supportsAntigravity {
    final version = antigravity.version;
    return antigravity.supported && version != null && version >= 1;
  }

  /// Whether a prepared recovery copy can be removed
  /// (`features.checkpointRelease` version 1 or later).
  bool get supportsCheckpointRelease {
    final feature = features['checkpointRelease'] ?? const Feature();
    final version = feature.version;
    return feature.usable && version != null && version >= 1;
  }

  /// The owner's command domains (`/api/pots/settings/command-domains`).
  /// Without it, the app offers no list to edit.
  Feature get potCommandDomains =>
      features['potCommandDomains'] ?? const Feature();

  /// Whether the Gateway keeps command domains (`features.potCommandDomains`
  /// version 1 or later). A missing, below 1 or malformed version counts as
  /// no.
  bool get supportsPotCommandDomains {
    final version = potCommandDomains.version;
    return potCommandDomains.usable && version != null && version >= 1;
  }

  /// Whether a write may send `profile.appearance` (`features.pots` version 2
  /// or later). A missing, below 2 or malformed version counts as unsupported,
  /// so callers omit the field.
  bool get supportsPotAppearance {
    final version = pots.version;
    return version != null && version >= 2;
  }

  Feature get potNoLimits => features['potNoLimits'] ?? const Feature();

  /// Whether both of a pot's limits may be turned off, saved with
  /// `confirmNoLimits` (`features.potNoLimits` version 1 or later). A
  /// missing, below 1 or malformed version counts as no.
  bool get supportsPotNoLimits {
    final version = potNoLimits.version;
    return potNoLimits.usable && version != null && version >= 1;
  }

  Feature get potAnswerLength => features['potAnswerLength'] ?? const Feature();

  /// Whether a pot has `profile.answerLength` (`features.potAnswerLength`
  /// version 1 or later). A missing, below 1 or malformed version counts as
  /// no.
  bool get supportsPotAnswerLength {
    final version = potAnswerLength.version;
    return potAnswerLength.usable && version != null && version >= 1;
  }

  Feature get hostFolders => features['hostFolders'] ?? const Feature();

  /// Whether the Gateway shows the folders of a host and lets the host make
  /// one for a new project (`features.hostFolders` version 1 or later, P90).
  bool get showsHostFolders {
    final version = hostFolders.version;
    return hostFolders.usable && version != null && version >= 1;
  }

  Feature get standaloneWork => features['standaloneWork'] ?? const Feature();

  /// Whether the Gateway knows Work without a project
  /// (`features.standaloneWork` version 1 or later, P90).
  bool get hasStandaloneWork {
    final version = standaloneWork.version;
    return standaloneWork.usable && version != null && version >= 1;
  }

  Feature get largeFiles => features['largeFiles'] ?? const Feature();

  /// Whether files of Work travel in pieces and can be saved
  /// (`features.largeFiles` version 1 or later, P91).
  bool get takesLargeFiles {
    final version = largeFiles.version;
    return largeFiles.usable && version != null && version >= 1;
  }

  /// The largest file of Work that [takesLargeFiles] allows.
  int get maxFileBytes =>
      (largeFiles.extra['maxBytes'] as num?)?.toInt() ?? 100 * 1024 * 1024;

  /// The size of a piece of a file that is sent.
  int get filePieceBytes =>
      (largeFiles.extra['pieceBytes'] as num?)?.toInt() ?? 1024 * 1024;

  Feature get chatFiles => features['chatFiles'] ?? const Feature();

  /// Whether messages of Chat carry files (`features.chatFiles` version 1 or
  /// later, P91).
  bool get takesChatFiles {
    final version = chatFiles.version;
    return chatFiles.usable && version != null && version >= 1;
  }

  /// The largest file of Chat.
  int get maxChatFileBytes =>
      (chatFiles.extra['maxBytes'] as num?)?.toInt() ?? 100 * 1024 * 1024;

  /// How many files a message of Chat has at most.
  int get maxChatFiles => (chatFiles.extra['maxFiles'] as num?)?.toInt() ?? 16;

  Feature get filesPage => features['filesPage'] ?? const Feature();

  /// Whether every file can be listed and the space for those of Chat be
  /// changed (`features.filesPage` version 1 or later, P91).
  bool get listsFiles {
    final version = filesPage.version;
    return filesPage.usable && version != null && version >= 1;
  }

  Feature get workspaceRemoval =>
      features['workspaceRemoval'] ?? const Feature();

  /// Whether removing a project also frees its place on the host, now or when
  /// the host is back (`features.workspaceRemoval` version 1 or later).
  bool get freesRemovedProjects {
    final version = workspaceRemoval.version;
    return workspaceRemoval.usable && version != null && version >= 1;
  }

  Feature get trash => features['trash'] ?? const Feature();

  /// Whether what is deleted stays in the trash for a time and can be brought
  /// back (`features.trash` version 1 or later, P86). Otherwise deleting is
  /// final.
  bool get keepsTrash {
    final version = trash.version;
    return trash.usable && version != null && version >= 1;
  }

  Feature get customColors => features['customColors'] ?? const Feature();

  /// Whether a pot, a group and the user may have any colour beside the given
  /// ones (`features.customColors` version 1 or later, P100).
  bool get supportsCustomColors {
    final version = customColors.version;
    return customColors.usable && version != null && version >= 1;
  }

  Feature get potCreationId => features['potCreationId'] ?? const Feature();

  /// Whether creating a pot or a group takes `creationId`, so that sending a
  /// form again makes nothing twice (`features.potCreationId` version 1 or
  /// later). A missing, below 1 or malformed version counts as no.
  bool get supportsPotCreationId {
    final version = potCreationId.version;
    return potCreationId.usable && version != null && version >= 1;
  }

  Feature get providerNoEndEvent =>
      features['providerNoEndEvent'] ?? const Feature();

  /// Whether a provider takes `noEndEvent` (`features.providerNoEndEvent`
  /// version 1 or later). A missing, below 1 or malformed version counts as no.
  bool get supportsProviderNoEndEvent {
    final version = providerNoEndEvent.version;
    return providerNoEndEvent.usable && version != null && version >= 1;
  }

  Feature get providerModelPrices =>
      features['providerModelPrices'] ?? const Feature();

  /// Whether a provider takes a `cost` on each model
  /// (`features.providerModelPrices` version 1 or later). A missing, below 1
  /// or malformed version counts as no.
  bool get supportsProviderModelPrices {
    final version = providerModelPrices.version;
    return providerModelPrices.usable && version != null && version >= 1;
  }

  /// Whether the Gateway says device addresses do not reach it
  /// (`features.pairing.clientAddress` exactly false). The open pairing
  /// requests are then limited together rather than per address.
  bool get hidesPairingClientAddress =>
      features['pairing']?.extra['clientAddress'] == false;

  Feature get usageZoneOffset => features['usageZoneOffset'] ?? const Feature();

  /// Whether usage is asked for in a fixed offset
  /// (`features.usageZoneOffset` version 1 or later). A missing, below 1 or
  /// malformed version counts as no.
  bool get supportsUsageZoneOffset {
    final version = usageZoneOffset.version;
    return usageZoneOffset.usable && version != null && version >= 1;
  }

  Feature get environmentSwitching =>
      features['environmentSwitching'] ?? const Feature();

  /// What the owner asks of agents: `GET|PUT /api/agent-preferences`.
  Feature get agentPreferences =>
      features['agentPreferences'] ?? const Feature();

  /// Whether the Gateway keeps the language of replies for each user
  /// (`features.agentPreferences` version 3 or later). A missing, below 3 or
  /// malformed version counts as no.
  bool get supportsReplyLanguage {
    final version = agentPreferences.version;
    return agentPreferences.usable && version != null && version >= 3;
  }

  /// Whether the Gateway keeps the share of the context window at which
  /// conversations are compacted (`features.agentPreferences` version 2 or
  /// later). A missing, below 2 or malformed version counts as no.
  bool get supportsCompactionPercent {
    final version = agentPreferences.version;
    return agentPreferences.usable && version != null && version >= 2;
  }
}
