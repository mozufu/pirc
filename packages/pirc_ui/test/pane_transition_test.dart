import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

const _destinations = [
  PircDestination(icon: Icons.chat_bubble_outline, label: 'Chat', badge: 3),
  PircDestination(icon: Icons.work_outline, label: 'Work'),
  PircDestination(icon: Icons.notifications_none, label: 'Activity'),
  PircDestination(icon: Icons.calendar_today_outlined, label: 'Calendar'),
];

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

class _ContentBody extends StatefulWidget {
  const _ContentBody({
    super.key,
    required this.id,
    this.childKey,
    this.withAnchor = false,
  });

  final String id;
  final Key? childKey;
  final bool withAnchor;

  @override
  State<_ContentBody> createState() => _ContentBodyState();
}

class _ContentBodyState extends State<_ContentBody> {
  int taps = 0;

  @override
  Widget build(BuildContext context) => Material(
    key: ValueKey(widget.id),
    child: Column(
      children: [
        if (widget.withAnchor)
          const PircPaneAnchor(
            potId: 'p1',
            role: PircPaneAnchorRole.header,
            child: SizedBox(key: Key('header-avatar'), width: 40, height: 40),
          ),
        TextField(key: Key('draft-${widget.id}')),
        TextButton(
          key: Key('content-tap-${widget.id}'),
          onPressed: () {
            setState(() => taps++);
          },
          child: Text('${widget.id}: $taps'),
        ),
        Expanded(child: SizedBox(key: widget.childKey)),
      ],
    ),
  );
}

Widget _app({
  String? open,
  Brightness brightness = Brightness.light,
  PircMotionPreference preference = PircMotionPreference.system,
  bool systemReduced = false,
  PircPaneController? controller,
  bool canGoBack = false,
  VoidCallback? onBack,
  VoidCallback? onListTap,
  bool withAnchor = false,
  Key? contentChildKey,
  Widget? side,
  Widget? customContent,
  WidgetBuilder? backPreview,
}) => MaterialApp(
  theme: PircTheme.of(brightness),
  home: Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        disableAnimations:
            systemReduced || MediaQuery.disableAnimationsOf(context),
      ),
      child: PircMotionScope(
        preference: preference,
        child: AdaptiveScaffold(
          destinations: _destinations,
          selectedIndex: 0,
          onDestinationSelected: (_) {},
          list: _ListBody(onTap: onListTap),
          content: open == null
              ? null
              : customContent ??
                    _ContentBody(
                      key: ValueKey(open),
                      id: open,
                      childKey: contentChildKey,
                      withAnchor: withAnchor,
                    ),
          side: side,
          placeholder: const Center(child: Text('Nothing open')),
          canGoBack: canGoBack,
          onBack: onBack,
          backPreview: backPreview,
          paneController: controller,
        ),
      ),
    ),
  ),
);

Future<void> _size(WidgetTester tester, double width) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 800);
  await tester.pump();
}

double _dx(WidgetTester tester, Key key) =>
    tester.getTopLeft(find.byKey(key)).dx;

double _scrimAmount(WidgetTester tester, Brightness brightness) {
  final box = tester.widget<ColoredBox>(find.byKey(PircPaneKeys.scrim));
  final token = PircColorTokens(PircTheme.colors(brightness))['scrim.push'];
  return (box.color.a / token.a).clamp(0.0, 2.0);
}

double _ancestorOpacity(WidgetTester tester, Key key) {
  final opacity = tester.widget<Opacity>(
    find.ancestor(of: find.byKey(key), matching: find.byType(Opacity)).first,
  );
  return opacity.opacity;
}

