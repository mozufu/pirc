import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection/connection.dart';

/// A transient disconnect retains the last identity. Only a different
/// Gateway or account invalidates a reader's manual expansion choices.
final readingAccountProvider =
    NotifierProvider<_ReadingAccount, (Uri, String?)?>(_ReadingAccount.new);

class _ReadingAccount extends Notifier<(Uri, String?)?> {
  (Uri, String?)? _last;

  @override
  (Uri, String?)? build() {
    if (!ref.watch(connectionProvider.exists)) return null;
    final status = ref.watch(connectionProvider);
    final connection = status.connection;
    if (connection != null) {
      _last = (connection.gateway, connection.account);
    } else if (status.phase == ConnectionPhase.signedOut ||
        status.phase == ConnectionPhase.unpaired) {
      _last = null;
    }
    return _last;
  }
}
