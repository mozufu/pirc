import 'package:flutter/foundation.dart' show visibleForTesting;

/// Test hook called for each parse of a diagram source.
@visibleForTesting
void Function()? debugOnMermaidParse;

void debugNotifyMermaidParse() {
  assert(() {
    debugOnMermaidParse?.call();
    return true;
  }());
}
