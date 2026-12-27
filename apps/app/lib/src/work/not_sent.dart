import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cache/snapshot_reads.dart';

/// Why the last message of a conversation was not sent.
@immutable
class NotSentReason {
  const NotSentReason({
    this.error = notSent,
    this.errorId,
    this.refused = false,
    this.holder,
  });

  /// The composer's words for a failure that has no other.
  static const notSent = 'not_sent';

  final String error;
  final String? errorId;
  final bool refused;
  final String? holder;
}

/// The conversations whose last message did not go out. Its text is still the
/// draft; the Work list says so on the row, also after the page was left.
final notSentProvider =
    NotifierProvider<NotSentMessages, Map<String, NotSentReason>>(
      NotSentMessages.new,
    );

class NotSentMessages extends Notifier<Map<String, NotSentReason>> {
  @override
  Map<String, NotSentReason> build() {
    // One account's failures are not another's.
    ref.watch(snapshotIdentityProvider);
    return const {};
  }

  void mark(String sessionId, NotSentReason reason) =>
      state = {...state, sessionId: reason};

  void clear(String sessionId) {
    if (!state.containsKey(sessionId)) return;
    state = {...state}..remove(sessionId);
  }
}
