import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

const _destinations = [
  PircDestination(icon: Icons.chat_bubble_outline, label: 'Chat', badge: 3),
  PircDestination(icon: Icons.work_outline, label: 'Work'),
  PircDestination(icon: Icons.notifications_none, label: 'Activity'),
  PircDestination(icon: Icons.calendar_today_outlined, label: 'Calendar'),
];

class _TestHost extends ChangeNotifier {
  _TestHost({
    Widget? content,
    this.sideFullPage = false,
    this.autoCloseSide = false,
    this.preference = PircMotionPreference.system,
  }) : content = content ?? _ContentBody();

  Widget? content;
  bool contentOpen = true;
  Widget? side;
  bool sideFullPage;
  bool dismissible = true;
  bool autoCloseSide;
  PircMotionPreference preference;
  Brightness brightness = Brightness.light;
  int selectedIndex = 0;
  int railTaps = 0;
  int contentTaps = 0;
  int sideTaps = 0;
  int listTaps = 0;
  int dismissCount = 0;

  void select(int index) {
    railTaps++;
    selectedIndex = index;
    notifyListeners();
  }

  void tapContent() {
    contentTaps++;
    notifyListeners();
  }

  void tapSide() {
    sideTaps++;
    notifyListeners();
  }

  void tapList() {
    listTaps++;
    notifyListeners();
  }

  void requestDismiss() {
    dismissCount++;
    if (autoCloseSide) side = null;
    notifyListeners();
  }

  void setSide(Widget? next) {
    side = next;
    notifyListeners();
  }

  void setContentOpen(bool open) {
    contentOpen = open;
    notifyListeners();
  }
}

class _ContentBody extends StatefulWidget {
  const _ContentBody({this.onTap});

  final VoidCallback? onTap;

  @override
  State<_ContentBody> createState() => _ContentBodyState();
}

class _ContentBodyState extends State<_ContentBody> {
  final text = TextEditingController();
  final scroll = ScrollController();

  @override
  void dispose() {
    text.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    key: const Key('content-body'),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(key: const Key('content-field'), controller: text),
        TextButton(
          key: const Key('content-tap'),
          onPressed: widget.onTap,
          child: const Text('content'),
        ),
        Expanded(
          child: ListView.builder(
            key: const Key('content-list'),
            controller: scroll,
            itemCount: 100,
            itemBuilder: (_, i) => SizedBox(height: 48, child: Text('c$i')),
          ),
        ),
      ],
    ),
  );
}

class _SideBody extends StatefulWidget {
  const _SideBody({this.onTap, this.label = 'side'});

  final VoidCallback? onTap;
  final String label;

  @override
  State<_SideBody> createState() => _SideBodyState();
}

class _SideBodyState extends State<_SideBody> {
  final text = TextEditingController();
  final scroll = ScrollController();

  @override
  void dispose() {
    text.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    key: const Key('side-body'),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.label, key: const Key('side')),
        TextField(key: const Key('side-field'), controller: text),
        TextButton(
          key: const Key('side-tap'),
          onPressed: widget.onTap,
          child: const Text('side action'),
        ),
        Expanded(
          child: ListView.builder(
            key: const Key('side-list'),
            controller: scroll,
            itemCount: 100,
            itemBuilder: (_, i) => SizedBox(height: 48, child: Text('s$i')),
          ),
        ),
      ],
    ),
  );
}

class _SideProbe extends StatelessWidget {
  const _SideProbe({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      return SizedBox(
        key: const Key('side'),
        width: constraints.maxWidth,
        height: constraints.maxHeight,
        child: Center(child: Text(label)),
      );
    },
  );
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
      child: SizedBox(height: 48, child: Text('item $i')),
    ),
  );
}

