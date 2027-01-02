import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide DrawerButton;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../l10n/app_localizations.dart';
import 'activity/activity_data.dart';
import 'activity/activity_screen.dart';
import 'activity/pov_screen.dart';
import 'back_gesture.dart';
import 'back_preview.dart';
import 'back_resolver.dart';
import 'calendar/calendar_detail.dart';
import 'calendar/calendar_screen.dart';
import 'chat/chat_data.dart';
import 'chat/chat_list_screen.dart';
import 'chat/decision_sheet.dart';
import 'chat/effect_sheet.dart';
import 'chat/group_conversation_screen.dart';
import 'chat/group_info_screen.dart';
import 'chat/handover_screen.dart';
import 'chat/new_group_screen.dart';
import 'chat/new_pot_screen.dart';
import 'chat/pot_conversation_screen.dart';
import 'chat/pot_profile_screen.dart';
import 'chat/pot_settings_screen.dart';
import 'chat/retire_screen.dart';
import 'chat/thread_data.dart';
import 'composer/composer_input.dart';
import 'connection/connection.dart';
import 'leave_guard.dart';
import 'preferences.dart';
import 'router.dart';
import 'shell/app_drawer.dart';
import 'tab_swipe.dart';
import 'tab_transition.dart';
import 'work/new_conversation/new_conversation_screen.dart';
import 'work/project_screen.dart';
import 'work/work_conversation.dart';
import 'work/work_side.dart';
import 'work/work_data.dart';
import 'work/work_list_screen.dart';

/// Whether the active shell branch currently owns Back for its open item,
/// drawer, IME focus or a blocked restore.
///
/// The root shell route mirrors this state with a [PopScope] so Flutter's
/// root navigation notifications stay correct when a branch is reactivated or
/// a root route is pushed and popped over an open tab.
final shellBackBlocksPopProvider = NotifierProvider<ShellBackBlocksPop, bool>(
  ShellBackBlocksPop.new,
);

class ShellBackBlocksPop extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool value) {
    if (state != value) state = value;
  }
}

/// Whether each shell branch's local [Navigator] can pop a route above its
/// tab page, such as a bottom sheet opened from the list.
final shellBranchCanPopProvider =
    NotifierProvider<ShellBranchCanPop, Map<int, bool>>(ShellBranchCanPop.new);

class ShellBranchCanPop extends Notifier<Map<int, bool>> {
  @override
  Map<int, bool> build() => const {};

  void set(int tabIndex, bool canPop) {
    if ((state[tabIndex] ?? false) == canPop) return;
    state = Map.unmodifiable({...state, tabIndex: canPop});
  }
}

/// Whether the live IME inset is open, without registering a [MediaQuery]
/// dependency on the caller. Gesture handlers use this so a route or drag is
/// checked against the inset at the moment it starts, updates or commits,
/// even when the surrounding page did not rebuild for the inset change.
bool _keyboardInsetOpen(BuildContext context) =>
    (context
            .getInheritedWidgetOfExactType<MediaQuery>()
            ?.data
            .viewInsets
            .bottom ??
        0) >
    0;

