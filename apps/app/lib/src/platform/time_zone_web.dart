import 'dart:js_interop';

import 'time_zone.dart' show zoneName;

@JS('Intl.DateTimeFormat')
extension type _Format._(JSObject _) implements JSObject {
  external _Format();
  external _Options resolvedOptions();
}

extension type _Options._(JSObject _) implements JSObject {
  external String? get timeZone;
}

/// What the browser reports for itself.
Future<String?> readDeviceZone() async =>
    zoneName(_Format().resolvedOptions().timeZone);
