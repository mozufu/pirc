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

  static const empty = HandoffLabelIndex({});

  factory HandoffLabelIndex.fromHandovers(
    Iterable<Handover> handovers, {
    required String threadId,
    bool backfill = false,
  }) {
    final grouped = handoffLabelsByMessage(
      handovers,
      threadId: threadId,
      backfill: backfill,
    );
    return HandoffLabelIndex({
      for (final MapEntry(:key, :value) in grouped.entries)
        key: List<HandoffLabelEntry>.unmodifiable(value),
    });
  }

  final Map<String, List<HandoffLabelEntry>> _byMessage;

  List<HandoffLabelEntry> forMessage(String messageId) =>
      _byMessage[messageId] ?? const [];

  /// Adds [extra] to the existing messages without rebuilding messages it
  /// does not mention. Entries stay oldest handover first, keeping original
  /// item order for one handover.
  HandoffLabelIndex mergedWith(HandoffLabelIndex extra) {
    if (extra._byMessage.isEmpty) return this;
    final merged = Map<String, List<HandoffLabelEntry>>.from(_byMessage);
    for (final MapEntry(:key, :value) in extra._byMessage.entries) {
      final existing = merged[key];
      if (existing == null || existing.isEmpty) {
        merged[key] = value;
        continue;
      }
      final combined =
          <(int, HandoffLabelEntry)>[
            for (var i = 0; i < existing.length; i++) (i, existing[i]),
            for (var i = 0; i < value.length; i++)
              (existing.length + i, value[i]),
          ]..sort((a, b) {
            final x = a.$2;
            final y = b.$2;
            var order = x.createdAt.compareTo(y.createdAt);
            if (order != 0) return order;
            order = x.handoverId.compareTo(y.handoverId);
            if (order != 0) return order;
            return a.$1.compareTo(b.$1);
          });
      merged[key] = List.unmodifiable([for (final item in combined) item.$2]);
    }
    return HandoffLabelIndex(Map.unmodifiable(merged));
  }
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

typedef _ListIndexKey = (ApiClient, String);
typedef _SupplementKey = (String, String);

final _listedHandoffIndexProvider = Provider.autoDispose
    .family<AsyncValue<HandoffLabelIndex>, _ListIndexKey>((ref, key) {
      final (api, threadId) = key;
      final listed = ref.watch(handoversProvider(api));
      final list = listed.value;
      if (listed.isLoading && list == null) {
        return const AsyncLoading<HandoffLabelIndex>();
      }
      return AsyncData(
        HandoffLabelIndex.fromHandovers(list ?? const [], threadId: threadId),
      );
    });

final _supplementalHandoffIndexProvider = Provider.autoDispose
    .family<HandoffLabelIndex?, _SupplementKey>((ref, key) {
      final (threadId, id) = key;
      final handover = ref.watch(handoverProvider(id)).value;
      if (handover == null) return null;
      return HandoffLabelIndex.fromHandovers(
        [handover],
        threadId: threadId,
        backfill: true,
      );
    });

/// The confirmed labels of one thread, grouped once per thread and selected
/// per message by the labels' widgets.
///
/// The list endpoint returns the latest 200 owner-wide handovers. When a
/// loaded message carries a [HandoverCard] whose ID is not in that list, its
/// handover is read through the existing [handoverProvider] by that ID. Only
/// distinct missing card IDs in the loaded messages are read, newest first,
/// at most [maxSupplementalHandovers]; never the full owner-wide history.
/// Known labels are emitted from the list immediately; slow supplemental
/// reads merge in later as historic labels, each watching only its own
/// derived label index instead of the full handover object.
final handoffLabelIndexProvider = Provider.autoDispose
    .family<AsyncValue<HandoffLabelIndex>, ThreadHandoffKey>((ref, key) {
      final api = ref.watch(apiProvider);
      if (api == null) return const AsyncLoading<HandoffLabelIndex>();
      final listed = ref.watch(handoversProvider(api));
      final list = listed.value;
      if (listed.isLoading && list == null) {
        return const AsyncLoading<HandoffLabelIndex>();
      }
      var index =
          ref.watch(_listedHandoffIndexProvider((api, key.threadId))).value ??
          HandoffLabelIndex.empty;
      final known = <String>{
        if (list != null)
          for (final handover in list) handover.id,
      };
      final missing = supplementalHandoverIds(key.cardIds, known);
      for (final id in missing) {
        final extra = ref.watch(
          _supplementalHandoffIndexProvider((key.threadId, id)),
        );
        if (extra != null) index = index.mergedWith(extra);
      }
      return AsyncData(index);
    });
