import 'package:flutter/foundation.dart';
import 'package:pirc_client/pirc_client.dart';

/// Whether a message's own `handovers` may be drawn as labels.
///
/// The label exists only when the Gateway announces `features.messageHandovers`
/// as usable (supported and enabled) at version 1 or later. An older or
/// malformed capability shows no label at all.
bool messageHandoversSupported(Capabilities? capabilities) {
  final feature = capabilities?.messageHandovers;
  if (feature == null || !feature.usable) return false;
  final version = feature.version;
  return version != null && version >= 1;
}

/// One confirmed handoff item that may show a label under its source message.
///
/// A label exists only for an `applied` handover that a message itself carries
/// in `ThreadMessage.handovers` (`features.messageHandovers`). A handover
/// without a recorded source belongs to no message and shows no label; nothing
/// here selects the latest message or scans the owner-wide handover list.
@immutable
class HandoffLabelEntry {
  const HandoffLabelEntry({
    required this.handoverId,
    required this.threadId,
    required this.messageId,
    required this.fromPotId,
    required this.toKind,
    required this.toPotId,
    this.toName,
    required this.appliedAt,
    required this.kind,
    required this.ref,
    required this.title,
  });

  final String handoverId;
  final String threadId;
  final String messageId;
  final String? fromPotId;

  /// `pot` or `user`.
  final String toKind;
  final String? toPotId;

  /// The receiver's name, once that pot is deleted.
  final String? toName;
  final int appliedAt;

  /// The moved item's kind (`work`, `responsibility`, `reminder` or
  /// `group_host`) and reference.
  final String kind;
  final String ref;

  /// The item's public label; for work it is the work title.
  final String title;

  bool get isWork => kind == 'work' && ref.isNotEmpty;

  /// A pot receiver that still exists.
  bool get toPot => toKind == 'pot' && (toPotId ?? '').isNotEmpty;

  /// `toKind == pot` with no `toPotId`: the receiving pot was deleted. The
  /// label stays, without an avatar, under the recorded [toName] if any.
  bool get receiverDeleted => toKind == 'pot' && (toPotId ?? '').isEmpty;

  /// Stable identity across refreshes and backfill pages.
  String get key => '$handoverId:$kind:$ref';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HandoffLabelEntry &&
          other.handoverId == handoverId &&
          other.threadId == threadId &&
          other.messageId == messageId &&
          other.fromPotId == fromPotId &&
          other.toKind == toKind &&
          other.toPotId == toPotId &&
          other.toName == toName &&
          other.appliedAt == appliedAt &&
          other.kind == kind &&
          other.ref == ref &&
          other.title == title;

  @override
  int get hashCode => Object.hash(
    handoverId,
    threadId,
    messageId,
    fromPotId,
    toKind,
    toPotId,
    toName,
    appliedAt,
    kind,
    ref,
    title,
  );
}

/// Confirmed handoff labels of one exact message, oldest handover first by
/// `appliedAt`, preserving the Gateway's item order for one handover.
///
/// Only [ThreadMessage.handovers] is read: no list lookup, fuzzy match or
/// fallback to another message. A stopped item (`fit == stop`), an item with
/// an empty kind or ref, and a handover that is not applied show nothing.
/// Duplicate items of one handover are dropped; the same kind/ref moved by
/// another handover is its own label because the key includes the handover ID.
List<HandoffLabelEntry> handoffLabelsForMessage(
  ThreadMessage message, {
  bool enabled = true,
}) {
  if (!enabled) return const [];
  final handovers = message.handovers;
  if (handovers.isEmpty) return const [];
  final ordered = [
    for (var index = 0; index < handovers.length; index++)
      (index, handovers[index]),
  ];
  ordered.sort((a, b) {
    final byTime = a.$2.appliedAt.compareTo(b.$2.appliedAt);
    return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
  });
  final entries = <HandoffLabelEntry>[];
  final seen = <String>{};
  for (final (_, handover) in ordered) {
    if (handover.id.isEmpty || handover.state != 'applied') continue;
    for (final item in handover.items) {
      if (item.fit == 'stop') continue;
      if (item.kind.isEmpty || item.ref.isEmpty) continue;
      final key = '${handover.id}:${item.kind}:${item.ref}';
      if (!seen.add(key)) continue;
      entries.add(
        HandoffLabelEntry(
          handoverId: handover.id,
          threadId: message.threadId,
          messageId: message.id,
          fromPotId: handover.fromPotId,
          toKind: handover.toKind,
          toPotId: handover.toPotId,
          toName: handover.toName,
          appliedAt: handover.appliedAt,
          kind: item.kind,
          ref: item.ref,
          title: item.label,
        ),
      );
    }
  }
  return entries;
}
