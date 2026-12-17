import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/activity/activity_data.dart';
import 'package:pirc_app/src/activity/pov_screen.dart';
import 'package:pirc_app/src/back_preview.dart';
import 'package:pirc_app/src/chat/chat_data.dart';
import 'package:pirc_app/src/chat/pot_profile_screen.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/work/project_screen.dart';
import 'package:pirc_app/src/work/work_side.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/activity_fixtures.dart';
import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

Future<void> _showPreview(WidgetTester tester, WidgetBuilder builder) async {
  final context = tester.element(find.byType(AdaptiveScaffold));
  final entry = OverlayEntry(builder: builder);
  Overlay.of(context).insert(entry);
  await tester.pumpAndSettle();
  addTearDown(() {
    if (entry.mounted) entry.remove();
  });
}

void main() {
  group('safe destinations', () {
    test('project and POV previews resolve lazily', () {
      expect(
        resolveBackPreview(
          tab: AppTab.work,
          destination: Uri.parse(workLocation('project:laptop:pirc')),
        ),
        isNotNull,
      );
      expect(
        resolveBackPreview(
          tab: AppTab.activity,
          destination: Uri.parse(povLocation('p-tester')),
        ),
        isNotNull,
      );
    });

    test('side destinations resolve to their own pane', () {
      expect(
        resolveBackPreview(
          tab: AppTab.chat,
          destination: Uri.parse(potProfileLocation('p-butler')),
        ),
        isNotNull,
      );
      expect(
        resolveBackPreview(
          tab: AppTab.chat,
          destination: Uri.parse(groupInfoLocation('t-mobile')),
        ),
        isNotNull,
      );
    });

    test(
      'unsafe, missing-side and one-time decision destinations are null',
      () {
        // A conversation/session must not be pre-opened for a preview.
        expect(
          resolveBackPreview(
            tab: AppTab.work,
            destination: Uri.parse(workLocation('s-fix')),
          ),
          isNull,
        );
        expect(
          resolveBackPreview(
            tab: AppTab.work,
            destination: Uri.parse(workLocation('s-fix', side: 'panel:files')),
          ),
          isNull,
        );
        expect(
          resolveBackPreview(
            tab: AppTab.work,
            destination: Uri.parse(
              '/work?open=project:laptop:pirc&approval=a1',
            ),
          ),
          isNull,
        );
        expect(
          resolveBackPreview(
            tab: AppTab.activity,
            destination: Uri.parse('/activity?pot=p-tester&kind=dm'),
          ),
          isNull,
        );
        expect(
          resolveBackPreview(
            tab: AppTab.activity,
            destination: Uri.parse(povThreadLocation('p-tester', 't-dm')),
          ),
          isNull,
        );
        expect(
          resolveBackPreview(
            tab: AppTab.chat,
            destination: Uri.parse(chatLocation('pot:p-butler')),
          ),
          isNull,
        );
        expect(
          resolveBackPreview(
            tab: AppTab.chat,
            destination: Uri.parse(potSettingsLocation('p-butler')),
          ),
          isNull,
        );
        expect(
          resolveBackPreview(
            tab: AppTab.calendar,
            destination: Uri.parse('/calendar?open=event:e1&action=skip'),
          ),
          isNull,
        );
        expect(
          resolveBackPreview(
            tab: AppTab.calendar,
            destination: Uri.parse('/work?open=project:laptop:pirc'),
          ),
          isNull,
        );
      },
    );
  });

  group('preview widgets', () {
    appTest('project preview is lazy, non-interactive and writes nothing', (
      tester,
    ) async {
      final fixture = WorkFixture();
      final gateway = fixture.install();
      gateway.json['GET /api/modes'] = (_) => {
        'modes': [
          {'id': 'default', 'label': 'Coding', 'project_config': false},
        ],
      };
      await pumpApp(
        tester,
        gateway: gateway,
        width: 1300,
        location: '/work',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      final before = gateway.requests.length;
      final builder = resolveBackPreview(
        tab: AppTab.work,
        destination: Uri.parse(workLocation('project:laptop:pirc')),
      );
      expect(builder, isNotNull);
      expect(gateway.requests.length, before, reason: 'resolution is lazy');
      final context = tester.element(find.byType(Scaffold).first);
      final preview = builder!(context) as ProjectScreen;
      expect(preview.key, const ValueKey('project:laptop:pirc'));
      expect(preview.workspaceId, 'laptop:pirc');
      expect(preview.showBack, isFalse);
      expect(gateway.requests.length, before, reason: 'building is lazy');

      await _showPreview(tester, builder);
      expect(find.byType(ProjectScreen), findsOneWidget);
      expect(
        gateway.requests.where((request) => request.method != 'GET'),
        isEmpty,
      );
      expect(
        gateway.requests.where((request) => request.path.endsWith('/snapshot')),
        isEmpty,
        reason: 'a preview never pre-opens a session',
      );
    });

    appTest('POV preview is read-only and opens no sheet or dialog', (
      tester,
    ) async {
      final fixture = ActivityFixture();
      final gateway = fixture.install();
      await pumpApp(
        tester,
        gateway: gateway,
        width: 700,
        height: 900,
        location: '/activity',
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      final builder = resolveBackPreview(
        tab: AppTab.activity,
        destination: Uri.parse(povLocation('p-tester')),
      );
      expect(builder, isNotNull);
      await _showPreview(tester, builder!);
      expect(find.byType(PovScreen), findsOneWidget);
      expect(
        gateway.requests.where((request) => request.method != 'GET'),
        isEmpty,
      );
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byType(Dialog), findsNothing);
    });

    appTest('profile side destination previews the profile, not the list', (
      tester,
    ) async {
      final fixture = PotProfileFixture();
      final gateway = fixture.install();
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 2400,
        location: '/chat',
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      final builder = resolveBackPreview(
        tab: AppTab.chat,
        destination: Uri.parse(potProfileLocation('p-butler')),
      );
      expect(builder, isNotNull);
      await _showPreview(tester, builder!);
      expect(find.byType(PotProfileScreen), findsOneWidget);
      expect(
        tester.widget<PotProfileScreen>(find.byType(PotProfileScreen)).potId,
        'p-butler',
      );
      expect(
        gateway.requests.where((request) => request.method != 'GET'),
        isEmpty,
      );
    });

    test('group-info side destination resolves its own preview builder', () {
      final builder = resolveBackPreview(
        tab: AppTab.chat,
        destination: Uri.parse(groupInfoLocation('t-mobile')),
      );
      expect(builder, isNotNull);
    });
  });
}
