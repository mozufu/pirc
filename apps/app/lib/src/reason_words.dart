/// Why a pot did not answer or a phone could not register for pushes, and the
/// modes pirc ships, in the app's words. What another program said stays as it
/// sent it.
library;

import '../l10n/app_localizations.dart';
import 'agent_words.dart';
import 'known_text.dart';

/// Why a pot was not woken or a reply failed: the Gateway's English sentence,
/// with its `code` where the answer has one.
String replyReason(AppLocalizations l10n, String reason, {String? code}) {
  if (l10n.localeName == 'en') return reason;
  final fixed = switch (reason) {
    'You are no longer a member of that group' => l10n.reasonNotMember,
    'Delivery could not be confirmed' => l10n.reasonUnconfirmed,
    'The pot was archived' => l10n.reasonPotArchived,
    'The causal root was stopped' => l10n.noticeRootStopped,
    'The pot stopped before it took the message' => l10n.reasonPotStopped,
    _ => null,
  };
  if (fixed != null) return fixed;
  final words = wakeRefusalText(l10n, code, reason);
  return words == reason ? agentNotice(l10n, reason) : words;
}

/// Why this phone's push registration failed.
String pushSetupError(AppLocalizations l10n, String error) {
  if (l10n.localeName == 'en') return error;
  final answered = RegExp(r'^The gateway answered (\d+)$').firstMatch(error);
  if (answered != null) return l10n.pushErrorAnswered(answered[1]!);
  return switch (error) {
    'The gateway gave no push key' => l10n.pushErrorNoKey,
    'The gateway gave no subscription' ||
    'The gateway gave no subscription id' => l10n.pushErrorNoSubscription,
    'This device is not paired' => l10n.pushErrorUnpaired,
    'The distributor is not installed' => l10n.pushErrorNoDistributor,
    'Could not register with the distributor' => l10n.pushErrorDistributor,
    'The distributor gave no Web Push keys; it needs UnifiedPush 3' =>
      l10n.pushErrorNoKeys,
    'Could not register this endpoint' => l10n.pushErrorEndpoint,
    _ => error,
  };
}

/// A mode's name and description: the two pirc ships in the app's words, as
/// long as a file of the user's has not changed them.
(String, String) modeWords(
  AppLocalizations l10n,
  String id,
  String label,
  String description,
) => switch ((id, label, description)) {
  ('directory', 'Work', 'Coding sessions in a repository.') => (
    l10n.modeWork,
    l10n.modeWorkDescription,
  ),
  ('pot', 'Pot', "A named pot's own persistent session.") => (
    l10n.modePot,
    l10n.modePotDescription,
  ),
  _ => (label, description),
};
