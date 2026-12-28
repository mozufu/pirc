import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// The names of the preferences another tab of this browser changed (`null`
/// when it removed all of them). The browser never reports this tab's own
/// changes.
Stream<String?> otherTabChanges() {
  late final StreamController<String?> controller;
  final listener = ((web.StorageEvent event) {
    final key = event.key;
    if (key == null) {
      controller.add(null);
    } else if (key.startsWith(_prefix)) {
      controller.add(key.substring(_prefix.length));
    }
  }).toJS;
  controller = StreamController.broadcast(
    onListen: () => web.window.addEventListener('storage', listener),
    onCancel: () => web.window.removeEventListener('storage', listener),
  );
  return controller.stream;
}

/// What `shared_preferences` puts before every name in the local storage.
const _prefix = 'flutter.';
