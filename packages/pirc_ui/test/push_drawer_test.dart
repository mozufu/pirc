import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

class _Counts {
  int opens = 0;
  int closes = 0;
}

class _Harness extends StatelessWidget {
  const _Harness({
    super.key,
    required this.open,
    required this.counts,
    required this.preference,
    this.child,
    this.rejectOpen = false,
    this.allowOpen,
    this.allowDrag,
    this.keyboardInset,
  });

  final ValueNotifier<bool> open;
  final _Counts counts;
  final ValueNotifier<PircMotionPreference> preference;
  final Widget? child;
  final bool rejectOpen;
  final ValueNotifier<bool>? allowOpen;
  final ValueNotifier<bool>? allowDrag;
  final ValueNotifier<double>? keyboardInset;

  Widget _drawer(bool isOpen) => PushDrawer(
    open: isOpen,
    canOpen: allowOpen == null ? null : () => allowOpen!.value,
    canDrag: allowDrag == null ? null : () => allowDrag!.value,
    onOpen: () {
      counts.opens++;
      if (!rejectOpen) open.value = true;
    },
    onClose: () {
      counts.closes++;
      open.value = false;
    },
    closeLabel: 'Close drawer',
    drawer: const SizedBox(
      key: Key('drawer'),
      width: double.infinity,
      child: Text('drawer content'),
    ),
    child:
        child ??
        const SizedBox(
          key: Key('page'),
          width: double.infinity,
          height: double.infinity,
          child: Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                width: 44,
                height: 44,
                child: Text('edge'),
              ),
            ],
          ),
        ),
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: preference,
    builder: (context, pref, _) => PircMotionScope(
      preference: pref,
      child: MaterialApp(
        theme: PircTheme.of(Brightness.light),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: Listenable.merge([
              open,
              ?allowOpen,
              ?allowDrag,
              ?keyboardInset,
            ]),
            builder: (context, _) {
              Widget content = _drawer(open.value);
              final inset = keyboardInset;
              if (inset != null) {
                content = MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(viewInsets: EdgeInsets.only(bottom: inset.value)),
                  child: content,
                );
              }
              return content;
            },
          ),
        ),
      ),
    ),
  );
}

Future<void> _size(
  WidgetTester tester,
  double width, {
  double height = 800,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  await tester.pump();
}

double _dx(WidgetTester tester, Key key) =>
    tester.getTopLeft(find.byKey(key)).dx;

Finder _scrimBox() => find.descendant(
  of: find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.label == 'Close drawer',
  ),
  matching: find.byType(ColoredBox),
);

double _scrimRatio(WidgetTester tester) {
  final box = tester.widget<ColoredBox>(_scrimBox());
  final token = PircColorTokens(PircTheme.colors(Brightness.light))['scrim'];
  return box.color.a / token.a;
}

Rect _scrimRect(WidgetTester tester) => tester.getRect(_scrimBox());
double _scrimLeft(WidgetTester tester) => _scrimRect(tester).left;

double _drawerOpacity(WidgetTester tester) {
  final opacity = tester.widget<Opacity>(
    find.ancestor(
      of: find.byKey(const Key('drawer')),
      matching: find.byType(Opacity),
    ),
  );
  return opacity.opacity;
}

class _PersistentPage extends StatefulWidget {
  const _PersistentPage({super.key});

  @override
  State<_PersistentPage> createState() => _PersistentPageState();
}

class _PersistentPageState extends State<_PersistentPage> {
  final controller = TextEditingController(text: 'Initial');
  final scroll = ScrollController();

  @override
  void dispose() {
    controller.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    key: const Key('page'),
    child: Column(
      children: [
        TextField(key: const Key('draft-field'), controller: controller),
        Expanded(
          child: ListView.builder(
            key: const Key('scroll-list'),
            controller: scroll,
            itemCount: 60,
            itemBuilder: (_, i) => SizedBox(height: 48, child: Text('row $i')),
          ),
        ),
      ],
    ),
  );
}

bool _hasTransform(WidgetTester tester, Key key) => find
    .ancestor(of: find.byKey(key), matching: find.byType(Transform))
    .evaluate()
    .isNotEmpty;

