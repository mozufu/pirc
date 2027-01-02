import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../connection/connection_screens.dart' show reasonText;
import '../connection/data.dart';
import '../connection/hints.dart';
import '../connection/told_connection.dart';
import '../diagnostics/shown_error.dart';
import '../platform/network_hint.dart';
import '../me/me_screen.dart';
import '../preferences.dart';
import 'hosts.dart';

/// Whether the ☰ drawer is open. Opening or closing it never changes the
/// selected tab or the open item.
final drawerOpenProvider = NotifierProvider<DrawerOpen, bool>(DrawerOpen.new);

class DrawerOpen extends Notifier<bool> {
  @override
  bool build() => false;

  void open() => state = true;
  void close() => state = false;
}

/// The ☰ button of a list header.
class DrawerButton extends ConsumerWidget {
  const DrawerButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => IconButton(
    tooltip: AppLocalizations.of(context).openDrawer,
    icon: const Icon(LucideIcons.menu),
    onPressed: ref.read(drawerOpenProvider.notifier).open,
  );
}

/// The drawer (E21): connection state, hosts, Settings, the light/dark
/// switch and the user row, which opens You and usage.
class AppDrawer extends ConsumerWidget {
  const AppDrawer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final state = ref.watch(appConnectionStateProvider);
    final account = ref.watch(
      connectionProvider.select((s) => s.connection?.account),
    );
    final (dot, label) = switch (ref.watch(toldConnectionProvider)) {
      null => (Colors.transparent, ''),
      AppConnectionState.online => (
        colors['status.success'],
        l10n.gatewayConnected,
      ),
      AppConnectionState.reconnecting || AppConnectionState.connecting => (
        colors['status.warning'],
        l10n.reconnecting,
      ),
      _ => (
        colors['text.faint'],
        reasonText(l10n, ref.watch(offlineReasonProvider)),
      ),
    };
    // The chat node is not a host (P77): while the Gateway is reachable, its
    // absence is told here, in words.
    final potsCannotReply =
        state == AppConnectionState.online &&
        ref.watch(hostsViewProvider.select((view) => view.potsCannotReply));
    final dark = Theme.of(context).brightness == Brightness.dark;
    void close() => ref.read(drawerOpenProvider.notifier).close();
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              PircSpacing.stackXl,
              PircSpacing.stackXl,
              PircSpacing.stackLg,
              PircSpacing.stackLg,
            ),
            child: Row(
              children: [
                // Inverted on purpose: the matching variant blends into the drawer.
                PircBrandMark(
                  size: 36,
                  brightness: dark ? Brightness.light : Brightness.dark,
                ),
                const SizedBox(width: PircSpacing.stackMd),
                Text(l10n.appTitle, style: text.titleLarge),
                const Spacer(),
                _Dot(color: dot),
                const SizedBox(width: PircSpacing.stackXs),
                Flexible(
                  child: Text(
                    label,
                    style: text.bodySmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          if (potsCannotReply)
            Padding(
              key: const ValueKey('drawer-pots-cannot-reply'),
              padding: const EdgeInsets.fromLTRB(
                PircSpacing.stackXl,
                0,
                PircSpacing.stackXl,
                PircSpacing.stackSm,
              ),
              child: Row(
                children: [
                  _Dot(color: colors['status.warning']),
                  const SizedBox(width: PircSpacing.stackLg),
                  Expanded(
                    child: Text(l10n.potsCannotReply, style: text.bodySmall),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              PircSpacing.stackXl,
              PircSpacing.stackLg,
              PircSpacing.stackXl,
              PircSpacing.stackSm,
            ),
            child: Text(l10n.hosts, style: text.labelMedium),
          ),
          const Expanded(child: _Hosts()),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: PircSpacing.stackXl,
            ),
            leading: const Icon(LucideIcons.settings, size: PircSize.iconBar),
            title: Text(l10n.settings),
            trailing: IconButton(
              tooltip: dark ? l10n.switchToLight : l10n.switchToDark,
              icon: Icon(dark ? LucideIcons.sun : LucideIcons.moon),
              onPressed: () => ref
                  .read(themeModeProvider.notifier)
                  .select(dark ? ThemeMode.light : ThemeMode.dark),
            ),
            onTap: () {
              close();
              context.push('/settings');
            },
          ),
          if (account != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                PircSpacing.stackMd,
                0,
                PircSpacing.stackMd,
                PircSpacing.stackXl,
              ),
              child: MeDrawerRow(
                onOpen: () {
                  close();
                  context.push(meLocation);
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _Hosts extends ConsumerWidget {
  const _Hosts();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final nodes = ref.watch(nodesProvider);
    final sessions = ref.watch(sessionsProvider).value ?? const <Session>[];
    final view = ref.watch(hostsViewProvider);
    if (!view.loaded) {
      return nodes.hasError
          ? _Note(
              text: l10n.hostsFailed,
              requestId: shownRequestId(nodes.error),
            )
          : const SizedBox.shrink();
    }
    if (view.rows.isEmpty && !view.chatDuplicate) {
      return _Note(text: l10n.noHosts);
    }
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        if (view.chatDuplicate) _Note(text: l10n.hostDuplicate),
        for (final row in view.rows)
          Padding(
            key: ValueKey('host-${row.nodeId}'),
            padding: const EdgeInsets.symmetric(
              horizontal: PircSpacing.stackXl,
              vertical: PircSpacing.stackSm,
            ),
            child: Row(
              children: [
                _Dot(color: _dotColor(colors, row)),
                const SizedBox(width: PircSpacing.stackLg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        row.merged ? l10n.hostRowTitle(row.nodeId) : row.nodeId,
                        style: text.bodyLarge,
                      ),
                      Text(_state(l10n, sessions, row), style: text.bodySmall),
                      if (row.waitingRemovals > 0)
                        Text(
                          l10n.hostRemovalsWaiting(row.waitingRemovals),
                          style: text.bodySmall,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// Online is green; a row that works but whose pots cannot reply is a
  /// warning; one whose Work is not there is faint. The words say the same.
  static Color _dotColor(PircColorTokens colors, HostRow row) {
    if (!row.workOnline) return colors['text.faint'];
    return row.chatOnline && !row.duplicate
        ? colors['status.success']
        : colors['status.warning'];
  }

  static String _state(
    AppLocalizations l10n,
    List<Session> sessions,
    HostRow row,
  ) {
    if (row.duplicate) return l10n.hostDuplicate;
    if (!row.workOnline) {
      // Only the merged row can say which of the two is missing.
      return row.merged && row.chatOnline
          ? l10n.hostWorkOffline
          : l10n.hostRowOffline;
    }
    if (!row.chatOnline) return l10n.potsCannotReply;
    final count = sessions
        .where((s) => s.nodeId == row.nodeId && s.runStatus == 'running')
        .length;
    return count == 0 ? l10n.hostIdle : l10n.hostRunning(count);
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.text, this.requestId});
  final String text;
  final String? requestId;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: PircSpacing.stackXl),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(text, style: Theme.of(context).textTheme.bodySmall),
        ...requestIdLines(requestId),
      ],
    ),
  );
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: PircSize.stateDot + 1,
    height: PircSize.stateDot + 1,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}
