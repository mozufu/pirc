import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

const _destinations = [
  PircDestination(icon: Icons.chat_bubble_outline, label: 'Chat', badge: 3),
  PircDestination(icon: Icons.work_outline, label: 'Work'),
  PircDestination(icon: Icons.notifications_none, label: 'Activity'),
  PircDestination(icon: Icons.calendar_today_outlined, label: 'Calendar'),
];

class _Stats {
  int back = 0;
  int preview = 0;
}

class _ListBody extends StatelessWidget {
  const _ListBody({this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListView.builder(
    key: const Key('list'),
    itemCount: 100,
    itemBuilder: (_, i) => InkWell(
      key: Key('list-item-$i'),
      onTap: i == 0 ? onTap : null,
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            if (i == 0)
              const PircPaneAnchor(
                potId: 'p1',
                role: PircPaneAnchorRole.list,
                child: SizedBox(key: Key('list-avatar'), width: 32, height: 32),
              ),
            Text('item $i'),
          ],
        ),
      ),
    ),
  );
}

class _EdgeContent extends StatefulWidget {
  const _EdgeContent({super.key, required this.id});

  final String id;

  @override
  State<_EdgeContent> createState() => _EdgeContentState();
}

class _EdgeContentState extends State<_EdgeContent> {
  int edgeTaps = 0;

  @override
  Widget build(BuildContext context) => Material(
    key: ValueKey(widget.id),
    child: Column(
      children: [
        Stack(
          children: [
            TextField(key: Key('draft-${widget.id}')),
            Positioned(
              left: 0,
              top: 0,
              width: 44,
              height: 44,
              child: GestureDetector(
                key: Key('edge-tap-${widget.id}'),
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => edgeTaps++),
                child: Text('edge:${widget.id}:$edgeTaps'),
              ),
            ),
          ],
        ),
        Expanded(
          child: ListView.builder(
            key: Key('vscroll-${widget.id}'),
            itemCount: 100,
            itemBuilder: (_, i) =>
                SizedBox(height: 48, child: Text('${widget.id} row $i')),
          ),
        ),
      ],
    ),
  );
}

int _projectCreated = 0;

class _ProjectContent extends StatefulWidget {
  const _ProjectContent({super.key});

  @override
  State<_ProjectContent> createState() => _ProjectContentState();
}

class _ProjectContentState extends State<_ProjectContent> {
  late final int serial = ++_projectCreated;
  int taps = 0;

  @override
  Widget build(BuildContext context) => Material(
    key: const ValueKey('project'),
    child: Column(
      children: [
        Text('project#$serial'),
        TextButton(
          key: const Key('project-tap'),
          onPressed: () => setState(() => taps++),
          child: Text('project taps:$taps'),
        ),
        const Expanded(child: SizedBox()),
      ],
    ),
  );
}

class _EdgeHost extends StatefulWidget {
  const _EdgeHost({
    super.key,
    required this.stats,
    this.initialOpen = 'A',
    this.backTo = 'project',
    this.onListTap,
    this.controller,
    this.canGoBack = true,
    this.backPreview,
    this.contentBuilder,
    this.preference = PircMotionPreference.system,
    this.systemReduced = false,
    this.withSide = false,
  });

  final _Stats stats;
  final String? initialOpen;
  final String? backTo;
  final VoidCallback? onListTap;
  final PircPaneController? controller;
  final bool canGoBack;
  final WidgetBuilder? backPreview;
  final Widget Function(String open)? contentBuilder;
  final PircMotionPreference preference;
  final bool systemReduced;
  final bool withSide;

  @override
  State<_EdgeHost> createState() => _EdgeHostState();
}