Widget _app(_TestHost host) => MaterialApp(
  theme: PircTheme.of(host.brightness),
  home: ListenableBuilder(
    listenable: host,
    builder: (context, _) => PircMotionScope(
      preference: host.preference,
      child: AdaptiveScaffold(
        destinations: _destinations,
        selectedIndex: host.selectedIndex,
        onDestinationSelected: host.select,
        list: _ListBody(onTap: host.tapList),
        content: host.contentOpen ? host.content : null,
        side: host.side,
        sideFullPage: host.sideFullPage,
        onSideDismiss: host.dismissible ? host.requestDismiss : null,
        placeholder: const Center(child: Text('Nothing open')),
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

double _sideLeft(WidgetTester tester) =>
    tester.getTopLeft(find.byKey(const Key('side'))).dx;

double _scrimAmount(WidgetTester tester, Brightness brightness) {
  final box = tester.widget<ColoredBox>(find.byKey(PircSideKeys.scrim));
  final token = PircColorTokens(PircTheme.colors(brightness))['scrim'];
  return (box.color.a / token.a).clamp(0.0, 2.0);
}

double _opacityOf(WidgetTester tester, Key key) {
  final opacity = tester.widget<Opacity>(
    find.ancestor(of: find.byKey(key), matching: find.byType(Opacity)).first,
  );
  return opacity.opacity;
}

bool _hasAncestorFlag<T extends Widget>(
  WidgetTester tester,
  Finder target,
  bool Function(T) flag,
) => tester
    .widgetList<T>(find.ancestor(of: target, matching: find.byType(T)))
    .any(flag);

bool _ignoringPointer(WidgetTester tester, Finder target) =>
    _hasAncestorFlag<IgnorePointer>(tester, target, (w) => w.ignoring);

bool _excludingFocus(WidgetTester tester, Finder target) =>
    _hasAncestorFlag<ExcludeFocus>(tester, target, (w) => w.excluding);

bool _excludingSemantics(WidgetTester tester, Finder target) =>
    _hasAncestorFlag<ExcludeSemantics>(tester, target, (w) => w.excluding);

Future<void> _tapContent(WidgetTester tester) =>
    tester.tapAt(tester.getCenter(find.byKey(const Key('content-tap'))));

Future<void> _tapContentBehindPanel(WidgetTester tester) {
  final rect = tester.getRect(find.byKey(const Key('content-tap')));
  return tester.tapAt(Offset(rect.left + 10, rect.center.dy));
}

Future<void> _tapSide(WidgetTester tester) =>
    tester.tapAt(tester.getCenter(find.byKey(const Key('side-tap'))));

void main() {
  tearDown(() {
    final views = TestWidgetsFlutterBinding.instance.platformDispatcher.views;
    for (final v in views) {
      v.resetPhysicalSize();
      v.resetDevicePixelRatio();
    }
  });

  group('portrait 440 panel', () {
    testWidgets(
      'enter half-frame slides from the right with a rail-wide scrim token',
      (tester) async {
        await _size(tester, 700);
        final host = _TestHost(content: const _ContentBody());
        addTearDown(host.dispose);
        host.content = _ContentBody(onTap: host.tapContent);
        await tester.pumpWidget(_app(host));

        final side = _SideBody(onTap: host.tapSide);
        host.setSide(side);
        await tester.pump();
        // First frame: the pane starts fully offscreen and the scrim is clear.
        expect(_panelLeft(tester), closeTo(700, 0.01));
        expect(_scrimAmount(tester, Brightness.light), closeTo(0, 0.01));
        expect(
          _ignoringPointer(tester, find.byKey(const Key('content-tap'))),
          isTrue,
        );
        expect(
          _excludingFocus(tester, find.byKey(const Key('content-tap'))),
          isTrue,
        );
        expect(
          _excludingSemantics(tester, find.byKey(const Key('content-tap'))),
          isTrue,
        );
        // The rail is covered by the same scrim and interception range.
        expect(_ignoringPointer(tester, find.text('Work')), isTrue);

        await tester.pump(const Duration(milliseconds: 150));
        final progress = PircMotion.enterCurve.transform(0.5);
        expect(
          _panelLeft(tester),
          closeTo(700 - 440 + (1 - progress) * 440, 0.3),
        );
        expect(_scrimAmount(tester, Brightness.light), closeTo(progress, 0.01));
        expect(_opacityOf(tester, PircSideKeys.panel), closeTo(1, 0.01));

        await tester.pumpAndSettle();
        expect(_panelLeft(tester), closeTo(700 - 440, 0.01));
        expect(_scrimAmount(tester, Brightness.light), closeTo(1, 0.01));
        // The panel is usable; tapping outside it reaches the scrim and
        // never the page behind it.
        await _tapSide(tester);
        await tester.pump();
        expect(host.sideTaps, 1);
        await _tapContentBehindPanel(tester);
        await tester.pump();
        expect(host.contentTaps, 0);
        expect(host.dismissCount, 1);
      },
    );

    testWidgets(
      'panel controls stay usable while open; tap scrim over the rail once',
      (tester) async {
        await _size(tester, 700);
        final host = _TestHost(
          content: _ContentBody(),
          sideFullPage: false,
          autoCloseSide: true,
        );
        addTearDown(host.dispose);
        host.content = _ContentBody(onTap: host.tapContent);
        host.side = _SideBody(onTap: host.tapSide);
        await tester.pumpWidget(_app(host));
        await tester.pumpAndSettle();
        expect(_panelLeft(tester), closeTo(260, 0.01));

        await _tapSide(tester);
        await tester.pump();
        expect(host.sideTaps, 1);

        // Tapping over the rail area dismisses through onSideDismiss once.
        await tester.tapAt(const Offset(30, 300));
        await tester.pump();
        expect(host.dismissCount, 1);
        expect(host.railTaps, 0);

        // A second tap while closing is blocked and does not dismiss again.
        await tester.tapAt(const Offset(30, 100));
        await tester.pump();
        expect(host.dismissCount, 1);
        expect(host.railTaps, 0);
        expect(host.sideTaps, 1);
        await tester.pumpAndSettle();
        expect(find.byKey(PircSideKeys.scrim), findsNothing);
        expect(find.byKey(PircSideKeys.panel), findsNothing);

        // Once settled, the rail is interactive again.
        await tester.tap(find.text('Work'));
        await tester.pump();
        expect(host.railTaps, 1);
      },
    );

    testWidgets(
      'exit half-frame moves right, fades the scrim and blocks pass-through',
      (tester) async {
        await _size(tester, 700);
        final host = _TestHost();
        addTearDown(host.dispose);
        host.content = _ContentBody(onTap: host.tapContent);
        host.side = _SideBody(onTap: host.tapSide);
        await tester.pumpWidget(_app(host));
        await tester.pumpAndSettle();
        expect(_panelLeft(tester), closeTo(260, 0.01));

        host.setSide(null);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        final progress = PircMotion.exitCurve.transform(0.5);
        expect(_panelLeft(tester), closeTo(260 + progress * 440, 0.3));
        expect(
          _scrimAmount(tester, Brightness.light),
          closeTo(1 - progress, 0.01),
        );

        // The exiting panel is inert to pointer, focus and semantics.
        final sideTap = find.byKey(const Key('side-tap'));
        await _tapSide(tester);
        await tester.pump();
        expect(host.sideTaps, 0);
        expect(_ignoringPointer(tester, sideTap), isTrue);
        expect(_excludingFocus(tester, sideTap), isTrue);
        expect(_excludingSemantics(tester, sideTap), isTrue);

        // Pointer input cannot pass through to the page or rail while closing.
        await _tapContentBehindPanel(tester);
        await tester.pump();
        expect(host.contentTaps, 0);
        await tester.tapAt(const Offset(30, 100));
        await tester.pump();
        expect(host.railTaps, 0);
        expect(host.dismissCount, 0);

        await tester.pumpAndSettle();
        expect(find.byKey(const Key('side')), findsNothing);
        expect(find.byKey(PircSideKeys.scrim), findsNothing);
        expect(host.contentTaps, 0);
        await tester.tap(find.byKey(const Key('content-tap')));
        await tester.pump();
        expect(host.contentTaps, 1);
        await tester.tap(find.text('Work'));
        await tester.pump();
        expect(host.railTaps, 1);
      },
    );

    testWidgets('swiping the scrim over the rail closes once', (tester) async {
      await _size(tester, 700);
      final host = _TestHost(autoCloseSide: true);
      addTearDown(host.dispose);
      host.content = _ContentBody(onTap: host.tapContent);
      host.side = _SideBody(onTap: host.tapSide);
      await tester.pumpWidget(_app(host));
      await tester.pumpAndSettle();

      final gesture = await tester.startGesture(const Offset(20, 320));
      await gesture.moveBy(const Offset(220, 0));
      await tester.pump();
      expect(_panelLeft(tester), closeTo(260 + 220, 0.5));
      expect(_scrimAmount(tester, Brightness.light), closeTo(0.5, 0.01));
      expect(host.railTaps, 0);
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.up();
      await tester.pump();
      expect(host.dismissCount, 1);
      expect(host.railTaps, 0);
      await tester.pumpAndSettle();
      expect(host.dismissCount, 1);
      expect(find.byKey(const Key('side')), findsNothing);
      expect(host.railTaps, 0);

      await tester.tap(find.text('Work'));
      await tester.pump();
      expect(host.railTaps, 1);
    });

    testWidgets(
      'panel drag follows the finger, 30% cancels, 50% commits once',
      (tester) async {
        await _size(tester, 700);
        final host = _TestHost(autoCloseSide: true);
        addTearDown(host.dispose);
        host.side = _SideBody(onTap: host.tapSide);
        await tester.pumpWidget(_app(host));
        await tester.pumpAndSettle();

        final cancel = await tester.startGesture(const Offset(500, 300));
        await cancel.moveBy(const Offset(0.3 * 440, 0));
        await tester.pump();
        expect(_panelLeft(tester), closeTo(260 + 0.3 * 440, 0.5));
        expect(_scrimAmount(tester, Brightness.light), closeTo(0.7, 0.01));
        expect(host.dismissCount, 0);
        await tester.pump(const Duration(milliseconds: 300));
        await cancel.up();
        await tester.pump();
        expect(host.dismissCount, 0);
        await tester.pump(const Duration(milliseconds: 125));
        expect(_panelLeft(tester), lessThan(260 + 0.3 * 440));
        await tester.pumpAndSettle();
        expect(_panelLeft(tester), closeTo(260, 0.01));
        expect(find.byKey(const Key('side')), findsOneWidget);

        final commit = await tester.startGesture(const Offset(500, 300));
        await commit.moveBy(const Offset(0.5 * 440, 0));
        await tester.pump();
        expect(_panelLeft(tester), closeTo(260 + 0.5 * 440, 0.5));
        expect(_scrimAmount(tester, Brightness.light), closeTo(0.5, 0.01));
        await tester.pump(const Duration(milliseconds: 300));
        await commit.up();
        await tester.pump();
        expect(host.dismissCount, 1);
        await tester.pumpAndSettle();
        expect(host.dismissCount, 1);
        expect(find.byKey(const Key('side')), findsNothing);
      },
    );

    testWidgets('short fast rightward fling commits below 40%', (tester) async {
      await _size(tester, 700);
      final host = _TestHost(autoCloseSide: true);
      addTearDown(host.dispose);
      host.side = const _SideBody();
      await tester.pumpWidget(_app(host));
      await tester.pumpAndSettle();
      await tester.flingFrom(const Offset(500, 300), const Offset(60, 0), 2000);
      await tester.pump();
      expect(host.dismissCount, 1);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('side')), findsNothing);
    });

    testWidgets(
      'leftward drag and vertical scroll do not dismiss; pointer cancel cancels',
      (tester) async {
        await _size(tester, 700);
        final host = _TestHost(autoCloseSide: true);
        addTearDown(host.dispose);
        host.side = _SideBody();
        await tester.pumpWidget(_app(host));
        await tester.pumpAndSettle();
        final sideState = tester.state<_SideBodyState>(
          find.byKey(const Key('side')).evaluate().isEmpty
              ? find.byType(_SideBody, skipOffstage: false)
              : find.byType(_SideBody, skipOffstage: false),
        );

        final left = await tester.startGesture(const Offset(500, 300));
        await left.moveBy(const Offset(-120, 0));
        await tester.pump();
        expect(_panelLeft(tester), closeTo(260, 0.01));
        expect(host.dismissCount, 0);
        await left.up();
        await tester.pumpAndSettle();

        await tester.dragFrom(const Offset(500, 430), const Offset(0, -160));
        await tester.pumpAndSettle();
        expect(sideState.scroll.offset, greaterThan(0));
        expect(_panelLeft(tester), closeTo(260, 0.01));
        expect(host.dismissCount, 0);

        final cancelled = await tester.startGesture(const Offset(500, 300));
        await cancelled.moveBy(const Offset(0.5 * 440, 0));
        await tester.pump();
        expect(_panelLeft(tester), closeTo(260 + 0.5 * 440, 0.5));
        await cancelled.cancel();
        await tester.pumpAndSettle();
        expect(host.dismissCount, 0);
        expect(_panelLeft(tester), closeTo(260, 0.01));
        expect(find.byKey(const Key('side')), findsOneWidget);
      },
    );

    testWidgets('reduced and off motion for the portrait panel', (
      tester,
    ) async {
      for (final preference in [
        PircMotionPreference.reduced,
        PircMotionPreference.off,
      ]) {
        await _size(tester, 700);
        final host = _TestHost(preference: preference);
        addTearDown(host.dispose);
        host.side = null;
        await tester.pumpWidget(_app(host));
        host.setSide(const _SideBody());
        await tester.pump();
        if (preference == PircMotionPreference.reduced) {
          expect(_panelLeft(tester), closeTo(260, 0.01));
          expect(_opacityOf(tester, PircSideKeys.panel), closeTo(0, 0.01));
          await tester.pump(const Duration(milliseconds: 75));
          expect(_panelLeft(tester), closeTo(260, 0.01));
          expect(_opacityOf(tester, PircSideKeys.panel), closeTo(0.5, 0.03));
          expect(_scrimAmount(tester, Brightness.light), closeTo(0.5, 0.03));
          await tester.pumpAndSettle();
          expect(_opacityOf(tester, PircSideKeys.panel), closeTo(1, 0.01));

          host.setSide(null);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 75));
          expect(_panelLeft(tester), closeTo(260, 0.01));
          expect(_opacityOf(tester, PircSideKeys.panel), closeTo(0.5, 0.03));
          expect(_scrimAmount(tester, Brightness.light), closeTo(0.5, 0.03));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('side')), findsNothing);
        } else {
          expect(_panelLeft(tester), closeTo(260, 0.01));
          expect(_opacityOf(tester, PircSideKeys.panel), closeTo(1, 0.01));
          expect(_scrimAmount(tester, Brightness.light), closeTo(1, 0.01));
          host.setSide(null);
          await tester.pump();
          expect(find.byKey(const Key('side')), findsNothing);
          expect(find.byKey(PircSideKeys.scrim), findsNothing);
        }
      }
    });

    testWidgets(
      'system disableAnimations uses the 150ms linear fade without offset',
      (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await _size(tester, 700);
        final host = _TestHost(preference: PircMotionPreference.full);
        addTearDown(host.dispose);
        host.side = null;
        await tester.pumpWidget(_app(host));
        host.setSide(const _SideBody());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 75));
        expect(_panelLeft(tester), closeTo(260, 0.01));
        expect(_opacityOf(tester, PircSideKeys.panel), closeTo(0.5, 0.03));
        expect(_scrimAmount(tester, Brightness.light), closeTo(0.5, 0.03));
        await tester.pump(const Duration(milliseconds: 75));
        await tester.pumpAndSettle();
        expect(_opacityOf(tester, PircSideKeys.panel), closeTo(1, 0.01));
        host.setSide(null);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 75));
        expect(_panelLeft(tester), closeTo(260, 0.01));
        expect(_opacityOf(tester, PircSideKeys.panel), closeTo(0.5, 0.03));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('side')), findsNothing);
      },
    );

    testWidgets('live motion change midway finishes toward the end state', (
      tester,
    ) async {
      await _size(tester, 700);
      final host = _TestHost(preference: PircMotionPreference.full);
      addTearDown(host.dispose);
      host.side = null;
      await tester.pumpWidget(_app(host));
      host.setSide(const _SideBody());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(_panelLeft(tester), lessThan(700));
      host.preference = PircMotionPreference.off;
      host.notifyListeners();
      await tester.pump();
      expect(_panelLeft(tester), closeTo(260, 0.01));
      expect(_opacityOf(tester, PircSideKeys.panel), closeTo(1, 0.01));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('side')), findsOneWidget);
    });
  });

  testWidgets('portrait scrim uses the dark scrim token raw alpha', (
    tester,
  ) async {
    await _size(tester, 700);
    final host = _TestHost()..brightness = Brightness.dark;
    addTearDown(host.dispose);
    host.side = _SideBody();
    await tester.pumpWidget(_app(host));
    await tester.pumpAndSettle();
    final token = PircColorTokens(PircTheme.colors(Brightness.dark))['scrim'];
    final box = tester.widget<ColoredBox>(find.byKey(PircSideKeys.scrim));
    expect(box.color.a, closeTo(token.a, 0.001));
    expect(token.a, closeTo(0.50, 0.01));
  });

  group('portrait panel transitions and focus', () {
    testWidgets('closing then reopening converges to the latest side target', (
      tester,
    ) async {
      await _size(tester, 700);
      final host = _TestHost();
      addTearDown(host.dispose);
      host.side = const _SideBody(label: 'A');
      await tester.pumpWidget(_app(host));
      await tester.pumpAndSettle();

      host.setSide(null);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(_panelLeft(tester), greaterThan(260));

      host.setSide(const _SideBody(label: 'B'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(find.text('B'), findsOneWidget);
      expect(find.text('A'), findsNothing);
      expect(_panelLeft(tester), closeTo(260, 0.01));
      expect(_scrimAmount(tester, Brightness.light), closeTo(1, 0.01));
    });

    testWidgets('side target change while open replaces content in place', (
      tester,
    ) async {
      await _size(tester, 700);
      final host = _TestHost();
      addTearDown(host.dispose);
      host.side = const _SideBody(label: 'A');
      await tester.pumpWidget(_app(host));
      await tester.pumpAndSettle();
      host.setSide(const _SideBody(label: 'B'));
      await tester.pump();
      expect(_panelLeft(tester), closeTo(260, 0.01));
      expect(find.text('A'), findsNothing);
      expect(find.text('B'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 50));
      expect(_panelLeft(tester), closeTo(260, 0.01));
    });

    testWidgets('focus returns to the page after the panel closes', (
      tester,
    ) async {
      await _size(tester, 700);
      final host = _TestHost();
      addTearDown(host.dispose);
      host.side = null;
      await tester.pumpWidget(_app(host));
      await tester.tap(find.byKey(const Key('content-field')));
      await tester.pump();
      final contentFocus = FocusManager.instance.primaryFocus;
      expect(contentFocus, isNotNull);

      host.setSide(_SideBody());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('side-field')));
      await tester.pump();
      final sideFocus = FocusManager.instance.primaryFocus;
      expect(sideFocus, isNot(same(contentFocus)));

      host.setSide(null);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        tester
            .widgetList<ExcludeFocus>(
              find.ancestor(
                of: find.byKey(const Key('side-field')),
                matching: find.byType(ExcludeFocus),
              ),
            )
            .any((w) => w.excluding),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, same(contentFocus));
      expect(find.byKey(const Key('side-field')), findsNothing);
    });
  });

  group('landscape cross-fade', () {
    testWidgets(
      '1000 crosses content and side with fast while content keeps its place',
      (tester) async {
        await _size(tester, 1000);
        final host = _TestHost();
        addTearDown(host.dispose);
        host.content = _ContentBody(onTap: host.tapContent);
        host.side = null;
        await tester.pumpWidget(_app(host));
        await tester.pumpAndSettle();
        final contentRect = tester.getRect(
          find.byKey(const Key('content-body')),
        );
        expect(contentRect.left, closeTo(76 + 1 + 320 + 1, 0.01));

        host.setSide(_SideBody(onTap: host.tapSide));
        await tester.pump();
        expect(host.contentTaps, 0);
        await tester.pump(const Duration(milliseconds: 75));
        final progress = PircMotion.ease.transform(0.5);
        expect(
          _opacityOf(tester, const Key('content-body')),
          closeTo(1 - progress, 0.03),
        );
        expect(_opacityOf(tester, const Key('side')), closeTo(progress, 0.03));
        expect(
          tester.getRect(find.byKey(const Key('content-body'))).topLeft,
          contentRect.topLeft,
        );
        expect(
          _ignoringPointer(tester, find.byKey(const Key('content-tap'))),
          isTrue,
        );
        expect(
          _excludingFocus(tester, find.byKey(const Key('content-tap'))),
          isTrue,
        );
        expect(
          _excludingSemantics(tester, find.byKey(const Key('content-tap'))),
          isTrue,
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('content-body')), findsNothing);
        expect(find.byKey(const Key('side')), findsOneWidget);
        expect(_opacityOf(tester, const Key('side')), closeTo(1, 0.01));
        await _tapSide(tester);
        await tester.pump();
        expect(host.sideTaps, 1);

        host.setSide(null);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 75));
        expect(
          _opacityOf(tester, const Key('content-body')),
          closeTo(progress, 0.03),
        );
        expect(
          _opacityOf(tester, const Key('side')),
          closeTo(1 - progress, 0.03),
        );
        await _tapContent(tester);
        await tester.pump();
        expect(host.contentTaps, 0);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('side')), findsNothing);
        await tester.tap(find.byKey(const Key('content-tap')));
        await tester.pump();
        expect(host.contentTaps, 1);
      },
    );

    testWidgets('1000 reduced and off motion for the cross-fade', (
      tester,
    ) async {
      for (final preference in [
        PircMotionPreference.reduced,
        PircMotionPreference.off,
      ]) {
        await _size(tester, 1000);
        final host = _TestHost(preference: preference);
        addTearDown(host.dispose);
        host.side = null;
        await tester.pumpWidget(_app(host));
        host.setSide(const _SideBody());
        await tester.pump();
        if (preference == PircMotionPreference.reduced) {
          await tester.pump(const Duration(milliseconds: 75));
          expect(
            _opacityOf(tester, const Key('content-body')),
            closeTo(0.5, 0.03),
          );
          expect(_opacityOf(tester, const Key('side')), closeTo(0.5, 0.03));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('content-body')), findsNothing);
        } else {
          expect(find.byKey(const Key('content-body')), findsNothing);
          expect(_opacityOf(tester, const Key('side')), closeTo(1, 0.01));
        }
        host.setSide(null);
        await tester.pump();
        if (preference == PircMotionPreference.off) {
          expect(find.byKey(const Key('side')), findsNothing);
          expect(find.byKey(const Key('content-body')), findsOneWidget);
        }
      }
    });
  });

  group('desktop right column', () {
    testWidgets(
      '1300 standard changes visible width 0 to 400 with fixed clipped side',
      (tester) async {
        await _size(tester, 1300);
        final host = _TestHost();
        addTearDown(host.dispose);
        host.content = _ContentBody(onTap: host.tapContent);
        host.side = null;
        await tester.pumpWidget(_app(host));
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.byKey(const Key('content-body'))).width,
          760,
        );

        host.setSide(const _SideProbe(label: 'column'));
        await tester.pump();
        expect(tester.getSize(find.byKey(const Key('side'))).width, 400);
        expect(_sideLeft(tester), closeTo(1300, 0.01));
        await tester.pump(const Duration(milliseconds: 125));
        final progress = PircMotion.ease.transform(0.5);
        expect(_sideLeft(tester), closeTo(1300 - 400 * progress, 0.5));
        expect(tester.getSize(find.byKey(const Key('side'))).width, 400);
        expect(
          tester.getSize(find.byKey(const Key('content-body'))).width,
          closeTo(886 - 401 * progress, 0.5),
        );
        // The middle column stays interactive while the column opens.
        await tester.tap(find.byKey(const Key('content-tap')));
        await tester.pump();
        expect(host.contentTaps, 1);

        await tester.pumpAndSettle();
        expect(tester.getSize(find.byKey(const Key('side'))).width, 400);
        expect(_sideLeft(tester), closeTo(900, 0.01));
        expect(
          tester.getSize(find.byKey(const Key('content-body'))).width,
          closeTo(485, 0.5),
        );

        host.setSide(null);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 125));
        final closing = 1 - progress;
        expect(_sideLeft(tester), closeTo(1300 - 400 * closing, 0.5));
        expect(tester.getSize(find.byKey(const Key('side'))).width, 400);
        expect(
          tester.getSize(find.byKey(const Key('content-body'))).width,
          closeTo((886 - 401 * closing).clamp(0.0, 760.0), 0.5),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('side')), findsNothing);
        expect(
          tester.getSize(find.byKey(const Key('content-body'))).width,
          760,
        );
      },
    );

    testWidgets('1300 reduced and off motion keep the side column fixed', (
      tester,
    ) async {
      for (final preference in [
        PircMotionPreference.reduced,
        PircMotionPreference.off,
      ]) {
        await _size(tester, 1300);
        final host = _TestHost(preference: preference);
        addTearDown(host.dispose);
        host.content = const _ContentBody();
        host.side = null;
        await tester.pumpWidget(_app(host));
        host.setSide(const _SideProbe(label: 'column'));
        await tester.pump();
        if (preference == PircMotionPreference.reduced) {
          expect(tester.getSize(find.byKey(const Key('side'))).width, 400);
          expect(_sideLeft(tester), closeTo(900, 0.01));
          expect(_opacityOf(tester, const Key('side')), closeTo(0, 0.01));
          await tester.pump(const Duration(milliseconds: 75));
          expect(_opacityOf(tester, const Key('side')), closeTo(0.5, 0.03));
          expect(_sideLeft(tester), closeTo(900, 0.01));
          await tester.pumpAndSettle();
          expect(_opacityOf(tester, const Key('side')), closeTo(1, 0.01));

          host.setSide(null);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 75));
          expect(tester.getSize(find.byKey(const Key('side'))).width, 400);
          expect(_opacityOf(tester, const Key('side')), closeTo(0.5, 0.03));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('side')), findsNothing);
        } else {
          expect(tester.getSize(find.byKey(const Key('side'))).width, 400);
          expect(_opacityOf(tester, const Key('side')), closeTo(1, 0.01));
          expect(_sideLeft(tester), closeTo(900, 0.01));
          host.setSide(null);
          await tester.pump();
          expect(find.byKey(const Key('side')), findsNothing);
        }
      }
    });
  });

  group('full page side and sideFullPage', () {
    testWidgets('compact and portrait Work stay full page', (tester) async {
      for (final width in [375.0, 700.0]) {
        await _size(tester, width);
        final host = _TestHost(sideFullPage: true);
        addTearDown(host.dispose);
        host.content = _ContentBody(onTap: host.tapContent);
        host.side = _SideBody(onTap: host.tapSide);
        await tester.pumpWidget(_app(host));
        await tester.pumpAndSettle();
        expect(find.byKey(PircSideKeys.scrim), findsNothing);
        expect(find.byKey(PircSideKeys.barrier), findsNothing);
        expect(find.byKey(const Key('side')), findsOneWidget);
        final sideRect = tester.getRect(find.byKey(const Key('side-body')));
        expect(sideRect.width, closeTo(width == 375 ? 375 : width - 76 - 1, 1));
        if (width == 375) {
          expect(find.byType(NavigationBar), findsOneWidget);
        } else {
          expect(find.byType(NavigationBar), findsNothing);
          expect(find.text('Chat'), findsOneWidget);
        }
        await _tapContent(tester);
        await tester.pump();
        expect(host.contentTaps, 0);
        if (width == 375 &&
            find
                .byKey(const Key('side-tap'))
                .hitTestable()
                .evaluate()
                .isNotEmpty) {
          await _tapSide(tester);
          await tester.pump();
        }
        host.setSide(null);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('side')), findsNothing);
        await tester.tap(find.byKey(const Key('content-tap')));
        await tester.pump();
        expect(host.contentTaps, 1);
      }
    });

    testWidgets('sideFullPage is ignored in landscape and desktop', (
      tester,
    ) async {
      for (final width in [1000.0, 1300.0]) {
        await _size(tester, width);
        final host = _TestHost(sideFullPage: true);
        addTearDown(host.dispose);
        host.side = const _SideProbe(label: 'work');
        await tester.pumpWidget(_app(host));
        await tester.pumpAndSettle();
        if (width == 1000) {
          expect(find.byKey(const Key('content-body')), findsNothing);
          expect(
            tester.getSize(find.byKey(const Key('side'))).width,
            closeTo(602, 1),
          );
        } else {
          expect(find.byKey(const Key('content-body')), findsOneWidget);
          expect(tester.getSize(find.byKey(const Key('side'))).width, 400);
        }
      }
    });
  });

  group('state across layouts', () {
    testWidgets(
      '700 to 1000 to 1300 to 700 keeps content and side state, text and scroll',
      (tester) async {
        await _size(tester, 700);
        final host = _TestHost();
        addTearDown(host.dispose);
        host.content = _ContentBody();
        host.side = null;
        await tester.pumpWidget(_app(host));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('content-field')),
          'kept draft',
        );
        await tester.pump();
        await tester.drag(
          find.byKey(const Key('content-list')),
          const Offset(0, -320),
        );
        await tester.pumpAndSettle();
        final contentState = tester.state<_ContentBodyState>(
          find.byType(_ContentBody, skipOffstage: false),
        );
        final contentOffset = contentState.scroll.offset;
        expect(contentOffset, greaterThan(0));
        final selection = contentState.text.selection;
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        host.setSide(const _SideBody());
        await tester.pumpAndSettle();
        final sideState = tester.state<_SideBodyState>(
          find.byType(_SideBody, skipOffstage: false),
        );
        await tester.enterText(
          find.byKey(const Key('side-field')),
          'side draft',
        );
        await tester.pump();
        await tester.drag(
          find.byKey(const Key('side-list')),
          const Offset(0, -260),
        );
        await tester.pumpAndSettle();
        final sideOffset = sideState.scroll.offset;
        expect(sideOffset, greaterThan(0));

        for (final width in [1000.0, 1300.0, 700.0]) {
          await _size(tester, width);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$width');
          expect(
            identical(
              contentState,
              tester.state<_ContentBodyState>(
                find.byType(_ContentBody, skipOffstage: false),
              ),
            ),
            isTrue,
            reason: '$width content state',
          );
          expect(
            identical(
              sideState,
              tester.state<_SideBodyState>(
                find.byType(_SideBody, skipOffstage: false),
              ),
            ),
            isTrue,
            reason: '$width side state',
          );
          expect(contentState.text.text, 'kept draft', reason: '$width');
          expect(contentState.text.selection, selection, reason: '$width');
          expect(contentState.scroll.offset, contentOffset, reason: '$width');
          expect(sideState.text.text, 'side draft', reason: '$width');
          expect(sideState.scroll.offset, sideOffset, reason: '$width');
          expect(
            find.byKey(const Key('side'), skipOffstage: false),
            findsOneWidget,
            reason: '$width side',
          );
        }
        expect(find.byKey(PircSideKeys.panel), findsOneWidget);
        expect(find.byKey(const Key('side')), findsOneWidget);
      },
    );
  });
}
