import 'package:flutter/material.dart' hide DrawerButton;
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
import '../platform/network_hint.dart';
import '../format.dart';
import '../known_text.dart';
import '../shell/app_drawer.dart';
import '../work/work_data.dart';
import '../list_ui.dart';
import '../search_scaffold.dart';
import 'any_color.dart';
import 'chat_data.dart';
import '../files/files_banner.dart';
import '../updates/update_banner.dart';
import '../updates/update_sheet.dart';
import 'pot_avatar_adapter.dart';

/// The Chat tab's list (E1): pots and groups, newest first, with search
/// and filters; ＋ opens New (E6).
class ChatListScreen extends ConsumerStatefulWidget {
  const ChatListScreen({super.key, this.openId});

  /// The open thread, highlighted where the list stays visible.
  final String? openId;

  @override
  ConsumerState<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends ConsumerState<ChatListScreen> {
  final _scroll = ScrollController(debugLabel: 'chat list');
  ChatFilter? _savedFilter;
  double? _savedOffset;
  bool _suppressNewRows = true;
  bool _hasLoadedOnce = false;
  ChatList? _lastList;
  AppConnectionState? _lastConnection;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onSearchStart() {
    if (_savedFilter != null || _savedOffset != null) return;
    _savedFilter = ref.read(chatFilterProvider);
    _savedOffset = _scroll.hasClients ? _scroll.offset : 0;
  }

  void _onSearchReset() {
    final filter = _savedFilter;
    final offset = _savedOffset;
    _savedFilter = null;
    _savedOffset = null;
    if (filter != null) {
      ref.read(chatFilterProvider.notifier).select(filter);
    }
    if (offset != null) _restoreScroll(offset, 0);
  }

  void _restoreScroll(double offset, int attempt) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_scroll.hasClients) {
        if (attempt < 2) _restoreScroll(offset, attempt + 1);
        return;
      }
      final max = _scroll.position.maxScrollExtent;
      _scroll.jumpTo(offset.clamp(0.0, max));
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final colors = PircColorTokens.of(context);
    final filter = ref.watch(chatFilterProvider);
    final query = ref.watch(chatQueryProvider);
    final list = ref.watch(chatListProvider);
    final refreshing =
        ref.watch(threadsProvider.select((value) => value.isLoading)) ||
        ref.watch(potsProvider.select((value) => value.isLoading));
    final connection = ref.watch(appConnectionStateProvider);
    final (dot, status) = switch (ref.watch(toldConnectionProvider)) {
      // Nothing to tell yet: the line keeps its place.
      null => (Colors.transparent, ''),
      AppConnectionState.online => (colors['status.success'], l10n.chatOnline),
      AppConnectionState.reconnecting || AppConnectionState.connecting => (
        colors['status.warning'],
        l10n.reconnecting,
      ),
      _ => (
        colors['text.faint'],
        reasonText(l10n, ref.watch(offlineReasonProvider)),
      ),
    };
    if (_lastConnection != connection) {
      if (connection != AppConnectionState.online) _suppressNewRows = true;
      _lastConnection = connection;
    }
    final value = list.value;
    final loading = list.isLoading || refreshing;
    final error = list.hasError ? list.error : null;
    final suppressNewRows =
        _suppressNewRows || connection != AppConnectionState.online;
    if (!identical(value, _lastList)) {
      _lastList = value;
      if (connection == AppConnectionState.online) _suppressNewRows = false;
    }
    if (value != null || (error != null && error is! NotConnected)) {
      _hasLoadedOnce = true;
    }

    final searching = query.trim().isNotEmpty;
    final rows = value?.shown(filter, query) ?? const <ChatEntry>[];
    final hasFilterAdd =
        filter == ChatFilter.pots || filter == ChatFilter.groups;

