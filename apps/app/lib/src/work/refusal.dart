import 'dart:ui' show Locale;

import 'package:pirc_client/pirc_client.dart';

import '../../l10n/app_localizations.dart';

/// Why [command] was refused: the Node's code where its receipt carries one,
/// else its words. `rejected` when it says nothing.
String refusalReason(Command? command) {
  final result = command?.result;
  if (result is Map && result['errorCode'] is String) {
    return result['errorCode'] as String;
  }
  final reason = switch (command?.error) {
    final Map<Object?, Object?> error => error['code'] ?? error['message'],
    final other => other,
  };
  return reason is String && reason.isNotEmpty ? reason : 'rejected';
}

/// [reason] in the app's language when it is a known code, or a known sentence
/// of the Gateway or the Node; null otherwise.
String? knownRefusal(AppLocalizations l10n, String reason) => switch (reason) {
  'rejected' => l10n.commandRejected,
  'update_draining' => l10n.composerUpdateDraining,
  'node_offline' || 'Node is offline' => l10n.refusedHostOffline,
  'stale_environment' ||
  'The conversation environment changed; refresh it before starting this '
      'action' => l10n.staleEnvironment,
  'command_authority_unavailable' ||
  "The command's current authority could not be confirmed; it was not sent "
      'to the agent' => l10n.refusedAuthority,
  'initial_settings_rejected' ||
  'Initial model settings were refused; the message was not queued' =>
    l10n.refusedSettings,
  'gateway restarted before dispatch' => l10n.refusedGatewayRestart,
  'lost_control' || 'Control lease is missing, expired, or superseded' =>
    l10n.refusedControlMoved,
  'model_unavailable' => l10n.refusedModel,
  'first_message_pending' => l10n.refusedFirstPending,
  _ => null,
};

bool isKnownRefusal(String code) =>
    knownRefusal(lookupAppLocalizations(const Locale('en')), code) != null;