void main() {
  tearDown(() {
    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.views;
    for (final v in view) {
      v.resetPhysicalSize();
      v.resetDevicePixelRatio();
      v.resetViewInsets();
    }
  });

  test('drawer widths come from the shared size tokens', () {
    expect(PushDrawer.widthFor(PircLayout.compact), PircSize.drawerWidthPhone);
    expect(
      PushDrawer.widthFor(PircLayout.portrait),
      PircSize.drawerWidthTablet,
    );
    expect(
      PushDrawer.widthFor(PircLayout.landscape),
      PircSize.drawerWidthTablet,
    );
    expect(
      PushDrawer.widthFor(PircLayout.desktop),
      PircSize.drawerWidthDesktop,
    );
  });

  for (final (width, expected) in [
    (375.0, 310.0),
    (700.0, 396.0),
    (1000.0, 396.0),
    (1300.0, 412.0),
  ]) {
    testWidgets(
      '$width: stationary page, overlay drawer width and narrow cap',
      (tester) async {
        await _size(tester, width, height: 900);
        final open = ValueNotifier(false);
        final preference = ValueNotifier(PircMotionPreference.full);
        await tester.pumpWidget(
          _Harness(open: open, counts: _Counts(), preference: preference),
        );
        open.value = true;
        await tester.pumpAndSettle();
        expect(tester.getSize(find.byKey(const Key('page'))).width, width);
        expect(tester.getSize(find.byKey(const Key('page'))).height, 900);
        expect(_dx(tester, const Key('page')), 0);
        expect(tester.getSize(find.byKey(const Key('drawer'))).width, expected);
        expect(_dx(tester, const Key('drawer')), 0);
        final scrim = _scrimRect(tester);
        expect(scrim.left, expected);
        expect(scrim.right, width);
        expect(scrim.top, 0);
        expect(scrim.bottom, 900);
      },
    );
  }

  testWidgets('narrow window caps the drawer leaving 56 px of page', (
    tester,
  ) async {
    await _size(tester, 320, height: 700);
    final open = ValueNotifier(false);
    final preference = ValueNotifier(PircMotionPreference.full);
    await tester.pumpWidget(
      _Harness(open: open, counts: _Counts(), preference: preference),
    );
    open.value = true;
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(const Key('drawer'))).width, 264);
    expect(tester.getSize(find.byKey(const Key('page'))).width, 320);
    expect(_dx(tester, const Key('page')), 0);
    expect(_dx(tester, const Key('drawer')), 0);
    final scrim = _scrimRect(tester);
    expect(scrim.left, 264);
    expect(scrim.right, 320);
    expect(scrim.width, 56);
  });

  testWidgets('open uses enter, close uses exit at the half frame', (
    tester,
  ) async {
    await _size(tester, 375);
    final open = ValueNotifier(false);
    final preference = ValueNotifier(PircMotionPreference.full);
    await tester.pumpWidget(
      _Harness(open: open, counts: _Counts(), preference: preference),
    );
    open.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    final enter = PircMotion.enterCurve.transform(0.5);
    expect(_dx(tester, const Key('page')), 0);
    expect(_dx(tester, const Key('drawer')), closeTo(310 * (enter - 1), 0.3));
    expect(_scrimRatio(tester), closeTo(enter, 0.01));
    expect(_scrimRect(tester).left, closeTo(310 * enter, 0.5));
    expect(_scrimRect(tester).right, 375);
    expect(tester.getSize(find.byKey(const Key('page'))).width, 375);
    expect(_hasTransform(tester, const Key('page')), isFalse);
    expect(_hasTransform(tester, const Key('drawer')), isTrue);
    await tester.pumpAndSettle();
    expect(_dx(tester, const Key('page')), 0);
    expect(_dx(tester, const Key('drawer')), 0);
    expect(_scrimRect(tester).left, 310);
    expect(_scrimRatio(tester), 1);

    open.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final exit = PircMotion.exitCurve.transform(0.5);
    expect(_dx(tester, const Key('page')), 0);
    expect(_dx(tester, const Key('drawer')), closeTo(-310 * exit, 0.3));
    expect(_scrimRatio(tester), closeTo(1 - exit, 0.01));
    expect(_scrimRect(tester).left, closeTo(310 * (1 - exit), 0.5));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('drawer')), findsNothing);
    expect(_scrimBox(), findsNothing);
    expect(_dx(tester, const Key('page')), 0);
  });

  testWidgets(
    'drag tracks the finger and scrim in sync, reverses and cancels',
    (tester) async {
      await _size(tester, 375);
      final open = ValueNotifier(false);
      final counts = _Counts();
      final preference = ValueNotifier(PircMotionPreference.full);
      await tester.pumpWidget(
        _Harness(open: open, counts: counts, preference: preference),
      );
      final gesture = await tester.startGesture(const Offset(8, 300));
      await gesture.moveBy(const Offset(155, 0));
      await tester.pump();
      expect(_dx(tester, const Key('page')), 0);
      expect(_dx(tester, const Key('drawer')), closeTo(155 - 310, 0.5));
      expect(_scrimRatio(tester), closeTo(0.5, 0.01));
      expect(_scrimRect(tester).left, closeTo(155, 0.5));
      expect(_scrimRect(tester).right, 375);
      expect(counts.opens, 0);

      // Reverse without lifting the finger; the position follows it back.
      await gesture.moveBy(const Offset(-93, 0));
      await tester.pump();
      expect(_dx(tester, const Key('page')), 0);
      expect(_dx(tester, const Key('drawer')), closeTo(62 - 310, 0.5));
      expect(_scrimRatio(tester), closeTo(0.2, 0.01));
      expect(_scrimRect(tester).left, closeTo(62, 0.5));
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.up();
      await tester.pump();
      expect(counts.opens, 0);
      await tester.pumpAndSettle();
      expect(open.value, isFalse);
      expect(find.byKey(const Key('drawer')), findsNothing);
      expect(_scrimBox(), findsNothing);
      expect(_dx(tester, const Key('page')), 0);
    },
  );

  testWidgets('strict 40 percent and 700 px/s thresholds in both directions', (
    tester,
  ) async {
    await _size(tester, 375);
    for (final (distance, opens) in [(123.5, 0), (125.0, 1)]) {
      final open = ValueNotifier(false);
      final counts = _Counts();
      final preference = ValueNotifier(PircMotionPreference.full);
      await tester.pumpWidget(
        _Harness(
          key: ValueKey('open-$distance'),
          open: open,
          counts: counts,
          preference: preference,
        ),
      );
      final gesture = await tester.startGesture(const Offset(8, 300));
      await gesture.moveBy(Offset(distance, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.up();
      await tester.pump();
      expect(counts.opens, opens, reason: 'open distance $distance');
      await tester.pumpAndSettle();
      expect(open.value, opens == 1, reason: 'open distance $distance');
    }

    for (final (distance, closes) in [(123.5, 0), (125.0, 1)]) {
      final open = ValueNotifier(true);
      final counts = _Counts();
      final preference = ValueNotifier(PircMotionPreference.full);
      await tester.pumpWidget(
        _Harness(
          key: ValueKey('close-$distance'),
          open: open,
          counts: counts,
          preference: preference,
        ),
      );
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(const Offset(200, 300));
      await gesture.moveBy(Offset(-distance, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.up();
      await tester.pump();
      expect(counts.closes, closes, reason: 'close distance $distance');
      await tester.pumpAndSettle();
      expect(open.value, closes == 0, reason: 'close distance $distance');
    }
  });

  testWidgets('short fast rightward fling opens below the distance threshold', (
    tester,
  ) async {
    await _size(tester, 375);
    final open = ValueNotifier(false);
    final counts = _Counts();
    final preference = ValueNotifier(PircMotionPreference.full);
    await tester.pumpWidget(
      _Harness(open: open, counts: counts, preference: preference),
    );
    await tester.flingFrom(const Offset(8, 300), const Offset(60, 0), 2000);
    await tester.pump();
    expect(counts.opens, 1);
    await tester.pumpAndSettle();
    expect(open.value, isTrue);
    expect(_dx(tester, const Key('page')), 0);
    expect(_dx(tester, const Key('drawer')), 0);
    expect(_scrimRect(tester).left, 310);
    expect(_scrimRatio(tester), 1);
  });

  testWidgets('short fast leftward fling closes below the distance threshold', (
    tester,
  ) async {
    await _size(tester, 375);
    final open = ValueNotifier(true);
    final counts = _Counts();
    final preference = ValueNotifier(PircMotionPreference.full);
    await tester.pumpWidget(
      _Harness(open: open, counts: counts, preference: preference),
    );
    await tester.pumpAndSettle();
    await tester.flingFrom(const Offset(200, 300), const Offset(-60, 0), 2000);
    await tester.pump();
    expect(counts.closes, 1);
    await tester.pumpAndSettle();
    expect(open.value, isFalse);
    expect(find.byKey(const Key('drawer')), findsNothing);
  });

  testWidgets('wrong direction, outside edge, rail edge and vertical drag', (
    tester,
  ) async {
    await _size(tester, 700);
    final open = ValueNotifier(false);
    final counts = _Counts();
    final preference = ValueNotifier(PircMotionPreference.full);
    await tester.pumpWidget(
      _Harness(open: open, counts: counts, preference: preference),
    );
    // Over the rail, before the list edge at 77.
    for (final start in const [
      Offset(40, 300),
      Offset(70, 300),
      Offset(77 + 21, 300),
    ]) {
      final gesture = await tester.startGesture(start);
      await gesture.moveBy(const Offset(220, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(counts.opens, 0, reason: '$start');
      expect(open.value, isFalse);
    }
    // Vertical drag at the edge is not an opening drag.
    await tester.dragFrom(const Offset(80, 300), const Offset(0, 180));
    await tester.pumpAndSettle();
    expect(counts.opens, 0);
    // Leftward drag at the edge is rejected.
    final left = await tester.startGesture(const Offset(82, 300));
    await left.moveBy(const Offset(-120, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await left.up();
    await tester.pumpAndSettle();
    expect(counts.opens, 0);

    // The list starts after the rail: 77 + 8 opens.
    final right = await tester.startGesture(const Offset(77 + 8, 300));
    await right.moveBy(const Offset(200, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await right.up();
    await tester.pumpAndSettle();
    expect(counts.opens, 1);
    expect(open.value, isTrue);

    // Rightward drag while open does not close.
    final wrong = await tester.startGesture(const Offset(250, 300));
    await wrong.moveBy(const Offset(120, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await wrong.up();
    await tester.pumpAndSettle();
    expect(counts.closes, 0);
    expect(open.value, isTrue);

    // Leftward drag on the page closes.
    final close = await tester.startGesture(const Offset(650, 300));
    await close.moveBy(const Offset(-220, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await close.up();
    await tester.pumpAndSettle();
    expect(counts.closes, 1);
    expect(open.value, isFalse);
  });

  testWidgets('a leftward drag on the sidebar closes the drawer', (
    tester,
  ) async {
    await _size(tester, 375);
    final open = ValueNotifier(true);
    final counts = _Counts();
    final preference = ValueNotifier(PircMotionPreference.full);
    await tester.pumpWidget(
      _Harness(open: open, counts: counts, preference: preference),
    );
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(const Offset(120, 300));
    await gesture.moveBy(const Offset(-160, 0));
    await tester.pump();
    expect(_dx(tester, const Key('page')), 0);
    expect(_dx(tester, const Key('drawer')), closeTo(-160, 0.5));
    expect(_scrimRect(tester).left, closeTo(150, 0.5));
    expect(_scrimRatio(tester), closeTo(150 / 310, 0.01));
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pump();
    expect(counts.closes, 1);
    await tester.pumpAndSettle();
    expect(open.value, isFalse);
  });

  testWidgets('tap outside, Escape and Back close once', (tester) async {
    await _size(tester, 375);
    for (final mode in ['tap', 'escape', 'back']) {
      final open = ValueNotifier(true);
      final counts = _Counts();
      final preference = ValueNotifier(PircMotionPreference.full);
      await tester.pumpWidget(
        _Harness(
          key: ValueKey(mode),
          open: open,
          counts: counts,
          preference: preference,
        ),
      );
      await tester.pumpAndSettle();
      if (mode == 'tap') {
        await tester.tapAt(const Offset(350, 300));
      } else if (mode == 'escape') {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      } else {
        await tester.binding.handlePopRoute();
      }
      await tester.pumpAndSettle();
      expect(counts.closes, 1, reason: mode);
      expect(open.value, isFalse, reason: mode);
      expect(find.byKey(const Key('drawer')), findsNothing, reason: mode);
    }
  });

  testWidgets('reduced motion fades without sliding, platform flag wins', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    expect(SemanticsBinding.instance.disableAnimations, isTrue);
    await _size(tester, 375);
    final open = ValueNotifier(false);
    final preference = ValueNotifier(PircMotionPreference.full);
    await tester.pumpWidget(
      _Harness(open: open, counts: _Counts(), preference: preference),
    );
    expect(
      MediaQuery.of(tester.element(find.byType(PushDrawer))).disableAnimations,
      isTrue,
    );
    open.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    expect(_drawerOpacity(tester), closeTo(0.5, 0.03));
    expect(_scrimRatio(tester), closeTo(0.5, 0.03));
    expect(_dx(tester, const Key('page')), 0);
    expect(_dx(tester, const Key('drawer')), 0);
    expect(_scrimRect(tester).left, 310);
    expect(_scrimRect(tester).right, 375);
    await tester.pump(const Duration(milliseconds: 75));
    expect(_drawerOpacity(tester), closeTo(1, 0.01));
    expect(_dx(tester, const Key('page')), 0);
    await tester.pumpAndSettle();

    open.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    expect(_drawerOpacity(tester), closeTo(0.5, 0.03));
    expect(_scrimRatio(tester), closeTo(0.5, 0.03));
    expect(_dx(tester, const Key('page')), 0);
    expect(_dx(tester, const Key('drawer')), 0);
    expect(_scrimRect(tester).left, 310);
    await tester.pump(const Duration(milliseconds: 75));
    expect(find.byKey(const Key('drawer')), findsNothing);
    expect(_scrimBox(), findsNothing);
    expect(_dx(tester, const Key('page')), 0);
  });

  testWidgets('reduced preference fades in 150 ms and off jumps at once', (
    tester,
  ) async {
    await _size(tester, 375);
    final open = ValueNotifier(false);
    final preference = ValueNotifier(PircMotionPreference.reduced);
    await tester.pumpWidget(
      _Harness(open: open, counts: _Counts(), preference: preference),
    );
    open.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    expect(_drawerOpacity(tester), closeTo(0.5, 0.03));
    expect(_scrimRatio(tester), closeTo(0.5, 0.03));
    expect(_dx(tester, const Key('page')), 0);
    expect(_dx(tester, const Key('drawer')), 0);
    expect(_scrimRect(tester).left, 310);
    await tester.pumpAndSettle();
    expect(_drawerOpacity(tester), 1);
    expect(_dx(tester, const Key('page')), 0);

    open.value = false;
    await tester.pumpAndSettle();
    preference.value = PircMotionPreference.off;
    await tester.pump();
    open.value = true;
    await tester.pump();
    expect(find.byKey(const Key('drawer')), findsOneWidget);
    expect(_drawerOpacity(tester), 1);
    expect(_scrimRatio(tester), 1);
    expect(_dx(tester, const Key('page')), 0);
    expect(_dx(tester, const Key('drawer')), 0);
    expect(_scrimRect(tester).left, 310);
    open.value = false;
    await tester.pump();
    expect(find.byKey(const Key('drawer')), findsNothing);
    expect(_scrimBox(), findsNothing);
    expect(_dx(tester, const Key('page')), 0);
  });

  testWidgets('live motion change midway finishes toward the latest state', (
    tester,
  ) async {
    await _size(tester, 375);
    final open = ValueNotifier(false);
    final preference = ValueNotifier(PircMotionPreference.full);
    await tester.pumpWidget(
      _Harness(open: open, counts: _Counts(), preference: preference),
    );
    open.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(_dx(tester, const Key('page')), 0);
    expect(_scrimRect(tester).left, lessThan(310));
    preference.value = PircMotionPreference.reduced;
    await tester.pump();
    expect(_dx(tester, const Key('page')), 0);
    expect(_dx(tester, const Key('drawer')), 0);
    expect(_scrimRect(tester).left, 310);
    await tester.pump(const Duration(milliseconds: 75));
    expect(_dx(tester, const Key('page')), 0);
    expect(_dx(tester, const Key('drawer')), 0);
    expect(_drawerOpacity(tester), greaterThan(0.5));
    expect(_scrimRatio(tester), greaterThan(0.5));
    expect(_scrimRect(tester).left, 310);
    await tester.pumpAndSettle();
    expect(_drawerOpacity(tester), 1);
    expect(_dx(tester, const Key('page')), 0);
    expect(_dx(tester, const Key('drawer')), 0);
    expect(_scrimRect(tester).left, 310);
  });

  testWidgets('reverse during open and close animations converges', (
    tester,
  ) async {
    await _size(tester, 375);
    final open = ValueNotifier(false);
    final preference = ValueNotifier(PircMotionPreference.full);
    await tester.pumpWidget(
      _Harness(open: open, counts: _Counts(), preference: preference),
    );
    open.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    final halfOpen = _scrimLeft(tester);
    expect(halfOpen, greaterThan(0));
    expect(_dx(tester, const Key('page')), 0);
    open.value = false;
    await tester.pump();
    final exit = PircMotion.exitCurve.transform(0.5);
    await tester.pump(const Duration(milliseconds: 100));
    expect(_scrimLeft(tester), closeTo(halfOpen * (1 - exit), 0.5));
    expect(_dx(tester, const Key('page')), 0);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('drawer')), findsNothing);

    open.value = true;
    await tester.pumpAndSettle();
    open.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final halfClose = _scrimLeft(tester);
    expect(halfClose, greaterThan(0));
    open.value = true;
    await tester.pump();
    final enter = PircMotion.enterCurve.transform(0.5);
    await tester.pump(const Duration(milliseconds: 150));
    final expected = halfClose + (310 - halfClose) * enter;
    expect(_scrimLeft(tester), closeTo(expected, 0.5));
    expect(_dx(tester, const Key('page')), 0);
    await tester.pumpAndSettle();
    expect(_scrimLeft(tester), 310);
    expect(_dx(tester, const Key('page')), 0);
  });

  testWidgets(
    'external open change interrupts a drag and stale release is inert',
    (tester) async {
      await _size(tester, 375);
      final open = ValueNotifier(false);
      final counts = _Counts();
      final preference = ValueNotifier(PircMotionPreference.full);
      await tester.pumpWidget(
        _Harness(open: open, counts: counts, preference: preference),
      );
      final gesture = await tester.startGesture(const Offset(8, 300));
      await gesture.moveBy(const Offset(155, 0));
      await tester.pump();
      expect(_dx(tester, const Key('page')), 0);
      expect(_scrimLeft(tester), closeTo(155, 0.5));
      open.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(_scrimLeft(tester), greaterThan(155));
      expect(_dx(tester, const Key('page')), 0);
      await gesture.moveBy(const Offset(80, 0));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(counts.opens, 0);
      expect(open.value, isTrue);
      expect(_dx(tester, const Key('page')), 0);
      expect(_dx(tester, const Key('drawer')), 0);
      expect(_scrimLeft(tester), 310);
    },
  );

  testWidgets('a resize mid-drag cancels the stale drag', (tester) async {
    await _size(tester, 1300, height: 800);
    final open = ValueNotifier(false);
    final counts = _Counts();
    final preference = ValueNotifier(PircMotionPreference.full);
    await tester.pumpWidget(
      _Harness(open: open, counts: counts, preference: preference),
    );
    final gesture = await tester.startGesture(const Offset(73 + 8, 300));
    await gesture.moveBy(const Offset(206, 0));
    await tester.pump();
    expect(_dx(tester, const Key('page')), 0);
    expect(_dx(tester, const Key('drawer')), closeTo(206 - 412, 0.5));
    expect(_scrimLeft(tester), closeTo(206, 0.5));
    await _size(tester, 600, height: 800);
    await tester.pump();
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(counts.opens, 0);
    expect(open.value, isFalse);
    expect(find.byKey(const Key('drawer')), findsNothing);
    expect(_scrimBox(), findsNothing);
    expect(_dx(tester, const Key('page')), 0);
  });

  testWidgets('page focus is excluded while open and state survives close', (
    tester,
  ) async {
    await _size(tester, 375);
    final open = ValueNotifier(false);
    final preference = ValueNotifier(PircMotionPreference.full);
    final controller = TextEditingController(text: 'keep draft');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _Harness(
        open: open,
        counts: _Counts(),
        preference: preference,
        child: Material(
          key: const Key('page'),
          child: TextField(key: const Key('draft'), controller: controller),
        ),
      ),
    );
    final stateBefore = tester.state(find.byKey(const Key('draft')));
    await tester.tap(find.byKey(const Key('draft')));
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, isNotNull);
    open.value = true;
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<ExcludeFocus>(
            find.ancestor(
              of: find.byKey(const Key('page')),
              matching: find.byType(ExcludeFocus),
            ),
          )
          .any((w) => w.excluding),
      isTrue,
    );
    open.value = false;
    await tester.pumpAndSettle();
    expect(controller.text, 'keep draft');
    expect(tester.state(find.byKey(const Key('draft'))), same(stateBefore));
    expect(
      tester
          .widgetList<ExcludeFocus>(
            find.ancestor(
              of: find.byKey(const Key('page')),
              matching: find.byType(ExcludeFocus),
            ),
          )
          .every((w) => !w.excluding),
      isTrue,
    );
  });

  testWidgets('rejected open callback returns to the closed state', (
    tester,
  ) async {
    await _size(tester, 375);
    final open = ValueNotifier(false);
    final counts = _Counts();
    final preference = ValueNotifier(PircMotionPreference.full);
    await tester.pumpWidget(
      _Harness(
        open: open,
        counts: counts,
        preference: preference,
        rejectOpen: true,
      ),
    );
    final gesture = await tester.startGesture(const Offset(8, 300));
    await gesture.moveBy(const Offset(200, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pump();
    expect(counts.opens, 1);
    await tester.pumpAndSettle();
    expect(open.value, isFalse);
    expect(find.byKey(const Key('drawer')), findsNothing);
  });

  testWidgets(
    'policy changes keep the page State, selection and scroll position',
    (tester) async {
      await _size(tester, 375);
      final open = ValueNotifier(false);
      final preference = ValueNotifier(PircMotionPreference.full);
      final pageKey = GlobalKey<_PersistentPageState>();
      await tester.pumpWidget(
        _Harness(
          open: open,
          counts: _Counts(),
          preference: preference,
          child: _PersistentPage(key: pageKey),
        ),
      );
      final initial = pageKey.currentState!;
      await tester.tap(find.byKey(const Key('draft-field')));
      await tester.enterText(
        find.byKey(const Key('draft-field')),
        'Keep the selection and scroll',
      );
      await tester.pump();
      const selection = TextSelection(baseOffset: 5, extentOffset: 14);
      initial.controller.selection = selection;
      await tester.pump();
      await tester.drag(
        find.byKey(const Key('scroll-list')),
        const Offset(0, -260),
      );
      await tester.pumpAndSettle();
      final scrollOffset = initial.scroll.offset;
      expect(scrollOffset, greaterThan(0));

      void expectPreserved(String reason) {
        expect(pageKey.currentState, same(initial), reason: reason);
        expect(
          initial.controller.text,
          'Keep the selection and scroll',
          reason: reason,
        );
        expect(initial.controller.selection, selection, reason: reason);
        expect(
          initial.scroll.offset,
          closeTo(scrollOffset, 0.01),
          reason: reason,
        );
      }

      open.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expectPreserved('mid full open');
      preference.value = PircMotionPreference.reduced;
      await tester.pump();
      expectPreserved('changed to reduced');
      await tester.pump(const Duration(milliseconds: 75));
      expectPreserved('reduced fade');
      preference.value = PircMotionPreference.off;
      await tester.pump();
      expectPreserved('changed to off');
      await tester.pumpAndSettle();
      expectPreserved('open settled');
      open.value = false;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expectPreserved('mid close');
      preference.value = PircMotionPreference.full;
      await tester.pump();
      await tester.pumpAndSettle();
      expectPreserved('closed full');
      expect(find.byKey(const Key('drawer')), findsNothing);
    },
  );

  testWidgets(
    'Escape or Back cancels a partial closed drag and release does not open',
    (tester) async {
      for (final mode in ['escape', 'back']) {
        await _size(tester, 375);
        final open = ValueNotifier(false);
        final counts = _Counts();
        final preference = ValueNotifier(PircMotionPreference.full);
        await tester.pumpWidget(
          _Harness(
            key: ValueKey(mode),
            open: open,
            counts: counts,
            preference: preference,
          ),
        );
        final gesture = await tester.startGesture(const Offset(8, 300));
        await gesture.moveBy(const Offset(180, 0));
        await tester.pump();
        expect(_dx(tester, const Key('page')), 0);
        expect(_scrimLeft(tester), closeTo(180, 0.5));
        expect(counts.opens, 0);
        if (mode == 'escape') {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        } else {
          await tester.binding.handlePopRoute();
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(_scrimLeft(tester), lessThan(180), reason: mode);
        expect(_dx(tester, const Key('page')), 0, reason: mode);
        await gesture.moveBy(const Offset(100, 0));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
        expect(counts.opens, 0, reason: mode);
        expect(open.value, isFalse, reason: mode);
        expect(find.byKey(const Key('drawer')), findsNothing, reason: mode);
        expect(_dx(tester, const Key('page')), 0, reason: mode);
      }
    },
  );

  testWidgets(
    'mid-drag host gate or keyboard change rejects opening and release is inert',
    (tester) async {
      for (final mode in ['gate', 'keyboard']) {
        await _size(tester, 375);
        final open = ValueNotifier(false);
        final counts = _Counts();
        final preference = ValueNotifier(PircMotionPreference.full);
        final allow = ValueNotifier(true);
        final inset = ValueNotifier(0.0);
        await tester.pumpWidget(
          _Harness(
            key: ValueKey(mode),
            open: open,
            counts: counts,
            preference: preference,
            allowOpen: allow,
            keyboardInset: inset,
          ),
        );
        final gesture = await tester.startGesture(const Offset(8, 300));
        await gesture.moveBy(const Offset(160, 0));
        await tester.pump();
        expect(_dx(tester, const Key('page')), 0);
        expect(_scrimLeft(tester), closeTo(160, 0.5));
        if (mode == 'gate') {
          allow.value = false;
          await tester.pump();
        } else {
          inset.value = 300;
          await tester.pump();
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(_scrimLeft(tester), lessThan(160), reason: mode);
        expect(_dx(tester, const Key('page')), 0, reason: mode);
        await gesture.moveBy(const Offset(100, 0));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
        expect(counts.opens, 0, reason: mode);
        expect(open.value, isFalse, reason: mode);
        expect(find.byKey(const Key('drawer')), findsNothing, reason: mode);
        expect(_dx(tester, const Key('page')), 0, reason: mode);
      }
    },
  );

  testWidgets(
    'open excludes page semantics and closing excludes drawer input',
    (tester) async {
      await _size(tester, 375);
      final open = ValueNotifier(false);
      final preference = ValueNotifier(PircMotionPreference.full);
      await tester.pumpWidget(
        _Harness(open: open, counts: _Counts(), preference: preference),
      );
      bool pageSemanticsExcluded() => tester
          .widgetList<ExcludeSemantics>(
            find.ancestor(
              of: find.byKey(const Key('page')),
              matching: find.byType(ExcludeSemantics),
            ),
          )
          .any((w) => w.excluding);
      bool pageFocusExcluded() => tester
          .widgetList<ExcludeFocus>(
            find.ancestor(
              of: find.byKey(const Key('page')),
              matching: find.byType(ExcludeFocus),
            ),
          )
          .any((w) => w.excluding);
      bool pageIgnored() => tester
          .widgetList<IgnorePointer>(
            find.ancestor(
              of: find.byKey(const Key('page')),
              matching: find.byType(IgnorePointer),
            ),
          )
          .any((w) => w.ignoring);
      bool drawerIgnored() => tester
          .widgetList<IgnorePointer>(
            find.ancestor(
              of: find.byKey(const Key('drawer')),
              matching: find.byType(IgnorePointer),
            ),
          )
          .any((w) => w.ignoring);
      bool drawerSemanticsExcluded() => tester
          .widgetList<ExcludeSemantics>(
            find.ancestor(
              of: find.byKey(const Key('drawer')),
              matching: find.byType(ExcludeSemantics),
            ),
          )
          .any((w) => w.excluding);

      expect(pageSemanticsExcluded(), isFalse);
      expect(pageIgnored(), isFalse);
      open.value = true;
      await tester.pumpAndSettle();
      expect(pageSemanticsExcluded(), isTrue);
      expect(pageFocusExcluded(), isTrue);
      expect(pageIgnored(), isTrue);
      expect(drawerIgnored(), isFalse);
      expect(drawerSemanticsExcluded(), isFalse);

      open.value = false;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const Key('drawer')), findsOneWidget);
      expect(drawerIgnored(), isTrue);
      expect(drawerSemanticsExcluded(), isTrue);
      expect(pageSemanticsExcluded(), isTrue);
      expect(pageFocusExcluded(), isTrue);
      expect(pageIgnored(), isTrue);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('drawer')), findsNothing);
      expect(pageSemanticsExcluded(), isFalse);
      expect(pageFocusExcluded(), isFalse);
      expect(pageIgnored(), isFalse);
    },
  );

  testWidgets(
    'externally open drawer still closes when the opening gate is false',
    (tester) async {
      await _size(tester, 375);
      final open = ValueNotifier(true);
      final counts = _Counts();
      final preference = ValueNotifier(PircMotionPreference.full);
      final allowOpen = ValueNotifier(false);
      await tester.pumpWidget(
        _Harness(
          open: open,
          counts: counts,
          preference: preference,
          allowOpen: allowOpen,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('drawer')), findsOneWidget);
      final gesture = await tester.startGesture(const Offset(120, 300));
      await gesture.moveBy(const Offset(-240, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(counts.closes, 1);
      expect(open.value, isFalse);
      expect(find.byKey(const Key('drawer')), findsNothing);
    },
  );

  testWidgets(
    'inactive drawer hardware Escape callback does not swallow the active tab',
    (tester) async {
      await _size(tester, 375);
      final openA = ValueNotifier(false);
      final counts = _Counts();
      var activeTab = false;
      var activeEscapes = 0;
      late StateSetter setHostState;
      await tester.pumpWidget(
        MaterialApp(
          theme: PircTheme.of(Brightness.light),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    TickerMode(
                      enabled: !activeTab,
                      child: Offstage(
                        offstage: activeTab,
                        child: ValueListenableBuilder<bool>(
                          valueListenable: openA,
                          builder: (context, isOpen, _) => PushDrawer(
                            open: isOpen,
                            onOpen: () {
                              counts.opens++;
                              openA.value = true;
                            },
                            onClose: () {
                              counts.closes++;
                              openA.value = false;
                            },
                            closeLabel: 'Close drawer',
                            drawer: const SizedBox(key: Key('drawer')),
                            child: const SizedBox(key: Key('page')),
                          ),
                        ),
                      ),
                    ),
                    if (activeTab)
                      Positioned.fill(
                        child: CallbackShortcuts(
                          bindings: {
                            const SingleActivator(
                              LogicalKeyboardKey.escape,
                            ): () =>
                                activeEscapes++,
                          },
                          child: Focus(
                            autofocus: true,
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      );
      final gesture = await tester.startGesture(const Offset(8, 300));
      await gesture.moveBy(const Offset(170, 0));
      await tester.pump();
      expect(_dx(tester, const Key('page')), 0);
      expect(_scrimLeft(tester), closeTo(170, 0.5));
      setHostState(() => activeTab = true);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(activeEscapes, 1);
      await gesture.moveBy(const Offset(60, 0));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(counts.opens, 0);
      expect(openA.value, isFalse);
    },
  );

  testWidgets('common drag gate change rejects a closing drag', (tester) async {
    await _size(tester, 375);
    final open = ValueNotifier(true);
    final counts = _Counts();
    final preference = ValueNotifier(PircMotionPreference.full);
    final allowDrag = ValueNotifier(true);
    await tester.pumpWidget(
      _Harness(
        open: open,
        counts: counts,
        preference: preference,
        allowDrag: allowDrag,
      ),
    );
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(const Offset(120, 300));
    await gesture.moveBy(const Offset(-80, 0));
    await tester.pump();
    expect(_dx(tester, const Key('page')), 0);
    expect(_scrimLeft(tester), lessThan(310));
    expect(_dx(tester, const Key('drawer')), closeTo(-80, 0.5));
    final dragged = _scrimLeft(tester);
    allowDrag.value = false;
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(_scrimLeft(tester), greaterThan(dragged));
    expect(_dx(tester, const Key('page')), 0);
    await gesture.moveBy(const Offset(-100, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(counts.closes, 0);
    expect(open.value, isTrue);
    expect(find.byKey(const Key('drawer')), findsOneWidget);
    expect(_dx(tester, const Key('page')), 0);
    expect(_scrimLeft(tester), 310);
  });

  testWidgets(
    'open blocks hidden page taps while only uncovered scrim closes',
    (tester) async {
      await _size(tester, 375);
      final open = ValueNotifier(false);
      final counts = _Counts();
      final preference = ValueNotifier(PircMotionPreference.full);
      var pageTaps = 0;
      await tester.pumpWidget(
        _Harness(
          open: open,
          counts: counts,
          preference: preference,
          child: GestureDetector(
            key: const Key('page'),
            behavior: HitTestBehavior.opaque,
            onTap: () => pageTaps++,
            child: const SizedBox.expand(),
          ),
        ),
      );
      await tester.tapAt(const Offset(8, 300));
      await tester.pump();
      expect(pageTaps, 1, reason: 'edge strip keeps page taps working');

      open.value = true;
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(100, 300));
      await tester.pump();
      expect(pageTaps, 1, reason: 'covered page is blocked');
      expect(counts.closes, 0);
      await tester.tapAt(const Offset(350, 300));
      await tester.pumpAndSettle();
      expect(
        pageTaps,
        1,
        reason: 'uncovered tap closes instead of reaching page',
      );
      expect(counts.closes, 1);
      expect(open.value, isFalse);
    },
  );

  testWidgets(
    'left edge drag wins over page swipes and other swipes still work',
    (tester) async {
      await _size(tester, 375);
      final open = ValueNotifier(false);
      final counts = _Counts();
      final preference = ValueNotifier(PircMotionPreference.full);
      var swipes = 0;
      var taps = 0;
      await tester.pumpWidget(
        _Harness(
          open: open,
          counts: counts,
          preference: preference,
          child: GestureDetector(
            key: const Key('page'),
            behavior: HitTestBehavior.opaque,
            onTap: () => taps++,
            onHorizontalDragEnd: (_) => swipes++,
            child: const SizedBox.expand(),
          ),
        ),
      );

      // A rightward edge drag opens the drawer instead of swiping the page.
      final edge = await tester.startGesture(const Offset(8, 300));
      await edge.moveBy(const Offset(160, 0));
      await tester.pump();
      expect(_dx(tester, const Key('page')), 0);
      expect(_scrimLeft(tester), closeTo(160, 0.5));
      expect(swipes, 0);
      await tester.pump(const Duration(milliseconds: 300));
      await edge.up();
      await tester.pumpAndSettle();
      expect(counts.opens, 1);
      expect(open.value, isTrue);
      expect(swipes, 0);

      open.value = false;
      await tester.pumpAndSettle();

      // A leftward edge drag is rejected by the drawer and reaches the page.
      final away = await tester.startGesture(const Offset(8, 300));
      await away.moveBy(const Offset(-160, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await away.up();
      await tester.pumpAndSettle();
      expect(swipes, 1);
      expect(counts.opens, 1);
      expect(open.value, isFalse);

      // A rightward drag outside the edge band belongs to the page.
      final inside = await tester.startGesture(const Offset(200, 300));
      await inside.moveBy(const Offset(160, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await inside.up();
      await tester.pumpAndSettle();
      expect(swipes, 2);
      expect(counts.opens, 1);
      expect(open.value, isFalse);

      // A tap on the edge still reaches the page.
      await tester.tapAt(const Offset(8, 300));
      await tester.pump();
      expect(taps, 1);
    },
  );
}
