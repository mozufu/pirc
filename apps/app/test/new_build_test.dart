// An open Web page offers a newer build that waits, and every tab reloads
// when one of them has it take over.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/platform/shell_worker.dart';
import 'package:pirc_app/src/platform/web_page.dart';

import 'support/harness.dart';
import 'support/work_fixtures.dart';

void main() {
  Future<(FakeShellWorker, FakeWebPage)> open(
    WidgetTester tester, {
    FakeShellRegistration? found,
  }) async {
    final workers = FakeShellWorker(found: found);
    final page = FakeWebPage();
    await pumpApp(
      tester,
      gateway: WorkFixture().install(),
      location: '/work',
      web: true,
      reduceMotion: true,
      overrides: [
        shellWorkerProvider.overrideWithValue(workers),
        webPageProvider.overrideWithValue(page),
      ],
    );
    return (workers, page);
  }

  final banner = find.byKey(const Key('new-build-banner'));

  appTest('a build that installs while the page is open is offered', (
    tester,
  ) async {
    final (workers, page) = await open(tester);
    expect(banner, findsNothing);

    workers.install();
    await tester.pumpAndSettle();
    expect(find.text('A new version is ready'), findsOneWidget);
    expect(find.text('Reload'), findsOneWidget);

    workers.takeOver();
    expect(page.reloads, 1);
  });

  appTest('a build that already waits is offered', (tester) async {
    await open(
      tester,
      found: FakeShellRegistration()
        ..waiting = FakeBuildWorker(BuildWorkerState.installed),
    );
    expect(banner, findsOneWidget);
  });

  appTest('an open page asks for a new build each hour', (tester) async {
    final found = FakeShellRegistration();
    await open(tester, found: found);
    expect(found.updates, 0);
    await tester.pump(const Duration(hours: 1));
    await tester.pumpAndSettle();
    expect(found.updates, 1);
  });

  appTest('the page behind the app follows the theme', (tester) async {
    final (_, page) = await open(tester);
    expect(page.color, '#ffffff');

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await tester.pumpAndSettle();
    expect(page.color, '#151517');
  });
}
