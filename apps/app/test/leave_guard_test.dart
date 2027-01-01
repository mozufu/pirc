// Leaving a form with changes asks first, by every way out.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/new_group_screen.dart';
import 'package:pirc_app/src/chat/new_pot_screen.dart';
import 'package:pirc_app/src/chat/pot_settings_screen.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/web_page.dart';
import 'package:pirc_app/src/router.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/me_fixtures.dart';
import 'support/work_fixtures.dart';

const _settings = '/chat?open=settings:p-butler';

String _location(ProviderContainer container) =>
    '${container.read(routerProvider).routeInformationProvider.value.uri}';

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, String choice) =>
    _tap(tester, find.byKey(ValueKey('leave-$choice')));

final _question = find.byKey(const ValueKey('leave-keep'));

Future<ProviderContainer> _pump(
  WidgetTester tester,
  FakeGateway gateway,
  String location, {
  double width = 375,
  FakeWebPage? page,
}) => pumpApp(
  tester,
  gateway: gateway,
  width: width,
  height: 2400,
  location: location,
  reduceMotion: true,
  overrides: [
    clockProvider.overrideWithValue(() => fixedNow),
    if (page != null) webPageProvider.overrideWithValue(page),
  ],
);

Future<void> _rename(WidgetTester tester, String name) async {
  await tester.enterText(find.byKey(const ValueKey('pot-name')), name);
  await tester.pumpAndSettle();
}