    String stateKey;
    Widget content;
    if (value != null &&
        connection == AppConnectionState.online &&
        !refreshing &&
        value.all.isEmpty &&
        value.pots.isEmpty &&
        filter == ChatFilter.all &&
        !searching) {
      stateKey = 'first-pot';
      content = _FirstPotEmpty(
        key: const ValueKey('first-pot-empty'),
        onCreate: () => context.go(chatLocation(newPotKey)),
      );
    } else if (value != null) {
      if (value.all.isEmpty && filter == ChatFilter.all && !searching) {
        stateKey = 'empty-chat';
      } else if (rows.isEmpty && !hasFilterAdd) {
        stateKey = 'empty-filter';
      } else {
        stateKey = 'content';
      }
      content = _Rows(
        list: value,
        rows: rows,
        filter: filter,
        searching: searching,
        openId: widget.openId,
        scroll: _scroll,
        animateNewItems: !suppressNewRows,
        filterSignature: '${filter.name}|$query',
      );
    } else if (!loading && error != null && error is! NotConnected) {
      stateKey = 'error';
      content = PircListError(
        error: error,
        onRetry: () {
          ref.invalidate(threadsProvider);
          ref.invalidate(potsProvider);
        },
      );
    } else if (!_hasLoadedOnce) {
      stateKey = 'skeleton';
      content = const PircListSkeleton(kind: PircListSkeletonKind.chat);
    } else {
      stateKey = 'loading';
      content = const Center(child: PircDelayedProgress());
    }

    return PircSearchScaffold(
      leading: const DrawerButton(),
      title: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l10n.tabChat, style: text.titleSmall),
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 5,
            children: [
              Container(
                width: PircSize.stateDot,
                height: PircSize.stateDot,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              ),
              Flexible(
                child: Text(
                  status,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: PircType.captionSmall.size,
                    height: 16 / PircType.captionSmall.size,
                    color: colors['text.muted'],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
      actions: [
        IconButton(
          tooltip: l10n.chatNewTooltip,
          icon: const Icon(LucideIcons.userPlus),
          onPressed: () => showNewSheet(context, ref),
        ),
      ],
      hint: l10n.searchChat,
      query: query,
      onQueryChanged: ref.read(chatQueryProvider.notifier).set,
      onSearchStart: _onSearchStart,
      onSearchReset: _onSearchReset,
      top: const [UpdateBanner(), UpdateDrainingBanner(), FilesBanner()],
      filters: FilterChips<ChatFilter>(
        selected: filter,
        revealSelected: true,
        onSelected: ref.read(chatFilterProvider.notifier).select,
        items: [
          FilterChipItem(ChatFilter.all, l10n.filterAll),
          FilterChipItem(ChatFilter.unread, l10n.chatFilterUnread),
          FilterChipItem(ChatFilter.pots, l10n.chatFilterPots),
          FilterChipItem(ChatFilter.groups, l10n.chatFilterGroups),
        ],
      ),
      content: PircListStateSwitcher(stateKey: stateKey, child: content),
    );
  }
}

class _Rows extends ConsumerWidget {
  const _Rows({
    required this.list,
    required this.rows,
    required this.filter,
    required this.searching,
    required this.scroll,
    required this.animateNewItems,
    required this.filterSignature,
    this.openId,
  });

  final ChatList list;
  final List<ChatEntry> rows;
  final ChatFilter filter;
  final bool searching;
  final ScrollController scroll;
  final bool animateNewItems;
  final String filterSignature;
  final String? openId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    if (list.all.isEmpty && filter == ChatFilter.all && !searching) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(PircSpacing.stackXl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n.emptyChat,
                textAlign: TextAlign.center,
                style: text.bodySmall,
              ),
              const SizedBox(height: PircSpacing.stackMd),
              FilledButton(
                onPressed: () => context.go(chatLocation(newPotKey)),
                child: Text(l10n.chatNewPot),
              ),
            ],
          ),
        ),
      );
    }
    final addTitle = switch (filter) {
      ChatFilter.pots => l10n.chatNewPot,
      ChatFilter.groups => l10n.chatNewGroup,
      _ => null,
    };
    final canAdd = switch (filter) {
      ChatFilter.pots => true,
      ChatFilter.groups => list.activePots >= 2,
      _ => false,
    };
    if (rows.isEmpty && addTitle == null) {
      return PircListEmpty(l10n.chatEmptyFilter);
    }
    final listRows = <PircListRow>[
      for (final entry in rows)
        PircListRow(
          entry.key,
          (context) => ChatEntryRow(
            key: ValueKey(entry.key),
            entry: entry,
            list: list,
            selected: entry.key == openId,
          ),
        ),
      if (addTitle != null)
        PircListRow(
          'add-row',
          (context) => _AddRow(
            title: addTitle,
            onTap: filter == ChatFilter.pots
                ? () => context.go(chatLocation(newPotKey))
                : canAdd
                ? () => context.go(chatLocation(newGroupKey))
                : null,
          ),
        ),
    ];
    return PircAnimatedList(
      key: const ValueKey('chat-list'),
      controller: scroll,
      rows: listRows,
      filterSignature: filterSignature,
      animateNewItems: animateNewItems,
      padding: const EdgeInsets.only(bottom: PircSpacing.stackXl),
    );
  }
}

