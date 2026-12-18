import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

const _destinations = [
  PircDestination(icon: Icons.chat_bubble_outline, label: 'Chat', badge: 3),
  PircDestination(icon: Icons.work_outline, label: 'Work'),
  PircDestination(icon: Icons.notifications_none, label: 'Activity'),
  PircDestination(icon: Icons.calendar_today_outlined, label: 'Calendar'),
];

class _GuardHost extends ChangeNotifier {
  _GuardHost({this.side});

  Widget? side;
  bool gate = true;
  bool active = true;
  bool autoClose = false;
  bool canGoBack = false;
  double keyboardInset = 0;
  int dismissCount = 0;
  int backCount = 0;
  int railCount = 0;

  void dismiss() {
    dismissCount++;
    if (autoClose) side = null;
    notifyListeners();
  }

  void back() {
    backCount++;
    notifyListeners();
  }

  void rail() {
    railCount++;
    notifyListeners();
  }

  void setGate(bool value) {
    gate = value;
    notifyListeners();
  }

  void setSide(Widget? next) {
    side = next;
    notifyListeners();
  }

  void setKeyboardInset(double value) {
    keyboardInset = value;
    notifyListeners();
  }
}

class _GuardSide extends StatefulWidget {
  const _GuardSide({super.key, this.label = 'A', this.focusNode});

  final String label;
  final FocusNode? focusNode;

  @override
  State<_GuardSide> createState() => _GuardSideState();
}

class _GuardSideState extends State<_GuardSide> {
  @override
  Widget build(BuildContext context) => Material(
    key: const Key('side-body'),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.label, key: const Key('side')),
        TextField(key: const Key('side-field'), focusNode: widget.focusNode),
        const Expanded(child: SizedBox(key: Key('side-space'))),
      ],
    ),
  );
}

class _GuardContent extends StatelessWidget {
  const _GuardContent();

  @override
  Widget build(BuildContext context) => const Material(
    key: Key('content-body'),
    child: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(key: Key('content-tap'), width: 80, height: 44),
    ),
  );
}

