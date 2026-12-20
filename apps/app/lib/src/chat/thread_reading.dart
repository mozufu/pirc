import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../connection/storage.dart';
import '../preferences.dart';
import '../reading_account.dart';

/// Stable key for one message's reading intent: the thread and message IDs,
/// never list positions or sequence numbers.
String threadReadingKey(String threadId, String messageId) =>
    '$threadId\u0000$messageId';

/// Remembers which messages the reader chose to expand, by
/// `threadId + message.id`. Loading older pages, recycling rows, reconnecting
/// and changing layout keep the choice; a different account or Gateway
/// starts with none.
///
/// The providers read the connection only when the app has initialized it,
/// so a standalone [ThreadMessageList] without connection or settings still
/// works.
final threadReadingProvider =
    NotifierProvider<ThreadReadingController, Map<String, bool>>(
      ThreadReadingController.new,
    );

class ThreadReadingController extends Notifier<Map<String, bool>> {
  @override
  Map<String, bool> build() {
    ref.watch(readingAccountProvider);
    return const {};
  }

  void setExpanded(String key, bool expanded) {
    if ((state[key] ?? false) == expanded) return;
    state = {...state, key: expanded};
  }
}

/// The character-by-character setting, or off where the app has not loaded
/// preferences (for example a standalone widget test).
final characterRevealEnabledProvider = Provider<bool>((ref) {
  return (ref.watch(sharedPreferencesProvider.exists) ||
          ref.watch(characterRevealProvider.exists)) &&
      ref.watch(characterRevealProvider);
});
