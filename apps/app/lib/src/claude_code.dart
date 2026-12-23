/// Work conversations that run the user's own, installed Claude Code on a
/// node: what the Gateway says about them, and the app's words for it. A
/// Gateway without `features.claudeCode` is asked for nothing.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../l10n/app_localizations.dart';
import 'cache/snapshot_reads.dart';
import 'connection/data.dart';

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
