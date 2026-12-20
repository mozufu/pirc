import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

const _cardKey = Key('work-card');

Future<void> _pumpMotion(
  WidgetTester tester,
  ValueNotifier<PircMotionPreference> preference,
  Widget child, {
  Brightness brightness = Brightness.light,
  bool systemReduced = false,
  Size size = const Size(375, 800),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: PircTheme.of(brightness),
      builder: (context, appChild) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: systemReduced),
        child: appChild!,
      ),
      home: ValueListenableBuilder<PircMotionPreference>(
        valueListenable: preference,
        builder: (context, value, _) => PircMotionScope(
          preference: value,
          child: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      ),
    ),
  );
}

WorkCard _card({
  Object identity = 'w1',
  String title = 'Check the nightly test',
  String? meta = 'Coordinated by Tester · CI-runner',
  String? statusLabel = 'Failed',
  Color? statusColor,
  ResultStatus status = ResultStatus.failed,
  String? detail,
  VoidCallback? onTap,
  String? actionLabel,
  VoidCallback? onAction,
  bool actionBusy = false,
  bool animateIn = true,
}) => WorkCard(
  key: _cardKey,
  identity: identity,
  title: title,
  meta: meta,
  status: status,
  statusLabel: statusLabel,
  statusColor: statusColor,
  detail: detail,
  onTap: onTap,
  actionLabel: actionLabel,
  onAction: onAction,
  actionBusy: actionBusy,
  animateIn: animateIn,
);

double _height(WidgetTester tester) =>
    tester.getSize(find.byKey(_cardKey)).height;

double _revealOpacity(WidgetTester tester) => tester
    .widgetList<Opacity>(
      find.descendant(of: find.byKey(_cardKey), matching: find.byType(Opacity)),
    )
    .first
    .opacity;

