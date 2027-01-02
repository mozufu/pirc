import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'connection/connection.dart';
import 'connection/connection_screens.dart';
import 'first_run/first_run.dart';
import 'leave_guard.dart';
import 'me/me_screen.dart';
import 'notifications/notification_check.dart';
import 'notifications/notification_open.dart';
import 'preferences.dart';
import 'route_transition.dart';
import 'settings/project_notes.dart';
import 'settings/basic_pages.dart';
import 'settings/device_page.dart';
import 'settings/devices_page.dart';
import 'settings/pairing_approval.dart';
import 'settings/more_pages.dart';
import 'settings/notifications_page.dart';
import 'settings/pot_domains_page.dart';
import 'settings/pots_page.dart';
import 'settings/providers_page.dart';
import 'settings/settings_screen.dart';
import 'settings/files_page.dart';
import 'settings/trash_page.dart';
import 'tab_screen.dart';
import 'tab_transition.dart';
import 'updates/about_page.dart';
import 'web_cjk_fonts.dart';

/// The four tabs, in rail and tab-bar order.
enum AppTab {
  chat('/chat'),
  work('/work'),
  activity('/activity'),
  calendar('/calendar');

  const AppTab(this.path);
  final String path;
}

/// Where the router starts: the approval page the Web build's own address asks
/// for, else the start tab setting. A location in the address (a `#/` route)
/// comes before either. Tests override it.
final initialLocationProvider = Provider<String>((ref) {
  if (ref.read(isWebProvider)) {
    final approval = approvalLocation(ref.read(webAddressProvider));
    if (approval != null) return approval;
  }
  return ref.read(startTabProvider);
});

/// The address the Web build's page was opened at. The app's own pages are in
/// its fragment, which the router reads by itself; its query is read here.
final webAddressProvider = Provider<Uri>((ref) => Uri.base);

/// The query parameters that name an approval page: management access and
/// pairing v2.
const _approvalParameters = ['nativeManagement', 'pair'];

/// The router location of the approval page [address] asks for
/// (`/?nativeManagement=<id>`, `/?pair=<id>`), or null.
String? approvalLocation(Uri address) {
  if (address.path != '/' && address.path.isNotEmpty) return null;
  final asked = Uri(path: '/', query: address.query);
  final location = Uri.parse(readableLocation(asked) ?? asked.toString());
  return _approvalParameters.any(location.queryParameters.containsKey)
      ? location.toString()
      : null;
}

/// Pages shown instead of the app while the connection needs something.
const _gatePaths = {'/pair', '/upgrade', '/signed-out', tokenUnreadablePath};

/// Shown while the saved sign-in cannot be read.
const tokenUnreadablePath = '/sign-in-unreadable';

/// The page the connection [phase] requires, or null when the app may show
/// any page.
String? gateFor(ConnectionPhase phase) => switch (phase) {
  ConnectionPhase.unpaired => '/pair',
  ConnectionPhase.upgradeRequired => '/upgrade',
  ConnectionPhase.signedOut => '/signed-out',
  ConnectionPhase.tokenUnreadable => tokenUnreadablePath,
  _ => null,
};

/// A link can carry anything, and reading a query value that is not UTF-8
/// behind its percent signs throws. [location] without such values, or null
/// when every value can be read. The router compares and reads queries, so it
/// is only ever given a location this has passed.
String? readableLocation(Uri location) {
  bool readable(String part) {
    try {
      Uri.splitQueryString(part);
      return true;
    } on FormatException {
      return false;
    }
  }

  if (readable(location.query)) return null;
  final kept = location.query.split('&').where(readable).join('&');
  return Uri(path: location.path, query: kept.isEmpty ? null : kept).toString();
}