/// One row of the Chat tab (`e-row`).
class ChatEntryRow extends ConsumerWidget {
  const ChatEntryRow({
    super.key,
    required this.entry,
    required this.list,
    this.selected = false,
  });

  final ChatEntry entry;
  final ChatList list;
  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final now = ref.watch(clockProvider)();
    final last = entry.thread?.lastMessage;
    final attention = entry.needsYou > 0;
    String? preview;
    if (entry is CleanupChat) {
      preview = l10n.chatCleanupPending;
    } else if (last != null && last.firstLine.isNotEmpty) {
      final author = switch (last.authorKind) {
        'user' => l10n.chatAuthorYou,
        _ => list.authorName(last),
      };
      final line = previewLine(l10n, last.authorKind, last.firstLine);
      preview = entry is GroupChat && author != null
          ? l10n.chatPreviewBy(author, line)
          : line;
    }
    final (Widget avatar, String role) = switch (entry) {
      PotChat(:final pot) => (
        PircPaneAnchor(
          potId: pot.id,
          role: PircPaneAnchorRole.list,
          child: PotAvatar(pot: pot, withStatus: true),
        ),
        [
          if (pot.intro.isNotEmpty) pot.intro,
          if (pot.state == 'paused') l10n.potPaused,
        ].join(' · '),
      ),
      GroupChat(:final thread, :final members) => (
        GroupThreadAvatar.of(thread, members: members),
        l10n.groupMemberCount(members.length + 1),
      ),
      CleanupChat(:final thread) => (
        // As the deleted pot's conversation draws it.
        Avatar(name: thread.name, color: thread.avatarColor ?? 1),
        l10n.chatDeletedPot,
      ),
    };
    return ChatRow(
      avatar: avatar,
      title: entry.name,
      role: role,
      time: listTime(context, entry.time, now: now),
      preview: preview ?? l10n.chatNoMessages,
      previewWarning: attention,
      badge: attention
          ? ChatBadge.attention('${entry.needsYou}')
          : entry.unread > 0
          ? ChatBadge.unread('${entry.unread}')
          : null,
      divider: false,
      selected: selected,
      onTap: () => context.go(chatLocation(entry.key)),
    );
  }
}

/// A pot's avatar with its picture and, when [withStatus], its status.
///
/// The F avatar adapter resolves the real image and status; the legacy
/// [withStatus] parameter stays for existing call sites.
class PotAvatar extends ConsumerWidget {
  const PotAvatar({
    super.key,
    required this.pot,
    this.size = AvatarSize.standard,
    this.withStatus = false,
    this.ring,
    this.surface = PotSurface.list,
    this.events = const <PotEvent>[],
    this.now,
    this.threadId,
    this.workId,
    this.handoffId,
    this.replyId,
    this.groupSpeakerPotId,
    this.proactiveExpressions,
    this.proactiveExpressionsEnabledAt,
    this.playedExpressionEventIds = const <String>{},
    this.excludeSemantics = false,
  });

  final PotSummary pot;
  final AvatarSize size;
  final bool withStatus;

