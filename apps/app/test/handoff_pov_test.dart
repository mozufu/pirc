import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/activity/activity_data.dart';
import 'package:pirc_app/src/activity/pov_screen.dart';
import 'package:pirc_app/src/chat/handoff_label.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/activity_fixtures.dart';
import 'support/handoff_fixture.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

Future<FakeGateway> _pump(
  WidgetTester tester,
  ActivityFixture fixture, {
  bool supported = true,
}) async {
  final gateway = fixture.install();
  setMessageHandoversCapability(
    gateway,
    supported ? messageHandoversCapabilityJson : null,
  );
  fixture.dmMessages[0]['handovers'] = [
    {
      'id': 'h-pov',
      'fromPotId': 'p-butler',
      'toKind': 'pot',
      'toPotId': 'p-tester',
      'state': 'applied',
      'appliedAt': at(10, 41),
      'items': [
        {
          'kind': 'work',
          'ref': 'w-nightly',
          'label': 'Check the nightly test',
          'fit': 'ok',
        },
      ],
    },
  ];
  await pumpApp(
    tester,
    gateway: gateway,
    width: 375,
    height: 1600,
    location: povThreadLocation('p-tester', 't-dm'),
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    reduceMotion: true,
  );
  return gateway;
}

void main() {
  appTest('a pot point-of-view thread shows the message handoff label in '
      'its bubble footer without a handover list read', (tester) async {
    final gateway = await _pump(tester, ActivityFixture());
    expect(find.byType(PovThreadScreen), findsOneWidget);
    expect(find.byType(HandoffLabel), findsOneWidget);
    final source = find.text(
      "Please take the nightly: find the cause first, don't change code.",
    );
    final bubble = tester.widget<Bubble>(
      find.ancestor(of: source, matching: find.byType(Bubble)),
    );
    expect(bubble.footer, isNotNull);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('handoff-label-h-pov:work:w-nightly')),
        matching: find.textContaining('Tester', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(
      find.ancestor(
        of: find.byType(HandoffLabel),
        matching: find.byType(Bubble),
      ),
      findsOneWidget,
    );
    final body = find
        .ancestor(of: source, matching: find.byType(Container))
        .first;
    expect(
      tester
              .getTopLeft(
                find.byKey(
                  const ValueKey('handoff-label-h-pov:work:w-nightly'),
                ),
              )
              .dy -
          tester.getBottomLeft(body).dy,
      PircSpacing.stackXs,
    );
    expect(gateway.sent('GET', '/api/handovers'), isEmpty);
    expect(gateway.sent('GET', '/api/handovers/h-pov'), isEmpty);
  });

  appTest('a Gateway without features.messageHandovers shows no label or '
      'footer gap in the point-of-view thread', (tester) async {
    final gateway = await _pump(tester, ActivityFixture(), supported: false);
    expect(find.byType(PovThreadScreen), findsOneWidget);
    expect(find.byType(HandoffLabel), findsNothing);
    final source = find.text(
      "Please take the nightly: find the cause first, don't change code.",
    );
    final bubble = find.ancestor(of: source, matching: find.byType(Bubble));
    expect(tester.widget<Bubble>(bubble).footer, isNotNull);
    expect(tester.widget<Bubble>(bubble).footerGap, 0);
    final body = find
        .ancestor(of: source, matching: find.byType(Container))
        .first;
    expect(tester.getBottomLeft(bubble).dy, tester.getBottomLeft(body).dy);
    expect(gateway.sent('GET', '/api/handovers'), isEmpty);
  });
}
