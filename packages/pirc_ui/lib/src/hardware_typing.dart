import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Whether the user types on a real keyboard. Platforms do not say that one is
/// there, but a character typed while no keyboard is on the screen came from
/// one. It is forgotten once the keyboard of the screen shows.
class HardwareTyping with WidgetsBindingObserver {
  HardwareTyping._() {
    HardwareKeyboard.instance.addHandler(_onKey);
    WidgetsBinding.instance.addObserver(this);
  }

  static HardwareTyping? _instance;

  /// Starts to listen with the first call.
  static HardwareTyping get instance => _instance ??= HardwareTyping._();

  bool _seen = false;
  bool get seen => _seen;

  static bool get _keyboardOnScreen => WidgetsBinding
      .instance
      .platformDispatcher
      .views
      .any((view) => view.viewInsets.bottom > 0);

  bool _onKey(KeyEvent event) {
    // Volume keys and the like have no character.
    if (event is KeyDownEvent && event.character != null) {
      _seen = !_keyboardOnScreen;
    }
    return false;
  }

  @override
  void didChangeMetrics() {
    if (_keyboardOnScreen) _seen = false;
  }

  /// Every test starts with a new [HardwareKeyboard].
  @visibleForTesting
  static void reset() {
    final old = _instance;
    if (old == null) return;
    HardwareKeyboard.instance.removeHandler(old._onKey);
    WidgetsBinding.instance.removeObserver(old);
    _instance = null;
  }
}