  /// The outline/ring colour: the page colour by default, `surface.grouped`
  /// on grouped pages.
  final Color? ring;

  /// Where this avatar is shown; scopes test overrides and live facts.
  final PotSurface surface;

  /// Scoped events and filters for the pure state resolver.
  final List<PotEvent> events;
  final DateTime? now;
  final String? threadId;
  final String? workId;
  final String? handoffId;
  final String? replyId;
  final String? groupSpeakerPotId;
  final bool? proactiveExpressions;
  final DateTime? proactiveExpressionsEnabledAt;
  final Set<String> playedExpressionEventIds;

  /// True when the surrounding text already names the state in this zone.
  final bool excludeSemantics;

  @override
  Widget build(BuildContext context, WidgetRef ref) => PotAvatarView(
    potId: pot.id,
    name: pot.name,
    avatarColor: pot.avatarColor,
    appearance: pot.appearance,
    surface: surface,
    size: size,
    image: watchAvatarImage(ref, pot.avatarImage),
    facts: PotAvatarFacts(
      state: pot.state,
      status: pot.status,
      needsYou: pot.needsYou,
    ),
    events: events,
    now: now,
    threadId: threadId,
    workId: workId,
    handoffId: handoffId,
    replyId: replyId,
    groupSpeakerPotId: groupSpeakerPotId,
    proactiveExpressions: proactiveExpressions,
    proactiveExpressionsEnabledAt: proactiveExpressionsEnabledAt,
    playedExpressionEventIds: playedExpressionEventIds,
    background: ring,
    excludeSemantics: excludeSemantics,
  );
}

/// A group's avatar: its picture, else its colour when it has one, else
/// two members stacked (a group without a colour uses its members'
/// faces, E32), else colour 1. [size] is 48 (rows), 36 (the conversation
/// header) or 88 (New group and the group's info).
class GroupThreadAvatar extends ConsumerWidget {
  const GroupThreadAvatar({
    super.key,
    required this.name,
    required this.members,
    this.color,
    this.image,
    this.picture,
    this.size = AvatarSize.standard,
    this.ring,
  });

  /// The avatar of [thread].
  GroupThreadAvatar.of(
    PotThread thread, {
    Key? key,
    required List<PotSummary> members,
    AvatarSize size = AvatarSize.standard,
    Color? ring,
  }) : this(
         key: key,
         name: thread.name,
         members: members,
         color: avatarColorOfThread(thread),
         image: thread.avatarImage,
         size: size,
         ring: ring,
       );

  final String name;
  final List<PotSummary> members;
  final AvatarColor? color;

  /// The uploaded picture's ID.
  final String? image;

  /// A picture not uploaded yet (New group), shown before [image].
  final ImageProvider? picture;
  final AvatarSize size;

  /// The faces' ring: the page colour by default.
  final Color? ring;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final picture = this.picture ?? watchAvatarImage(ref, image);
    if (picture == null && color == null && members.length >= 2) {
      final colors = PircColorTokens.of(context);
      final background = ring ?? colors['surface.page'];
      final face = switch (size) {
        AvatarSize.md => 24.0,
        AvatarSize.lg => 58.0,
        _ => 32.0,
      };
      Widget member(PotSummary pot, {required bool stacked}) => PotAvatarView(
        potId: pot.id,
        name: pot.name,
        avatarColor: pot.avatarColor,
        appearance: pot.appearance,
        surface: PotSurface.group,
        diameter: face,
        image: watchAvatarImage(ref, pot.avatarImage),
        facts: PotAvatarFacts(
          state: pot.state,
          status: pot.status,
          needsYou: pot.needsYou,
        ),
        background: background,
        ring: stacked,
        excludeSemantics: true,
      );
      return Semantics(
        image: true,
        label: name,
        excludeSemantics: true,
        child: SizedBox.square(
          dimension: size.diameter,
          child: Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                child: member(members[0], stacked: false),
              ),
              Positioned(
                right: 0,
                bottom: 0,
                child: member(members[1], stacked: true),
              ),
            ],
          ),
        ),
      );
    }
    return Avatar(
      name: name,
      color: color?.given ?? 1,
      customColor: parsePircColor(color?.own),
      image: picture,
      size: size,
    );
  }
}