class _EdgeHostState extends State<_EdgeHost> {
  late String? _open = widget.initialOpen;

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: PircTheme.of(Brightness.light),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(disableAnimations: widget.systemReduced),
        child: PircMotionScope(
          preference: widget.preference,
          child: AdaptiveScaffold(
            destinations: _destinations,
            selectedIndex: 0,
            onDestinationSelected: (_) {},
            list: _ListBody(onTap: widget.onListTap),
            content: _open == null
                ? null
                : (widget.contentBuilder?.call(_open!) ??
                      _EdgeContent(key: ValueKey(_open), id: _open!)),
            side: widget.withSide ? const Text('side', key: Key('side')) : null,
            placeholder: const Center(child: Text('Nothing open')),
            canGoBack: widget.canGoBack && _open != null,
            onBack: () {
              widget.stats.back++;
              setState(() => _open = widget.backTo);
            },
            backPreview: widget.backPreview == null
                ? null
                : (context) {
                    widget.stats.preview++;
                    return widget.backPreview!(context);
                  },
            paneController: widget.controller,
          ),
        ),
      ),
    ),
  );
}

Future<void> _size(WidgetTester tester, double width) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 800);
  await tester.pump();
}

Widget _host(
  GlobalKey<_EdgeHostState> hostKey,
  _Stats stats, {
  String? initialOpen = 'A',
  String? backTo = 'project',
  VoidCallback? onListTap,
  PircPaneController? controller,
  bool canGoBack = true,
  WidgetBuilder? backPreview,
  Widget Function(String open)? contentBuilder,
  PircMotionPreference preference = PircMotionPreference.system,
  bool systemReduced = false,
  bool withSide = false,
}) => _EdgeHost(
  key: hostKey,
  stats: stats,
  initialOpen: initialOpen,
  backTo: backTo,
  onListTap: onListTap,
  controller: controller,
  canGoBack: canGoBack,
  backPreview: backPreview,
  contentBuilder: contentBuilder,
  preference: preference,
  systemReduced: systemReduced,
  withSide: withSide,
);

double _dx(WidgetTester tester, Key key) =>
    tester.getTopLeft(find.byKey(key)).dx;

double _scrimAmount(WidgetTester tester) {
  final box = tester.widget<ColoredBox>(find.byKey(PircPaneKeys.scrim));
  final token = PircColorTokens(
    PircTheme.colors(Brightness.light),
  )['scrim.push'];
  return (box.color.a / token.a).clamp(0.0, 2.0);
}

