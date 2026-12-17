import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/pot_conversation_screen.dart';
import 'package:pirc_app/src/chat/pot_form.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

// Temporary until PircPaneAnchorRole.appearance lands in pirc_ui.
const _appearanceRole = PircPaneAnchorRole.profile;

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  required double width,
  String location = '/chat',
}) async {
  final fixture = PotProfileFixture();
  final gateway = fixture.install();
  return pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: 2000,
    location: location,
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    reduceMotion: true,
  );
}

PircPaneController _pane(WidgetTester tester) {
  final scaffold = tester.widget<AdaptiveScaffold>(
    find.byType(AdaptiveScaffold),
  );
  final controller = scaffold.paneController;
  expect(controller, isNotNull);
  return controller!;
}

Finder _listAvatar(String title) => find.descendant(
  of: find.byWidgetPredicate((w) => w is ChatRow && w.title == title),
  matching: find.byType(Avatar),
);

Finder get _headerAvatar => find.descendant(
  of: find.byType(ThreadHeader),
  matching: find.byType(Avatar),
);

Finder get _profileAvatar => find.descendant(
  of: find.byType(ProfileHeader),
  matching: find.byType(Avatar),
);

Finder get _appearanceAvatar => find.descendant(
  of: find.byType(PotLookForm),
  matching: find.byWidgetPredicate(
    (w) => w is Avatar && w.size == AvatarSize.lg,
  ),
);

void _expectRects(
  PircPaneController pane,
  String potId,
  PircPaneAnchorRole role,
  Rect? expected,
) {
  expect(
    pane.anchorRect(potId: potId, role: role),
    expected,
    reason: '$potId $role',
  );
}

void main() {
  for (final width in [375.0, 700.0, 1300.0]) {
    final label = width.toInt();
    final listVisibleWithContent = width >= PircBreakpoints.desktop;

    appTest('pane anchors match the same pot endpoints at $label', (
      tester,
    ) async {
      final container = await _pump(tester, width: width);
      final pane = _pane(tester);

      // The Chat list exposes the pot's existing avatar as the list endpoint.
      _expectRects(
        pane,
        'p-butler',
        PircPaneAnchorRole.list,
        tester.getRect(_listAvatar('Butler')),
      );
      _expectRects(pane, 'p-butler', PircPaneAnchorRole.header, null);
      _expectRects(pane, 'p-butler', PircPaneAnchorRole.profile, null);
      // Stale, missing and non-pot (group) IDs have no endpoint.
      _expectRects(pane, 'p-gone', PircPaneAnchorRole.list, null);
      _expectRects(pane, 't-mobile', PircPaneAnchorRole.list, null);

      container.read(routerProvider).go('/chat?open=pot:p-butler');
      await tester.pumpAndSettle();

      _expectRects(
        pane,
        'p-butler',
        PircPaneAnchorRole.header,
        tester.getRect(_headerAvatar),
      );
      _expectRects(
        pane,
        'p-butler',
        PircPaneAnchorRole.list,
        listVisibleWithContent ? tester.getRect(_listAvatar('Butler')) : null,
      );
      _expectRects(pane, 'p-butler', PircPaneAnchorRole.profile, null);
      _expectRects(pane, 'p-gone', PircPaneAnchorRole.header, null);
      _expectRects(pane, 'p-tester', PircPaneAnchorRole.header, null);

      container.read(routerProvider).go('/chat?open=pot:p-butler&side=profile');
      await tester.pumpAndSettle();

      _expectRects(
        pane,
        'p-butler',
        PircPaneAnchorRole.profile,
        tester.getRect(_profileAvatar),
      );
      _expectRects(
        pane,
        'p-butler',
        PircPaneAnchorRole.list,
        listVisibleWithContent ? tester.getRect(_listAvatar('Butler')) : null,
      );
      _expectRects(pane, 'p-gone', PircPaneAnchorRole.profile, null);

      container.read(routerProvider).go('/chat?open=settings:p-butler');
      await tester.pumpAndSettle();

      _expectRects(
        pane,
        'p-butler',
        _appearanceRole,
        tester.getRect(_appearanceAvatar),
      );
      _expectRects(pane, 'p-butler', PircPaneAnchorRole.header, null);
      if (_appearanceRole != PircPaneAnchorRole.profile) {
        _expectRects(pane, 'p-butler', PircPaneAnchorRole.profile, null);
      }
      _expectRects(
        pane,
        'p-butler',
        PircPaneAnchorRole.list,
        listVisibleWithContent ? tester.getRect(_listAvatar('Butler')) : null,
      );
      _expectRects(pane, 'p-tester', _appearanceRole, null);

      // Returning to the list removes every content endpoint for the pot.
      container.read(routerProvider).go('/chat');
      await tester.pumpAndSettle();
      _expectRects(
        pane,
        'p-butler',
        PircPaneAnchorRole.list,
        tester.getRect(_listAvatar('Butler')),
      );
      _expectRects(pane, 'p-butler', PircPaneAnchorRole.header, null);
      _expectRects(pane, 'p-butler', PircPaneAnchorRole.profile, null);
      if (_appearanceRole != PircPaneAnchorRole.profile) {
        _expectRects(pane, 'p-butler', _appearanceRole, null);
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in [375.0, 700.0]) {
    appTest(
      'cancelling the pane back gesture restores anchors at ${width.toInt()}',
      (tester) async {
        await _pump(tester, width: width, location: '/chat?open=pot:p-butler');
        final pane = _pane(tester);
        final settledHeader = tester.getRect(_headerAvatar);
        _expectRects(
          pane,
          'p-butler',
          PircPaneAnchorRole.header,
          settledHeader,
        );
        _expectRects(pane, 'p-butler', PircPaneAnchorRole.list, null);

        expect(pane.beginBack(), isTrue);
        await tester.pump();
        expect(pane.phase, PircPanePhase.dragging);
        expect(pane.progress, 0);
        _expectRects(
          pane,
          'p-butler',
          PircPaneAnchorRole.list,
          tester.getRect(_listAvatar('Butler')),
        );
        _expectRects(
          pane,
          'p-butler',
          PircPaneAnchorRole.header,
          tester.getRect(_headerAvatar),
        );

        pane.updateBack(0.35);
        await tester.pump();
        expect(pane.phase, PircPanePhase.dragging);
        expect(pane.progress, closeTo(0.35, 0.001));
        final draggedHeader = tester.getRect(_headerAvatar);
        expect(draggedHeader, isNot(settledHeader));
        _expectRects(
          pane,
          'p-butler',
          PircPaneAnchorRole.list,
          tester.getRect(_listAvatar('Butler')),
        );
        _expectRects(
          pane,
          'p-butler',
          PircPaneAnchorRole.header,
          draggedHeader,
        );

        pane.cancelBack();
        await tester.pumpAndSettle();
        expect(pane.phase, PircPanePhase.idle);
        expect(pane.direction, PircPaneDirection.forward);
        expect(pane.progress, 1);
        _expectRects(
          pane,
          'p-butler',
          PircPaneAnchorRole.header,
          settledHeader,
        );
        _expectRects(pane, 'p-butler', PircPaneAnchorRole.list, null);
        _expectRects(pane, 'p-butler', PircPaneAnchorRole.profile, null);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