/// Provides only whether the IME is open to the tab page.
///
/// The scope itself follows every inset pixel, but its child is one stable
/// widget instance, and dependents are notified only when the open state
/// changes. Opening or closing the IME therefore rebuilds the tab once
/// instead of on every inset step.
class _KeyboardOpenScope extends StatelessWidget {
  const _KeyboardOpenScope({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => _KeyboardOpenScopeInherited(
    open: MediaQuery.viewInsetsOf(context).bottom > 0,
    child: child,
  );
}

class _KeyboardOpenScopeInherited extends InheritedWidget {
  const _KeyboardOpenScopeInherited({required this.open, required super.child});

  final bool open;

  static bool openOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_KeyboardOpenScopeInherited>()!
      .open;

  @override
  bool updateShouldNotify(_KeyboardOpenScopeInherited oldWidget) =>
      open != oldWidget.open;
}

/// One tab in the adaptive frame: the Chat, Work, Activity and Calendar
/// lists and their open items.
class TabScreen extends ConsumerStatefulWidget {
  const TabScreen({
    super.key,
    required this.tab,
    this.openItem,
    this.side,
    this.location,
  });

  final AppTab tab;
  final String? openItem;

  /// The whole location: `approval=<id>`, `effectApproval=<id>` or
  /// `budget=<id>` (where a push lands) opens that decision's sheet over
  /// the tab.
  final Uri? location;

  /// What the side pane shows (`result:<id>`, `panel:<section>`, a pot's
  /// `profile`, a group's `group-info`).
  final String? side;

  @override
  ConsumerState<TabScreen> createState() => _TabScreenState();
}

class _TabScreenState extends ConsumerState<TabScreen> {
  final _pane = PircPaneController();
  bool _routeTopmost = true;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocusChanged);
    _pane.dispose();
    super.dispose();
  }

