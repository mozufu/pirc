import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pirc_client/pirc_client.dart';

import '../../composer/composer_drafts.dart';
import '../../connection/data.dart';
import '../work_side.dart';
import 'first_send_controller.dart';

/// A workspace the sheet offers, with why it cannot be picked.
class WorkspaceChoice {
  const WorkspaceChoice(this.workspace, {this.offline = false});
  final WorkspaceInfo workspace;

  /// Its host is not connected.
  final bool offline;
  bool get pickable => !offline && workspace.available && !workspace.deleting;
}

/// Workspaces grouped by host; offline hosts are listed but not pickable.
final workspaceChoicesProvider =
    Provider<AsyncValue<Map<String, List<WorkspaceChoice>>>>((ref) {
      final workspaces = ref.watch(workspacesProvider);
      final nodes = ref.watch(nodesProvider).value ?? const <NodeInfo>[];
      final online = {
        for (final node in nodes)
          if (node.online) node.id,
      };
      return workspaces.whenData((list) {
        final byHost = <String, List<WorkspaceChoice>>{};
        for (final workspace in list) {
          byHost
              .putIfAbsent(workspace.nodeId, () => [])
              .add(
                WorkspaceChoice(
                  workspace,
                  offline: !online.contains(workspace.nodeId),
                ),
              );
        }
        return byHost;
      });
    });

/// Standalone Work of each host that has it (P90), in the order of hosts.
final standaloneChoicesProvider = Provider<List<WorkspaceChoice>>(
  (ref) => [
    for (final choices
        in ref.watch(workspaceChoicesProvider).value?.values ??
            const <List<WorkspaceChoice>>[])
      for (final choice in choices)
        if (choice.workspace.standalone) choice,
  ],
);

/// The one "+" opens: on the host of the newest standalone Work when that can
/// take another, else on the first host that can. Null until the lists are
/// read, and where no host has such Work.
final standaloneDefaultProvider = Provider<WorkspaceInfo?>((ref) {
  final open = [
    for (final choice in ref.watch(standaloneChoicesProvider))
      if (choice.pickable) choice.workspace,
  ];
  if (open.length < 2) return open.firstOrNull;
  final sessions = ref.watch(sessionsProvider);
  if (!sessions.hasValue && !sessions.hasError) return null;
  Session? newest;
  for (final session in sessions.value ?? const <Session>[]) {
    if (open.any((workspace) => workspace.id == session.workspaceId) &&
        session.updatedAt > (newest?.updatedAt ?? -1)) {
      newest = session;
    }
  }
  return open.where((w) => w.id == newest?.workspaceId).firstOrNull ??
      open.first;
});

/// Opens the page of a new conversation: of [project], whose page is [from],
/// else standalone. Nothing is made before its first message. What was typed
/// there before stays; where it goes is decided again, except where no host
/// has standalone Work: a project chosen before is kept there, as it has to
/// be chosen by hand.
void openNewConversation(
  BuildContext context,
  WidgetRef ref, {
  WorkspaceInfo? project,
  String? from,
}) {
  final workspace = project ?? ref.read(standaloneDefaultProvider);
  if (workspace != null) {
    ref
        .read(composerDraftsProvider)
        .setExtra(newConversationKey, 'workspace', workspace);
  }
  context.go(workLocation(newConversationKey, from: from));
}
