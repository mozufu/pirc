import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/back_gesture.dart';

/// Sends a real platform->Dart message on `SystemChannels.backGesture`.
Future<Object?> _send(
  WidgetTester tester,
  String method, [
  Map<String, Object?>? arguments,
]) async {
  Object? response;
  final message = const StandardMethodCodec().encodeMethodCall(
    MethodCall(method, arguments),
  );
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.backGesture.name,
    message,
    (ByteData? reply) {
      if (reply != null) {
        response = const StandardMethodCodec().decodeEnvelope(reply);
      }
    },
  );
  await tester.pump();
  return response;
}

Future<Object?> _start(WidgetTester tester) =>
    _send(tester, 'startBackGesture', const {
      'touchOffset': [5.0, 300.0],
      'progress': 0.0,
      'swipeEdge': 0,
    });

Future<Object?> _update(WidgetTester tester, double progress) =>
    _send(tester, 'updateBackGestureProgress', {
      'touchOffset': [100.0, 300.0],
      'progress': progress,
      'swipeEdge': 0,
    });

Future<Object?> _cancel(WidgetTester tester) =>
    _send(tester, 'cancelBackGesture');

Future<Object?> _commit(WidgetTester tester) =>
    _send(tester, 'commitBackGesture');

class _FallbackPopObserver with WidgetsBindingObserver {
  int popCalls = 0;

  @override
  Future<bool> didPopRoute() async {
    popCalls++;
    return true;
  }
}

class _FakePane {
  _FakePane(this.progress);

  final ValueNotifier<double> progress;
  bool accepting = true;
  bool active = false;
  int begins = 0;
  int updates = 0;
  int cancels = 0;
  int commits = 0;
  int backs = 0;
  final seen = <double>[];

  bool begin() {
    begins++;
    if (!accepting || active) return false;
    active = true;
    progress.value = 0;
    return true;
  }

  void update(double value) {
    updates++;
    seen.add(value);
    if (active) progress.value = value;
  }

  void cancel() {
    cancels++;
    active = false;
    progress.value = 0;
  }

  void commit() {
    if (!active) return;
    commits++;
    backs++;
    active = false;
    progress.value = 0;
  }
}

class _GestureHarness extends StatefulWidget {
  const _GestureHarness({required this.pane, required this.progress});

  final _FakePane pane;
  final ValueNotifier<double> progress;

  @override
  State<_GestureHarness> createState() => _GestureHarnessState();
}

class _GestureHarnessState extends State<_GestureHarness> {
  bool eligible = true;
  bool visible = true;
  bool allowed = true;
  String pageKey = '/work?open=s2';

  void update({bool? eligible, bool? visible, bool? allowed, String? pageKey}) {
    setState(() {
      if (eligible != null) this.eligible = eligible;
      if (visible != null) this.visible = visible;
      if (allowed != null) this.allowed = allowed;
      if (pageKey != null) this.pageKey = pageKey;
    });
  }

