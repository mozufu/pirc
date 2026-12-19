import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';
import 'support/work_fixtures.dart';

const _sheetKey = ValueKey<String>('workspace-sheet');

FakeGateway _gateway({required bool empty}) {
  final fixture = WorkFixture();
  fixture.nodes = [
    {'id': 'laptop', 'workspaces': <Object?>[]},
  ];
  fixture.workspaces = empty
      ? <Map<String, Object?>>[]
      : [
          {'id': 'laptop:pirc', 'hostId': 'laptop', 'displayName': 'pirc'},
        ];
  return fixture.install();
}

/// Opens the project sheet on a new conversation and returns its bounds.
Future<Rect> _openSheet(
  WidgetTester tester, {
  required double width,
  required bool empty,
}) async {
  await pumpApp(
    tester,
    gateway: _gateway(empty: empty),
    width: width,
    height: 900,
    location: '/work?open=new',
    reduceMotion: true,
  );
  await tester.tap(find.byKey(const Key('workspace-row')));
  await tester.pumpAndSettle();
  final sheet = find.byKey(_sheetKey);
  expect(
    find.descendant(
      of: sheet,
      matching: find.text(empty ? 'No projects yet.' : 'pirc'),
    ),
    findsOneWidget,
  );
  final rect = tester.getRect(sheet);
  await disposeApp(tester);
  return rect;
}

void main() {
  for (final (label, width, expectedWidth) in [
    ('phone', 375.0, 375.0),
    ('desktop', 1300.0, 640.0),
  ]) {
    appTest('project sheet keeps its populated width when empty on $label', (
      tester,
    ) async {
      final populated = await _openSheet(tester, width: width, empty: false);
      final empty = await _openSheet(tester, width: width, empty: true);
      expect(empty.width, populated.width);
      expect(empty.width, expectedWidth);
      expect(empty.left, populated.left);
      expect(empty.right, populated.right);
    });
  }
}
