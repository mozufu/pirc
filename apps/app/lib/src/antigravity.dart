/// Work conversations that run the user's own, installed Antigravity CLI on a
/// node: what the Gateway says about them, and the app's words for it. A
/// Gateway without `features.antigravity` is asked for nothing.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../l10n/app_localizations.dart';
import 'cache/snapshot_reads.dart';
import 'connection/data.dart';

/// Whether the Gateway has Antigravity conversations.
final antigravitySupportedProvider = Provider<bool>(
  (ref) => ref.watch(
    knownCapabilitiesProvider.select(
      (capabilities) => capabilities?.supportsAntigravity ?? false,
    ),
  ),
);

/// "Run Antigravity" and the notice the Gateway asks to be accepted; null for
/// a Gateway without the feature.
final antigravitySwitchProvider =
    FutureProvider.autoDispose<AntigravitySwitch?>((ref) {
      if (!ref.watch(antigravitySupportedProvider)) return Future.value(null);
      return AntigravityApi(requireApi(ref)).current();
    });

/// One node's state. A read runs the program on the node, which asks Google
/// about its sign-in, so it happens when a page first shows the node and when
/// the user asks, never on a timer.
final antigravityNodeProvider = FutureProvider.autoDispose
    .family<AntigravityStatus, String>(
      (ref, nodeId) => AntigravityApi(requireApi(ref)).node(nodeId),
    );

/// The choice of Antigravity, as the model picker and the chip hold it. It is
/// not a catalog model.
const antigravityModelInfo = ModelInfo(
  provider: antigravityProvider,
  id: antigravityModel,
  name: antigravityName,
);

/// Whether a new Work conversation on a node may choose Antigravity: the
/// switch is on, and the node is online and ready.
final antigravityOfferedProvider = Provider.autoDispose.family<bool, String>((
  ref,
  nodeId,
) {
  if (ref.watch(antigravitySwitchProvider).value?.enabled != true) return false;
  final online = ref.watch(
    nodesProvider.select(
      (nodes) =>
          nodes.value?.any((node) => node.id == nodeId && node.online) ?? false,
    ),
  );
  if (!online) return false;
  return ref.watch(antigravityNodeProvider(nodeId)).value?.ready ?? false;
});

/// A refusal to start an Antigravity conversation in the app's words: the
/// Gateway's code, or its fixed message about the node; null for any other.
String? antigravityRefusalText(AppLocalizations l10n, String refusal) {
  if (refusal == 'antigravity_disabled') return l10n.antigravitySwitchedOff;
  if (refusal == 'antigravity_work_only') return l10n.antigravityWorkOnly;
  final state = antigravityStateOfRefusal(refusal);
  return state == null
      ? null
      : antigravityStateText(l10n, AntigravityStatus(state));
}

/// A node's state in the app's words.
String antigravityStateText(AppLocalizations l10n, AntigravityStatus status) =>
    switch (status.state) {
      AntigravityState.nodeTooOld => l10n.claudeCodeNodeTooOld,
      AntigravityState.unsupported => l10n.claudeCodeNodeUnsupported,
      AntigravityState.notInstalled => l10n.antigravityNotInstalled,
      AntigravityState.tooOld => l10n.antigravityTooOld,
      AntigravityState.notSignedIn => l10n.antigravityNotSignedIn,
      AntigravityState.couldNotCheck => l10n.antigravityCouldNotCheck,
      AntigravityState.ready => l10n.claudeCodeReady,
      null => l10n.claudeCodeStateUnknown,
    };