  /// A root-navigator sheet or dialog can take focus without changing this
  /// branch's inherited route state; re-evaluate topmost so the pane's local
  /// edge drag becomes stale and cancels instead of committing under it.
  void _onFocusChanged() {
    if (!mounted) return;
    final topmost = isBackRouteTopmost(context);
    if (topmost == _routeTopmost) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final next = isBackRouteTopmost(context);
      if (next != _routeTopmost) setState(() => _routeTopmost = next);
    });
  }

  @override
  Widget build(BuildContext context) => _KeyboardOpenScope(
    child: Consumer(
      builder: (context, ref, _) =>
          _buildPage(context, ref, _KeyboardOpenScopeInherited.openOf(context)),
    ),
  );

  Widget _buildPage(BuildContext context, WidgetRef ref, bool keyboardOpen) {
    final l10n = AppLocalizations.of(context);
    final shell = StatefulNavigationShell.maybeOf(context);
    final tab = widget.tab;
    final side = widget.side;
    final location = widget.location;
    final layout = PircLayout.forWidth(MediaQuery.widthOf(context));
    final desktop = layout == PircLayout.desktop;
    final compactOrPortrait =
        layout == PircLayout.compact || layout == PircLayout.portrait;
    final keepTabs = ref.watch(keepTabsProvider);
    // The root page comes in beside the finger when a tab opens there.
    final open =
        !keepTabs &&
            layout == PircLayout.compact &&
            shell?.currentIndex != tab.index &&
            TabSwipeScope.neighbourOf(context) == tab.index
        ? null
        : widget.openItem;
    final here = location ?? Uri(path: tab.path);
    final content = open == null ? null : _content(context, open, desktop);
    if (tab == AppTab.chat && open != null && open.startsWith('handover:')) {
      // Rebuild when the handover record arrives so its Back destination is
      // the source pot's profile, not the temporary `/chat` fallback.
      ref.watch(
        handoverProvider(
          open.substring('handover:'.length),
        ).select((value) => value.value?.fromPotId),
      );
    }
    String? resolveBack() => resolveBackLocation(
      tab: tab,
      location: here,
      handoverFromPot: (id) => ref.read(handoverProvider(id)).value?.fromPotId,
    );
    final back = open == null ? null : resolveBack();
    final canGoBack = content != null && back != null;
    final drawerOpen = ref.watch(drawerOpenProvider);
    final avatarMovement = ref.watch(avatarMovementProvider);
    final blocked = ref.watch(connectionProvider.select(isBackInputBlocked));
    // Establish inherited-route/TickerMode dependencies so hiding the branch
    // or pushing a route on its navigator rebuilds this tab and disables its
    // local edge gesture. Root-navigator modals are tracked through focus.
    final topmost = isBackRouteTopmost(context);
    _routeTopmost = topmost;
    final preview = back == null
        ? null
        : resolveBackPreview(tab: tab, destination: Uri.parse(back));
    final paneBackEnabled =
        compactOrPortrait &&
        canGoBack &&
        side == null &&
        !drawerOpen &&
        !blocked &&
        topmost &&
        !keyboardOpen;
    // A page that asks before it goes does not follow the finger away.
    final unsaved = ref.watch(leaveGuardsProvider);
    void navigateBack() {
      final latest = resolveBack();
      if (latest != null) context.go(latest);
    }

    // The local edge drag owns its own pointer; re-check live state at commit
    // so a stale release can never route under an overlay. Focused drafts
    // stay allowed when the IME is not shown (UI restores focus on cancel).
    void localBack() {
      if (!compactOrPortrait || side != null || !canGoBack) return;
      if (ref.read(drawerOpenProvider) ||
          isBackInputBlocked(ref.read(connectionProvider)) ||
          _keyboardInsetOpen(context) ||
          !isBackRouteTopmost(context)) {
        return;
      }
      navigateBack();
    }

    bool canStartBackGesture() {
      if (!paneBackEnabled || unsaved) return false;
      if (_keyboardInsetOpen(context)) return false;
      return true;
    }

    bool canDragDrawer() {
      if (isBackInputBlocked(ref.read(connectionProvider))) return false;
      if (!isBackRouteTopmost(context)) return false;
      if (_keyboardInsetOpen(context)) return false;
      return true;
    }

    bool canOpenDrawer() {
      if (!canDragDrawer()) return false;
      return open == null ||
          layout == PircLayout.landscape ||
          layout == PircLayout.desktop;
    }

    void selectTab(int index) => shell?.goBranch(
      index,
      initialLocation:
          index == shell.currentIndex ||
          (!keepTabs && layout == PircLayout.compact),
    );

    final swipeTabs =
        ref.watch(swipeTabsProvider) &&
        layout == PircLayout.compact &&
        open == null;
    bool canSwipeTabs() =>
        swipeTabs &&
        mounted &&
        !ref.read(drawerOpenProvider) &&
        canDragDrawer();
    // The system goes back from Android's edges; the app leaves them alone.
    final systemEdges = defaultTargetPlatform == TargetPlatform.android;

    final tabMotion = TabBranchMotionScope.maybeOf(context);
    Widget part(Widget child, String name) => TabContentMotion(
      key: child.key ?? ValueKey('tab-content:${tab.name}:$name'),
      motion: tabMotion,
      tabIndex: tab.index,
      part: name,
      child: child,
    );
    final listScreen = switch (tab) {
      AppTab.chat => ChatListScreen(openId: open),
      AppTab.work => WorkListScreen(
        openId: open,
        onNew: () => openNewConversation(context, ref),
      ),
      AppTab.calendar => const CalendarScreen(),
      AppTab.activity => ActivityListScreen(location: here),
    };
    final sideScreen = open == null || side == null
        ? null
        : tab == AppTab.work
        ? workSide(context, open, side)
        : tab == AppTab.chat && side == profileSide && open.startsWith('pot:')
        ? PotProfileScreen(
            key: ValueKey('profile:$open'),
            potId: open.substring('pot:'.length),
            closeIcon: desktop,
            onClose: () => context.go(chatLocation(open)),
          )
        : tab == AppTab.chat && side == groupInfoSide && !open.contains(':')
        ? GroupInfoScreen(
            key: ValueKey('group-info:$open'),
            threadId: open,
            closeIcon: desktop,
            onClose: () => context.go(chatLocation(open)),
          )
        : null;
    final page = BackGestureRegion(
      eligible: paneBackEnabled && !unsaved,
      canStart: canStartBackGesture,
      gestureKey: backGesturePageKey(here),
      beginBack: _pane.beginBack,
      updateBack: _pane.updateBack,
      cancelBack: _pane.cancelBack,
      commitBack: _pane.commitBack,
      child: _BackPopScope(
        canGoBack: canGoBack,
        onBack: canGoBack ? navigateBack : null,
        drawerOpen: drawerOpen,
        blocked: blocked,
        activeBranch: shell == null || shell.currentIndex == tab.index,
        child: PushDrawer(
          open: drawerOpen,
          onOpen: () {
            if (!canOpenDrawer()) return;
            ref.read(drawerOpenProvider.notifier).open();
          },
          onClose: () {
            if (blocked) return;
            ref.read(drawerOpenProvider.notifier).close();
          },
          closeLabel: l10n.closeDrawer,
          canOpen: canOpenDrawer,
          canDrag: canDragDrawer,
          // Left of the first tab is the drawer.
          openFrom: swipeTabs
              ? (tab.index == 0
                    ? PushDrawerOpenFrom.page
                    : PushDrawerOpenFrom.none)
              : systemEdges
              ? PushDrawerOpenFrom.none
              : PushDrawerOpenFrom.edge,
          drawer: const AppDrawer(),
          child: AdaptiveScaffold(
            destinations: [
              PircDestination(
                icon: LucideIcons.messageCircle,
                selectedFill: PircTabGlyph.chat,
                label: l10n.tabChat,
                badge: ref.watch(chatBadgeProvider),
              ),
              PircDestination(
                icon: LucideIcons.briefcase,
                selectedFill: PircTabGlyph.work,
                outline: PircTabGlyph.briefcase,
                label: l10n.tabWork,
                badge: ref.watch(workBadgeProvider),
              ),
              PircDestination(
                icon: LucideIcons.clock,
                selectedFill: PircTabGlyph.activity,
                label: l10n.tabActivity,
                badge: ref.watch(activityBadgeProvider),
              ),
              PircDestination(
                icon: LucideIcons.calendar,
                selectedFill: PircTabGlyph.calendar,
                label: l10n.tabCalendar,
              ),
            ],
            selectedIndex: tab.index,
            onDestinationSelected: selectTab,
            list: TabSwipeDetector(
              key: ValueKey('tab-swipe:${tab.name}'),
              index: tab.index,
              canStart: canSwipeTabs,
              onSelect: selectTab,
              child: part(listScreen, 'list'),
            ),
            content: content == null ? null : part(content, 'content'),
            side: sideScreen == null ? null : part(sideScreen, 'side'),
            // Rule C makes work panels a page below 900; information about a
            // chat item slides in from the right at 600–899 (E spec § 9) and
            // closes when the user taps outside it.
            sideFullPage: tab == AppTab.work,
            canDismissSide:
                _isSideDismissTarget(tab: tab, open: open, side: side)
                ? () => _sideDismissAllowed(
                    ref: ref,
                    context: context,
                    tab: tab,
                    open: open,
                    side: side,
                    layout: layout,
                  )
                : null,
            onSideDismiss:
                _isSideDismissTarget(tab: tab, open: open, side: side)
                ? () {
                    if (!_sideDismissAllowed(
                      ref: ref,
                      context: context,
                      tab: tab,
                      open: open,
                      side: side,
                      layout: layout,
                    )) {
                      return;
                    }
                    context.go(chatLocation(open!));
                  }
                : null,
            canGoBack: paneBackEnabled,
            onBack: paneBackEnabled ? localBack : null,
            edgeBack: !systemEdges && !unsaved,
            backPreview: preview,
            paneController: _pane,
            avatarMovement: avatarMovement,
            placeholder: part(_Empty(text: l10n.nothingOpen), 'placeholder'),
          ),
        ),
      ),
    );
    final at = location;
    return at == null ? page : _DecisionOpener(location: at, child: page);
  }

  /// The open item's screen, or null when [open] names nothing this tab
  /// shows (the list then stays).
  Widget? _content(BuildContext context, String open, bool desktop) {
    final tab = widget.tab;
    final params = widget.location?.queryParameters ?? const <String, String>{};
    return switch (tab) {
      AppTab.work when open.startsWith('project:') => ProjectScreen(
        key: ValueKey(open),
        workspaceId: open.substring('project:'.length),
        showBack: !desktop,
      ),
      AppTab.work when open == newConversationKey => NewConversationScreen(
        key: const ValueKey(newConversationKey),
        showBack: !desktop,
        from: params['from'],
      ),
      AppTab.work => WorkConversation(
        key: ValueKey(open),
        sessionId: open,
        showBack: !desktop,
      ),
      AppTab.chat when open.startsWith('settings:') => PotSettingsScreen(
        key: ValueKey(open),
        potId: open.substring('settings:'.length),
        section: params['section'],
      ),
      AppTab.chat when open.startsWith('handover-new:') => HandoverScreen.start(
        key: ValueKey(open),
        potId: open.substring('handover-new:'.length),
      ),
      AppTab.chat when open.startsWith('handover:') => HandoverScreen.existing(
        key: ValueKey(open),
        handoverId: open.substring('handover:'.length),
      ),
      AppTab.chat when open.startsWith('retire:') => RetireScreen(
        key: ValueKey(open),
        potId: open.substring('retire:'.length),
      ),
      AppTab.chat when open == newPotKey => NewPotScreen(
        key: const ValueKey(newPotKey),
        showBack: !desktop,
      ),
      AppTab.chat when open == newGroupKey => NewGroupScreen(
        key: const ValueKey(newGroupKey),
        showBack: !desktop,
      ),
      // A pot's conversation, a direct thread by its ID (a deleted pot's,
      // read-only), a group by its ID, or a pot DM by its ID: read only, as
      // its first pot sees it (E20).
      AppTab.chat when open.startsWith('pot:') || !open.contains(':') =>
        PotConversationScreen(
          key: ValueKey(open),
          chatKey: open,
          showBack: !desktop,
          otherThread: (context, thread) => thread.isGroup
              ? GroupConversationScreen(threadId: open, showBack: !desktop)
              : PovThreadScreen(
                  potId: thread.pots.firstOrNull ?? '',
                  threadId: open,
                  showBack: !desktop,
                  onBack: () => context.go(tab.path),
                ),
        ),
      AppTab.calendar => CalendarDetail(
        key: ValueKey(open),
        itemId: open,
        showBack: !desktop,
        // "Skip…" on a missed-run notification: ask to skip it.
        askSkip: params['action'] == 'skip',
      ),
      AppTab.activity when povPotOf(open) != null => switch ((
        params['thread'],
        params['work'],
      )) {
        (final String thread, _) => PovThreadScreen(
          key: ValueKey('$open/thread/$thread'),
          potId: povPotOf(open)!,
          threadId: thread,
        ),
        (_, final String work) => PovWorkScreen(
          key: ValueKey('$open/work/$work'),
          potId: povPotOf(open)!,
          workId: work,
        ),
        _ => PovScreen(
          key: ValueKey(open),
          potId: povPotOf(open)!,
          showBack: !desktop,
        ),
      },
      _ => null,
    };
  }
}