void main() {
  group('the settings of a pot', () {
    appTest('without a change nothing is asked', (tester) async {
      final container = await _pump(
        tester,
        PotProfileFixture().install(),
        _settings,
      );
      await _rename(tester, 'Other');
      await _rename(tester, 'Butler');
      container.read(routerProvider).go('/work');
      await tester.pumpAndSettle();
      expect(_question, findsNothing);
      expect(_location(container), '/work');
    });

    appTest("Back, the page's arrow, a tab and another item ask, and Keep "
        'editing changes nothing', (tester) async {
      final container = await _pump(
        tester,
        PotProfileFixture().install(),
        _settings,
        width: 1300,
      );
      await _rename(tester, 'Other');
      final at = _location(container);
      for (final leave in <Future<void> Function()>[
        () => tester.binding.handlePopRoute(),
        () async => container.read(routerProvider).go('/work'),
        () async =>
            container.read(routerProvider).go('/chat?open=pot:p-builder'),
        // The rail is before the page in the tree.
        () => tester.tap(find.text('Calendar').first),
      ]) {
        await leave();
        await tester.pumpAndSettle();
        expect(find.text('Save your changes?'), findsOneWidget);
        await _choose(tester, 'keep');
        expect(_question, findsNothing);
        expect(_location(container), at);
        expect(find.byType(PotSettingsScreen), findsOneWidget);
        expect(find.widgetWithText(TextField, 'Other'), findsOneWidget);
      }
      // Settings open over the form and keep it.
      container.read(routerProvider).push('/settings').ignore();
      await tester.pumpAndSettle();
      expect(_question, findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Other'), findsOneWidget);
    });

    appTest('Save saves, then goes on', (tester) async {
      final gateway = PotProfileFixture().install();
      final container = await _pump(tester, gateway, _settings);
      await _rename(tester, 'Other');
      container.read(routerProvider).go('/work');
      await tester.pumpAndSettle();
      await _choose(tester, 'save');
      final sent = gateway.sent('PATCH', '/api/pots/p-butler').single;
      expect(((sent.json! as Map)['profile'] as Map)['name'], 'Other');
      expect(_location(container), '/work');
    });

    appTest('a save that is refused stays and says why', (tester) async {
      final gateway = PotProfileFixture().install();
      gateway.json['PATCH /api/pots/p-butler'] = (_) =>
          apiError(400, 'bad_name', 'That name is taken.');
      final container = await _pump(tester, gateway, _settings);
      await _rename(tester, 'Other');
      final at = _location(container);
      container.read(routerProvider).go('/work');
      await tester.pumpAndSettle();
      await _choose(tester, 'save');
      expect(_location(container), at);
      expect(find.textContaining('That name is taken.'), findsOneWidget);
    });

    appTest('Discard goes on, and the form has its saved values again', (
      tester,
    ) async {
      final gateway = PotProfileFixture().install();
      final container = await _pump(tester, gateway, _settings);
      await _rename(tester, 'Other');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await _choose(tester, 'discard');
      expect(find.byType(PotSettingsScreen), findsNothing);
      expect(gateway.sent('PATCH', '/api/pots/p-butler'), isEmpty);
      container.read(routerProvider).go(_settings);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Butler'), findsOneWidget);
      // A tab keeps the page alive behind it; the edit is gone there too.
      await _rename(tester, 'Other');
      container.read(routerProvider).go('/work');
      await tester.pumpAndSettle();
      await _choose(tester, 'discard');
      container.read(routerProvider).go(_settings);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Butler'), findsOneWidget);
      container.read(routerProvider).go('/work');
      await tester.pumpAndSettle();
      expect(_question, findsNothing);
    });

    appTest('the browser asks before it closes the page', (tester) async {
      final page = FakeWebPage();
      await _pump(tester, PotProfileFixture().install(), _settings, page: page);
      expect(page.asksBeforeClosing, isFalse);
      await _rename(tester, 'Other');
      await tester.pump();
      expect(page.asksBeforeClosing, isTrue);
      await _rename(tester, 'Butler');
      await tester.pump();
      expect(page.asksBeforeClosing, isFalse);
    });
  });

  appTest('the profile asks by Back, its cross, its Cancel and the page '
      'behind it', (tester) async {
    final fixture = MeFixture();
    await _pump(tester, fixture.install(), '/me');
    await _tap(tester, find.byKey(const ValueKey('me-edit')));
    await tester.enterText(find.byKey(const ValueKey('me-edit-name')), 'Polar');
    await tester.pumpAndSettle();
    for (final leave in <Future<void> Function()>[
      () => tester.binding.handlePopRoute(),
      () => tester.tap(find.byTooltip('Close').last),
      () => _tap(tester, find.text('Cancel')),
      () => tester.tapAt(const Offset(188, 20)),
    ]) {
      await leave();
      await tester.pumpAndSettle();
      await _choose(tester, 'keep');
      expect(find.text('Edit profile'), findsOneWidget);
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await _choose(tester, 'save');
    expect(fixture.patches, [
      {'revision': 2, 'displayName': 'Polar'},
    ]);
    expect(find.text('Edit profile'), findsNothing);
    expect(find.byKey(const ValueKey('me')), findsOneWidget);
  });

  appTest('a sheet of a group closes with its edit by a change of the tab', (
    tester,
  ) async {
    final container = await _pump(
      tester,
      GroupFixture().install(),
      '/chat?open=t-mobile&side=group-info',
      width: 700,
    );
    await _tap(tester, find.byKey(const ValueKey('group-edit-look')));
    final name = find.byKey(const ValueKey('group-edit-name'));
    await tester.enterText(name, 'Another name');
    await tester.pumpAndSettle();
    container.read(routerProvider).go('/work');
    await tester.pumpAndSettle();
    await _choose(tester, 'discard');
    expect(_location(container), '/work');
    container.read(routerProvider).go('/chat?open=t-mobile&side=group-info');
    await tester.pumpAndSettle();
    expect(name, findsNothing);
  });

  appTest('a group and a pot that were never made can only be discarded', (
    tester,
  ) async {
    final container = await _pump(
      tester,
      PotProfileFixture().install(),
      '/chat?open=new-group',
    );
    for (final (key, location, page) in [
      ('group-name', null, NewGroupScreen),
      ('pot-name', '/chat?open=new-pot', NewPotScreen),
    ]) {
      if (location != null) {
        container.read(routerProvider).go(location);
        await tester.pumpAndSettle();
      }
      expect(find.byType(page), findsOneWidget);
      await tester.enterText(find.byKey(ValueKey(key)), 'Draft');
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Discard your changes?'), findsOneWidget);
      expect(find.byKey(const ValueKey('leave-save')), findsNothing);
      await _choose(tester, 'discard');
      expect(find.byType(page), findsNothing);
    }
  });

  appTest('the name of this device', (tester) async {
    final gateway = FakeGateway();
    var name = 'Pixel 9';
    Map<String, Object?> device() => {
      'device': {
        'id': 'd1',
        'name': name,
        'createdAt': 1000,
        'expiresAt': 2000,
        'lastUsedAt': 1500,
      },
    };
    gateway.json['GET /api/device'] = (_) => device();
    gateway.json['PATCH /api/device'] = (request) {
      name = (request.json! as Map)['name'] as String;
      return device();
    };
    final container = await _pump(tester, gateway, '/chat');
    container.read(routerProvider).push('/settings/device').ignore();
    await tester.pumpAndSettle();
    final save = find.byKey(const Key('this-device-save'));
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('this-device-name')), 'Tablet');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await _choose(tester, 'save');
    expect(gateway.sent('PATCH', '/api/device').single.json, {
      'name': 'Tablet',
    });
    expect(save, findsNothing);
  });
}
