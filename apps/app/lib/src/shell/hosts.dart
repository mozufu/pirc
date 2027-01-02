import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../cache/snapshot_reads.dart';
import '../connection/data.dart';

/// What the drawer's Hosts section and its connection status show of the
/// nodes (P77): the chat node is part of pirc, not a host. A work node that
/// runs on the chat node's machine is shown with it as one row.
class HostsView {
  const HostsView({
    required this.rows,
    required this.chatOnline,
    required this.loaded,
    this.chatDuplicate = false,
  });

  /// The merged row first, then the other work nodes as the Gateway lists
  /// them, offline ones included.
  final List<HostRow> rows;

  /// A chat node is connected.
  final bool chatOnline;

  /// A second chat node was refused and no merged row says so.
  final bool chatDuplicate;

  /// The listing has been read; until then nothing is said about the chat
  /// node.
  final bool loaded;

  /// The Gateway answered and no chat node is connected, and no merged row
  /// already says so: pots cannot reply.
  bool get potsCannotReply =>
      loaded && !chatOnline && !rows.any((row) => row.merged);
}

/// One row under Hosts.
class HostRow {
  const HostRow({
    required this.nodeId,
    required this.workOnline,
    this.merged = false,
    this.chatOnline = true,
    this.duplicate = false,
    this.waitingRemovals = 0,
  });

  /// The work node (its name is what the row shows).
  final String nodeId;

  /// The row is the chat node and this work node on one machine.
  final bool merged;
  final bool workOnline;

  /// Only a merged row can be told apart by it.
  final bool chatOnline;

  /// A second machine with this row's identity was refused.
  final bool duplicate;

  /// Projects the user removed that the host still has to put away.
  final int waitingRemovals;
}

/// The node of `role == 'chat'` and the work nodes the app has seen with a
/// machine, kept for this connection. Only a Gateway before
/// `features.offlineNodes` needs it: it lists the connected nodes alone, so
/// this is how a row can still name a node that has since gone offline. A
/// newer Gateway lists the offline ones itself, also after the app restarts.
class SeenNodes {
  const SeenNodes({this.chat, this.work = const {}});

  /// What [listing] shows, or nothing before it is read.
  factory SeenNodes.of(List<NodeInfo>? listing) =>
      listing == null ? const SeenNodes() : const SeenNodes().after(listing);

  /// The chat node seen last, with its machine (null when it named none).
  final ({String id, String? machine})? chat;

  /// Work nodes seen with a machine, by id.
  final Map<String, String> work;

  SeenNodes after(List<NodeInfo> listing) {
    var chat = this.chat;
    final work = {...this.work};
    for (final node in listing) {
      if (node.role == 'chat') {
        chat = (id: node.id, machine: node.machine);
      } else if (node.role == 'node' && node.machine != null) {
        work[node.id] = node.machine!;
      }
    }
    return SeenNodes(chat: chat, work: work);
  }
}

class SeenNodesNotifier extends Notifier<SeenNodes> {
  @override
  SeenNodes build() {
    // A new connection starts again: its nodes are not the old one's.
    ref.watch(apiProvider);
    ref.listen<AsyncValue<List<NodeInfo>>>(nodesProvider, (_, next) {
      final listing = next.value;
      if (listing != null) state = state.after(listing);
    });
    return SeenNodes.of(ref.read(nodesProvider).value);
  }
}

final seenNodesProvider = NotifierProvider<SeenNodesNotifier, SeenNodes>(
  SeenNodesNotifier.new,
);

/// The rows of Hosts and the chat node's state, from the listing and, for a
/// Gateway that does not list offline nodes, the nodes seen before it. A
/// listed node with `online == false` is one that went offline.
HostsView hostsView(List<NodeInfo>? listing, SeenNodes seen) {
  if (listing == null) {
    return const HostsView(rows: [], chatOnline: false, loaded: false);
  }
  final chats = listing.where((node) => node.role == 'chat').toList();
  final chatOnline = chats.any((node) => node.online);
  final chat =
      chats.where((node) => node.online).firstOrNull ?? chats.firstOrNull;
  final machine = chat?.machine ?? seen.chat?.machine;
  final listed = {for (final node in listing) node.id: node};

  // The work node that shares the chat node's machine: one that is online
  // first, then one the Gateway lists as offline, then one seen before; the
  // first by id among equals, so the same node is merged every time and the
  // others are listed as they are.
  String? merged;
  if (machine != null) {
    List<String> matches({required bool online}) => [
      for (final node in listing)
        if (node.role == 'node' &&
            node.machine == machine &&
            node.online == online)
          node.id,
    ]..sort();
    final seenMatches = [
      for (final entry in seen.work.entries)
        if (entry.value == machine && !listed.containsKey(entry.key)) entry.key,
    ]..sort();
    merged =
        matches(online: true).firstOrNull ??
        matches(online: false).firstOrNull ??
        seenMatches.firstOrNull;
  }

  final chatDuplicate = chats.any((node) => node.duplicateRefused);
  return HostsView(
    chatDuplicate: chatDuplicate && merged == null,
    chatOnline: chatOnline,
    loaded: true,
    rows: [
      if (merged != null)
        HostRow(
          nodeId: merged,
          merged: true,
          workOnline: listed[merged]?.online ?? false,
          chatOnline: chatOnline,
          duplicate:
              chatDuplicate || (listed[merged]?.duplicateRefused ?? false),
          waitingRemovals: listed[merged]?.waitingRemovals ?? 0,
        ),
      for (final node in listing)
        if (node.role != 'chat' && node.id != merged)
          HostRow(
            nodeId: node.id,
            workOnline: node.online,
            duplicate: node.duplicateRefused,
            waitingRemovals: node.waitingRemovals,
          ),
    ],
  );
}

/// [hostsView] of the connection's nodes. The app's own record of nodes is
/// used only with a Gateway that does not list offline ones.
final hostsViewProvider = Provider<HostsView>((ref) {
  final listsOffline = ref.watch(
    knownCapabilitiesProvider.select(
      (capabilities) => capabilities?.listsOfflineNodes ?? false,
    ),
  );
  return hostsView(
    ref.watch(nodesProvider).value,
    listsOffline ? const SeenNodes() : ref.watch(seenNodesProvider),
  );
});
