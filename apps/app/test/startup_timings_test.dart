import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/diagnostics/startup_timings.dart';
import 'package:pirc_app/src/router.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';

class _Clock implements Stopwatch {
  Duration now = Duration.zero;

  @override
  Duration get elapsed => now;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('the first mark of a phase and source is kept, after the frame', (
    tester,
  ) async {
    final clock = _Clock();
    final lines = <String>[];
    final timings = StartupTimings(clock: clock, log: lines.add);
    addTearDown(timings.dispose);

    clock.now = const Duration(milliseconds: 120);
    timings.mark(StartupMetric.chatList, StartupSource.cached);
    expect(
      timings.of(
        StartupPhase.cold,
        StartupMetric.chatList,
        StartupSource.cached,
      ),
      isNull,
      reason: 'the time is taken after the frame that shows the content',
    );
    clock.now = const Duration(milliseconds: 130);
    await tester.pump();
    clock.now = const Duration(milliseconds: 900);
    timings.mark(StartupMetric.chatList, StartupSource.fresh);
    timings.mark(StartupMetric.chatList, StartupSource.cached);
    await tester.pump();

    expect(
      timings.of(
        StartupPhase.cold,
        StartupMetric.chatList,
        StartupSource.cached,
      ),
      const Duration(milliseconds: 130),
    );
    expect(
      timings.of(
        StartupPhase.cold,
        StartupMetric.chatList,
        StartupSource.fresh,
      ),
      const Duration(milliseconds: 900),
    );
    expect(lines, [
      'pirc.startup chatList cold cached 130 ms',
      'pirc.startup chatList cold fresh 900 ms',
    ]);
  });

  testWidgets('a warm phase counts from the return to the foreground', (
    tester,
  ) async {
    final clock = _Clock();
    final timings = StartupTimings(clock: clock, log: (_) {});
    addTearDown(timings.dispose);

    clock.now = const Duration(milliseconds: 500);
    timings.mark(StartupMetric.workList, StartupSource.fresh);
    await tester.pump();

    // Coming back without having left changes nothing.
    timings.resumed();
    expect(timings.phase, StartupPhase.cold);

    timings.backgrounded();
    clock.now = const Duration(seconds: 60);
    timings.resumed();
    expect(timings.phase, StartupPhase.warm);
    clock.now = const Duration(seconds: 60, milliseconds: 250);
    timings.mark(StartupMetric.workList, StartupSource.fresh);
    await tester.pump();

    expect(
      timings.of(
        StartupPhase.warm,
        StartupMetric.workList,
        StartupSource.fresh,
      ),
      const Duration(milliseconds: 250),
    );
    // The cold number stays.
    expect(
      timings.of(
        StartupPhase.cold,
        StartupMetric.workList,
        StartupSource.fresh,
      ),
      const Duration(milliseconds: 500),
    );

    // A second return starts over.
    timings.backgrounded();
    timings.resumed();
    expect(
      timings.of(
        StartupPhase.warm,
        StartupMetric.workList,
        StartupSource.fresh,
      ),
      isNull,
    );
  });

  appTest('Settings, About lists the measured moments', (tester) async {
    final gateway = ChatFixture().install();
    final container = await pumpApp(
      tester,
      gateway: gateway,
      location: '/chat',
      reduceMotion: true,
    );
    final timings = container.read(startupTimingsProvider);
    expect(
      timings.of(
        StartupPhase.cold,
        StartupMetric.chatList,
        StartupSource.fresh,
      ),
      isNotNull,
      reason: 'the Chat list marked itself once its rows were drawn',
    );
    final before = gateway.requests.length;

    container.read(routerProvider).go('/settings/about');
    await tester.pumpAndSettle();
    expect(find.text('Startup timings'), findsOneWidget);
    expect(find.text('First chat list'), findsOneWidget);
    expect(find.textContaining('Cold start · saved not yet'), findsWidgets);
    // Showing the numbers asks the Gateway for nothing: the only new read is
    // the page's own updates report.
    final more = gateway.requests
        .skip(before)
        .where(
          (r) => r.path != '/api/updates' && r.path != '/api/capabilities',
        );
    expect(more, isEmpty);
  });
}