/// Intercepts system Back for this tab without stealing it from the
/// keyboard, an open drawer, a higher route or a blocked connection restore.
///
/// [canGoBack] and [onBack] are the only Back decision the page needs;
/// [resolveBackLocation] computes them.
class _BackPopScope extends ConsumerStatefulWidget {
  const _BackPopScope({
    required this.canGoBack,
    required this.onBack,
    required this.drawerOpen,
    required this.blocked,
    required this.activeBranch,
    required this.child,
  });

  final bool canGoBack;
  final VoidCallback? onBack;
  final bool drawerOpen;
  final bool blocked;
  final bool activeBranch;
  final Widget child;

  @override
  ConsumerState<_BackPopScope> createState() => _BackPopScopeState();
}

class _BackPopScopeState extends ConsumerState<_BackPopScope> {
  late bool _editing;

  @override
  void initState() {
    super.initState();
    _editing = hasEditableFocus();
    FocusManager.instance.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocusChanged);
    super.dispose();
  }

  void _onFocusChanged() {
    final editing = hasEditableFocus();
    if (editing != _editing && mounted) {
      setState(() => _editing = editing);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Keep the route from popping while this page owns Back: an open item,
    // the soft keyboard of a focused field or a blocked restore.
    final keyboardOpen = softKeyboardShown(context);
    final canPop =
        !widget.blocked && !(_editing && keyboardOpen) && !widget.canGoBack;
    final blocksRoot = !canPop || widget.drawerOpen;
    if (widget.activeBranch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.activeBranch) return;
        ref.read(shellBackBlocksPopProvider.notifier).set(blocksRoot);
      });
    }
    return PopScope(
      canPop: canPop,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || widget.blocked) return;
        // PushDrawer has its own PopScope and closes itself; this page must
        // not also close the item or panel under it.
        if (widget.drawerOpen) return;
        final used = dismissEditableFocus(
          keyboardOpen: softKeyboardShown(context),
        );
        if (used) return;
        if (ComposerOverlays.dismissTop()) return;
        if (widget.canGoBack) widget.onBack?.call();
      },
      child: widget.child,
    );
  }
}

