import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../router.dart';
import 'storage.dart';

/// Writes what is still being typed when the page is left or the app goes out
/// of sight, without waiting for the typing to pause.
class DraftKeeper extends ConsumerStatefulWidget {
  const DraftKeeper({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<DraftKeeper> createState() => _DraftKeeperState();
}

class _DraftKeeperState extends ConsumerState<DraftKeeper> {
  late final SharedPreferences _prefs = ref.read(sharedPreferencesProvider);
  late final AppLifecycleListener _lifecycle;
  GoRouter? _router;

  void _keep() => flushTypedDrafts(_prefs);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state != AppLifecycleState.resumed) _keep();
      },
    );
  }

  @override
  void dispose() {
    _router?.routerDelegate.removeListener(_keep);
    _lifecycle.dispose();
    _keep();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(routerProvider);
    if (!identical(router, _router)) {
      _router?.routerDelegate.removeListener(_keep);
      _router = router..routerDelegate.addListener(_keep);
    }
    return widget.child;
  }
}
