import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/settings/devices_page.dart';

import 'support/harness.dart';

final _note = find.byKey(const ValueKey('devices-proxy-address'));

Future<void> _pump(WidgetTester tester, bool? clientAddress) => pumpApp(
  tester,
  gateway: FakeGateway(
    capabilities: capabilitiesJson(pairingClientAddress: clientAddress),
  ),
  location: '/settings/devices',
);

void main() {
  appTest('says when the reverse proxy hides device addresses', (tester) async {
    await _pump(tester, false);
    expect(_note, findsOneWidget);
    expect(find.textContaining('does not pass on each device'), findsOneWidget);
  });

  for (final (name, value) in [('gets them', true), ('does not say', null)]) {
    appTest('says nothing when the Gateway $name', (tester) async {
      await _pump(tester, value);
      expect(find.byType(DevicesPage), findsOneWidget);
      expect(_note, findsNothing);
    });
  }
}
