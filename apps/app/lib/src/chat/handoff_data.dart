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

  bool get isWork => kind == 'work' && ref.isNotEmpty;
  bool get toPot => toKind == 'pot' && (toPotId ?? '').isNotEmpty;

  /// Stable identity across refreshes and backfill pages.
  String get key => '$handoverId:$kind:$ref';
}

/// The confirmed handoff labels of [threadId], oldest handover first, in the
/// handover's item order. Duplicate occurrences of one handoff ID merge to its
/// latest revision, and stopped items (those that did not move) show nothing.
List<HandoffLabelEntry> handoffLabelsForThread(
  Iterable<Handover> handovers, {
  required String threadId,
}) {
  if (threadId.isEmpty) return const [];
  final byId = <String, Handover>{};
  for (final handover in handovers) {
    if (handover.id.isEmpty || handover.state != 'applied') continue;
    final sourceThread = handover.threadId;
    final sourceMessage = handover.messageId;
    if (sourceThread == null ||
        sourceThread.isEmpty ||
        sourceThread != threadId) {
      continue;
    }
    if (sourceMessage == null || sourceMessage.isEmpty) continue;
    final previous = byId[handover.id];
    if (previous == null || handover.revision >= previous.revision) {
      byId[handover.id] = handover;
    }
  }
  final ordered = byId.values.toList()
    ..sort((a, b) {
      final byTime = a.createdAt.compareTo(b.createdAt);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });
  final entries = <HandoffLabelEntry>[];
  for (final handover in ordered) {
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
}) {
  final grouped = <String, List<HandoffLabelEntry>>{};
  for (final entry in handoffLabelsForThread(handovers, threadId: threadId)) {
    (grouped[entry.messageId] ??= []).add(entry);
  }
  return grouped;
}
