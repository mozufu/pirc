import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../l10n/app_localizations.dart';
import 'platform/web_page.dart';
import 'router.dart';

/// The forms on the screen, and whether one has changes that are not saved.
///
/// Every way out asks here first: the router for a change of the location (a
/// tab, another item, Back in a pane, a link), the browser before it closes
/// the page, and a [LeaveGuard]'s own page or sheet for its Back.
final leaveGuardsProvider = NotifierProvider<LeaveGuards, bool>(
  LeaveGuards.new,
);

class LeaveGuards extends Notifier<bool> {
  final _guards = <_LeaveGuardState>[];

  @override
  bool build() => false;

  void _report() {
    if (!ref.mounted) return;
    final unsaved = _guards.any((guard) => guard.widget.unsaved);
    if (unsaved == state) return;
    state = unsaved;
    ref.read(webPageProvider)?.askBeforeClosing(unsaved);
  }

  /// The form that [tab] shows for `open=`[open] was sent and may go at once,
  /// before it is built again without its changes.
  void release(AppTab tab, String open) {
    for (final guard in _guards) {
      if (guard.widget.tab == tab && guard.widget.open == open) {
        guard._released = true;
      }
    }
  }

  /// Where the router goes instead of [next]: it stays, and asks, while a form
  /// has changes that [next] would take away. Settings and the other pages of
  /// their own open over a form and keep it; only the tabs replace what they
  /// show.
  ///
  /// This is a redirect and not the router's `onEnter`, which answers a frame
  /// later and so would hold back every page, also the first one.
  String? stay(GoRouter router, GoRouterState next) {
    final uri = next.uri;
    if (uri.path != '/' && !AppTab.values.any((tab) => tab.path == uri.path)) {
      return null;
    }
    final guard = _guards.reversed
        .where((guard) => guard._holds(uri))
        .firstOrNull;
    if (guard == null) return null;
    final extra = next.extra;
    scheduleMicrotask(() async {
      if (await guard._leave()) router.go('$uri', extra: extra);
    });
    return '${router.routerDelegate.currentConfiguration.uri}';
  }
}

/// A form that asks before it is left with [unsaved] changes: "Save",
/// "Discard" or "Keep editing".
class LeaveGuard extends ConsumerStatefulWidget {
  /// A form on a page or sheet of its own; leaving it closes that.
  const LeaveGuard({
    super.key,
    required this.unsaved,
    required this.onSave,
    required this.child,
  }) : tab = null,
       open = null,
       onDiscard = null;

  /// A form that [tab] shows for `open=`[open]. It stays alive behind the
  /// other tabs, so [onDiscard] has to put its values back.
  const LeaveGuard.pane({
    super.key,
    required this.tab,
    required String this.open,
    required this.unsaved,
    required this.onSave,
    required VoidCallback this.onDiscard,
    required this.child,
  });

  final AppTab? tab;
  final String? open;
  final bool unsaved;

  /// Saves, and says whether everything is saved. Null where the form has
  /// nothing to save yet, such as a group that was never made.
  final Future<bool> Function()? onSave;
  final VoidCallback? onDiscard;
  final Widget child;

  @override
  ConsumerState<LeaveGuard> createState() => _LeaveGuardState();
}

class _LeaveGuardState extends ConsumerState<LeaveGuard> {
  late final LeaveGuards _guards = ref.read(leaveGuardsProvider.notifier);
  bool _asking = false;

  // The answer let it go; its form is rebuilt without the changes only later.
  bool _released = false;

  @override
  void initState() {
    super.initState();
    _guards._guards.add(this);
    _report();
  }

  @override
  void didUpdateWidget(LeaveGuard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.unsaved) _released = false;
    if (oldWidget.unsaved != widget.unsaved) _report();
  }

  @override
  void dispose() {
    _guards._guards.remove(this);
    _report();
    super.dispose();
  }

  void _report() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => _guards._report());

  /// Whether it has changes that going to [uri] would take away.
  bool _holds(Uri uri) =>
      widget.unsaved &&
      !_released &&
      (uri.path != widget.tab?.path ||
          uri.queryParameters['open'] != widget.open);

  /// Asks, and returns whether the form may go. A page or sheet of its own is
  /// closed by then.
  Future<bool> _leave() async {
    if (!mounted || _asking) return false;
    _asking = true;
    final choice = await _showLeaveSheet(
      context,
      canSave: widget.onSave != null,
    );
    _asking = false;
    if (!mounted) return false;
    switch (choice) {
      case _Leave.save:
        if (!await widget.onSave!()) return false;
      case _Leave.discard:
        widget.onDiscard?.call();
      case null:
        return false;
    }
    if (mounted && widget.tab == null) {
      final route = ModalRoute.of(context);
      if (route != null && route.isCurrent) Navigator.of(context).pop();
    }
    _released = true;
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.tab != null
      ? widget.child
      : PopScope<Object?>(
          canPop: !widget.unsaved,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) unawaited(_leave());
          },
          child: widget.child,
        );
}

enum _Leave { save, discard }

Future<_Leave?> _showLeaveSheet(BuildContext context, {required bool canSave}) {
  final l10n = AppLocalizations.of(context);
  return showPircSheet<_Leave>(
    context,
    title: canSave ? l10n.leaveTitle : l10n.leaveDiscardTitle,
    useRootNavigator: true,
    builder: (context) => Padding(
      padding: const EdgeInsets.fromLTRB(
        PircSpacing.gutterPhone,
        PircSpacing.stackSm,
        PircSpacing.gutterPhone,
        PircSpacing.stackXl,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: PircSpacing.stackSm,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: PircSpacing.stackSm),
            child: Text(
              l10n.leaveBody,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
          if (canSave)
            FilledButton(
              key: const ValueKey('leave-save'),
              style: inkButtonStyle(context),
              onPressed: () => Navigator.pop(context, _Leave.save),
              child: Text(l10n.save),
            ),
          FilledButton(
            key: const ValueKey('leave-discard'),
            style: dangerButtonStyle(context),
            onPressed: () => Navigator.pop(context, _Leave.discard),
            child: Text(l10n.leaveDiscard),
          ),
          FilledButton(
            key: const ValueKey('leave-keep'),
            style: plainButtonStyle(context),
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.leaveKeep),
          ),
        ],
      ),
    ),
  );
}
