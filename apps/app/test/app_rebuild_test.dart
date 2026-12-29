import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';

void main() {
  appTest('a change on the hint socket leaves the app as built', (
    tester,
  ) async {
    final gateway = FakeGateway();
    final container = await pumpApp(tester, gateway: gateway);
    var builds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget.runtimeType.toString() == 'PircApp') builds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    expect(container.read(hintsProvider), EventConnectionState.connected);

    gateway.socket('/api/hints')!.serverClose(1011);
    await tester.pump();
    expect(
      container.read(hintsProvider),
      isNot(EventConnectionState.connected),
    );
    await tester.pump(const Duration(seconds: 40));
    debugOnRebuildDirtyWidget = null;
    expect(builds, 0);
  });
}
