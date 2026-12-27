import 'package:flutter/services.dart';

import 'time_zone.dart' show zoneName;

/// Android and macOS answer on `org.mozufu.pirc/timezone`.
const timeZoneChannel = MethodChannel('org.mozufu.pirc/timezone');

Future<String?> readDeviceZone() async {
  try {
    return zoneName(await timeZoneChannel.invokeMethod<String>('name'));
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}
