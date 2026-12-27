import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/platform/time_zone.dart';
import 'package:pirc_app/src/platform/time_zone_native.dart'
    show timeZoneChannel;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the platform is asked for the name of its zone', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(
      () => messenger.setMockMethodCallHandler(timeZoneChannel, null),
    );
    expect(await readDeviceZone(), isNull, reason: 'no such channel');
    Object? answer = 'Asia/Taipei';
    messenger.setMockMethodCallHandler(timeZoneChannel, (call) async {
      expect(call.method, 'name');
      return answer;
    });
    expect(await readDeviceZone(), 'Asia/Taipei');
    answer = 'GMT+08:00';
    expect(await readDeviceZone(), isNull);
  });

  test('only names the Gateway knows as zones are used', () {
    for (final name in [
      'America/New_York',
      'America/Argentina/Buenos_Aires',
      'America/Port-au-Prince',
      'Etc/GMT-8',
      'UTC',
    ]) {
      expect(zoneName(name), name);
    }
    for (final name in ['', 'CST', 'GMT+08:00', '+08:00', 'Etc/Unknown']) {
      expect(zoneName(name), isNull, reason: name);
    }
  });
}
