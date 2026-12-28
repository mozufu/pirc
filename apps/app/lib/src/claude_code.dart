/// Work conversations that run the user's own, installed Claude Code on a
/// node: what the Gateway says about them, and the app's words for it. A
/// Gateway without `features.claudeCode` is asked for nothing.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../l10n/app_localizations.dart';
import 'cache/snapshot_reads.dart';
import 'connection/data.dart';
import 'diagnostics/shown_error.dart';

/// Whether the Gateway has Claude Code conversations.
final claudeCodeSupportedProvider = Provider<bool>(
  (ref) => ref.watch(
    knownCapabilitiesProvider.select(
      (capabilities) => capabilities?.supportsClaudeCode ?? false,
    ),
  ),
);

/// Whether "Run Claude Code" is on; null for a Gateway without the feature.
final claudeCodeEnabledProvider = FutureProvider.autoDispose<bool?>((ref) {
  if (!ref.watch(claudeCodeSupportedProvider)) return Future.value(null);
  return ClaudeCodeApi(requireApi(ref)).enabled();
});

/// One node's state. A read runs the program on the node, so it happens when
/// a page first shows the node and when the user asks, never on a timer.
final claudeCodeNodeProvider = FutureProvider.autoDispose
    .family<ClaudeCodeStatus, String>(
      (ref, nodeId) => ClaudeCodeApi(requireApi(ref)).node(nodeId),
    );

/// Why switching Claude Code or Antigravity on or off failed, with the next
/// step and the request's ID, also where the ID is left out elsewhere.
ShownError switchSaveFailure(AppLocalizations l10n, PircException error) {
  final text = switch (error) {
    TransportException() => l10n.claudeCodeSaveUnknown,
    ApiError(status: 403) => l10n.switchSaveNoAccess,
    ApiError(code: 'antigravity_notice_required') =>
      l10n.switchSaveNoticeChanged,
    ApiError(status: 500, code: 'node_error') => l10n.switchSaveDisk,
    _ => l10n.claudeCodeSaveFailed,
  };
  return ShownError(text, requestId: error.requestId);
}

/// The choice of Claude Code, as the model picker and the chip hold it. It is
/// not a catalog model.
const claudeCodeModelInfo = ModelInfo(
  provider: claudeCodeProvider,
  id: claudeCodeModel,
  name: claudeCodeName,
);

/// Whether a new Work conversation on a node may choose Claude Code: the
/// switch is on, and the node is online and ready.
final claudeCodeOfferedProvider = Provider.autoDispose.family<bool, String>((
  ref,
  nodeId,
) {
  if (ref.watch(claudeCodeEnabledProvider).value != true) return false;
  final online = ref.watch(
    nodesProvider.select(
      (nodes) =>
          nodes.value?.any((node) => node.id == nodeId && node.online) ?? false,
    ),
  );
  if (!online) return false;
  return ref.watch(claudeCodeNodeProvider(nodeId)).value?.ready ?? false;
});

/// A refusal to start a Claude Code conversation in the app's words: the
/// Gateway's code, or its fixed message about the node; null for any other.
String? claudeCodeRefusalText(AppLocalizations l10n, String refusal) {
  if (refusal == 'claude_code_disabled') return l10n.claudeCodeSwitchedOff;
  if (refusal == 'claude_code_work_only') return l10n.claudeCodeWorkOnly;
  final state = claudeCodeStateOfRefusal(refusal);
  return state == null
      ? null
      : claudeCodeStateText(l10n, ClaudeCodeStatus(state));
}

/// A node's state in the app's words.
String claudeCodeStateText(AppLocalizations l10n, ClaudeCodeStatus status) =>
    switch (status.state) {
      ClaudeCodeState.nodeTooOld => l10n.claudeCodeNodeTooOld,
      ClaudeCodeState.unsupported => l10n.claudeCodeNodeUnsupported,
      ClaudeCodeState.notInstalled => l10n.claudeCodeNotInstalled,
      ClaudeCodeState.tooOld => l10n.claudeCodeTooOld,
      ClaudeCodeState.notSignedIn => l10n.claudeCodeNotSignedIn,
      ClaudeCodeState.ready => l10n.claudeCodeReady,
      null => l10n.claudeCodeStateUnknown,
    };

/// Why a node's state could not be read.
String claudeCodeFailureText(AppLocalizations l10n, Object error) =>
    error is ApiError && error.code == 'node_offline'
    ? l10n.claudeCodeNodeOffline
    : l10n.claudeCodeCheckFailed;
