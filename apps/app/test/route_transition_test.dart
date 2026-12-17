import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/route_transition.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/settings/settings_screen.dart';
import 'package:pirc_app/src/tab_screen.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';
import 'support/me_fixtures.dart';

const _settingsSubpages = [
  'device',
  'devices',
  'general',
  'account',
  'about',
  'providers',
  'pots',
  'memory',
  'notifications',
  'calendar',
  'modes',
];

final _generalSlide = find.byKey(
  const ValueKey('pirc-route-slide:/settings/general'),
);

Saved _saved(String motion) => Saved(
  prefs: {
    PrefKeys.gatewayUrl: 'https://gateway.test/',
    PrefKeys.motion: motion,
  },
);

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  String location = '/settings',
  double width = 375,
  double height = 900,
  String motion = 'full',
  FakeGateway? gateway,
  bool reduceMotion = false,
}) => pumpApp(
  tester,
  gateway: gateway ?? FakeGateway(),
  width: width,
  height: height,
  location: location,
  saved: _saved(motion),
  reduceMotion: reduceMotion,
);

Finder _part(String part, String location) =>
    find.byKey(ValueKey('pirc-route-$part:$location'), skipOffstage: false);

FractionalTranslation _translation(
  WidgetTester tester,
  String part,
  String location,
) => tester.widget<FractionalTranslation>(_part(part, location));

double _slideX(WidgetTester tester, String location) =>
    _translation(tester, 'slide', location).translation.dx;

double _retreatX(WidgetTester tester, String location) =>
    _translation(tester, 'retreat', location).translation.dx;

double _opacity(WidgetTester tester, String location) =>
    tester.widget<Opacity>(_part('opacity', location)).opacity;

double _scrimAlpha(WidgetTester tester, String location) =>
    tester.widget<ColoredBox>(_part('scrim', location)).color.a;

void _expectIdentity(WidgetTester tester, String location) {
  expect(_slideX(tester, location), 0, reason: '$location slide');
  expect(_retreatX(tester, location), 0, reason: '$location retreat');
  expect(_scrimAlpha(tester, location), 0, reason: '$location scrim');
}

void _expectDisposed(WidgetTester tester, String location) {
  for (final part in ['opacity', 'slide', 'retreat', 'scrim']) {
    expect(
      find.byKey(ValueKey('pirc-route-$part:$location'), skipOffstage: false),
      findsNothing,
      reason: '$part of $location must be disposed',
    );
  }
}

List<Page<dynamic>> _rootPages(WidgetTester tester) =>
    tester.widgetList<Navigator>(find.byType(Navigator)).first.pages;

String _path(ProviderContainer container) {
  final router = container.read(routerProvider);
  return router.state.uri.path;
}

Future<void> _openGeneral(WidgetTester tester) async {
  await tester.tap(find.text('General'));
  await tester.pump();
  await tester.pump();
}

Future<void> _back(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Back'));
  await tester.pump();
}

Future<void> _finishPop(WidgetTester tester, int milliseconds) async {
  await tester.pump(Duration(milliseconds: milliseconds));
  await tester.pump(const Duration(milliseconds: 1));
}

