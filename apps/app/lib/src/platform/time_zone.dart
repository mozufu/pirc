import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'time_zone_native.dart'
    if (dart.library.js_interop) 'time_zone_web.dart';

export 'time_zone_native.dart'
    if (dart.library.js_interop) 'time_zone_web.dart'
    show readDeviceZone;

/// The IANA name of the device's time zone (`America/New_York`), or null where
/// it cannot be told: the calendar then uses the present UTC offset.
typedef DeviceZoneReader = Future<String?> Function();

/// The platform's reader; tests replace it.
final deviceZoneReaderProvider = Provider<DeviceZoneReader>(
  (ref) => readDeviceZone,
);

/// The name read before the first frame, so that what the calendar saved
/// under it is found at once.
final initialDeviceZoneProvider = Provider<String?>((ref) => null);

/// The device's time zone, read again whenever the app comes back.
final deviceZoneProvider = NotifierProvider<DeviceZone, String?>(
  DeviceZone.new,
);

class DeviceZone extends Notifier<String?> {
  @override
  String? build() {
    final listener = AppLifecycleListener(onResume: refresh);
    ref.onDispose(listener.dispose);
    return ref.watch(initialDeviceZoneProvider);
  }

  Future<void> refresh() async {
    final name = await ref.read(deviceZoneReaderProvider)();
    if (ref.mounted && name != null) state = name;
  }
}

/// [name] when it is a name the Gateway knows as a zone. A custom offset
/// (`GMT+08:00`) and an unknown zone are not.
String? zoneName(String? name) {
  if (name == null || name == 'Etc/Unknown') return null;
  final named = RegExp(r'^[A-Za-z_]+(/[A-Za-z0-9_+\-]+)+$');
  return name == 'UTC' || named.hasMatch(name) ? name : null;
}
