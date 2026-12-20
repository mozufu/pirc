import 'package:flutter/foundation.dart';
import 'package:pirc_client/pirc_client.dart';

/// One confirmed handoff item that may show a label under its source message.
///
/// A label exists only for an `applied` handover whose source thread and
/// message are both known and match the thread being shown. A handover without
/// a recorded source (including earlier handovers) never shows a label, and
/// nothing here selects the newest message instead.
@immutable
class HandoffLabelEntry {
  const HandoffLabelEntry({
    required this.handoverId,
    required this.threadId,
    required this.messageId,
    required this.fromPotId,
    required this.toKind,
    required this.toPotId,
    required this.createdAt,
    required this.appliedAt,
    required this.revision,
    required this.kind,
    required this.ref,
    required this.title,
    this.backfill = false,
  });

  final String handoverId;
  final String threadId;
  final String messageId;
  final String? fromPotId;

  /// `pot` or `user`.
  final String toKind;
  final String? toPotId;
  final int createdAt;
  final int? appliedAt;
  final int revision;

  /// The moved item's kind (`work`, `responsibility`, `reminder` or
  /// `group_host`) and reference.
  final String kind;
  final String ref;

  /// The item's public label; for work it is the work title.
  final String title;

  /// True when this record was read by ID for an older loaded card rather
  /// than from the latest list; such a late response is history, not a new
  /// live confirmation, and must not replay its entrance.
  final bool backfill;

  bool get isWork => kind == 'work' && ref.isNotEmpty;
  bool get toPot => toKind == 'pot' && (toPotId ?? '').isNotEmpty;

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
          other.createdAt == createdAt &&
          other.appliedAt == appliedAt &&
          other.revision == revision &&
          other.kind == kind &&
          other.ref == ref &&
          other.title == title &&
          other.backfill == backfill;

  @override
  int get hashCode => Object.hash(
    handoverId,
    threadId,
    messageId,
    fromPotId,
    toKind,
    toPotId,
    createdAt,
    appliedAt,
    revision,
    kind,
    ref,
    title,
    backfill,
  );
}

/// The confirmed handoff labels of [threadId], oldest handover first, in the
/// handover's item order. Duplicate records for one handoff ID merge to the
/// latest revision first, before state, thread or source filtering, so a late
/// older applied copy can never revive a rejected or re-sourced handover.
/// Stopped items (those that did not move) show nothing.
List<HandoffLabelEntry> handoffLabelsForThread(
  Iterable<Handover> handovers, {
  required String threadId,
  bool backfill = false,
}) {
  if (threadId.isEmpty) return const [];
  final latestById = <String, Handover>{};
  for (final handover in handovers) {
    if (handover.id.isEmpty) continue;
    final previous = latestById[handover.id];
    if (previous == null || handover.revision >= previous.revision) {
      latestById[handover.id] = handover;
    }
  }
  final applied = <Handover>[];
  for (final handover in latestById.values) {
    if (handover.state != 'applied') continue;
    final sourceThread = handover.threadId;
    final sourceMessage = handover.messageId;
    if (sourceThread == null ||
        sourceThread.isEmpty ||
        sourceThread != threadId) {
      continue;
    }
    if (sourceMessage == null || sourceMessage.isEmpty) continue;
    applied.add(handover);
  }
  applied.sort((a, b) {
    final byTime = a.createdAt.compareTo(b.createdAt);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  });
  final entries = <HandoffLabelEntry>[];
  for (final handover in applied) {
    final seen = <String>{};
    for (final item in handover.items) {
      if (item.fit == 'stop') continue;
      final held = item.item;
      if (held.kind.isEmpty || held.ref.isEmpty) continue;
      if (!seen.add('${held.kind}:${held.ref}')) continue;
      entries.add(
        HandoffLabelEntry(
          handoverId: handover.id,
          threadId: threadId,
          messageId: handover.messageId!,
          fromPotId: handover.fromPotId,
          toKind: handover.to.kind,
          toPotId: handover.to.potId,
          createdAt: handover.createdAt,
          appliedAt: handover.appliedAt,
          revision: handover.revision,
          kind: held.kind,
          ref: held.ref,
          title: held.label,
          backfill: backfill,
        ),
      );
    }
  }
  return entries;
}

/// Confirmed labels of [threadId] grouped by their exact source message ID.
Map<String, List<HandoffLabelEntry>> handoffLabelsByMessage(
  Iterable<Handover> handovers, {
  required String threadId,
  bool backfill = false,
}) {
  final grouped = <String, List<HandoffLabelEntry>>{};
  for (final entry in handoffLabelsForThread(
    handovers,
    threadId: threadId,
    backfill: backfill,
  )) {
    (grouped[entry.messageId] ??= []).add(entry);
  }
  return grouped;
}