void main() {
  group('real routes', () {
    appTest('settings, me and all 11 subpages use the shared page key', (
      tester,
    ) async {
      for (final location in [
        '/settings',
        '/me',
        for (final page in _settingsSubpages) '/settings/$page',
      ]) {
        await pumpApp(
          tester,
          gateway: location == '/me' ? MeFixture().install() : FakeGateway(),
          location: location,
          saved: _saved('reduced'),
        );
        final pages = _rootPages(tester);
        expect(pages, hasLength(1), reason: location);
        final page = pages.single;
        expect(page, isA<CustomTransitionPage>(), reason: location);
        expect(page, isA<PircTransitionPage>(), reason: location);
        expect(page.key, ValueKey(location), reason: location);
        expect(
          (page as PircTransitionPage).location,
          location,
          reason: location,
        );
        expect(find.byType(ErrorWidget), findsNothing, reason: location);
        expect(_opacity(tester, location), 1, reason: location);
        _expectIdentity(tester, location);
        await disposeApp(tester);
      }
    });

    appTest('the indexed stack keeps its parameterized NoTransition tabs', (
      tester,
    ) async {
      await pumpApp(
        tester,
        gateway: FakeGateway(),
        width: 375,
        location: '/work?open=s1&side=panel:files',
        saved: _saved('reduced'),
      );
      final root = _rootPages(tester);
      expect(root, hasLength(1));
      expect(root.single, isA<PircTransitionPage>());
      expect((root.single as PircTransitionPage).location, startsWith('/work'));
      final branch = tester.widgetList<Navigator>(find.byType(Navigator)).last;
      expect(branch.pages, hasLength(1));
      expect(branch.pages.single, isA<NoTransitionPage>());
      expect(branch.pages.single.key, const ValueKey(AppTab.work));
      expect((branch.pages.single as NoTransitionPage).child, isA<TabScreen>());
      final tab = (branch.pages.single as NoTransitionPage).child as TabScreen;
      expect(tab.tab, AppTab.work);
      expect(tab.openItem, 's1');
      expect(tab.side, 'panel:files');
      expect(tab.location, Uri.parse('/work?open=s1&side=panel:files'));
    });

    appTest('pairing, gates, approval and notification check stay original', (
      tester,
    ) async {
      await pumpApp(
        tester,
        gateway: FakeGateway(),
        location: '/pair',
        saved: Saved.unpaired(),
        settle: false,
      );
      await tester.pump();
      var pages = _rootPages(tester);
      expect(pages, hasLength(1));
      expect(pages.single, isNot(isA<PircTransitionPage>()));
      await disposeApp(tester);

      final approvalGateway = FakeGateway()
        ..json['GET /api/pairing/requests/p1'] = (_) =>
            apiError(404, 'not_found');
      await pumpApp(
        tester,
        gateway: approvalGateway,
        web: true,
        location: '/?pair=p1',
        saved: _saved('reduced'),
        settle: false,
      );
      await tester.pump();
      pages = _rootPages(tester);
      expect(pages, hasLength(1));
      expect(pages.single, isNot(isA<PircTransitionPage>()));
      await disposeApp(tester);

      await pumpApp(
        tester,
        gateway: FakeGateway(),
        location: '/notification?session=s1&interaction=q1&epoch=1',
        saved: _saved('reduced'),
        settle: false,
      );
      await tester.pump();
      pages = _rootPages(tester);
      expect(pages, hasLength(1));
      expect(pages.single, isNot(isA<PircTransitionPage>()));
      await disposeApp(tester);
    });

    appTest('cold and direct links show the end state without an entrance', (
      tester,
    ) async {
      for (final location in ['/work', '/settings/general']) {
        await pumpApp(
          tester,
          gateway: FakeGateway(),
          width: 375,
          location: location,
          saved: _saved('full'),
          settle: false,
        );
        await tester.pump();
        final pages = _rootPages(tester);
        expect(pages, hasLength(1), reason: location);
        expect(pages.single, isA<PircTransitionPage>(), reason: location);
        expect(
          (pages.single as PircTransitionPage).location,
          location,
          reason: location,
        );
        expect(_opacity(tester, location), 1, reason: location);
        _expectIdentity(tester, location);
        await disposeApp(tester);
      }
    });

    appTest('a non-shared route on top of the shell adds no retreat or scrim', (
      tester,
    ) async {
      final container = await _pump(
        tester,
        location: '/work',
        width: 375,
        motion: 'full',
      );
      final router = container.read(routerProvider);
      unawaited(router.push('/notification?session=s1&interaction=q1&epoch=1'));
      await tester.pump();
      expect(_rootPages(tester), hasLength(2));
      expect(_rootPages(tester)[1], isNot(isA<PircTransitionPage>()));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_opacity(tester, '/work'), 1);
      _expectIdentity(tester, '/work');
      router.pop();
      await tester.pumpAndSettle();
      expect(_rootPages(tester), hasLength(1));
      expect(_path(container), '/work');
      await tester.tap(find.byTooltip('Open the menu'));
      await tester.pumpAndSettle();
      expect(find.text('Hosts'), findsOneWidget);
    });
  });

  group('push and back below 900', () {
    for (final width in [375.0, 700.0]) {
      for (final brightness in Brightness.values) {
        appTest('$width ${brightness.name}: slide, retreat, scrim and curves', (
          tester,
        ) async {
          final container = await _pump(tester, width: width);
          container
              .read(themeModeProvider.notifier)
              .select(
                brightness == Brightness.dark
                    ? ThemeMode.dark
                    : ThemeMode.light,
              );
          await tester.pumpAndSettle();
          expect(_rootPages(tester), hasLength(1));
          expect(_opacity(tester, '/settings'), 1);
          _expectIdentity(tester, '/settings');

          await _openGeneral(tester);
          expect(_rootPages(tester), hasLength(2));
          expect(_path(container), '/settings/general');

          await tester.pump(const Duration(milliseconds: 150));
          final progress = PircMotion.enterCurve.transform(0.5);
          expect(
            _slideX(tester, '/settings/general'),
            closeTo(1 - progress, 0.003),
          );
          expect(_opacity(tester, '/settings/general'), 1);
          expect(
            _retreatX(tester, '/settings'),
            closeTo(-PircGeometry.pageRetreatRatio * progress, 0.002),
          );
          final token = PircTheme.colors(brightness)['scrim.push']!;
          expect(
            _scrimAlpha(tester, '/settings'),
            closeTo(token.a * progress, 0.002),
          );
          expect(_opacity(tester, '/settings'), 1);

          await tester.pump(const Duration(milliseconds: 150));
          expect(_slideX(tester, '/settings/general'), 0);

          await _back(tester);
          // Quarter of the 200 ms exit.
          await tester.pump(const Duration(milliseconds: 50));
          final quarter = PircMotion.exitCurve.transform(0.25);
          expect(_slideX(tester, '/settings/general'), closeTo(quarter, 0.003));
          expect(
            _retreatX(tester, '/settings'),
            closeTo(-PircGeometry.pageRetreatRatio * (1 - quarter), 0.002),
          );
          expect(
            _scrimAlpha(tester, '/settings'),
            closeTo(token.a * (1 - quarter), 0.002),
          );
          // Half of the 200 ms exit.
          await tester.pump(const Duration(milliseconds: 50));
          final half = PircMotion.exitCurve.transform(0.5);
          expect(_slideX(tester, '/settings/general'), closeTo(half, 0.003));
          expect(
            _retreatX(tester, '/settings'),
            closeTo(-PircGeometry.pageRetreatRatio * (1 - half), 0.002),
          );
          expect(
            _scrimAlpha(tester, '/settings'),
            closeTo(token.a * (1 - half), 0.002),
          );

          await _finishPop(tester, 100);
          expect(_rootPages(tester), hasLength(1));
          expect(_path(container), '/settings');
          expect(find.text('General'), findsOneWidget);
          _expectDisposed(tester, '/settings/general');
          expect(find.text('Language', skipOffstage: false), findsNothing);
          expect(_opacity(tester, '/settings'), 1);
          _expectIdentity(tester, '/settings');
        });
      }
    }

    appTest('899 still pushes and 900 switches to the wide fade', (
      tester,
    ) async {
      for (final width in [899.0, 900.0]) {
        await pumpApp(
          tester,
          gateway: FakeGateway(),
          width: width,
          location: '/settings',
          saved: _saved('full'),
        );
        await _openGeneral(tester);
        await tester.pump(const Duration(milliseconds: 75));
        final wide = width >= 900;
        if (wide) {
          expect(_slideX(tester, '/settings/general'), 0);
          expect(_retreatX(tester, '/settings'), 0);
          expect(_scrimAlpha(tester, '/settings'), 0);
          expect(
            _opacity(tester, '/settings/general'),
            closeTo(PircMotion.ease.transform(0.5), 0.01),
          );
        } else {
          expect(_slideX(tester, '/settings/general'), isNot(0));
          expect(_retreatX(tester, '/settings'), isNot(0));
          expect(_scrimAlpha(tester, '/settings'), isNot(0));
          expect(_opacity(tester, '/settings/general'), 1, reason: '$width');
        }
        await tester.pumpAndSettle();
        await disposeApp(tester);
      }
    });

    appTest('a drawer push of /settings retreats the shell and pops back', (
      tester,
    ) async {
      final container = await _pump(tester, location: '/work', width: 375);
      await tester.tap(find.byTooltip('Open the menu'));
      await tester.pumpAndSettle();
      final shellLocation = '/work';
      expect(_opacity(tester, shellLocation), 1);
      await tester.tap(find.text('Settings'));
      await tester.pump();
      expect(_rootPages(tester), hasLength(2));
      expect(_path(container), '/settings');
      await tester.pump(const Duration(milliseconds: 150));
      final progress = PircMotion.enterCurve.transform(0.5);
      expect(_slideX(tester, '/settings'), closeTo(1 - progress, 0.003));
      expect(
        _retreatX(tester, shellLocation),
        closeTo(-PircGeometry.pageRetreatRatio * progress, 0.002),
      );
      await tester.pumpAndSettle();
      expect(find.text('General'), findsOneWidget);
      await _back(tester);
      await tester.pump(const Duration(milliseconds: 100));
      final half = PircMotion.exitCurve.transform(0.5);
      expect(_slideX(tester, '/settings'), closeTo(half, 0.003));
      expect(
        _retreatX(tester, shellLocation),
        closeTo(-PircGeometry.pageRetreatRatio * (1 - half), 0.002),
      );
      await tester.pumpAndSettle();
      expect(_rootPages(tester), hasLength(1));
      expect(_path(container), '/work');
      _expectDisposed(tester, '/settings');
      expect(_opacity(tester, shellLocation), 1);
      _expectIdentity(tester, shellLocation);
      expect(find.text('Hosts'), findsNothing);
    });

    appTest('popping while still pushing keeps the live position', (
      tester,
    ) async {
      final container = await _pump(tester, width: 375, motion: 'full');
      await _openGeneral(tester);
      await tester.pump(const Duration(milliseconds: 150));
      final slide = _slideX(tester, '/settings/general');
      final retreat = _retreatX(tester, '/settings');
      final scrim = _scrimAlpha(tester, '/settings');
      final presence = PircMotion.enterCurve.transform(0.5);
      expect(slide, closeTo(1 - presence, 0.003));
      expect(
        retreat,
        closeTo(-PircGeometry.pageRetreatRatio * presence, 0.002),
      );

      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(
        _slideX(tester, '/settings/general'),
        closeTo(slide, 0.02),
        reason: 'no jump when reversing mid-push',
      );
      expect(_retreatX(tester, '/settings'), closeTo(retreat, 0.02));
      expect(_scrimAlpha(tester, '/settings'), closeTo(scrim, 0.02));

      await _finishPop(tester, 100);
      expect(_rootPages(tester), hasLength(1));
      expect(_path(container), '/settings');
      _expectDisposed(tester, '/settings/general');
    });
  });

  group('wide fade', () {
    for (final width in [1000.0, 1300.0]) {
      appTest('$width cross-fades with fast and identity transforms', (
        tester,
      ) async {
        await _pump(tester, width: width);
        await _openGeneral(tester);
        expect(_rootPages(tester), hasLength(2));
        expect(_slideX(tester, '/settings/general'), 0);
        expect(_retreatX(tester, '/settings'), 0);
        expect(_scrimAlpha(tester, '/settings'), 0);

        await tester.pump(const Duration(milliseconds: 75));
        expect(
          _opacity(tester, '/settings/general'),
          closeTo(PircMotion.ease.transform(0.5), 0.01),
        );
        expect(_opacity(tester, '/settings'), 1);
        expect(_slideX(tester, '/settings/general'), 0);
        expect(_retreatX(tester, '/settings'), 0);
        expect(_scrimAlpha(tester, '/settings'), 0);
        await tester.pump(const Duration(milliseconds: 75));
        expect(_opacity(tester, '/settings/general'), closeTo(1, 0.001));

        await _back(tester);
        await tester.pump(const Duration(milliseconds: 75));
        expect(
          _opacity(tester, '/settings/general'),
          closeTo(PircMotion.ease.transform(0.5), 0.01),
        );
        expect(_slideX(tester, '/settings/general'), 0);
        expect(_retreatX(tester, '/settings'), 0);
        expect(_scrimAlpha(tester, '/settings'), 0);
        await _finishPop(tester, 75);
        expect(_rootPages(tester), hasLength(1));
        _expectDisposed(tester, '/settings/general');
      });
    }
  });

  group('reduced motion and off', () {
    for (final (label, motion, reduceMotion) in [
      ('app reduced', 'reduced', false),
      ('system reduced over full', 'full', true),
    ]) {
      appTest('$label uses a 150 ms linear fade without displacement', (
        tester,
      ) async {
        await _pump(
          tester,
          width: 375,
          motion: motion,
          reduceMotion: reduceMotion,
        );
        await _openGeneral(tester);
        expect(_rootPages(tester), hasLength(2));
        expect(_slideX(tester, '/settings/general'), 0);
        expect(_retreatX(tester, '/settings'), 0);
        await tester.pump(const Duration(milliseconds: 75));
        expect(_opacity(tester, '/settings/general'), closeTo(0.5, 0.01));
        final token = PircTheme.colors(Brightness.light)['scrim.push']!;
        expect(_scrimAlpha(tester, '/settings'), closeTo(token.a * 0.5, 0.01));
        await tester.pump(const Duration(milliseconds: 75));
        expect(_opacity(tester, '/settings/general'), closeTo(1, 0.001));

        await _back(tester);
        await tester.pump(const Duration(milliseconds: 75));
        expect(_opacity(tester, '/settings/general'), closeTo(0.5, 0.01));
        expect(_slideX(tester, '/settings/general'), 0);
        await _finishPop(tester, 75);
        expect(_rootPages(tester), hasLength(1));
        _expectDisposed(tester, '/settings/general');
      });
    }

    appTest('off shows the end state immediately on push and pop', (
      tester,
    ) async {
      await _pump(tester, width: 375, motion: 'off');
      await _openGeneral(tester);
      expect(_rootPages(tester), hasLength(2));
      _expectIdentity(tester, '/settings/general');
      _expectIdentity(tester, '/settings');
      expect(_opacity(tester, '/settings/general'), 1);
      expect(find.text('Language'), findsOneWidget);

      await _back(tester);
      expect(_rootPages(tester), hasLength(1));
      expect(find.text('Language'), findsNothing);
      expect(find.text('General'), findsOneWidget);
      _expectDisposed(tester, '/settings/general');
      _expectIdentity(tester, '/settings');
    });
  });

  group('mid-motion changes', () {
    appTest('full to reduced mid-push finishes linearly from the live value', (
      tester,
    ) async {
      final container = await _pump(tester, width: 375, motion: 'full');
      await _openGeneral(tester);
      await tester.pump(const Duration(milliseconds: 150));
      expect(_slideX(tester, '/settings/general'), isNot(0));

      container
          .read(motionPreferenceProvider.notifier)
          .select(PircMotionPreference.reduced);
      await tester.pump();
      expect(_generalSlide, findsOneWidget);
      expect(_slideX(tester, '/settings/general'), 0);
      expect(_retreatX(tester, '/settings'), 0);
      expect(_opacity(tester, '/settings/general'), closeTo(0.5, 0.03));

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 38));
      expect(_opacity(tester, '/settings/general'), closeTo(0.75, 0.04));
      await tester.pump(const Duration(milliseconds: 40));
      expect(_opacity(tester, '/settings/general'), closeTo(1, 0.001));
      expect(_rootPages(tester), hasLength(2));
    });

    appTest('switching to off mid-push and mid-pop snaps both ways', (
      tester,
    ) async {
      final container = await _pump(tester, width: 375, motion: 'full');
      await _openGeneral(tester);
      await tester.pump(const Duration(milliseconds: 100));
      expect(_slideX(tester, '/settings/general'), isNot(0));

      container
          .read(motionPreferenceProvider.notifier)
          .select(PircMotionPreference.off);
      await tester.pump();
      _expectIdentity(tester, '/settings/general');
      _expectIdentity(tester, '/settings');
      expect(_opacity(tester, '/settings/general'), 1);
      expect(_rootPages(tester), hasLength(2));

      // Restore full motion, start the pop, then switch off midway.
      container
          .read(motionPreferenceProvider.notifier)
          .select(PircMotionPreference.full);
      await tester.pumpAndSettle();
      await _back(tester);
      await tester.pump(const Duration(milliseconds: 100));
      expect(_slideX(tester, '/settings/general'), isNot(0));
      container
          .read(motionPreferenceProvider.notifier)
          .select(PircMotionPreference.off);
      await tester.pump();
      await tester.pump();
      expect(_rootPages(tester), hasLength(1));
      expect(find.text('General'), findsOneWidget);
      _expectDisposed(tester, '/settings/general');
    });

    appTest('full to reduced mid-pop finishes the 150 ms exit and frees taps', (
      tester,
    ) async {
      final container = await _pump(tester, width: 375, motion: 'full');
      await _openGeneral(tester);
      await tester.pumpAndSettle();
      await _back(tester);
      await tester.pump(const Duration(milliseconds: 100));
      expect(_slideX(tester, '/settings/general'), isNot(0));

      container
          .read(motionPreferenceProvider.notifier)
          .select(PircMotionPreference.reduced);
      await tester.pump();
      expect(_slideX(tester, '/settings/general'), 0);
      expect(_retreatX(tester, '/settings'), 0);
      expect(_opacity(tester, '/settings/general'), closeTo(0.5, 0.03));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 38));
      expect(_opacity(tester, '/settings/general'), closeTo(0.25, 0.04));
      await _finishPop(tester, 40);
      expect(_rootPages(tester), hasLength(1));
      expect(find.text('General'), findsOneWidget);
      _expectDisposed(tester, '/settings/general');

      await tester.tap(find.text('This device'));
      await tester.pumpAndSettle();
      expect(_path(container), '/settings/device');
      expect(_rootPages(tester), hasLength(2));
    });

    appTest('resizing mid-pop completes and restores the underlying page', (
      tester,
    ) async {
      for (final (from, to) in [(375.0, 1000.0), (1000.0, 375.0)]) {
        final container = await _pump(tester, width: from, motion: 'full');
        await _openGeneral(tester);
        await tester.pumpAndSettle();
        await _back(tester);
        await tester.pump(Duration(milliseconds: from < 900 ? 100 : 75));
        expect(_part('opacity', '/settings/general'), findsOneWidget);

        tester.view.physicalSize = Size(to, 900);
        await tester.pump();
        if (to >= 900) {
          expect(_slideX(tester, '/settings/general'), 0);
          expect(_retreatX(tester, '/settings'), 0);
          expect(_scrimAlpha(tester, '/settings'), 0);
        }
        await tester.pumpAndSettle();
        expect(_rootPages(tester), hasLength(1), reason: '$from->$to');
        expect(_path(container), '/settings');
        _expectDisposed(tester, '/settings/general');

        await tester.tap(find.text('This device'));
        await tester.pumpAndSettle();
        expect(_path(container), '/settings/device', reason: '$from->$to');
        await disposeApp(tester);
      }
    });

    appTest('system reduce-motion switch mid-flight also lowers the route', (
      tester,
    ) async {
      await _pump(tester, width: 375, motion: 'full');
      await _openGeneral(tester);
      await tester.pump(const Duration(milliseconds: 150));
      expect(_generalSlide, findsOneWidget);

      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pump();
      expect(_generalSlide, findsOneWidget);
      expect(_slideX(tester, '/settings/general'), 0);
      expect(_opacity(tester, '/settings/general'), closeTo(0.5, 0.03));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(_opacity(tester, '/settings/general'), closeTo(1, 0.001));
    });
  });

  group('underlying subtree state', () {
    appTest('a draft and focus survive push, motion and width changes', (
      tester,
    ) async {
      final gateway = FakeGateway();
      gateway.json['GET /api/device'] = (_) => {
        'device': {
          'id': 'd1',
          'name': 'Pixel 9',
          'createdAt': 1000,
          'expiresAt': 2000,
          'lastUsedAt': 1500,
        },
      };
      final container = await _pump(
        tester,
        width: 375,
        motion: 'full',
        gateway: gateway,
        location: '/settings/device',
      );
      final field = find.byKey(const Key('this-device-name'));
      await tester.tap(field);
      await tester.enterText(field, 'Draft name');
      await tester.pump();
      expect(_fieldHasFocus(tester), isTrue);

      GoRouter.of(tester.element(field)).push('/settings/general');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      container
          .read(motionPreferenceProvider.notifier)
          .select(PircMotionPreference.reduced);
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(1000, 900);
      await tester.pumpAndSettle();

      final coveredField = find.byKey(
        const Key('this-device-name'),
        skipOffstage: false,
      );
      expect(
        tester.widget<TextField>(coveredField).controller!.text,
        'Draft name',
      );
      expect(_path(container), '/settings/general');

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_path(container), '/settings/device');
      expect(_rootPages(tester), hasLength(1));
      _expectDisposed(tester, '/settings/general');
      expect(tester.widget<TextField>(field).controller!.text, 'Draft name');
      expect(_fieldHasFocus(tester), isTrue);
    });

    appTest('a scroll position survives a covered push and pop', (
      tester,
    ) async {
      final container = await _pump(tester, height: 400, motion: 'full');
      await tester.drag(find.byType(ListView).first, const Offset(0, -240));
      await tester.pumpAndSettle();
      final scroll = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      final before = scroll.position.pixels;
      expect(before, greaterThan(0));

      GoRouter.of(
        tester.element(find.byType(SettingsScreen)),
      ).push('/settings/general');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(_path(container), '/settings/general');
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(_path(container), '/settings');
      expect(_rootPages(tester), hasLength(1));
      _expectDisposed(tester, '/settings/general');
      final after = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      expect(identical(after, scroll), isTrue);
      expect(after.position.pixels, closeTo(before, 0.01));
    });
  });

  group('focus, semantics, keyboard and route counts', () {
    appTest('the exiting page is neither tappable nor read twice', (
      tester,
    ) async {
      final container = await _pump(tester, width: 375, motion: 'full');
      await tester.pumpAndSettle();
      final semantics = tester.ensureSemantics();
      try {
        await _openGeneral(tester);
        await tester.pump(const Duration(milliseconds: 150));
        expect(_path(container), '/settings/general');

        // The underlying Settings row is covered by the entering page; a tap
        // on its exposed strip must not trigger navigation or a second push.
        final rowY = tester.getCenter(find.text('This device')).dy;
        await tester.tapAt(Offset(2, rowY));
        await tester.pump();
        expect(_path(container), '/settings/general');
        expect(_rootPages(tester), hasLength(2));

        expect(find.semantics.byLabel('This device'), findsNothing);
        expect(
          find.semantics.byLabel(RegExp('General')),
          findsAtLeastNWidgets(1),
        );
        await tester.pumpAndSettle();
        expect(find.semantics.byLabel('This device'), findsNothing);
        expect(find.text('Language'), findsOneWidget);

        final focus = FocusManager.instance.primaryFocus;
        expect(focus, isNotNull);
        final focusRoute = focus!.context == null
            ? null
            : ModalRoute.of(focus.context!);
        expect(
          focusRoute?.settings,
          isA<PircTransitionPage>().having(
            (page) => page.location,
            'location',
            '/settings/general',
          ),
        );

        // Once the new page is settled, focus traversal stays inside it.
        for (var i = 0; i < 6; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          final current = FocusManager.instance.primaryFocus;
          if (current?.context == null) continue;
          expect(
            ModalRoute.of(current!.context!)?.settings,
            isA<PircTransitionPage>().having(
              (page) => page.location,
              'location',
              '/settings/general',
            ),
          );
        }

        await _back(tester);
        await tester.pump(const Duration(milliseconds: 50));
        // A second tap on the already-exiting page must not pop Settings too.
        await tester.tap(find.byTooltip('Back'), warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(_path(container), '/settings');
        expect(_rootPages(tester), hasLength(1));
        _expectDisposed(tester, '/settings/general');
        expect(find.semantics.byLabel('This device'), findsOne);
      } finally {
        semantics.dispose();
      }
    });

    appTest('keyboard inset keeps the route and transition geometry intact', (
      tester,
    ) async {
      final gateway = FakeGateway();
      gateway.json['GET /api/device'] = (_) => {
        'device': {
          'id': 'd1',
          'name': 'Pixel 9',
          'createdAt': 1000,
          'expiresAt': 2000,
          'lastUsedAt': 1500,
        },
      };
      final container = await _pump(
        tester,
        width: 375,
        motion: 'full',
        gateway: gateway,
      );
      await tester.tap(find.text('This device'));
      await tester.pumpAndSettle();
      expect(_path(container), '/settings/device');
      expect(_rootPages(tester), hasLength(2));
      expect(_opacity(tester, '/settings/device'), 1);
      expect(_slideX(tester, '/settings/device'), 0);

      final field = find.byKey(const Key('this-device-name'));
      await tester.tap(field);
      await tester.enterText(field, 'Studio Pixel');
      await tester.pump();
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      addTearDown(() => tester.view.viewInsets = FakeViewPadding.zero);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(_path(container), '/settings/device');
      expect(_rootPages(tester), hasLength(2));
      expect(_opacity(tester, '/settings/device'), 1);
      expect(_slideX(tester, '/settings/device'), 0);
      expect(tester.widget<TextField>(field).controller!.text, 'Studio Pixel');
      expect(_fieldHasFocus(tester), isTrue);
    });

    appTest('hardware Back pops once and restores the underlying route', (
      tester,
    ) async {
      final container = await _pump(tester, width: 375, motion: 'full');
      await _openGeneral(tester);
      await tester.pumpAndSettle();
      expect(_rootPages(tester), hasLength(2));

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Language'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(_rootPages(tester), hasLength(1));
      expect(_path(container), '/settings');
      _expectDisposed(tester, '/settings/general');
      expect(find.text('Language'), findsNothing);
    });

    appTest('browser Back restores the previous route once', (tester) async {
      final container = await _pump(tester, width: 375, motion: 'full');
      final router = container.read(routerProvider);
      final before = router.routeInformationParser.restoreRouteInformation(
        router.routerDelegate.currentConfiguration,
      )!;
      expect(before.uri.path, '/settings');

      await _openGeneral(tester);
      await tester.pumpAndSettle();
      expect(_path(container), '/settings/general');
      expect(_rootPages(tester), hasLength(2));

      await router.routeInformationProvider.didPushRouteInformation(before);
      await tester.pump();
      expect(_path(container), '/settings');
      await tester.pump(const Duration(milliseconds: 100));
      final half = PircMotion.exitCurve.transform(0.5);
      expect(_slideX(tester, '/settings/general'), closeTo(half, 0.003));
      expect(
        _retreatX(tester, '/settings'),
        closeTo(-PircGeometry.pageRetreatRatio * (1 - half), 0.002),
      );
      await tester.pumpAndSettle();
      expect(_rootPages(tester), hasLength(1));
      _expectDisposed(tester, '/settings/general');
      expect(find.text('Language'), findsNothing);
      expect(find.text('General'), findsOneWidget);
    });

    appTest('/me opens and returns through the same tooltip action', (
      tester,
    ) async {
      final gateway = FakeGateway();
      gateway.json['GET /api/me'] = (_) => {
        'profile': {'displayName': 'Tester', 'avatarColor': 1, 'revision': 1},
      };
      final container = await _pump(
        tester,
        width: 375,
        motion: 'full',
        gateway: gateway,
        location: '/chat',
      );
      await tester.tap(find.byTooltip('Open the menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('drawer-me')));
      await tester.pump();
      expect(_rootPages(tester), hasLength(2));
      expect(_path(container), '/me');
      await tester.pump(const Duration(milliseconds: 150));
      expect(
        _slideX(tester, '/me'),
        closeTo(1 - PircMotion.enterCurve.transform(0.5), 0.003),
      );
      expect(
        _retreatX(tester, '/chat'),
        closeTo(
          -PircGeometry.pageRetreatRatio * PircMotion.enterCurve.transform(0.5),
          0.002,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('me')), findsOneWidget);
      await _back(tester);
      await tester.pump(const Duration(milliseconds: 100));
      final half = PircMotion.exitCurve.transform(0.5);
      expect(_slideX(tester, '/me'), closeTo(half, 0.003));
      expect(
        _retreatX(tester, '/chat'),
        closeTo(-PircGeometry.pageRetreatRatio * (1 - half), 0.002),
      );
      await tester.pumpAndSettle();
      expect(_rootPages(tester), hasLength(1));
      _expectDisposed(tester, '/me');
      expect(_path(container), '/chat');
    });
  });
}

bool _fieldHasFocus(WidgetTester tester) {
  final field = find.byKey(const Key('this-device-name'));
  final editable = find.descendant(
    of: field,
    matching: find.byType(EditableText),
  );
  return tester.widget<EditableText>(editable).focusNode.hasFocus;
}
