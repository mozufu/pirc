import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../connection/data.dart';
import 'handoff_data.dart';
import 'thread_data.dart';

/// The handoff input of one thread: its ID plus the distinct [HandoverCard]
/// IDs present in the loaded messages.
///
/// Cards are the only source IDs the app knows for older handovers that fell
/// out of the Gateway's latest-200 list. Nothing here invents an ID for a
/// message without a card.
@immutable
class ThreadHandoffKey {
  const ThreadHandoffKey({required this.threadId, required this.cardIds});

  factory ThreadHandoffKey.of({
    required String threadId,
    required Iterable<ThreadMessage> messages,
  }) {
    final seen = <String>{};
    final ids = <String>[];
    for (final message in messages) {
      final card = message.card;
      if (card is! HandoverCard) continue;
      if (card.handoverId.isEmpty) continue;
      if (seen.add(card.handoverId)) ids.add(card.handoverId);
    }
    return ThreadHandoffKey(
      threadId: threadId,
      cardIds: List<String>.unmodifiable(ids),
    );
  }

  final String threadId;
  final List<String> cardIds;

  @override
  bool operator ==(Object other) =>
      other is ThreadHandoffKey &&
      other.threadId == threadId &&
      listEquals(other.cardIds, cardIds);

  @override
  int get hashCode => Object.hash(threadId, Object.hashAll(cardIds));
}

/// The labels of one message, grouped once per thread.
@immutable
class HandoffLabelIndex {
  const HandoffLabelIndex(this._byMessage);

  factory HandoffLabelIndex.fromHandovers(
    Iterable<Handover> handovers, {
    required String threadId,
  }) {
    final grouped = handoffLabelsByMessage(handovers, threadId: threadId);
    return HandoffLabelIndex({
      for (final MapEntry(:key, :value) in grouped.entries)
        key: List<HandoffLabelEntry>.unmodifiable(value),
    });
  }

  final Map<String, List<HandoffLabelEntry>> _byMessage;

  List<HandoffLabelEntry> forMessage(String messageId) =>
      _byMessage[messageId] ?? const [];
}

/// One bubble's view of the index, comparable so unchanged messages do not
/// rebuild when another message's label changes.
@immutable
class HandoffMessageSelection {
  const HandoffMessageSelection({required this.ready, required this.labels});

  final bool ready;
  final List<HandoffLabelEntry> labels;

  @override
  bool operator ==(Object other) =>
      other is HandoffMessageSelection &&
      other.ready == ready &&
      listEquals(other.labels, labels);

  @override
  int get hashCode => Object.hash(ready, Object.hashAll(labels));
}

/// The most missing card IDs one thread may supplement at once, newest card
/// first. This keeps a search that loaded the whole history from fanning out
/// one request for every old handover card.
const maxSupplementalHandovers = 20;

/// Distinct [cardIds] missing from [listed], keeping their newest at most
/// [maxSupplementalHandovers] entries (cards arrive oldest message first).
List<String> supplementalHandoverIds(
  Iterable<String> cardIds,
  Set<String> listed,
) {
  final missing = <String>[];
  final seen = <String>{};
  for (final id in cardIds) {
    if (id.isEmpty || listed.contains(id) || !seen.add(id)) continue;
    missing.add(id);
  }
  if (missing.length <= maxSupplementalHandovers) return missing;
  return missing.sublist(missing.length - maxSupplementalHandovers);
}

/// The confirmed labels of one thread, grouped once per thread and selected
/// per message by the labels' widgets.
///
/// The list endpoint returns the latest 200 owner-wide handovers. When a
/// loaded message carries a [HandoverCard] whose ID is not in that list, its
/// handover is read through the existing [handoverProvider] by that ID. Only
/// distinct missing card IDs in the loaded messages are read, newest first,
/// at most [maxSupplementalHandovers]; never the full owner-wide history.
final handoffLabelIndexProvider = Provider.autoDispose
    .family<AsyncValue<HandoffLabelIndex>, ThreadHandoffKey>((ref, key) {
      final api = ref.watch(apiProvider);
      if (api == null) return const AsyncLoading<HandoffLabelIndex>();
      final listed = ref.watch(handoversProvider(api));
      final list = listed.value;
      if (listed.isLoading && list == null) {
        return const AsyncLoading<HandoffLabelIndex>();
      }
      final known = <String>{
        if (list != null)
          for (final handover in list) handover.id,
      };
      final missing = supplementalHandoverIds(key.cardIds, known);
      final supplements = <String, AsyncValue<Handover>>{};
      for (final id in missing) {
        supplements[id] = ref.watch(handoverProvider(id));
      }
      if (supplements.values.any(
        (value) => value.isLoading && value.value == null,
      )) {
        return const AsyncLoading<HandoffLabelIndex>();
      }
      final records = <Handover>[
        ...?list,
        for (final value in supplements.values) ?value.value,
      ];
      return AsyncData(
        HandoffLabelIndex.fromHandovers(records, threadId: key.threadId),
      );
    });