/// `e-addrow`: "New pot" or "Create group" at the end of a filtered list.
class _AddRow extends StatelessWidget {
  const _AddRow({required this.title, this.onTap});

  final String title;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final enabled = onTap != null;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          spacing: 12,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: colors['fill.hover'],
                shape: BoxShape.circle,
              ),
              child: Icon(
                LucideIcons.plus,
                size: 20,
                color: colors[enabled ? 'text.secondary' : 'text.faint'],
              ),
            ),
            Text(
              title,
              style: TextStyle(
                fontSize: PircType.row.size,
                height: 22 / PircType.row.size,
                color: colors[enabled ? 'text.primary' : 'text.faint'],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The first usable Chat empty state: a quiet static brand mark, the first
/// pot's title and one sentence, and one primary action into the existing
/// New pot flow. Shown only for a current, successful, online, unfiltered
/// empty list; loading, stale, offline, failed and filtered states keep
/// their own views.
class _FirstPotEmpty extends StatelessWidget {
  const _FirstPotEmpty({super.key, required this.onCreate});

  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final colors = PircColorTokens.of(context);
    const vertical = PircSpacing.stackXl;
    return LayoutBuilder(
      builder: (context, constraints) {
        final minHeight = constraints.maxHeight > vertical * 2
            ? constraints.maxHeight - vertical * 2
            : 0.0;
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(
            horizontal: PircSpacing.gutterPhone,
            vertical: vertical,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minHeight),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const PircBrandMark(
                      key: ValueKey('first-pot-mark'),
                      size: 56,
                    ),
                    const SizedBox(height: PircSpacing.stackLg),
                    Semantics(
                      header: true,
                      child: Text(
                        l10n.firstPotTitle,
                        textAlign: TextAlign.center,
                        style: text.headlineSmall,
                      ),
                    ),
                    const SizedBox(height: PircSpacing.stackSm),
                    Text(
                      l10n.firstPotSubtitle,
                      textAlign: TextAlign.center,
                      style: text.bodyMedium?.copyWith(
                        color: colors['text.secondary'],
                      ),
                    ),
                    const SizedBox(height: PircSpacing.stackXl),
                    FilledButton(
                      key: const ValueKey('first-pot-create'),
                      onPressed: onCreate,
                      child: Text(l10n.firstPotCreate),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// New (E6): "New pot" and "Create group" (disabled with a note until two
/// pots exist).
Future<void> showNewSheet(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final pots = ref.read(potsProvider).value ?? const <PotSummary>[];
  final canGroup = pots.where((p) => p.state != 'archived').length >= 2;
  final choice = await showPircSheet<String>(
    context,
    title: l10n.newSheetTitle,
    builder: (context) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: Text(
            l10n.newSheetNote,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        ChatRow(
          key: const ValueKey('new-pot'),
          avatar: const _IconAvatar(icon: LucideIcons.userPlus, color: 3),
          title: l10n.chatNewPot,
          preview: l10n.newPotDetail,
          previewMaxLines: null,
          divider: false,
          onTap: () => Navigator.pop(context, newPotKey),
        ),
        ChatRow(
          key: const ValueKey('new-group'),
          avatar: const _IconAvatar(icon: LucideIcons.users, color: 1),
          title: l10n.chatNewGroup,
          preview: canGroup ? l10n.newGroupDetail : l10n.newGroupNeedsTwo,
          previewMaxLines: null,
          onTap: canGroup ? () => Navigator.pop(context, newGroupKey) : null,
        ),
        const SizedBox(height: PircSpacing.stackMd),
      ],
    ),
  );
  if (choice != null && context.mounted) context.go(chatLocation(choice));
}

class _IconAvatar extends StatelessWidget {
  const _IconAvatar({required this.icon, required this.color});
  final IconData icon;
  final int color;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: colors[avatarColorToken(color)],
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: 20, color: colors['avatar.ink']),
    );
  }
}