  @override
  Widget build(BuildContext context) {
    final pane = widget.pane;
    return Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: 400,
        height: 300,
        child: ClipRect(
          child: TickerMode(
            enabled: visible,
            child: BackGestureRegion(
              eligible: eligible,
              canStart: () => allowed,
              gestureKey: pageKey,
              beginBack: pane.begin,
              updateBack: pane.update,
              cancelBack: pane.cancel,
              commitBack: pane.commit,
              child: ValueListenableBuilder<double>(
                valueListenable: widget.progress,
                builder: (context, progress, child) => Transform.translate(
                  offset: Offset(400 * progress, 0),
                  child: child,
                ),
                child: const ColoredBox(
                  key: ValueKey('pane-content'),
                  color: Color(0xFF334455),
                  child: SizedBox(width: 400, height: 300),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GestureHost extends StatelessWidget {
  const _GestureHost({required this.child, this.material = false});

  final Widget child;
  final bool material;

  @override
  Widget build(BuildContext context) {
    final direction = Directionality(
      textDirection: TextDirection.ltr,
      child: child,
    );
    return material ? MaterialApp(home: Scaffold(body: direction)) : direction;
  }
}

Future<_FallbackPopObserver> _pumpHarness(
  WidgetTester tester,
  _FakePane pane, {
  bool material = false,
}) async {
  final fallback = _FallbackPopObserver();
  WidgetsBinding.instance.addObserver(fallback);
  addTearDown(() => WidgetsBinding.instance.removeObserver(fallback));
  await tester.pumpWidget(
    _GestureHost(
      material: material,
      child: _GestureHarness(pane: pane, progress: pane.progress),
    ),
  );
  return fallback;
}

double _contentDx(WidgetTester tester) =>
    tester.getTopLeft(find.byKey(const ValueKey('pane-content'))).dx;

void main() {
  test('backGesturePageKey ignores one-time decision queries', () {
    expect(
      backGesturePageKey(Uri.parse('/work?open=s2&budget=b1&approval=a')),
      '/work?open=s2',
    );
    expect(
      backGesturePageKey(Uri.parse('/work?open=s2&budget=b1')),
      backGesturePageKey(Uri.parse('/work?open=s2')),
    );
    expect(
      backGesturePageKey(Uri.parse('/work?open=s3')),
      isNot(backGesturePageKey(Uri.parse('/work?open=s2'))),
    );
  });

  testWidgets('channel accept, progress dx, low-progress commit and cancel', (
    tester,
  ) async {
    final pane = _FakePane(ValueNotifier(0));
    final fallback = await _pumpHarness(tester, pane);
    expect(_contentDx(tester), 0);

    expect(await _start(tester), isTrue);
    expect((pane.begins, pane.active), (1, true));
    await _update(tester, 0.35);
    expect(pane.seen, [0.35]);
    expect(_contentDx(tester), closeTo(400 * 0.35, 0.01));
    await _update(tester, 0.5);
    expect(_contentDx(tester), closeTo(200, 0.01));

    await _cancel(tester);
    expect(pane.cancels, 1);
    expect((pane.commits, pane.backs), (0, 0));
    expect(_contentDx(tester), 0);
    expect(fallback.popCalls, 0);

    // A system commit is accepted from any progress, without a local
    // release threshold, and repeated commits do nothing.
    expect(await _start(tester), isTrue);
    await _update(tester, 0.12);
    expect(_contentDx(tester), closeTo(48, 0.01));
    await _commit(tester);
    expect((pane.commits, pane.backs), (1, 1));
    expect(pane.active, isFalse);
    await _commit(tester);
    expect((pane.commits, pane.backs), (1, 1));
    expect(fallback.popCalls, 0, reason: 'accepted commit suppresses fallback');

    // beginBack false leaves the gesture to the normal Back fallback.
    pane.accepting = false;
    expect(await _start(tester), isFalse);
    expect(await _commit(tester), isNull);
    expect(fallback.popCalls, 1);
    expect(pane.commits, 1);
  });

  testWidgets('changing page key or losing canStart swallows stale commit', (
    tester,
  ) async {
    final pane = _FakePane(ValueNotifier(0));
    final fallback = await _pumpHarness(tester, pane);
    final key = tester.state<_GestureHarnessState>(
      find.byType(_GestureHarness),
    );

    expect(await _start(tester), isTrue);
    await _update(tester, 0.3);
    key.update(pageKey: backGesturePageKey(Uri.parse('/work?open=s3')));
    await tester.pump();
    expect(pane.cancels, 1);
    await _commit(tester);
    expect((pane.commits, pane.backs), (0, 0));
    expect(fallback.popCalls, 0);

    // Clearing only a one-time decision query does not invalidate.
    key.update(
      pageKey: backGesturePageKey(Uri.parse('/work?open=s3&budget=b1')),
    );
    await tester.pump();
    expect(await _start(tester), isTrue);
    await _update(tester, 0.2);
    key.update(pageKey: backGesturePageKey(Uri.parse('/work?open=s3')));
    await tester.pump();
    expect(pane.cancels, 1);
    await _commit(tester);
    expect((pane.commits, pane.backs), (1, 1));
    expect(fallback.popCalls, 0);

    // A callback-time gate (IME/focus/restoring/side) closing after start
    // cancels the pane and swallows commit.
    expect(await _start(tester), isTrue);
    await _update(tester, 0.4);
    key.update(allowed: false);
    await tester.pump();
    await _update(tester, 0.6);
    expect(pane.cancels, 2);
    await _commit(tester);
    expect((pane.commits, pane.backs), (1, 1));
    expect(fallback.popCalls, 0);
  });

  testWidgets('a hidden branch has no observer and cannot steal Back', (
    tester,
  ) async {
    final pane = _FakePane(ValueNotifier(0));
    final fallback = await _pumpHarness(tester, pane);
    final key = tester.state<_GestureHarnessState>(
      find.byType(_GestureHarness),
    );

    expect(await _start(tester), isTrue);
    await _update(tester, 0.25);
    key.update(visible: false);
    await tester.pump();
    expect(pane.cancels, 1);
    await _commit(tester);
    expect((pane.commits, pane.backs), (0, 0));
    expect(fallback.popCalls, 0, reason: 'stale commit is swallowed');

    // With no active gesture, the hidden branch has no observer.
    expect(await _start(tester), isFalse);
    await _commit(tester);
    expect(fallback.popCalls, 1);

    // Returning to the visible branch restores the observer.
    key.update(visible: true);
    await tester.pump();
    expect(await _start(tester), isTrue);
    await _update(tester, 0.3);
    await _commit(tester);
    expect((pane.commits, pane.backs), (1, 1));
    expect(fallback.popCalls, 1);
  });

  testWidgets('sheet precedence rejects takeover and cancels stale commit', (
    tester,
  ) async {
    final pane = _FakePane(ValueNotifier(0));
    await tester.pumpWidget(
      _GestureHost(
        material: true,
        child: _GestureHarness(pane: pane, progress: pane.progress),
      ),
    );
    final contentContext = tester.element(
      find.byKey(const ValueKey('pane-content')),
    );

    // A sheet already on top takes Back; the pane does not accept.
    unawaited(
      showModalBottomSheet<void>(
        context: contentContext,
        builder: (_) => const SizedBox(height: 100, child: Text('Sheet')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Sheet'), findsOneWidget);
    expect(await _start(tester), isFalse);
    await _update(tester, 0.4);
    await _commit(tester);
    await tester.pumpAndSettle();
    expect(find.text('Sheet'), findsNothing);
    expect((pane.commits, pane.backs), (0, 0));
    expect(find.byKey(const ValueKey('pane-content')), findsOneWidget);

    // Opening a sheet after acceptance cancels and swallows the commit;
    // the sheet stays as the top layer.
    expect(await _start(tester), isTrue);
    await _update(tester, 0.2);
    unawaited(
      showModalBottomSheet<void>(
        context: contentContext,
        builder: (_) => const SizedBox(height: 100, child: Text('Sheet 2')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Sheet 2'), findsOneWidget);
    await _update(tester, 0.5);
    await _commit(tester);
    await tester.pumpAndSettle();
    expect((pane.commits, pane.backs), (0, 0));
    expect(pane.cancels, greaterThanOrEqualTo(1));
    expect(find.text('Sheet 2'), findsOneWidget);
    expect(find.byKey(const ValueKey('pane-content')), findsOneWidget);
  });
}
