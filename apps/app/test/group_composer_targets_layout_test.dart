import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

const _group = '/chat?open=t-mobile';

const _longNames = {
  'p-butler': 'Butler with a very long and descriptive display name',
  'p-tester': 'Tester with another very long descriptive display name',
  'p-research': 'Researcher who also has a very long descriptive display name',
  'p-travel': 'Travel companion with a very long descriptive display name',
};

Future<void> _pump(WidgetTester tester, GroupFixture fixture) async {
  final container = await pumpApp(
    tester,
    gateway: fixture.install(),
    width: 375,
    height: 1600,
    location: _group,
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    reduceMotion: true,
  );
  container.read(textScaleProvider.notifier).select(1.3);
  container.read(languageProvider.notifier).select('zh-TW');
  await tester.pumpAndSettle();
}

GroupFixture _fixture({bool fourMembers = false}) {
  final fixture = GroupFixture();
  for (final MapEntry(key: id, value: name) in _longNames.entries) {
    final index = fixture.pots.indexWhere((pot) => pot['id'] == id);
    fixture.pots[index]['profile'] = {'name': name, 'avatarColor': 1};
  }
  if (fourMembers) {
    fixture.group['pots'] = ['p-butler', 'p-research', 'p-tester', 'p-travel'];
  }
  return fixture;
}

Future<void> _selectTargets(WidgetTester tester, Iterable<String> ids) async {
  for (final id in ids) {
    final popover = find.byKey(const ValueKey('group-mentions'));
    if (popover.evaluate().isEmpty) {
      await tester.tap(find.byKey(const ValueKey('group-mention')));
      await tester.pumpAndSettle();
    }
    await tester.tap(
      find.descendant(of: popover, matching: find.text(_longNames[id]!)),
    );
    await tester.pumpAndSettle();
  }
}

void main() {
  appTest('three long group targets compact into a scrolling row under the '
      'keyboard and through rotation without overflow', (tester) async {
    await _pump(tester, _fixture());
    final ids = ['p-butler', 'p-tester', 'p-research'];
    await _selectTargets(tester, ids);
    final targets = [for (final id in ids) ValueKey('group-target-$id')];
    final field = find.byKey(const ValueKey('thread-composer-field'));
    await tester.enterText(field, 'Keep this draft');
    await tester.pumpAndSettle();
    const draft = 'Keep this draft';

    for (final (width, height, inset) in [
      (375.0, 812.0, 300.0),
      (320.0, 640.0, 260.0),
      (812.0, 375.0, 150.0),
      (812.0, 375.0, 0.0),
      (320.0, 640.0, 0.0),
      (375.0, 812.0, 0.0),
    ]) {
      tester.view.physicalSize = Size(width, height);
      tester.view.viewInsets = FakeViewPadding(bottom: inset);
      await tester.pumpAndSettle();
      final reason = '$width x $height with $inset keyboard';
      expect(tester.takeException(), isNull, reason: reason);
      expect(
        tester.widget<TextField>(field).controller!.value.text,
        draft,
        reason: reason,
      );
      final send = find.byKey(const ValueKey('thread-send'));
      final mention = find.byKey(const ValueKey('group-mention'));
      for (final control in [field, send, mention]) {
        expect(control.hitTestable(), findsOneWidget, reason: reason);
        expect(
          tester.getRect(control).bottom,
          lessThanOrEqualTo(height - inset + 0.5),
          reason: reason,
        );
      }
      final row = tester.getRect(find.byKey(const ValueKey('group-targets')));
      final compact = height - inset < 480;
      final scroll = find.byKey(const ValueKey('group-targets-scroll'));
      if (compact) {
        expect(scroll, findsOneWidget, reason: reason);
        expect(row.height, lessThanOrEqualTo(30.5), reason: reason);
      } else {
        expect(scroll, findsNothing, reason: reason);
        expect(row.height, greaterThan(30.5), reason: reason);
      }
      for (final key in targets) {
        final target = find.byKey(key);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget, reason: reason);
        final rect = tester.getRect(target);
        expect(rect.bottom, lessThanOrEqualTo(height - inset + 0.5));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(width + 0.5));
      }
    }

    // Removing an off-screen target on the narrow portrait screen works
    // after scrolling it into view, and the composer still fits.
    tester.view.physicalSize = const Size(320, 640);
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await tester.pumpAndSettle();
    final research = find.byKey(const ValueKey('group-target-p-research'));
    await tester.ensureVisible(research);
    await tester.pumpAndSettle();
    expect(research.hitTestable(), findsOneWidget);
    await tester.tap(research);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(research, findsNothing);
    expect(find.byKey(const ValueKey('group-target-p-butler')), findsOneWidget);
    expect(field.hitTestable(), findsOneWidget);
    expect(
      tester.getRect(find.byKey(const ValueKey('thread-send'))).bottom,
      lessThanOrEqualTo(640 - 260 + 0.5),
    );
  });

  appTest('four long group targets scroll on one line even on a tall screen', (
    tester,
  ) async {
    await _pump(tester, _fixture(fourMembers: true));
    final ids = ['p-butler', 'p-tester', 'p-research', 'p-travel'];
    await _selectTargets(tester, ids);
    expect(find.byKey(const ValueKey('group-targets-scroll')), findsOneWidget);
    expect(
      tester.getRect(find.byKey(const ValueKey('group-targets'))).height,
      lessThanOrEqualTo(30.5),
    );
    expect(tester.takeException(), isNull);
    final travel = find.byKey(const ValueKey('group-target-p-travel'));
    await tester.ensureVisible(travel);
    await tester.pumpAndSettle();
    expect(travel.hitTestable(), findsOneWidget);
  });
}
