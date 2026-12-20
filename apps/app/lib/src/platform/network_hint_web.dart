import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'network_hint.dart';

NetworkHint platformNetworkHint() => _BrowserHint();

/// `navigator.onLine` and the window's `online` and `offline` events.
class _BrowserHint implements NetworkHint {
  @override
  Future<bool> current() async => web.window.navigator.onLine;

  @override
  Stream<bool> get changes {
    late final StreamController<bool> controller;
    final online = ((web.Event _) => controller.add(true)).toJS;
    final offline = ((web.Event _) => controller.add(false)).toJS;
    controller = StreamController<bool>(
      onListen: () {
        web.window.addEventListener('online', online);
        web.window.addEventListener('offline', offline);
      },
      onCancel: () {
        web.window.removeEventListener('online', online);
        web.window.removeEventListener('offline', offline);
      },
    );
    return controller.stream;
  }
}