/// Opens the sheet of `approval=<id>`, `effectApproval=<id>` or
/// `budget=<id>` once and takes the
/// parameter out of the location, so Back and a rebuild do not open it
/// again.
class _DecisionOpener extends StatefulWidget {
  const _DecisionOpener({required this.location, required this.child});

  final Uri location;
  final Widget child;

  @override
  State<_DecisionOpener> createState() => _DecisionOpenerState();
}

class _DecisionOpenerState extends State<_DecisionOpener> {
  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void didUpdateWidget(_DecisionOpener old) {
    super.didUpdateWidget(old);
    if (old.location != widget.location) _check();
  }

  void _check() {
    final params = widget.location.queryParameters;
    final approval = params['approval'], budget = params['budget'];
    final effect = params['effectApproval'];
    if (approval == null && budget == null && effect == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final rest = {...params}
        ..remove('approval')
        ..remove('budget')
        ..remove('effectApproval');
      context.go(
        Uri(
          path: widget.location.path,
          queryParameters: rest.isEmpty ? null : rest,
        ).toString(),
      );
      if (approval != null) {
        showApprovalSheet(context, approval);
      } else if (effect != null) {
        showEffectApprovalSheet(context, effect);
      } else {
        showBudgetRequestSheet(context, budget!);
      }
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _Empty extends StatelessWidget {
  const _Empty({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(PircSpacing.stackXl),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ),
  );
}

/// Whether this chat location shows the portrait 440 information panel that
/// [AdaptiveScaffold.onSideDismiss] closes.
bool _isSideDismissTarget({
  required AppTab tab,
  required String? open,
  required String? side,
}) =>
    tab == AppTab.chat &&
    open != null &&
    ((side == profileSide && open.startsWith('pot:')) ||
        (side == groupInfoSide && !open.contains(':')));

/// Re-checks the live route and higher layers at dismiss start and at commit
/// so a stale drag or tap cannot dismiss under a sheet, the drawer, a blocked
/// restore or a new side target.
bool _sideDismissAllowed({
  required WidgetRef ref,
  required BuildContext context,
  required AppTab tab,
  required String? open,
  required String? side,
  required PircLayout layout,
}) {
  if (!_isSideDismissTarget(tab: tab, open: open, side: side) ||
      layout != PircLayout.portrait) {
    return false;
  }
  if (ref.read(drawerOpenProvider) ||
      isBackInputBlocked(ref.read(connectionProvider)) ||
      _keyboardInsetOpen(context) ||
      !isBackRouteTopmost(context)) {
    return false;
  }
  final current = ref.read(routerProvider).routeInformationProvider.value.uri;
  return current.path == tab.path &&
      current.queryParameters['open'] == open &&
      current.queryParameters['side'] == side;
}