void main() {
  testWidgets('full motion unfolds from height 0 and fades over 300 ms', (
    tester,
  ) async {
    final preference = ValueNotifier(PircMotionPreference.full);
    addTearDown(preference.dispose);
    await _pumpMotion(tester, preference, _card(detail: 'The tool exited 1'));

    expect(_height(tester), 0);
    expect(_revealOpacity(tester), 0);
    expect(find.text('Check the nightly test'), findsOneWidget);
    expect(find.text('The tool exited 1'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 150));
    expect(_height(tester), greaterThan(0));
    expect(_revealOpacity(tester), greaterThan(0));
    expect(_revealOpacity(tester), lessThan(1));

    await tester.pump(const Duration(milliseconds: 150));
    expect(_height(tester), greaterThan(0));
    expect(_revealOpacity(tester), 1);
    final full = _height(tester);
    expect(full, greaterThan(0));

    await tester.pump(const Duration(milliseconds: 150));
    expect(_height(tester), full);
    expect(_revealOpacity(tester), 1);
  });

  testWidgets('animateIn false starts at the end state without a reveal', (
    tester,
  ) async {
    final preference = ValueNotifier(PircMotionPreference.full);
    addTearDown(preference.dispose);
    await _pumpMotion(tester, preference, _card(animateIn: false));
    expect(_height(tester), greaterThan(0));
    expect(_revealOpacity(tester), 1);
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets(
    'reduced motion keeps the final height and fades linearly in 150 ms',
    (tester) async {
      final preference = ValueNotifier(PircMotionPreference.reduced);
      addTearDown(preference.dispose);
      await _pumpMotion(tester, preference, _card());

      final full = _height(tester);
      expect(full, greaterThan(0));
      expect(_revealOpacity(tester), 0);

      await tester.pump(const Duration(milliseconds: 75));
      expect(_height(tester), full);
      expect(_revealOpacity(tester), closeTo(0.5, 0.05));

      await tester.pump(const Duration(milliseconds: 75));
      expect(_height(tester), full);
      expect(_revealOpacity(tester), 1);
    },
  );

  testWidgets('the system reduced-motion setting wins over full', (
    tester,
  ) async {
    final preference = ValueNotifier(PircMotionPreference.full);
    addTearDown(preference.dispose);
    await _pumpMotion(tester, preference, _card(), systemReduced: true);

    final full = _height(tester);
    expect(full, greaterThan(0));
    expect(_revealOpacity(tester), 0);
    await tester.pump(const Duration(milliseconds: 75));
    expect(_height(tester), full);
    expect(_revealOpacity(tester), closeTo(0.5, 0.05));
    await tester.pump(const Duration(milliseconds: 75));
    expect(_revealOpacity(tester), 1);
  });

  testWidgets('motion off shows the card at once without a fade', (
    tester,
  ) async {
    final preference = ValueNotifier(PircMotionPreference.off);
    addTearDown(preference.dispose);
    await _pumpMotion(tester, preference, _card());

    expect(_height(tester), greaterThan(0));
    expect(_revealOpacity(tester), 1);
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('turning motion off midway finishes with no catch-up replay', (
    tester,
  ) async {
    final preference = ValueNotifier(PircMotionPreference.full);
    addTearDown(preference.dispose);
    await _pumpMotion(tester, preference, _card());
    await tester.pump(const Duration(milliseconds: 100));
    expect(_revealOpacity(tester), lessThan(1));

    preference.value = PircMotionPreference.off;
    await tester.pump();
    expect(_height(tester), greaterThan(0));
    expect(_revealOpacity(tester), 1);
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('a result appears in place and updates its text immediately', (
    tester,
  ) async {
    final preference = ValueNotifier(PircMotionPreference.full);
    addTearDown(preference.dispose);
    late StateSetter rebuild;
    var status = ResultStatus.unknown;
    var statusLabel = 'Result unknown';
    String? detail;
    await _pumpMotion(
      tester,
      preference,
      StatefulBuilder(
        builder: (context, setState) {
          rebuild = setState;
          return _card(
            status: status,
            statusLabel: statusLabel,
            detail: detail,
          );
        },
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    rebuild(() {
      status = ResultStatus.failed;
      statusLabel = 'Failed';
      detail = 'The model stopped: overloaded';
    });
    await tester.pump();

    expect(find.text('The model stopped: overloaded'), findsOneWidget);
    final resultOpacity = tester
        .widgetList<Opacity>(
          find.descendant(
            of: find.byKey(_cardKey),
            matching: find.byType(Opacity),
          ),
        )
        .last
        .opacity;
    expect(resultOpacity, 0);

    await tester.pump(const Duration(milliseconds: 150));
    final mid = tester
        .widgetList<Opacity>(
          find.descendant(
            of: find.byKey(_cardKey),
            matching: find.byType(Opacity),
          ),
        )
        .last
        .opacity;
    expect(mid, greaterThan(0));
    expect(mid, lessThan(1));

    await tester.pump(const Duration(milliseconds: 150));
    final done = tester
        .widgetList<Opacity>(
          find.descendant(
            of: find.byKey(_cardKey),
            matching: find.byType(Opacity),
          ),
        )
        .last
        .opacity;
    expect(done, 1);
  });

  testWidgets('reduced and off motion apply to a result appearing later', (
    tester,
  ) async {
    for (final preference in [
      PircMotionPreference.reduced,
      PircMotionPreference.off,
    ]) {
      final motion = ValueNotifier(PircMotionPreference.reduced);
      late StateSetter rebuild;
      var statusLabel = 'Result unknown';
      String? detail;
      await _pumpMotion(
        tester,
        motion,
        StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            return _card(statusLabel: statusLabel, detail: detail);
          },
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      if (preference == PircMotionPreference.off) {
        motion.value = PircMotionPreference.off;
        await tester.pump();
      }
      rebuild(() {
        statusLabel = 'Failed';
        detail = 'Exit code 1';
      });
      await tester.pump();
      double resultOpacity() => tester
          .widgetList<Opacity>(
            find.descendant(
              of: find.byKey(_cardKey),
              matching: find.byType(Opacity),
            ),
          )
          .last
          .opacity;
      if (preference == PircMotionPreference.reduced) {
        expect(resultOpacity(), 0);
        await tester.pump(const Duration(milliseconds: 75));
        expect(resultOpacity(), closeTo(0.5, 0.05));
        await tester.pump(const Duration(milliseconds: 75));
        expect(resultOpacity(), 1);
      } else {
        expect(resultOpacity(), 1);
      }
      motion.dispose();
    }
  });

  testWidgets('one merged semantic button carries title, state and result', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final preference = ValueNotifier(PircMotionPreference.off);
    addTearDown(preference.dispose);
    var taps = 0;
    await _pumpMotion(
      tester,
      preference,
      _card(detail: 'Exit code 1', onTap: () => taps++),
    );

    const label =
        'Check the nightly test, Coordinated by Tester · CI-runner, '
        'Exit code 1\nFailed';
    final node = tester.getSemantics(find.bySemanticsLabel(label));
    final data = node.getSemanticsData();
    expect(data.label, label);
    expect(data.hasAction(ui.SemanticsAction.tap), isTrue);
    expect(data.flagsCollection.isLiveRegion, isTrue);
    expect(find.bySemanticsLabel(label), findsOneWidget);
    expect(find.bySemanticsLabel('Check the nightly test'), findsNothing);
    expect(find.bySemanticsLabel('Exit code 1'), findsNothing);

    await tester.tap(find.byKey(_cardKey));
    expect(taps, 1);
    semantics.dispose();
  });

  testWidgets('the semantic report updates before the result animation ends', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final preference = ValueNotifier(PircMotionPreference.full);
    addTearDown(preference.dispose);
    late StateSetter rebuild;
    var status = ResultStatus.unknown;
    var statusLabel = 'Result unknown';
    String? detail;
    await _pumpMotion(
      tester,
      preference,
      StatefulBuilder(
        builder: (context, setState) {
          rebuild = setState;
          return _card(
            status: status,
            statusLabel: statusLabel,
            detail: detail,
          );
        },
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.bySemanticsLabel(
        'Check the nightly test, Coordinated by Tester · CI-runner\n'
        'Result unknown',
      ),
      findsOneWidget,
    );

    rebuild(() {
      status = ResultStatus.failed;
      statusLabel = 'Failed';
      detail = 'Exit code 1';
    });
    await tester.pump();
    expect(
      find.bySemanticsLabel(
        'Check the nightly test, Coordinated by Tester · CI-runner, '
        'Exit code 1\nFailed',
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.bySemanticsLabel(RegExp('Exit code 1')), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a query action is its own target and does not open the card', (
    tester,
  ) async {
    final preference = ValueNotifier(PircMotionPreference.off);
    addTearDown(preference.dispose);
    var opens = 0;
    var queries = 0;
    await _pumpMotion(
      tester,
      preference,
      _card(
        status: ResultStatus.unknown,
        statusLabel: 'Result unknown',
        actionLabel: 'Check again',
        onAction: () => queries++,
        onTap: () => opens++,
      ),
    );

    expect(find.text('Check again'), findsOneWidget);
    await tester.tap(find.text('Check again'));
    expect(queries, 1);
    expect(opens, 0);

    await tester.tap(find.byKey(_cardKey));
    expect(opens, 1);
  });

  testWidgets('a busy query action is disabled', (tester) async {
    final preference = ValueNotifier(PircMotionPreference.off);
    addTearDown(preference.dispose);
    var queries = 0;
    await _pumpMotion(
      tester,
      preference,
      _card(
        status: ResultStatus.unknown,
        actionLabel: 'Check again',
        actionBusy: true,
        onAction: () => queries++,
      ),
    );
    await tester.tap(find.text('Check again'));
    expect(queries, 0);
  });

  testWidgets('each status uses the shared result indicator', (tester) async {
    final preference = ValueNotifier(PircMotionPreference.off);
    addTearDown(preference.dispose);
    for (final status in ResultStatus.values) {
      await _pumpMotion(tester, preference, _card(status: status));
      final indicator = tester.widget<ResultIndicator>(
        find.descendant(
          of: find.byKey(_cardKey),
          matching: find.byType(ResultIndicator),
        ),
      );
      expect(indicator.status, status);
      expect(indicator.size, ProgressRingSize.inline);
      expect(indicator.liveRegion, isTrue);
      expect(indicator.semanticLabel, 'Failed');
      if (status == ResultStatus.running ||
          status == ResultStatus.stopping ||
          status == ResultStatus.completed) {
        expect(
          find.descendant(
            of: find.byKey(_cardKey),
            matching: find.byType(ProgressRing),
          ),
          findsOneWidget,
        );
      } else {
        expect(
          find.descendant(
            of: find.byKey(_cardKey),
            matching: find.byType(ProgressRing),
          ),
          findsNothing,
        );
      }
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'a new round gets a fresh indicator identity; the same round keeps it',
    (tester) async {
      final preference = ValueNotifier(PircMotionPreference.off);
      addTearDown(preference.dispose);
      late StateSetter rebuild;
      var status = ResultStatus.running;
      await _pumpMotion(
        tester,
        preference,
        StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            return _card(status: status);
          },
        ),
      );
      Key indicatorKey() => tester
          .widget<ResultIndicator>(
            find.descendant(
              of: find.byKey(_cardKey),
              matching: find.byType(ResultIndicator),
            ),
          )
          .key!;
      final round1 = indicatorKey();
      expect(round1, const ValueKey('work-card-result-w1-0'));

      // Same round: running -> stopping -> waiting -> completed keeps identity
      // so the ring can finish its lap instead of replaying.
      for (final next in [
        ResultStatus.stopping,
        ResultStatus.needsInput,
        ResultStatus.completed,
      ]) {
        rebuild(() => status = next);
        await tester.pump();
        expect(indicatorKey(), round1);
      }

      // A later run of the same work is a new round: a new identity, never the
      // prior completion state.
      rebuild(() => status = ResultStatus.running);
      await tester.pump();
      final round2 = indicatorKey();
      expect(round2, isNot(round1));
      expect(round2, const ValueKey('work-card-result-w1-1'));
      await tester.pumpWidget(const SizedBox());
    },
  );
}
