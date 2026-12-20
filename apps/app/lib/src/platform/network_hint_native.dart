import 'package:connectivity_plus/connectivity_plus.dart';

import 'network_hint.dart';

NetworkHint platformNetworkHint() => _ConnectivityHint();

/// Android (ConnectivityManager) and macOS (NWPathMonitor) through
/// connectivity_plus: any interface other than "none" counts as a network.
class _ConnectivityHint implements NetworkHint {
  final _connectivity = Connectivity();

  static bool _online(List<ConnectivityResult> results) =>
      results.any((result) => result != ConnectivityResult.none);

  @override
  Future<bool> current() async =>
      _online(await _connectivity.checkConnectivity());

  @override
  Stream<bool> get changes =>
      _connectivity.onConnectivityChanged.map(_online).distinct();
}