Widget _app(_GuardHost host) => MaterialApp(
  theme: PircTheme.of(Brightness.light),
  home: ListenableBuilder(
    listenable: host,
    builder: (context, _) => Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(viewInsets: EdgeInsets.only(bottom: host.keyboardInset)),
        child: PircMotionScope(
          preference: PircMotionPreference.full,
          child: TickerMode(
            enabled: host.active,
            child: AdaptiveScaffold(
              destinations: _destinations,
              selectedIndex: 0,
              onDestinationSelected: (_) => host.rail(),
              list: const SizedBox.expand(),
              content: const _GuardContent(),
              side: host.side,
              onSideDismiss: host.dismiss,
              canDismissSide: () => host.gate,
              canGoBack: host.canGoBack,
              onBack: host.canGoBack ? host.back : null,
              placeholder: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    ),
  ),
);

Future<void> _size(
  WidgetTester tester,
  double width, {
  double height = 800,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  await tester.pump();
}

double _panelLeft(WidgetTester tester) =>
    tester.getTopLeft(find.byKey(PircSideKeys.panel)).dx;

Future<TestGesture> _dragPanel(WidgetTester tester) async {
  final gesture = await tester.startGesture(const Offset(500, 300));
  await gesture.moveBy(const Offset(240, 0));
  await tester.pump();
  return gesture;
}

void main() {
  tearDown(() {
    final views = TestWidgetsFlutterBinding.instance.platformDispatcher.views;
    for (final v in views) {
      v.resetPhysicalSize();
      v.resetDevicePixelRatio();
    }
  });

  testWidgets('canDismissSide gates the drag start, the active drag and scrim '
      'taps', (tester) async {
    await _size(tester, 700);
    final host = _GuardHost(side: const _GuardSide());
    addTearDown(host.dispose);
    await tester.pumpWidget(_app(host));
    await tester.pumpAndSettle();
    expect(_panelLeft(tester), closeTo(260, 0.01));

    host.setGate(false);
    await tester.pump();
    final blockedStart = await _dragPanel(tester);
    expect(_panelLeft(tester), closeTo(260, 0.01));
    await blockedStart.up();
    await tester.pumpAndSettle();
    expect(host.dismissCount, 0);

    await tester.tapAt(const Offset(50, 300));
    await tester.pumpAndSettle();
    expect(host.dismissCount, 0);

    host.setGate(true);
    await tester.pump();
    final gesture = await _dragPanel(tester);
    expect(_panelLeft(tester), closeTo(500, 0.5));
    // The gate closes mid-drag: the pane springs back without a dismiss.
    host.setGate(false);
    await tester.pumpAndSettle();
    expect(_panelLeft(tester), closeTo(260, 0.01));
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(host.dismissCount, 0);
    expect(find.byKey(const Key('side')), findsOneWidget);
  });

  testWidgets('editable focus and the keyboard block or cancel a side drag', (
    tester,
  ) async {
    await _size(tester, 700);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    final host = _GuardHost(side: _GuardSide(focusNode: focusNode));
    addTearDown(host.dispose);
    await tester.pumpWidget(_app(host));
    await tester.pumpAndSettle();

    // An editable field in the side owns the gesture instead.
    await tester.tap(find.byKey(const Key('side-field')));
    await tester.pump();
    expect(focusNode.hasFocus, isTrue);
    final focusedDrag = await _dragPanel(tester);
    expect(_panelLeft(tester), closeTo(260, 0.01));
    await focusedDrag.up();
    await tester.pumpAndSettle();
    expect(host.dismissCount, 0);

    focusNode.unfocus();
    await tester.pump();
    final gesture = await _dragPanel(tester);
    expect(_panelLeft(tester), closeTo(500, 0.5));
    host.setKeyboardInset(300);
    await tester.pumpAndSettle();
    expect(_panelLeft(tester), closeTo(260, 0.01));
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(host.dismissCount, 0);
    expect(find.byKey(const Key('side')), findsOneWidget);
  });

  testWidgets('a same-layout resize cancels the side drag', (tester) async {
    await _size(tester, 700);
    final host = _GuardHost(side: const _GuardSide());
    addTearDown(host.dispose);
    await tester.pumpWidget(_app(host));
    await tester.pumpAndSettle();
    final gesture = await _dragPanel(tester);
    expect(_panelLeft(tester), closeTo(500, 0.5));

    await _size(tester, 760);
    await tester.pumpAndSettle();
    expect(_panelLeft(tester), closeTo(320, 0.01));
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(host.dismissCount, 0);
    expect(_panelLeft(tester), closeTo(320, 0.01));
  });

  testWidgets('replacing the side target cancels the drag against the new '
      'target', (tester) async {
    await _size(tester, 700);
    final host = _GuardHost(side: const _GuardSide(key: ValueKey('A')));
    addTearDown(host.dispose);
    await tester.pumpWidget(_app(host));
    await tester.pumpAndSettle();
    final gesture = await _dragPanel(tester);
    expect(_panelLeft(tester), closeTo(500, 0.5));

    host.setSide(const _GuardSide(key: ValueKey('B'), label: 'B'));
    await tester.pumpAndSettle();
    expect(find.text('B'), findsOneWidget);
    expect(find.text('A'), findsNothing);
    expect(_panelLeft(tester), closeTo(260, 0.01));
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(host.dismissCount, 0);
    expect(find.text('B'), findsOneWidget);
    expect(_panelLeft(tester), closeTo(260, 0.01));
  });

  testWidgets('direction and edge conflict: rightward rail drag dismisses '
      'only the side, not page Back', (tester) async {
    await _size(tester, 700);
    final host = _GuardHost(side: const _GuardSide())..autoClose = true;
    host.canGoBack = true;
    addTearDown(host.dispose);
    await tester.pumpWidget(_app(host));
    await tester.pumpAndSettle();

    // Leftward from the rail edge is rejected and takes no other owner.
    final left = await tester.startGesture(const Offset(10, 450));
    await left.moveBy(const Offset(-140, 0));
    await tester.pump();
    await left.up();
    await tester.pumpAndSettle();
    expect(_panelLeft(tester), closeTo(260, 0.01));
    expect(host.dismissCount, 0);
    expect(host.backCount, 0);
    expect(host.railCount, 0);

    // Rightward from the rail edge dismisses the side once, not Back/tabs.
    final right = await tester.startGesture(const Offset(10, 450));
    await right.moveBy(const Offset(240, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await right.up();
    await tester.pumpAndSettle();
    expect(host.dismissCount, 1);
    expect(host.backCount, 0);
    expect(host.railCount, 0);
    expect(find.byKey(const Key('side')), findsNothing);
  });

  testWidgets('an inactive TickerMode blocks and cancels a side drag', (
    tester,
  ) async {
    await _size(tester, 700);
    final host = _GuardHost(side: const _GuardSide());
    addTearDown(host.dispose);
    await tester.pumpWidget(_app(host));
    await tester.pumpAndSettle();

    host.active = false;
    host.notifyListeners();
    await tester.pump();
    final blocked = await _dragPanel(tester);
    expect(_panelLeft(tester), closeTo(260, 0.01));
    await blocked.up();
    await tester.pumpAndSettle();
    expect(host.dismissCount, 0);

    host.active = true;
    host.notifyListeners();
    await tester.pump();
    final gesture = await _dragPanel(tester);
    expect(_panelLeft(tester), closeTo(500, 0.5));
    host.active = false;
    host.notifyListeners();
    await tester.pumpAndSettle();
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(host.dismissCount, 0);
    // The stale drag cancels once the branch is active enough to tick.
    host.active = true;
    host.notifyListeners();
    await tester.pumpAndSettle();
    expect(_panelLeft(tester), closeTo(260, 0.01));
  });

  testWidgets('a drag on the list edge dismisses the side, not the page back '
      'edge', (tester) async {
    await _size(tester, 700);
    final host = _GuardHost(side: const _GuardSide())..autoClose = true;
    host.canGoBack = true;
    addTearDown(host.dispose);
    await tester.pumpWidget(_app(host));
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(const Offset(90, 450));
    await gesture.moveBy(const Offset(240, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(host.dismissCount, 1);
    expect(host.backCount, 0);
    expect(host.railCount, 0);
    expect(find.byKey(const Key('side')), findsNothing);
  });
}
