import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Safari ends a composition and only then delivers the key that confirmed the
/// candidate, so the field no longer composes when the Enter arrives. That key
/// follows at once; any key released in between shows that it was another one.
const _atOnce = Duration(milliseconds: 100);

final _sinceEnd = Stopwatch();
bool _watching = false;

void watchCompositions() {
  if (_watching) return;
  _watching = true;
  web.window.addEventListener(
    'compositionend',
    ((web.Event _) {
      _sinceEnd
        ..reset()
        ..start();
    }).toJS,
    true.toJS,
  );
  web.window.addEventListener(
    'keyup',
    ((web.Event _) {
      _sinceEnd
        ..stop()
        ..reset();
    }).toJS,
    true.toJS,
  );
}

bool compositionJustEnded() =>
    _sinceEnd.isRunning && _sinceEnd.elapsed < _atOnce;
