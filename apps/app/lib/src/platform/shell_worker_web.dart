import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'shell_worker.dart';

ShellWorker? browserShellWorker() =>
    // Not there on plain HTTP and in some private windows.
    (web.window.navigator as JSObject).has('serviceWorker')
    ? _BrowserShellWorker()
    : null;

class _BrowserShellWorker implements ShellWorker {
  @override
  bool get online => web.window.navigator.onLine;

  @override
  Future<ShellRegistration?> registration() async {
    final found = await web.window.navigator.serviceWorker
        .getRegistration()
        .toDart;
    return found == null ? null : _Registration(found);
  }
}

class _Registration implements ShellRegistration {
  _Registration(this._registration);

  final web.ServiceWorkerRegistration _registration;

  static BuildWorker? _of(web.ServiceWorker? worker) =>
      worker == null ? null : _Worker(worker);

  @override
  bool get hasActive => _registration.active != null;

  @override
  BuildWorker? get installing => _of(_registration.installing);

  @override
  BuildWorker? get waiting => _of(_registration.waiting);

  /// The check `registration.update()` makes, asked for by registering the
  /// same script again with another `updateViaCache`. Chrome queues `update()`
  /// as a best-effort task, which the turning progress ring of Reload holds
  /// back for about a minute in a browser that draws without a GPU; a
  /// registration is not queued that way. The next load's registration
  /// (web/flutter_bootstrap.js) sets the default back.
  @override
  Future<void> update() async {
    final newest =
        _registration.installing ??
        _registration.waiting ??
        _registration.active;
    // Gone meanwhile (site data cleared): there is nothing to ask about.
    if (newest == null) return;
    await web.window.navigator.serviceWorker
        .register(
          newest.scriptURL.toJS,
          web.RegistrationOptions(
            scope: _registration.scope,
            updateViaCache: _registration.updateViaCache == 'none'
                ? 'imports'
                : 'none',
          ),
        )
        .toDart;
  }
}

class _Worker implements BuildWorker {
  _Worker(this._worker);

  final web.ServiceWorker _worker;

  @override
  BuildWorkerState get state =>
      // `parsed` comes before `installing`.
      BuildWorkerState.values.asNameMap()[_worker.state] ??
      BuildWorkerState.installing;

  @override
  Future<void> leaves(BuildWorkerState from) {
    final left = Completer<void>();
    late final JSFunction listener;
    void check() {
      if (left.isCompleted || state == from) return;
      _worker.removeEventListener('statechange', listener);
      left.complete();
    }

    listener = ((web.Event _) => check()).toJS;
    _worker.addEventListener('statechange', listener);
    check();
    return left.future;
  }

  @override
  void takeOver() =>
      // The message web/sw.js calls `skipWaiting` for.
      _worker.postMessage({'type': 'pirc:take-over'}.jsify());
}