void main() {
  tearDown(() {
    _projectCreated = 0;
    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.views;
    for (final v in view) {
      v.resetPhysicalSize();
      v.resetDevicePixelRatio();
    }
  });

  testWidgets('375 edge drag tracks finger by pane width and can cancel', (
    tester,
  ) async {
    await _size(tester, 375);
    final stats = _Stats();
    final controller = PircPaneController();
    final key = GlobalKey<_EdgeHostState>();
    await tester.pumpWidget(
      _host(key, stats, controller: controller, backTo: null),
    );
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(const Offset(5, 300));
    await gesture.moveBy(const Offset(112.5, 0));
    await tester.pump();
    expect(controller.phase, PircPanePhase.dragging);
    expect(controller.direction, PircPaneDirection.back);
    expect(controller.progress, closeTo(0.3, 0.002));
    expect(_dx(tester, const Key('draft-A')), closeTo(112.5, 0.5));
    expect(_dx(tester, const Key('list')), closeTo(-0.26 * 262.5, 0.5));
    expect(_scrimAmount(tester), closeTo(0.7, 0.01));
    // Pause so release has no rightward fling velocity.
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pump();
    expect(stats.back, 0);
    expect(controller.phase, PircPanePhase.cancelling);
    await tester.pump(const Duration(milliseconds: 80));
    expect(controller.progress, lessThan(0.3));
    expect(_dx(tester, const Key('draft-A')), lessThan(112.5));
    await tester.pumpAndSettle();
    expect(controller.phase, PircPanePhase.idle);
    expect(stats.back, 0);
    expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
    expect(find.byKey(const Key('draft-A')), findsOneWidget);
    expect(find.byKey(const Key('list')), findsNothing);
    controller.dispose();
  });

  testWidgets('375 edge drag past 40% commits once and returns to list', (
    tester,
  ) async {
    await _size(tester, 375);
    final stats = _Stats();
    final controller = PircPaneController();
    var listTaps = 0;
    final key = GlobalKey<_EdgeHostState>();
    await tester.pumpWidget(
      _host(
        key,
        stats,
        controller: controller,
        backTo: null,
        onListTap: () => listTaps++,
      ),
    );
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(const Offset(5, 300));
    await gesture.moveBy(const Offset(190, 0));
    await tester.pump();
    expect(controller.progress, closeTo(190 / 375, 0.002));
    expect(_dx(tester, const Key('draft-A')), closeTo(190, 0.5));
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pump();
    expect(stats.back, 1);
    expect(controller.phase, PircPanePhase.back);
    expect(controller.direction, PircPaneDirection.back);
    await tester.pumpAndSettle();
    expect(stats.back, 1);
    expect(controller.phase, PircPanePhase.idle);
    expect(find.byKey(const Key('draft-A')), findsNothing);
    expect(find.byKey(const Key('list')), findsOneWidget);
    await tester.tap(find.byKey(const Key('list-item-0')));
    await tester.pump();
    expect(listTaps, 1);
    controller.dispose();
  });

  testWidgets('700 edge starts after the rail, not at the screen edge', (
    tester,
  ) async {
    await _size(tester, 700);
    for (final (startX, accepted) in [
      (77.0 + 10, true),
      (77.0 + 20, true),
      (77.0 + 21, false),
      (40.0, false),
      (70.0, false),
    ]) {
      final stats = _Stats();
      final controller = PircPaneController();
      final key = GlobalKey<_EdgeHostState>();
      await tester.pumpWidget(
        _host(key, stats, controller: controller, backTo: null),
      );
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(Offset(startX, 300));
      await gesture.moveBy(const Offset(311.5, 0));
      await tester.pump();
      expect(
        controller.phase,
        accepted ? PircPanePhase.dragging : PircPanePhase.idle,
        reason: 'startX $startX',
      );
      if (accepted) {
        expect(controller.progress, closeTo(0.5, 0.002));
        expect(_dx(tester, const Key('draft-A')), closeTo(77 + 311.5, 0.5));
        expect(
          _dx(tester, const Key('list')),
          closeTo(77 - 0.26 * 0.5 * 623, 0.5),
        );
      } else {
        expect(_dx(tester, const Key('draft-A')), closeTo(77, 0.01));
      }
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(stats.back, accepted ? 1 : 0, reason: 'startX $startX');
      controller.dispose();
    }
  });

  testWidgets('short fast rightward fling commits below the 40% threshold', (
    tester,
  ) async {
    await _size(tester, 375);
    final stats = _Stats();
    final controller = PircPaneController();
    final key = GlobalKey<_EdgeHostState>();
    await tester.pumpWidget(
      _host(key, stats, controller: controller, backTo: null),
    );
    await tester.pumpAndSettle();
    await tester.flingFrom(const Offset(5, 300), const Offset(60, 0), 2000);
    await tester.pump();
    expect(stats.back, 1);
    await tester.pumpAndSettle();
    expect(stats.back, 1);
    expect(find.byKey(const Key('draft-A')), findsNothing);
    expect(find.byKey(const Key('list')), findsOneWidget);
    controller.dispose();
  });

  testWidgets('leftward drag from the edge and vertical drag are rejected', (
    tester,
  ) async {
    await _size(tester, 375);
    for (final offset in [const Offset(-80, 0), const Offset(0, 120)]) {
      final stats = _Stats();
      final controller = PircPaneController();
      final key = GlobalKey<_EdgeHostState>();
      await tester.pumpWidget(_host(key, stats, controller: controller));
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(const Offset(10, 300));
      await gesture.moveBy(offset);
      await tester.pump();
      expect(controller.phase, PircPanePhase.idle, reason: '$offset');
      expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(stats.back, 0, reason: '$offset');
      controller.dispose();
    }
  });

  testWidgets('drag outside the edge leaves content controls interactive', (
    tester,
  ) async {
    await _size(tester, 375);
    final stats = _Stats();
    final key = GlobalKey<_EdgeHostState>();
    await tester.pumpWidget(_host(key, stats));
    await tester.pumpAndSettle();
    // A tap inside the edge is still delivered to the child control.
    await tester.tapAt(const Offset(10, 20));
    await tester.pump();
    expect(find.text('edge:A:1'), findsOneWidget);
    expect(stats.back, 0);
    // A rightward drag starting at x=21 does not start the back gesture.
    final gesture = await tester.startGesture(const Offset(21, 300));
    await gesture.moveBy(const Offset(120, 0));
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(stats.back, 0);
    expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
  });

  testWidgets('vertical scroll at the edge wins over the back gesture', (
    tester,
  ) async {
    await _size(tester, 375);
    final stats = _Stats();
    final controller = PircPaneController();
    final key = GlobalKey<_EdgeHostState>();
    await tester.pumpWidget(
      _host(key, stats, controller: controller, backTo: null),
    );
    await tester.pumpAndSettle();
    final scrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byKey(const Key('vscroll-A')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.dragFrom(const Offset(5, 400), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(scrollable.position.pixels, greaterThan(0));
    expect(stats.back, 0);
    expect(controller.phase, PircPanePhase.idle);
    expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
    controller.dispose();
  });

  testWidgets('horizontal child scroll at the edge wins its arena', (
    tester,
  ) async {
    await _size(tester, 375);
    final stats = _Stats();
    final controller = PircPaneController();
    final key = GlobalKey<_EdgeHostState>();
    await tester.pumpWidget(
      _host(
        key,
        stats,
        controller: controller,
        contentBuilder: (open) => Material(
          key: ValueKey(open),
          child: ListView(
            key: const Key('hscroll'),
            scrollDirection: Axis.horizontal,
            children: [
              for (var i = 0; i < 10; i++)
                SizedBox(width: 200, child: Text('h$i')),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(const Offset(5, 300));
    await gesture.moveBy(const Offset(120, 0));
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(stats.back, 0);
    expect(controller.phase, PircPanePhase.idle);
    expect(_dx(tester, const Key('hscroll')), closeTo(0, 0.01));
    controller.dispose();
  });

  testWidgets('text selection drag at the edge wins over the back gesture', (
    tester,
  ) async {
    await _size(tester, 375);
    final stats = _Stats();
    final controller = PircPaneController();
    final key = GlobalKey<_EdgeHostState>();
    final textController = TextEditingController(
      text: 'selectable text that is long enough to drag over',
    );
    addTearDown(textController.dispose);
    await tester.pumpWidget(
      _host(
        key,
        stats,
        controller: controller,
        contentBuilder: (open) => Material(
          key: ValueKey(open),
          child: TextField(
            key: Key('edge-field-$open'),
            controller: textController,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(
      const Offset(5, 30),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(150, 0));
    await tester.pump();
    expect(controller.phase, PircPanePhase.idle);
    expect(_dx(tester, const Key('edge-field-A')), closeTo(0, 0.01));
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(stats.back, 0);
    expect(textController.selection.isCollapsed, isFalse);
    controller.dispose();
  });

  testWidgets('exactly 40% at low velocity cancels; over 40% commits', (
    tester,
  ) async {
    await _size(tester, 375);
    for (final (distance, expectedBack) in [(150.0, 0), (151.5, 1)]) {
      final stats = _Stats();
      final controller = PircPaneController();
      final key = GlobalKey<_EdgeHostState>();
      await tester.pumpWidget(
        _host(key, stats, controller: controller, backTo: null),
      );
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(const Offset(5, 300));
      await gesture.moveBy(Offset(distance, 0));
      await tester.pump();
      expect(controller.progress, closeTo(distance / 375, 0.002));
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.up();
      await tester.pump();
      if (expectedBack == 0) {
        expect(controller.phase, PircPanePhase.cancelling);
      }
      await tester.pumpAndSettle();
      expect(stats.back, expectedBack, reason: 'distance $distance');
      expect(
        find.byKey(const Key('draft-A')),
        expectedBack == 0 ? findsOneWidget : findsNothing,
      );
      controller.dispose();
    }
  });

  testWidgets('pointer cancel springs back without committing', (tester) async {
    await _size(tester, 375);
    final stats = _Stats();
    final controller = PircPaneController();
    final key = GlobalKey<_EdgeHostState>();
    await tester.pumpWidget(
      _host(key, stats, controller: controller, backTo: null),
    );
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(const Offset(5, 300));
    await gesture.moveBy(const Offset(220, 0));
    await tester.pump();
    expect(controller.phase, PircPanePhase.dragging);
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(stats.back, 0);
    expect(controller.phase, PircPanePhase.idle);
    expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
    controller.dispose();
  });

  testWidgets('a width change mid-drag cancels the stale back gesture', (
    tester,
  ) async {
    await _size(tester, 700);
    final stats = _Stats();
    final controller = PircPaneController();
    final key = GlobalKey<_EdgeHostState>();
    await tester.pumpWidget(
      _host(key, stats, controller: controller, backTo: null),
    );
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(const Offset(77 + 8, 400));
    await gesture.moveBy(const Offset(0.25 * 623, 0));
    await tester.pump();
    expect(controller.phase, PircPanePhase.dragging);
    await _size(tester, 375);
    await tester.pump();
    await gesture.moveBy(const Offset(-0.20 * 623, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(stats.back, 0);
    expect(find.byKey(const Key('draft-A')), findsOneWidget);
    expect(controller.phase, PircPanePhase.idle);
    expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
    controller.dispose();
  });

  testWidgets('trackpad pan from the middle never starts edge back', (
    tester,
  ) async {
    for (final width in [375.0, 700.0]) {
      await _size(tester, width);
      final stats = _Stats();
      final controller = PircPaneController();
      final key = GlobalKey<_EdgeHostState>();
      await tester.pumpWidget(
        _host(key, stats, controller: controller, backTo: null),
      );
      await tester.pumpAndSettle();
      final initialDx = _dx(tester, const Key('draft-A'));
      final start = Offset(width * 0.5, 300);
      final trackpad = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      await trackpad.panZoomStart(start);
      await trackpad.panZoomUpdate(start, pan: const Offset(160, 0));
      await tester.pump();
      expect(controller.phase, PircPanePhase.idle, reason: '$width pan');
      expect(_dx(tester, const Key('draft-A')), closeTo(initialDx, 0.01));
      await trackpad.panZoomEnd();
      await tester.pumpAndSettle();
      expect(stats.back, 0, reason: '$width release');
      expect(find.byKey(const Key('draft-A')), findsOneWidget);
      controller.dispose();
    }
  });

  testWidgets('trackpad horizontal scrolling still works inside the pane', (
    tester,
  ) async {
    await _size(tester, 375);
    final stats = _Stats();
    final controller = PircPaneController();
    final key = GlobalKey<_EdgeHostState>();
    await tester.pumpWidget(
      _host(
        key,
        stats,
        controller: controller,
        contentBuilder: (open) => Material(
          key: ValueKey(open),
          child: ListView(
            key: const Key('hscroll'),
            scrollDirection: Axis.horizontal,
            children: [
              for (var i = 0; i < 10; i++)
                SizedBox(width: 200, child: Text('row $i')),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final scrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.byKey(const Key('hscroll')),
        matching: find.byType(Scrollable),
      ),
    );
    const start = Offset(190, 300);
    final trackpad = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    await trackpad.panZoomStart(start);
    await trackpad.panZoomUpdate(start, pan: const Offset(-120, 0));
    await tester.pump();
    await trackpad.panZoomEnd();
    await tester.pumpAndSettle();
    expect(scrollable.position.pixels, isNot(0));
    expect(stats.back, 0);
    expect(controller.phase, PircPanePhase.idle);
    controller.dispose();
  });

  testWidgets('controller begin/update/cancel/commit with predictive events', (
    tester,
  ) async {
    await _size(tester, 375);
    final stats = _Stats();
    final controller = PircPaneController();
    final key = GlobalKey<_EdgeHostState>();
    await tester.pumpWidget(
      _host(
        key,
        stats,
        controller: controller,
        contentBuilder: (open) => open == 'project'
            ? const _ProjectContent(key: ValueKey('project'))
            : _EdgeContent(key: ValueKey(open), id: open),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.beginBack(), isTrue);
    expect(controller.beginBack(), isFalse, reason: 'already dragging');
    expect(controller.phase, PircPanePhase.dragging);
    expect(controller.progress, 0);
    controller.updateBack(0.25);
    await tester.pump();
    expect(controller.progress, 0.25);
    expect(_dx(tester, const Key('draft-A')), closeTo(0.25 * 375, 0.2));
    // Cancel restores content without invoking back.
    controller.cancelBack();
    expect(controller.phase, PircPanePhase.cancelling);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(controller.phase, PircPanePhase.cancelling);
    expect(controller.progress, lessThan(0.25));
    await tester.pumpAndSettle();
    expect(controller.phase, PircPanePhase.idle);
    expect(controller.direction, PircPaneDirection.forward);
    expect(controller.progress, 1);
    expect(stats.back, 0);
    expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));

    // Commit from tiny progress without threshold, once only.
    expect(controller.beginBack(), isTrue);
    controller.updateBack(0.08);
    await tester.pump();
    controller.commitBack();
    controller.commitBack();
    controller.cancelBack();
    expect(stats.back, 1);
    expect(controller.phase, PircPanePhase.back);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(stats.back, 1);
    await tester.pumpAndSettle();
    expect(stats.back, 1);
    expect(controller.phase, PircPanePhase.idle);
    expect(controller.direction, PircPaneDirection.back);
    expect(controller.progress, 1);
    expect(find.byType(_ProjectContent), findsOneWidget);
    expect(find.byKey(const Key('draft-A')), findsNothing);
    controller.dispose();
  });

  testWidgets(
    'controller is inert without back permission, callback or content',
    (tester) async {
      await _size(tester, 375);
      for (final (canGoBack, open) in [(false, 'A'), (true, null)]) {
        final stats = _Stats();
        final controller = PircPaneController();
        final key = GlobalKey<_EdgeHostState>();
        await tester.pumpWidget(
          _host(
            key,
            stats,
            controller: controller,
            canGoBack: canGoBack,
            initialOpen: open,
          ),
        );
        await tester.pumpAndSettle();
        expect(controller.beginBack(), isFalse);
        controller.updateBack(0.5);
        controller.commitBack();
        expect(stats.back, 0);
        expect(controller.phase, PircPanePhase.idle);
        controller.dispose();
      }
    },
  );

  testWidgets('cancelled edge drag restores content focus', (tester) async {
    await _size(tester, 375);
    final stats = _Stats();
    final controller = PircPaneController();
    final key = GlobalKey<_EdgeHostState>();
    await tester.pumpWidget(_host(key, stats, controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('draft-A')));
    await tester.pump();
    final focused = FocusManager.instance.primaryFocus;
    expect(focused, isNotNull);
    final gesture = await tester.startGesture(const Offset(5, 400));
    await gesture.moveBy(const Offset(110, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(stats.back, 0);
    expect(FocusManager.instance.primaryFocus, same(focused));
    controller.dispose();
  });

  testWidgets('backPreview is lazy, inert and adopted on commit', (
    tester,
  ) async {
    await _size(tester, 375);
    final stats = _Stats();
    final controller = PircPaneController();
    final key = GlobalKey<_EdgeHostState>();
    await tester.pumpWidget(
      _host(
        key,
        stats,
        controller: controller,
        backTo: 'project',
        backPreview: (_) => const _ProjectContent(key: ValueKey('project')),
        contentBuilder: (open) => open == 'project'
            ? const _ProjectContent(key: ValueKey('project'))
            : _EdgeContent(key: ValueKey(open), id: open),
      ),
    );
    await tester.pumpAndSettle();
    expect(stats.preview, 0, reason: 'preview is never built while settled');
    expect(_projectCreated, 0);

    final gesture = await tester.startGesture(const Offset(5, 300));
    await gesture.moveBy(const Offset(190, 0));
    await tester.pump();
    expect(stats.preview, 1);
    expect(stats.back, 0);
    expect(_projectCreated, 1);
    expect(find.byType(_ProjectContent), findsOneWidget);
    expect(find.byKey(const Key('project-tap')), findsOneWidget);
    // Preview is inert while revealed: tapping its button does nothing.
    await tester.tapAt(tester.getCenter(find.byKey(const Key('project-tap'))));
    await tester.pump();
    expect(find.text('project taps:1'), findsNothing);
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pump();
    expect(stats.back, 1);
    await tester.pumpAndSettle();
    expect(stats.back, 1);
    expect(stats.preview, 1, reason: 'preview built once per gesture');
    expect(
      _projectCreated,
      1,
      reason: 'preview element adopted, not remounted',
    );
    expect(find.byType(_ProjectContent), findsOneWidget);
    expect(_dx(tester, const Key('project-tap')), greaterThan(0));
    expect(find.byKey(const Key('draft-A')), findsNothing);
    // Once committed, the adopted destination is interactive.
    await tester.tap(find.byKey(const Key('project-tap')));
    await tester.pump();
    expect(find.text('project taps:1'), findsOneWidget);
    controller.dispose();
  });

  testWidgets(
    'backPreview is discarded on cancel and when destination differs',
    (tester) async {
      await _size(tester, 375);
      final stats = _Stats();
      final controller = PircPaneController();
      final key = GlobalKey<_EdgeHostState>();
      await tester.pumpWidget(
        _host(
          key,
          stats,
          controller: controller,
          backTo: 'project',
          backPreview: (_) => const _ProjectContent(key: ValueKey('project')),
          contentBuilder: (open) => open == 'project'
              ? const _ProjectContent(key: ValueKey('project'))
              : _EdgeContent(key: ValueKey(open), id: open),
        ),
      );
      await tester.pumpAndSettle();
      // A short drag cancels and drops the preview element.
      final gesture = await tester.startGesture(const Offset(5, 300));
      await gesture.moveBy(const Offset(80, 0));
      await tester.pump();
      expect(stats.preview, 1);
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(stats.back, 0);
      expect(find.byType(_ProjectContent), findsNothing);
      expect(find.byKey(const Key('draft-A')), findsOneWidget);

      // A second gesture builds a fresh preview; committing to a different
      // destination discards it and shows the real destination.
      final key2 = GlobalKey<_EdgeHostState>();
      stats.preview = 0;
      _projectCreated = 0;
      await tester.pumpWidget(
        _host(
          key2,
          stats,
          controller: controller,
          backTo: null,
          backPreview: (_) => const _ProjectContent(key: ValueKey('project')),
        ),
      );
      await tester.pumpAndSettle();
      final gesture2 = await tester.startGesture(const Offset(5, 300));
      await gesture2.moveBy(const Offset(190, 0));
      await tester.pump();
      expect(stats.preview, 1);
      await tester.pump(const Duration(milliseconds: 300));
      await gesture2.up();
      await tester.pump();
      expect(stats.back, 1);
      await tester.pumpAndSettle();
      expect(find.byType(_ProjectContent), findsNothing);
      expect(find.byKey(const Key('list')), findsOneWidget);
      controller.dispose();
    },
  );

  testWidgets('off: finger drag moves, release reaches the end state at once', (
    tester,
  ) async {
    await _size(tester, 375);
    final stats = _Stats();
    final controller = PircPaneController();
    final key = GlobalKey<_EdgeHostState>();
    await tester.pumpWidget(
      _host(
        key,
        stats,
        controller: controller,
        backTo: null,
        preference: PircMotionPreference.off,
      ),
    );
    await tester.pumpAndSettle();
    final cancel = await tester.startGesture(const Offset(5, 300));
    await cancel.moveBy(const Offset(112.5, 0));
    await tester.pump();
    expect(_dx(tester, const Key('draft-A')), closeTo(112.5, 0.5));
    await tester.pump(const Duration(milliseconds: 300));
    await cancel.up();
    await tester.pump();
    expect(stats.back, 0);
    expect(controller.phase, PircPanePhase.idle);
    expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
    await tester.pumpAndSettle();

    final commit = await tester.startGesture(const Offset(5, 300));
    await commit.moveBy(const Offset(200, 0));
    await tester.pump();
    expect(_dx(tester, const Key('draft-A')), closeTo(200, 0.5));
    await tester.pump(const Duration(milliseconds: 300));
    await commit.up();
    await tester.pump();
    expect(stats.back, 1);
    expect(find.byKey(const Key('draft-A')), findsNothing);
    expect(find.byKey(const Key('list')), findsOneWidget);
    expect(_dx(tester, const Key('list')), closeTo(0, 0.01));
    await tester.pumpAndSettle();
    expect(controller.phase, PircPanePhase.idle);
    controller.dispose();
  });

  testWidgets('reduced: finger drag moves, release fades without sliding', (
    tester,
  ) async {
    await _size(tester, 375);
    final stats = _Stats();
    final controller = PircPaneController();
    final key = GlobalKey<_EdgeHostState>();
    await tester.pumpWidget(
      _host(
        key,
        stats,
        controller: controller,
        backTo: null,
        preference: PircMotionPreference.reduced,
      ),
    );
    await tester.pumpAndSettle();
    final cancel = await tester.startGesture(const Offset(5, 300));
    await cancel.moveBy(const Offset(112.5, 0));
    await tester.pump();
    expect(_dx(tester, const Key('draft-A')), closeTo(112.5, 0.5));
    await tester.pump(const Duration(milliseconds: 300));
    await cancel.up();
    await tester.pump();
    expect(controller.phase, PircPanePhase.cancelling);
    await tester.pump(const Duration(milliseconds: 75));
    expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
    await tester.pumpAndSettle();
    expect(stats.back, 0);
    expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));

    final commit = await tester.startGesture(const Offset(5, 300));
    await commit.moveBy(const Offset(200, 0));
    await tester.pump();
    expect(_dx(tester, const Key('draft-A')), closeTo(200, 0.5));
    await tester.pump(const Duration(milliseconds: 300));
    await commit.up();
    await tester.pump();
    expect(stats.back, 1);
    if (find.byKey(const Key('draft-A')).evaluate().isNotEmpty) {
      expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
    }
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('draft-A')), findsNothing);
    expect(find.byKey(const Key('list')), findsOneWidget);
    controller.dispose();
  });

  testWidgets('reduced and off motion still allow edge commit and cancel', (
    tester,
  ) async {
    for (final preference in [
      PircMotionPreference.reduced,
      PircMotionPreference.off,
    ]) {
      await _size(tester, 375);
      final stats = _Stats();
      final controller = PircPaneController();
      final key = GlobalKey<_EdgeHostState>();
      await tester.pumpWidget(
        _host(
          key,
          stats,
          controller: controller,
          backTo: null,
          preference: preference,
        ),
      );
      await tester.pumpAndSettle();
      final cancel = await tester.startGesture(const Offset(5, 300));
      await cancel.moveBy(const Offset(110, 0));
      await tester.pump();
      expect(
        _dx(tester, const Key('draft-A')),
        closeTo(110, 0.5),
        reason: '$preference finger drag follows the finger',
      );
      await tester.pump(const Duration(milliseconds: 300));
      await cancel.up();
      await tester.pumpAndSettle();
      expect(stats.back, 0, reason: '$preference cancel');
      expect(find.byKey(const Key('draft-A')), findsOneWidget);

      final commit = await tester.startGesture(const Offset(5, 300));
      await commit.moveBy(const Offset(200, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await commit.up();
      await tester.pumpAndSettle();
      expect(stats.back, 1, reason: '$preference commit');
      expect(find.byKey(const Key('draft-A')), findsNothing);
      expect(find.byKey(const Key('list')), findsOneWidget);
      controller.dispose();
    }
  });

  testWidgets('back edge drag is disabled while the side pane covers it', (
    tester,
  ) async {
    await _size(tester, 375);
    final stats = _Stats();
    final controller = PircPaneController();
    final key = GlobalKey<_EdgeHostState>();
    await tester.pumpWidget(
      _host(key, stats, controller: controller, withSide: true),
    );
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(const Offset(5, 300));
    await gesture.moveBy(const Offset(180, 0));
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(stats.back, 0);
    expect(controller.phase, PircPanePhase.idle);
    expect(find.byKey(const Key('side')), findsOneWidget);
    controller.dispose();
  });
}