/// Each tab is one page whose open item is the `open` query parameter, so
/// opening or closing an item updates the page instead of pushing another
/// one: the list keeps its state in every layout.
final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier(0);
  void bumped() => refresh.value++;
  ref.listen(
    connectionProvider.select((status) => status.phase),
    (_, _) => bumped(),
  );
  ref.listen(firstRunSeenProvider, (_, _) => bumped());
  final branchObservers = <int, NavigatorObserver>{
    for (final tab in AppTab.values)
      tab.index: _BranchBackObserver(tab.index, (index, canPop) {
        if (!ref.mounted) return;
        ref.read(shellBranchCanPopProvider.notifier).set(index, canPop);
      }),
  };
  final fontEnabled = ref.read(webFontFallbackEnabledProvider);
  final fontGate = fontEnabled ? ref.read(webFontBackgroundGateProvider) : null;
  final rootFontObserver = fontGate == null
      ? null
      : WebFontTransitionObserver(fontGate);
  final branchFontObservers = <int, WebFontTransitionObserver>{
    if (fontGate != null)
      for (final tab in AppTab.values)
        tab.index: WebFontTransitionObserver(fontGate),
  };
  ref.onDispose(() {
    rootFontObserver?.dispose();
    for (final observer in branchFontObservers.values) {
      observer.dispose();
    }
  });
  final initial = ref.watch(initialLocationProvider);
  // The platform's own location (a `#/` route, a deep link) wins over
  // [initial], unless it has to be cleaned first.
  final cleaned = readableLocation(
    Uri.parse(WidgetsBinding.instance.platformDispatcher.defaultRouteName),
  );
  final router = GoRouter(
    initialLocation: cleaned ?? readableLocation(Uri.parse(initial)) ?? initial,
    overridePlatformDefaultLocation: cleaned != null,
    refreshListenable: refresh,
    observers: [?rootFontObserver],
    redirect: (context, state) {
      final stay = ref
          .read(leaveGuardsProvider.notifier)
          .stay(GoRouter.of(context), state);
      if (stay != null) return stay;
      final here = state.matchedLocation;
      final web = ref.read(isWebProvider);
      final status = ref.read(connectionProvider);
      final phase = status.phase;
      if (firstRunNeedsWelcome(
        isWeb: web,
        seen: ref.read(firstRunSeenProvider),
        status: status,
      )) {
        return here == welcomeLocation ? null : welcomeLocation;
      }
      final gate = gateFor(phase);
      if (gate != null) return here == gate ? null : gate;
      // Only a genuine new native pairing stays on its page while its first
      // connection settles (the pairing screen owns offline retry controls).
      // Web and ordinary saved credentials must never be parked here.
      if (!web &&
          status.pairingInProgress &&
          here == '/pair' &&
          (phase == ConnectionPhase.connecting ||
              phase == ConnectionPhase.offline)) {
        return null;
      }
      if (_gatePaths.contains(here) || here == welcomeLocation) {
        // A Web page reloaded to sign in or to get a new build still has
        // the approval it was opened for in its address.
        final approval = web
            ? approvalLocation(ref.read(webAddressProvider))
            : null;
        return approval ?? ref.read(startTabProvider);
      }
      // `/` is only the Web build's approval pages: management access
      // (`?nativeManagement=`) and pairing v2 (`?pair=`).
      final query = state.uri.queryParameters;
      if (here == '/' && !(web && _approvalParameters.any(query.containsKey))) {
        return ref.read(startTabProvider);
      }
      return null;
    },
    routes: [
      StatefulShellRoute(
        navigatorContainerBuilder: (context, shell, children) =>
            TabBranchContainer(
              currentIndex: shell.currentIndex,
              unopened: (index) => TabScreen(
                tab: AppTab.values[index],
                location: Uri(path: AppTab.values[index].path),
              ),
              children: children,
            ),
        pageBuilder: (context, state, shell) => pircRoutePage(
          context: context,
          state: state,
          child: _ShellBackScope(
            currentIndex: shell.currentIndex,
            child: shell,
          ),
        ),
        branches: [
          for (final tab in AppTab.values)
            StatefulShellBranch(
              observers: [
                branchObservers[tab.index]!,
                ?branchFontObservers[tab.index],
              ],
              routes: [
                GoRoute(
                  path: tab.path,
                  pageBuilder: (context, state) => NoTransitionPage(
                    key: ValueKey(tab),
                    child: TabScreen(
                      tab: tab,
                      openItem: state.uri.queryParameters['open'],
                      side: state.uri.queryParameters['side'],
                      location: state.uri,
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
      GoRoute(
        path: '/settings',
        pageBuilder: (context, state) => pircRoutePage(
          context: context,
          state: state,
          child: const SettingsScreen(),
        ),
      ),
      GoRoute(
        path: meLocation,
        pageBuilder: (context, state) => pircRoutePage(
          context: context,
          state: state,
          child: MeScreen(chart: state.uri.queryParameters['chart']),
        ),
      ),
      GoRoute(
        path: '/pair',
        pageBuilder: (context, state) => pircRoutePage(
          context: context,
          state: state,
          child: const PairingScreen(),
        ),
      ),
      GoRoute(
        path: welcomeLocation,
        pageBuilder: (context, state) => pircRoutePage(
          context: context,
          state: state,
          child: const FirstRunWelcome(),
        ),
      ),
      // A tapped question notification (C § 6.2): checked before anything
      // can be sent.
      GoRoute(
        path: notificationCheckPath,
        redirect: (context, state) {
          final q = state.uri.queryParameters;
          return q['session'] == null ||
                  q['interaction'] == null ||
                  q['epoch'] == null
              ? ref.read(startTabProvider)
              : null;
        },
        pageBuilder: (context, state) {
          final q = state.uri.queryParameters;
          // Gone again in a moment, mostly before a movement would end, and
          // the conversation then slides in over it.
          return NoTransitionPage(
            key: state.pageKey,
            child: NotificationCheckScreen(
              key: ValueKey(state.uri.toString()),
              question: QuestionOpen(
                sessionId: q['session']!,
                interactionId: q['interaction']!,
                epoch: q['epoch']!,
                choice: q['choice'],
                label: q['label'],
              ),
            ),
          );
        },
      ),
      GoRoute(
        path: '/',
        pageBuilder: (context, state) {
          final query = state.uri.queryParameters;
          final pair = query['pair'];
          return pircRoutePage(
            context: context,
            state: state,
            child: pair != null && !query.containsKey('nativeManagement')
                ? PairingApprovalScreen(requestId: pair)
                : ManagementApprovalScreen(
                    requestId: query['nativeManagement'] ?? '',
                  ),
          );
        },
      ),
      for (final (path, page) in [
        ('device', const ThisDevicePage()),
        ('devices', const DevicesPage()),
        ('general', const GeneralPage()),
        ('account', const AccountPage()),
        ('about', const AboutPage()),
        ('providers', const ProvidersPage()),
        ('pots', const PotsSettingsPage()),
        ('pots/domains', const PotDomainsPage()),
        ('memory', const MemoryPage()),
        ('notifications', const NotificationsPage()),
        ('calendar', const CalendarAccessPage()),
        ('modes', const ModesPage()),
        ('trash', const TrashPage()),
        ('files', const FilesPage()),
      ])
        GoRoute(
          path: '/settings/$path',
          pageBuilder: (context, state) =>
              pircRoutePage(context: context, state: state, child: page),
        ),
      GoRoute(
        path: '/settings/memory/:node/:ledger',
        pageBuilder: (context, state) => pircRoutePage(
          context: context,
          state: state,
          child: ProjectNotesPage(
            node: state.pathParameters['node']!,
            ledger: state.pathParameters['ledger']!,
            name: state.uri.queryParameters['name'],
          ),
        ),
      ),
      GoRoute(
        path: '/upgrade',
        pageBuilder: (context, state) => pircRoutePage(
          context: context,
          state: state,
          child: const UpgradeScreen(),
        ),
      ),
      GoRoute(
        path: '/signed-out',
        pageBuilder: (context, state) => pircRoutePage(
          context: context,
          state: state,
          child: const SignedOutScreen(),
        ),
      ),
      GoRoute(
        path: tokenUnreadablePath,
        pageBuilder: (context, state) => pircRoutePage(
          context: context,
          state: state,
          child: const TokenUnreadableScreen(),
        ),
      ),
    ],
  );
  // What the platform reports later (the address edited, back and forward, a
  // deep link) is cleaned the same way, before the router reads it.
  final addresses = router.routeInformationProvider;
  addresses.addListener(() {
    final readable = readableLocation(addresses.value.uri);
    if (readable == null) return;
    unawaited(
      addresses.didPushRouteInformation(
        RouteInformation(uri: Uri.parse(readable)),
      ),
    );
  });
  ref.onDispose(router.dispose);
  ref.onDispose(refresh.dispose);
  return router;
});

/// Mirrors the active branch's Back ownership on the root shell route and
/// stops the still-mounted inactive branch navigators from overwriting it.
///
/// Flutter's root Navigator history notifications only see the root route's
/// own pop disposition. Keeping this shell route's [PopScope] in sync with
/// the active page's Back ownership and local Navigator route stack lets a
/// root push, pop, local sheet or branch reactivation restore framework Back
/// registration; inactive branches cannot dispatch stale signals.
class _ShellBackScope extends ConsumerWidget {
  const _ShellBackScope({required this.currentIndex, required this.child});

  final int currentIndex;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pageBlocks = ref.watch(shellBackBlocksPopProvider);
    final branchCanPop =
        ref.watch(shellBranchCanPopProvider)[currentIndex] ?? false;
    final blocks = pageBlocks || branchCanPop;
    return NotificationListener<NavigationNotification>(
      onNotification: (_) => true,
      child: PopScope(canPop: !blocks, child: child),
    );
  }
}

/// Reports the branch Navigator's actual route stack so local modal routes
/// such as a list row's actions sheet count toward active branch Back
/// ownership without relying on nested NavigationNotification events.
class _BranchBackObserver extends NavigatorObserver {
  _BranchBackObserver(this.tabIndex, this.onChanged);

  final int tabIndex;
  final void Function(int tabIndex, bool canPop) onChanged;

  void _scheduleReport() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final state = navigator;
      onChanged(tabIndex, state != null && state.mounted && state.canPop());
    });
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _scheduleReport();

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _scheduleReport();

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _scheduleReport();

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _scheduleReport();

  @override
  void didChangeTop(
    Route<dynamic> topRoute,
    Route<dynamic>? previousTopRoute,
  ) => _scheduleReport();
}