void main() {
  tearDown(() {
    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.views;
    for (final v in view) {
      v.resetPhysicalSize();
      v.resetDevicePixelRatio();
    }
  });

  testWidgets(
    '375 enter: content enters from +100%, list retreats and scrims',
    (tester) async {
      await _size(tester, 375);
      await tester.pumpWidget(_app());
      await tester.pumpWidget(_app(open: 'A'));
      await tester.pump(const Duration(milliseconds: 150));
      final progress = PircMotion.enterCurve.transform(0.5);
      expect(
        _dx(tester, const Key('draft-A')),
        closeTo((1 - progress) * 375, 0.2),
      );
      expect(
        _dx(tester, const Key('list')),
        closeTo(-0.26 * progress * 375, 0.2),
      );
      expect(_scrimAmount(tester, Brightness.light), closeTo(progress, 0.01));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
      expect(find.byKey(const Key('list')), findsNothing);
      expect(_scrimAmount(tester, Brightness.light), closeTo(1, 0.01));
    },
  );

  testWidgets('700 enter: pane starts after rail, list moves -26% of body', (
    tester,
  ) async {
    await _size(tester, 700);
    await tester.pumpWidget(_app());
    await tester.pumpWidget(_app(open: 'A'));
    await tester.pump(const Duration(milliseconds: 150));
    final progress = PircMotion.enterCurve.transform(0.5);
    const left = 76 + 1;
    const width = 700 - 76 - 1;
    expect(
      _dx(tester, const Key('draft-A')),
      closeTo(left + (1 - progress) * width, 0.2),
    );
    expect(
      _dx(tester, const Key('list')),
      closeTo(left - 0.26 * progress * width, 0.2),
    );
    await tester.pumpAndSettle();
    expect(_dx(tester, const Key('draft-A')), closeTo(left, 0.01));
  });

  testWidgets('375 exit: content leaves right, exiting is inert, list returns', (
    tester,
  ) async {
    await _size(tester, 375);
    var exitedTaps = 0;
    var listTaps = 0;
    await tester.pumpWidget(_app(open: 'A', onListTap: () => listTaps++));
    await tester.pumpAndSettle();
    // Put a tap counter in the exiting content by tapping once before exit.
    await tester.tap(find.byKey(const Key('content-tap-A')));
    await tester.pump();
    expect(find.text('A: 1'), findsOneWidget);

    await tester.pumpWidget(_app(open: null, onListTap: () => listTaps++));
    await tester.pump(const Duration(milliseconds: 100));
    final progress = PircMotion.exitCurve.transform(0.5);
    expect(_dx(tester, const Key('draft-A')), closeTo(progress * 375, 0.2));
    expect(
      _dx(tester, const Key('list')),
      closeTo(-0.26 * (1 - progress) * 375, 0.2),
      reason: 'list returns from -26% to 0',
    );
    expect(_scrimAmount(tester, Brightness.light), closeTo(1 - progress, 0.01));
    // The exiting content ignores input and does not pass through to the list.
    final center = tester.getCenter(find.byKey(const Key('content-tap-A')));
    await tester.tapAt(center);
    expect(find.text('A: 1'), findsOneWidget);
    expect(listTaps, 0);
    await tester.tapAt(const Offset(20, 20));
    expect(listTaps, 0);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('draft-A')), findsNothing);
    expect(find.byKey(const Key('list')), findsOneWidget);
    expect(exitedTaps, 0);
  });

  testWidgets('dark scrim uses scrim.push token', (tester) async {
    await _size(tester, 375);
    await tester.pumpWidget(_app(brightness: Brightness.dark));
    await tester.pumpWidget(_app(open: 'A', brightness: Brightness.dark));
    await tester.pumpAndSettle();
    final token = PircColorTokens(
      PircTheme.colors(Brightness.dark),
    )['scrim.push'];
    final box = tester.widget<ColoredBox>(find.byKey(PircPaneKeys.scrim));
    expect(box.color.a, closeTo(token.a, 0.001));
    expect(token.a, closeTo(0.30, 0.01));
  });

  testWidgets('1000 cross-fades content locally over fast without slide', (
    tester,
  ) async {
    await _size(tester, 1000);
    await tester.pumpWidget(_app(open: 'A'));
    await tester.pumpAndSettle();
    final left = _dx(tester, const Key('draft-A'));
    await tester.pumpWidget(_app(open: 'B'));
    await tester.pump(const Duration(milliseconds: 75));
    final eased = PircMotion.ease.transform(0.5);
    expect(_dx(tester, const Key('draft-B')), closeTo(left, 0.01));
    expect(
      _ancestorOpacity(tester, const Key('draft-A')),
      closeTo(1 - eased, 0.02),
    );
    expect(
      _ancestorOpacity(tester, const Key('draft-B')),
      closeTo(eased, 0.02),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('draft-A')), findsNothing);
    expect(_dx(tester, const Key('draft-B')), closeTo(left, 0.01));
  });

  testWidgets('1300 content cross-fade keeps list and content width', (
    tester,
  ) async {
    await _size(tester, 1300);
    await tester.pumpWidget(_app(open: 'A'));
    await tester.pumpAndSettle();
    final width = tester.getSize(find.byKey(const Key('draft-A'))).width;
    await tester.pumpWidget(_app(open: 'B'));
    await tester.pump(const Duration(milliseconds: 75));
    expect(find.byKey(const Key('draft-A')), findsOneWidget);
    expect(find.byKey(const Key('draft-B')), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('draft-A')), findsNothing);
    expect(tester.getSize(find.byKey(const Key('draft-B'))).width, width);
  });

  testWidgets('A→B→A mid-flight reverse converges without remounting A', (
    tester,
  ) async {
    await _size(tester, 375);
    await tester.pumpWidget(_app(open: 'A'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('draft-A')), 'kept');
    await tester.pumpWidget(_app(open: 'B'));
    await tester.pump(const Duration(milliseconds: 90));
    expect(find.byKey(const Key('draft-A')), findsOneWidget);
    expect(find.byKey(const Key('draft-B')), findsOneWidget);
    await tester.pumpWidget(_app(open: 'A'));
    await tester.pump(const Duration(milliseconds: 40));
    expect(tester.takeException(), isNull);
    expect(find.text('kept'), findsOneWidget);
    expect(find.byKey(const Key('draft-B')), findsOneWidget);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('kept'), findsOneWidget);
    expect(find.byKey(const Key('draft-B')), findsNothing);
    expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
  });

  testWidgets('cold start with null content shows the tappable list', (
    tester,
  ) async {
    for (final preference in [
      PircMotionPreference.system,
      PircMotionPreference.reduced,
      PircMotionPreference.off,
    ]) {
      for (final width in [375.0, 700.0]) {
        await _size(tester, width);
        var taps = 0;
        await tester.pumpWidget(
          _app(preference: preference, onListTap: () => taps++),
        );
        expect(
          find.byKey(const Key('list')),
          findsOneWidget,
          reason: '$preference $width list',
        );
        expect(
          find.byKey(const Key('draft-A')),
          findsNothing,
          reason: '$preference $width no content',
        );
        expect(find.text('Nothing open'), findsNothing);
        final itemLeft = width >= 600 ? 77.0 : 0.0;
        expect(
          _dx(tester, const Key('list')),
          closeTo(itemLeft, 0.01),
          reason: '$preference $width list position',
        );
        await tester.tap(find.byKey(const Key('list-item-0')));
        expect(taps, 1, reason: '$preference $width list tap');
      }
    }
  });

  testWidgets(
    'first enter frame paints the list and exposes both start anchors',
    (tester) async {
      await _size(tester, 375);
      final controller = PircPaneController();
      var listTaps = 0;
      await tester.pumpWidget(
        _app(controller: controller, onListTap: () => listTaps++),
      );
      await tester.pumpAndSettle();
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.list),
        tester.getRect(find.byKey(const Key('list-avatar'))),
      );
      await tester.pumpWidget(
        _app(
          open: 'A',
          withAnchor: true,
          controller: controller,
          onListTap: () => listTaps++,
        ),
      );
      // First frame: nothing is empty; the list remains painted at rest and
      // the incoming header is at +100%, but both endpoint anchors exist.
      expect(find.byKey(const Key('list')), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const Key('list'))).height,
        greaterThan(0),
      );
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.list),
        tester.getRect(find.byKey(const Key('list-avatar'))),
      );
      final header = tester.getRect(find.byKey(const Key('header-avatar')));
      expect(header.left, greaterThanOrEqualTo(375));
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.header),
        header,
      );
      // The painted list is inert while the page enters.
      await tester.tap(
        find.byKey(const Key('list-item-0')),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(listTaps, 0);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('list')), findsNothing);
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.list),
        isNull,
      );
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.header),
        tester.getRect(find.byKey(const Key('header-avatar'))),
      );
      controller.dispose();
    },
  );

  testWidgets(
    'reduced enter paints the list on the first frame and exposes its anchor',
    (tester) async {
      await _size(tester, 375);
      final controller = PircPaneController();
      await tester.pumpWidget(
        _app(preference: PircMotionPreference.reduced, controller: controller),
      );
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        _app(
          open: 'A',
          withAnchor: true,
          preference: PircMotionPreference.reduced,
          controller: controller,
        ),
      );
      expect(find.byKey(const Key('list')), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const Key('list'))).height,
        greaterThan(0),
      );
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.list),
        tester.getRect(find.byKey(const Key('list-avatar'))),
      );
      await tester.pump(const Duration(milliseconds: 75));
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.header),
        tester.getRect(find.byKey(const Key('header-avatar'))),
      );
      await tester.pumpAndSettle();
      controller.dispose();
    },
  );

  testWidgets('content→null mid-enter reverses to the list', (tester) async {
    await _size(tester, 375);
    await tester.pumpWidget(_app());
    await tester.pumpWidget(_app(open: 'A'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(_app());
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('draft-A')), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('draft-A')), findsNothing);
    expect(find.byKey(const Key('list')), findsOneWidget);
    expect(_dx(tester, const Key('list')), closeTo(0, 0.01));
  });

  testWidgets('exiting to null under reduced and off shows the tappable list', (
    tester,
  ) async {
    for (final preference in [
      PircMotionPreference.reduced,
      PircMotionPreference.off,
    ]) {
      await _size(tester, 375);
      var listTaps = 0;
      await tester.pumpWidget(
        _app(open: 'A', preference: preference, onListTap: () => listTaps++),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('draft-A')), findsOneWidget);
      await tester.pumpWidget(
        _app(preference: preference, onListTap: () => listTaps++),
      );
      if (preference == PircMotionPreference.reduced) {
        await tester.pump(const Duration(milliseconds: 75));
        expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
        expect(
          _ancestorOpacity(tester, const Key('draft-A')),
          closeTo(0.5, 0.03),
        );
      } else {
        expect(find.byKey(const Key('draft-A')), findsNothing);
      }
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('draft-A')), findsNothing);
      expect(find.byKey(const Key('list')), findsOneWidget);
      expect(_dx(tester, const Key('list')), closeTo(0, 0.01));
      await tester.tap(find.byKey(const Key('list-item-0')));
      await tester.pump();
      expect(listTaps, 1, reason: '$preference list tap after exit');
    }
  });

  testWidgets(
    'normal back to a previous content destination exits, not pushes',
    (tester) async {
      await _size(tester, 375);
      await tester.pumpWidget(_app(open: 'A'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(_app(open: 'B'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(_app(open: 'A'));
      await tester.pump(const Duration(milliseconds: 100));
      final progress = PircMotion.exitCurve.transform(0.5);
      expect(_dx(tester, const Key('draft-B')), closeTo(progress * 375, 0.2));
      expect(
        _dx(tester, const Key('draft-A')),
        closeTo(-0.26 * (1 - progress) * 375, 0.2),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('draft-B')), findsNothing);
      expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
    },
  );

  testWidgets(
    'hardware back from a cold deep link uses the previous backPreview destination as BACK',
    (tester) async {
      await _size(tester, 375);
      var previewBuilds = 0;
      Widget preview(BuildContext context) {
        previewBuilds++;
        return const _ContentBody(key: ValueKey('project'), id: 'project');
      }

      await tester.pumpWidget(_app(open: 'B', backPreview: preview));
      await tester.pumpAndSettle();
      expect(previewBuilds, 0, reason: 'no preview is built while settled');

      // Hardware Back navigates directly to a destination never visited in
      // this tab; it is identified by the previous build's backPreview key.
      await tester.pumpWidget(_app(open: 'project', backPreview: preview));
      await tester.pump(const Duration(milliseconds: 100));
      final progress = PircMotion.exitCurve.transform(0.5);
      expect(previewBuilds, 1);
      expect(_dx(tester, const Key('draft-B')), closeTo(progress * 375, 0.2));
      expect(
        _dx(tester, const Key('draft-project')),
        closeTo(-0.26 * (1 - progress) * 375, 0.2),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('draft-B')), findsNothing);
      expect(_dx(tester, const Key('draft-project')), closeTo(0, 0.01));
    },
  );

  testWidgets('back B→A→B mid-flight reverses toward B', (tester) async {
    await _size(tester, 375);
    await tester.pumpWidget(_app(open: 'A'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_app(open: 'B'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_app(open: 'A'));
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byKey(const Key('draft-A')), findsOneWidget);
    await tester.pumpWidget(_app(open: 'B'));
    await tester.pump(const Duration(milliseconds: 40));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('draft-B')), findsOneWidget);
    expect(find.byKey(const Key('draft-A')), findsNothing);
    expect(_dx(tester, const Key('draft-B')), closeTo(0, 0.01));
  });

  testWidgets('exiting content is excluded from semantics and focus', (
    tester,
  ) async {
    await _size(tester, 375);
    await tester.pumpWidget(_app(open: 'A'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('draft-A')));
    await tester.pump();
    final focused = FocusManager.instance.primaryFocus;
    expect(focused, isNotNull);
    await tester.pumpWidget(_app(open: null));
    await tester.pump(const Duration(milliseconds: 80));
    final excluded = tester
        .widgetList<ExcludeSemantics>(
          find.ancestor(
            of: find.byKey(const Key('content-tap-A')),
            matching: find.byType(ExcludeSemantics),
          ),
        )
        .any((e) => e.excluding);
    expect(
      excluded,
      isTrue,
      reason: 'exiting content is hidden from semantics',
    );
    await tester.tap(find.byKey(const Key('draft-A')), warnIfMissed: false);
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus,
      isNot(same(focused)),
      reason: 'exiting content cannot keep or take focus',
    );
    await tester.pumpAndSettle();
  });

  testWidgets('updating same content key does not replay the transition', (
    tester,
  ) async {
    await _size(tester, 375);
    final controller = PircPaneController();
    await tester.pumpWidget(_app(open: 'A', controller: controller));
    await tester.pumpAndSettle();
    expect(controller.phase, PircPanePhase.idle);
    expect(controller.progress, 1);
    await tester.pumpWidget(_app(open: 'A', controller: controller));
    await tester.pump(const Duration(milliseconds: 50));
    expect(controller.phase, PircPanePhase.idle);
    expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
    controller.dispose();
  });

  testWidgets('reduced motion fades without offset during enter and exit', (
    tester,
  ) async {
    await _size(tester, 375);
    await tester.pumpWidget(_app(preference: PircMotionPreference.reduced));
    await tester.pumpWidget(
      _app(open: 'A', preference: PircMotionPreference.reduced),
    );
    await tester.pump(const Duration(milliseconds: 75));
    expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
    expect(_dx(tester, const Key('list')), closeTo(0, 0.01));
    expect(_ancestorOpacity(tester, const Key('draft-A')), closeTo(0.5, 0.03));
    await tester.pumpAndSettle();
    expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
    expect(_ancestorOpacity(tester, const Key('draft-A')), closeTo(1, 0.01));
    await tester.pumpWidget(_app(preference: PircMotionPreference.reduced));
    await tester.pump(const Duration(milliseconds: 75));
    expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('draft-A')), findsNothing);
  });

  testWidgets(
    'system disableAnimations uses the full 150ms reduced fade for push and pop',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await _size(tester, 375);
      expect(SemanticsBinding.instance.disableAnimations, isTrue);
      final controller = PircPaneController();
      await tester.pumpWidget(
        _app(preference: PircMotionPreference.full, controller: controller),
      );
      await tester.pumpAndSettle();
      // Push with app preference full, reduced only by the real system flag.
      await tester.pumpWidget(
        _app(
          open: 'A',
          preference: PircMotionPreference.full,
          controller: controller,
        ),
      );
      await tester.pump(const Duration(milliseconds: 75));
      expect(controller.phase, PircPanePhase.forward);
      expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
      expect(_dx(tester, const Key('list')), closeTo(0, 0.01));
      expect(
        _ancestorOpacity(tester, const Key('draft-A')),
        closeTo(0.5, 0.05),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(controller.phase, PircPanePhase.idle);
      expect(_ancestorOpacity(tester, const Key('draft-A')), closeTo(1, 0.01));
      expect(find.byKey(const Key('list')), findsNothing);

      // Pop with the same real system flag: fade, no translation.
      await tester.pumpWidget(
        _app(preference: PircMotionPreference.full, controller: controller),
      );
      await tester.pump(const Duration(milliseconds: 75));
      expect(controller.phase, PircPanePhase.back);
      expect(find.byKey(const Key('draft-A')), findsOneWidget);
      expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
      expect(
        _ancestorOpacity(tester, const Key('draft-A')),
        closeTo(0.5, 0.05),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(controller.phase, PircPanePhase.idle);
      expect(find.byKey(const Key('draft-A')), findsNothing);
      expect(find.byKey(const Key('list')), findsOneWidget);
      controller.dispose();
    },
  );

  testWidgets('system reduced motion overrides app full preference', (
    tester,
  ) async {
    await _size(tester, 375);
    await tester.pumpWidget(
      _app(preference: PircMotionPreference.full, systemReduced: true),
    );
    await tester.pumpWidget(
      _app(
        open: 'A',
        preference: PircMotionPreference.full,
        systemReduced: true,
      ),
    );
    await tester.pump(const Duration(milliseconds: 75));
    expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
    await tester.pumpAndSettle();
  });

  testWidgets('off preference reaches the end state immediately', (
    tester,
  ) async {
    await _size(tester, 375);
    await tester.pumpWidget(_app(preference: PircMotionPreference.off));
    await tester.pumpWidget(
      _app(open: 'A', preference: PircMotionPreference.off),
    );
    expect(find.byKey(const Key('draft-A')), findsOneWidget);
    expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
    expect(find.byKey(const Key('list')), findsNothing);
    await tester.pumpWidget(_app(preference: PircMotionPreference.off));
    expect(find.byKey(const Key('draft-A')), findsNothing);
    expect(find.byKey(const Key('list')), findsOneWidget);
  });

  testWidgets('live motion change midway finishes toward the end state', (
    tester,
  ) async {
    await _size(tester, 375);
    await tester.pumpWidget(_app());
    await tester.pumpWidget(_app(open: 'A'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(
      _app(open: 'A', preference: PircMotionPreference.reduced),
    );
    await tester.pump(const Duration(milliseconds: 75));
    expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
    await tester.pumpAndSettle();
    expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
    expect(find.byKey(const Key('list')), findsNothing);
  });

  testWidgets('resize crosses breakpoints without remounting content or list', (
    tester,
  ) async {
    await _size(tester, 1300);
    await tester.pumpWidget(_app(open: 'A'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('draft-A')), 'kept');
    final listState = tester.state<ScrollableState>(
      find.descendant(
        of: find.byKey(const Key('list')),
        matching: find.byType(Scrollable),
      ),
    );
    for (final width in [
      599.0,
      600.0,
      700.0,
      899.0,
      900.0,
      1000.0,
      1199.0,
      1200.0,
      1300.0,
    ]) {
      await _size(tester, width);
      expect(find.text('kept'), findsOneWidget, reason: '$width');
      expect(tester.takeException(), isNull, reason: '$width');
    }
    final after = tester.state<ScrollableState>(
      find.descendant(
        of: find.byKey(const Key('list')),
        matching: find.byType(Scrollable),
      ),
    );
    expect(identical(after, listState), isTrue);
  });

  testWidgets('controller exposes progress, direction and initial deep link', (
    tester,
  ) async {
    await _size(tester, 375);
    final controller = PircPaneController();
    await tester.pumpWidget(
      _app(open: 'A', controller: controller, withAnchor: true),
    );
    expect(controller.phase, PircPanePhase.idle);
    expect(controller.progress, 1);
    expect(controller.direction, PircPaneDirection.forward);
    expect(_dx(tester, const Key('draft-A')), closeTo(0, 0.01));
    final header = controller.anchorRect(
      potId: 'p1',
      role: PircPaneAnchorRole.header,
    );
    expect(header, tester.getRect(find.byKey(const Key('header-avatar'))));
    expect(
      controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.list),
      isNull,
    );
    await tester.pumpWidget(_app(controller: controller));
    await tester.pumpAndSettle();
    final list = controller.anchorRect(
      potId: 'p1',
      role: PircPaneAnchorRole.list,
    );
    expect(list, tester.getRect(find.byKey(const Key('list-avatar'))));
    expect(
      controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.header),
      isNull,
    );
    controller.dispose();
  });

  testWidgets(
    'profile anchor in the portrait side pane is visible only when shown',
    (tester) async {
      await _size(tester, 700);
      final controller = PircPaneController();
      const profileAnchor = PircPaneAnchor(
        potId: 'p1',
        role: PircPaneAnchorRole.profile,
        child: SizedBox(key: Key('profile-avatar'), width: 48, height: 48),
      );
      await tester.pumpWidget(
        _app(
          open: 'A',
          controller: controller,
          side: const Material(child: Center(child: profileAnchor)),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.profile),
        tester.getRect(find.byKey(const Key('profile-avatar'))),
      );
      await tester.pumpWidget(_app(open: 'A', controller: controller));
      await tester.pumpAndSettle();
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.profile),
        isNull,
      );
      controller.dispose();
    },
  );

  testWidgets(
    'compact full-page side occludes header anchor; visible headers stay usable',
    (tester) async {
      const profileAnchor = PircPaneAnchor(
        potId: 'p1',
        role: PircPaneAnchorRole.profile,
        child: SizedBox(key: Key('profile-avatar'), width: 44, height: 44),
      );
      final side = Material(child: Center(child: profileAnchor));
      final controller = PircPaneController();

      // 375: the side is a full page and covers the conversation (and header).
      await _size(tester, 375);
      await tester.pumpWidget(
        _app(open: 'A', withAnchor: true, side: side, controller: controller),
      );
      await tester.pumpAndSettle();
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.header),
        isNull,
      );
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.profile),
        tester.getRect(find.byKey(const Key('profile-avatar'))),
      );
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.list),
        isNull,
      );
      // Without the overlay the header is visible again at the same size.
      await tester.pumpWidget(
        _app(open: 'A', withAnchor: true, controller: controller),
      );
      await tester.pumpAndSettle();
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.header),
        tester.getRect(find.byKey(const Key('header-avatar'))),
      );

      // 700: the 440 side overlays the right edge; the header on the left stays
      // visible and usable, as does the profile endpoint in the side.
      await _size(tester, 700);
      await tester.pumpWidget(
        _app(open: 'A', withAnchor: true, side: side, controller: controller),
      );
      await tester.pumpAndSettle();
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.header),
        tester.getRect(find.byKey(const Key('header-avatar'))),
      );
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.profile),
        tester.getRect(find.byKey(const Key('profile-avatar'))),
      );

      // 1300: both the content header and the side/profile remain visible.
      await _size(tester, 1300);
      await tester.pumpWidget(
        _app(open: 'A', withAnchor: true, side: side, controller: controller),
      );
      await tester.pumpAndSettle();
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.header),
        tester.getRect(find.byKey(const Key('header-avatar'))),
      );
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.profile),
        tester.getRect(find.byKey(const Key('profile-avatar'))),
      );
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.list),
        tester.getRect(find.byKey(const Key('list-avatar'))),
      );
      controller.dispose();
    },
  );

  testWidgets(
    'compact full-page side overlay makes the covered content inert',
    (tester) async {
      await _size(tester, 375);
      final controller = PircPaneController();
      const side = Align(
        alignment: Alignment.topRight,
        child: PircPaneAnchor(
          potId: 'p1',
          role: PircPaneAnchorRole.profile,
          child: SizedBox(key: Key('profile-avatar'), width: 44, height: 44),
        ),
      );
      await tester.pumpWidget(
        _app(open: 'A', withAnchor: true, side: side, controller: controller),
      );
      await tester.pumpAndSettle();
      final contentButton = find.byKey(const Key('content-tap-A'));
      final contentField = find.byKey(const Key('draft-A'));
      expect(contentButton, findsOneWidget);
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.header),
        isNull,
      );
      expect(
        tester
            .widgetList<IgnorePointer>(
              find.ancestor(
                of: contentButton,
                matching: find.byType(IgnorePointer),
              ),
            )
            .any((w) => w.ignoring),
        isTrue,
      );
      expect(
        tester
            .widgetList<ExcludeFocus>(
              find.ancestor(
                of: contentButton,
                matching: find.byType(ExcludeFocus),
              ),
            )
            .any((w) => w.excluding),
        isTrue,
      );
      expect(
        tester
            .widgetList<ExcludeSemantics>(
              find.ancestor(
                of: contentButton,
                matching: find.byType(ExcludeSemantics),
              ),
            )
            .any((w) => w.excluding),
        isTrue,
      );
      await tester.tapAt(tester.getCenter(contentButton));
      await tester.pump();
      expect(find.text('A: 0'), findsOneWidget);
      await tester.tapAt(tester.getCenter(contentField));
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus?.context;
      expect(
        focused?.findAncestorWidgetOfExactType<EditableText>(),
        isNull,
        reason: 'covered text field cannot be focused',
      );
      // Removing the overlay restores the same content state and interaction.
      await tester.pumpWidget(
        _app(open: 'A', withAnchor: true, controller: controller),
      );
      await tester.pumpAndSettle();
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.header),
        tester.getRect(find.byKey(const Key('header-avatar'))),
      );
      await tester.tap(find.byKey(const Key('content-tap-A')));
      await tester.pump();
      expect(find.text('A: 1'), findsOneWidget);
      controller.dispose();
    },
  );

  testWidgets(
    'anchorRect drops an anchor clipped by its local scroll viewport',
    (tester) async {
      await _size(tester, 375);
      final controller = PircPaneController();
      final scroll = ScrollController(initialScrollOffset: 60);
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        _app(
          open: 'A',
          controller: controller,
          customContent: Material(
            key: const ValueKey('A'),
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 375,
                height: 200,
                child: SingleChildScrollView(
                  key: const Key('anchor-scroll'),
                  controller: scroll,
                  child: Column(
                    children: [
                      const PircPaneAnchor(
                        potId: 'p1',
                        role: PircPaneAnchorRole.appearance,
                        child: SizedBox(
                          key: Key('cached-avatar'),
                          width: 40,
                          height: 40,
                        ),
                      ),
                      const SizedBox(height: 400),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Still mounted in the scroll content above the local viewport, clipped
      // completely outside it; the pane itself is visible.
      expect(find.byKey(const Key('cached-avatar')), findsOneWidget);
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.appearance),
        isNull,
      );
      scroll.jumpTo(0);
      await tester.pump();
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.appearance),
        tester.getRect(find.byKey(const Key('cached-avatar'))),
      );
      controller.dispose();
    },
  );

  testWidgets(
    'anchorRect keeps an off-display endpoint while content slides in',
    (tester) async {
      await _size(tester, 375);
      final controller = PircPaneController();
      await tester.pumpWidget(_app(controller: controller));
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        _app(open: 'A', withAnchor: true, controller: controller),
      );
      // First frame of the enter: the destination header is translated a full
      // pane width to the right, beyond the screen, but flight still needs it.
      final header = tester.getRect(find.byKey(const Key('header-avatar')));
      expect(header.left, greaterThanOrEqualTo(375));
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.header),
        header,
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.header),
        tester.getRect(find.byKey(const Key('header-avatar'))),
      );
      expect(
        controller.anchorRect(potId: 'p1', role: PircPaneAnchorRole.list),
        tester.getRect(find.byKey(const Key('list-avatar'))),
      );
      await tester.pumpAndSettle();
      controller.dispose();
    },
  );

  testWidgets('hidden IndexedStack branch and appearance role anchors', (
    tester,
  ) async {
    await _size(tester, 375);
    final visible = PircPaneController();
    final hidden = PircPaneController();
    Widget pane(PircPaneController controller, Key avatarKey) =>
        AdaptiveScaffold(
          destinations: _destinations,
          selectedIndex: 0,
          onDestinationSelected: (_) {},
          list: const _ListBody(),
          content: Material(
            key: const ValueKey('A'),
            child: PircPaneAnchor(
              potId: 'p1',
              role: PircPaneAnchorRole.appearance,
              child: SizedBox(key: avatarKey, width: 40, height: 40),
            ),
          ),
          paneController: controller,
        );
    await tester.pumpWidget(
      MaterialApp(
        theme: PircTheme.of(Brightness.light),
        home: IndexedStack(
          index: 0,
          children: [
            pane(visible, const Key('visible-appearance')),
            pane(hidden, const Key('hidden-appearance')),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      visible.anchorRect(potId: 'p1', role: PircPaneAnchorRole.appearance),
      tester.getRect(find.byKey(const Key('visible-appearance'))),
    );
    expect(
      hidden.anchorRect(potId: 'p1', role: PircPaneAnchorRole.appearance),
      isNull,
    );
    visible.dispose();
    hidden.dispose();
  });
}
