import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

const _destinations = [
  PircDestination(icon: Icons.chat_bubble_outline, label: 'Chat'),
  PircDestination(icon: Icons.work_outline, label: 'Work'),
];

const _listAvatarRect = Rect.fromLTWH(16, 16, 48, 48);

Rect _destinationRect(PircPaneAnchorRole role) => switch (role) {
  PircPaneAnchorRole.appearance => const Rect.fromLTWH(100, 20, 48, 48),
  _ => const Rect.fromLTWH(100, 20, 36, 36),
};

class _FlightList extends StatelessWidget {
  const _FlightList({
    required this.potId,
    required this.withAnchor,
    this.scrolled = false,
  });

  final String potId;
  final bool withAnchor;
  final bool scrolled;

  @override
  Widget build(BuildContext context) => ListView.builder(
    key: const Key('list'),
    itemCount: 100,
    itemBuilder: (_, i) {
      if (i == 0 && !scrolled) {
        return SizedBox(
          height: 80,
          child: Stack(
            children: [
              if (withAnchor)
                Positioned(
                  left: 16,
                  top: 16,
                  child: PircPaneAnchor(
                    potId: potId,
                    role: PircPaneAnchorRole.list,
                    flightBuilder: (_) => const SizedBox(
                      key: Key('shuttle-list'),
                      width: 48,
                      height: 48,
                    ),
                    child: const SizedBox(
                      key: Key('list-avatar'),
                      width: 48,
                      height: 48,
                    ),
                  ),
                ),
            ],
          ),
        );
      }
      return SizedBox(height: 48, child: Text('row $i'));
    },
  );
}

class _FlightContent extends StatelessWidget {
  const _FlightContent({
    super.key,
    required this.id,
    required this.potId,
    required this.role,
    required this.withAnchor,
  });

  final String id;
  final String potId;
  final PircPaneAnchorRole role;
  final bool withAnchor;

  @override
  Widget build(BuildContext context) {
    final rect = _destinationRect(role);
    return Material(
      key: ValueKey(id),
      child: Stack(
        children: [
          if (withAnchor)
            Positioned(
              left: rect.left,
              top: rect.top,
              width: rect.width,
              height: rect.height,
              child: PircPaneAnchor(
                potId: potId,
                role: role,
                flightBuilder: (_) => SizedBox(
                  key: Key('shuttle-${role.name}'),
                  width: rect.width,
                  height: rect.height,
                ),
                child: SizedBox(
                  key: Key('${role.name}-avatar'),
                  width: rect.width,
                  height: rect.height,
                ),
              ),
            ),
          Positioned(
            left: 220,
            top: 120,
            width: 140,
            child: TextField(key: Key('draft-$id')),
          ),
        ],
      ),
    );
  }
}

class _FlightSide extends StatelessWidget {
  const _FlightSide({required this.potId});

  final String potId;

  @override
  Widget build(BuildContext context) => Material(
    key: const Key('side'),
    child: Stack(
      children: [
        Positioned(
          left: 60,
          top: 60,
          width: 48,
          height: 48,
          child: PircPaneAnchor(
            potId: potId,
            role: PircPaneAnchorRole.profile,
            flightBuilder: (_) => const SizedBox(
              key: Key('shuttle-profile'),
              width: 48,
              height: 48,
            ),
            child: const SizedBox(
              key: Key('profile-avatar'),
              width: 48,
              height: 48,
            ),
          ),
        ),
      ],
    ),
  );
}

class _FlightHost extends StatefulWidget {
  const _FlightHost({super.key, required this.controller});

  final PircPaneController controller;

  @override
  State<_FlightHost> createState() => _FlightHostState();
}

class _FlightHostState extends State<_FlightHost> {
  String? open;
  String? backTo;
  bool backToSet = false;
  bool canGoBack = true;
  bool avatarMovement = true;
  bool systemReduced = false;
  bool sourceAnchor = true;
  bool listScrolled = false;
  bool destAnchor = true;
  String potId = 'p1';
  String listPotId = 'p1';
  bool showSide = false;
  bool sideFullPage = false;
  PircPaneAnchorRole contentRole = PircPaneAnchorRole.header;
  PircMotionPreference preference = PircMotionPreference.full;
  int backs = 0;
  int sideDismissals = 0;

  void update({
    String? Function()? open,
    String? Function()? backTo,
    bool? backToSet,
    bool? canGoBack,
    bool? avatarMovement,
    bool? systemReduced,
    bool? sourceAnchor,
    bool? listScrolled,
    bool? destAnchor,
    String? potId,
    String? listPotId,
    bool? showSide,
    bool? sideFullPage,
    PircPaneAnchorRole? contentRole,
    PircMotionPreference? preference,
  }) {
    setState(() {
      if (open != null) this.open = open();
      if (backTo != null) this.backTo = backTo();
      if (backToSet != null) this.backToSet = backToSet;
      if (canGoBack != null) this.canGoBack = canGoBack;
      if (avatarMovement != null) this.avatarMovement = avatarMovement;
      if (systemReduced != null) this.systemReduced = systemReduced;
      if (sourceAnchor != null) this.sourceAnchor = sourceAnchor;
      if (listScrolled != null) this.listScrolled = listScrolled;
      if (destAnchor != null) this.destAnchor = destAnchor;
      if (potId != null) this.potId = potId;
      if (listPotId != null) this.listPotId = listPotId;
      if (showSide != null) this.showSide = showSide;
      if (sideFullPage != null) this.sideFullPage = sideFullPage;
      if (contentRole != null) this.contentRole = contentRole;
      if (preference != null) this.preference = preference;
    });
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: PircTheme.of(Brightness.light),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: systemReduced),
        child: PircMotionScope(
          preference: preference,
          child: AdaptiveScaffold(
            destinations: _destinations,
            selectedIndex: 0,
            onDestinationSelected: (_) {},
            list: _FlightList(
              potId: listPotId,
              withAnchor: sourceAnchor,
              scrolled: listScrolled,
            ),
            content: open == null
                ? null
                : _FlightContent(
                    key: ValueKey(open),
                    id: open!,
                    potId: potId,
                    role: contentRole,
                    withAnchor: destAnchor,
                  ),
            side: showSide ? _FlightSide(potId: potId) : null,
            sideFullPage: sideFullPage,
            onSideDismiss: showSide
                ? () {
                    sideDismissals++;
                    setState(() => showSide = false);
                  }
                : null,
            canGoBack: canGoBack && open != null,
            onBack: canGoBack && open != null
                ? () {
                    backs++;
                    if (backToSet) setState(() => open = backTo);
                  }
                : null,
            paneController: widget.controller,
            avatarMovement: avatarMovement,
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

Future<_FlightHostState> _mountHost(
  WidgetTester tester, {
  double width = 375,
  bool open = false,
  PircMotionPreference preference = PircMotionPreference.full,
  bool avatarMovement = true,
  bool systemReduced = false,
  bool canGoBack = true,
  bool destAnchor = true,
  bool sourceAnchor = true,
  String potId = 'p1',
  PircPaneAnchorRole contentRole = PircPaneAnchorRole.header,
}) async {
  await _size(tester, width);
  final controller = PircPaneController();
  addTearDown(controller.dispose);
  final key = GlobalKey<_FlightHostState>();
  await tester.pumpWidget(_FlightHost(key: key, controller: controller));
  final state = key.currentState!;
  state.update(
    preference: preference,
    avatarMovement: avatarMovement,
    systemReduced: systemReduced,
    canGoBack: canGoBack,
    destAnchor: destAnchor,
    sourceAnchor: sourceAnchor,
    potId: potId,
    contentRole: contentRole,
  );
  await tester.pump();
  if (open) {
    state.update(open: () => 'A');
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();
  }
  return state;
}

PircPaneController _controller(WidgetTester tester) => tester
    .widget<AdaptiveScaffold>(find.byType(AdaptiveScaffold))
    .paneController!;

double _anchorOpacity(WidgetTester tester, Key key) => tester
    .widget<Opacity>(
      find.ancestor(of: find.byKey(key), matching: find.byType(Opacity)).first,
    )
    .opacity;

bool _anchorSemanticsExcluded(WidgetTester tester, Key key) => tester
    .widgetList<ExcludeSemantics>(
      find.ancestor(
        of: find.byKey(key),
        matching: find.byType(ExcludeSemantics),
      ),
    )
    .any((w) => w.excluding);

void main() {
  tearDown(() {
    final views = TestWidgetsFlutterBinding.instance.platformDispatcher.views;
    for (final v in views) {
      v.resetPhysicalSize();
      v.resetDevicePixelRatio();
    }
  });

  testWidgets('enter flies from the list avatar to the header over 340ms, '
      'hides originals and draws one shuttle', (tester) async {
    final state = await _mountHost(tester);
    final controller = _controller(tester);

    state.update(open: () => 'A');
    await tester.pump();
    await tester.pump();
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    expect(find.byKey(const Key('shuttle-header')), findsOneWidget);
    expect(_anchorOpacity(tester, const Key('list-avatar')), 0);
    expect(_anchorOpacity(tester, const Key('header-avatar')), 0);
    expect(
      _anchorSemanticsExcluded(tester, const Key('header-avatar')),
      isTrue,
    );
    expect(tester.getRect(find.byKey(PircPaneKeys.flight)), _listAvatarRect);

    await tester.pump(const Duration(milliseconds: 170));
    final flight = PircMotion.enterCurve.transform(0.5);
    final expected = Rect.lerp(
      _listAvatarRect,
      _destinationRect(PircPaneAnchorRole.header),
      flight,
    )!;
    expect(
      tester.getRect(find.byKey(PircPaneKeys.flight)),
      rectMoreOrLessEquals(expected, epsilon: 0.5),
    );
    expect(controller.phase, PircPanePhase.forward);
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    expect(_anchorOpacity(tester, const Key('header-avatar')), 1);
    expect(
      tester.getRect(find.byKey(const Key('header-avatar'))),
      _destinationRect(PircPaneAnchorRole.header),
    );
    expect(find.byKey(const Key('list-avatar')), findsNothing);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('back exit flies to the list over 260ms with the standard curve '
      'and reveals the destination', (tester) async {
    final state = await _mountHost(tester, open: true);
    final controller = _controller(tester);
    state.update(open: () => null);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    expect(find.byKey(const Key('shuttle-list')), findsOneWidget);
    expect(_anchorOpacity(tester, const Key('header-avatar')), 0);
    expect(_anchorOpacity(tester, const Key('list-avatar')), 0);
    expect(controller.phase, PircPanePhase.back);

    await tester.pump(const Duration(milliseconds: 130));
    final flight = PircMotion.ease.transform(0.5);
    final expected = Rect.lerp(
      _destinationRect(PircPaneAnchorRole.header),
      _listAvatarRect,
      flight,
    )!;
    expect(
      tester.getRect(find.byKey(PircPaneKeys.flight)),
      rectMoreOrLessEquals(expected, epsilon: 0.5),
    );

    // The pane exit finishes at 200ms; the flight keeps going to 260ms.
    await tester.pump(const Duration(milliseconds: 80));
    expect(controller.phase, PircPanePhase.idle);
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    expect(_anchorOpacity(tester, const Key('list-avatar')), 1);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('back drag follows the finger, cancel restores the source, '
      'and focus remains', (tester) async {
    final state = await _mountHost(tester, open: true);
    final controller = _controller(tester);
    await tester.tap(find.byKey(const Key('draft-A')));
    await tester.pump();
    final focused = FocusManager.instance.primaryFocus;
    expect(focused, isNotNull);

    expect(controller.beginBack(), isTrue);
    await tester.pump();
    await tester.pump();
    expect(controller.phase, PircPanePhase.dragging);
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    expect(
      tester.getRect(find.byKey(PircPaneKeys.flight)),
      _destinationRect(PircPaneAnchorRole.header),
    );
    expect(_anchorOpacity(tester, const Key('header-avatar')), 0);
    expect(_anchorOpacity(tester, const Key('list-avatar')), 0);

    controller.updateBack(0.35);
    await tester.pump();
    final dragged = Rect.lerp(
      _destinationRect(PircPaneAnchorRole.header),
      _listAvatarRect,
      0.35,
    )!;
    expect(
      tester.getRect(find.byKey(PircPaneKeys.flight)),
      rectMoreOrLessEquals(dragged, epsilon: 0.5),
    );

    controller.cancelBack();
    await tester.pump();
    expect(controller.phase, PircPanePhase.cancelling);
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 125));
    final midway = tester.getRect(find.byKey(PircPaneKeys.flight));
    expect(midway.left, greaterThan(dragged.left));
    expect(
      midway.left,
      lessThan(_destinationRect(PircPaneAnchorRole.header).left),
    );
    await tester.pumpAndSettle();
    expect(controller.phase, PircPanePhase.idle);
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    expect(_anchorOpacity(tester, const Key('header-avatar')), 1);
    expect(find.byKey(const Key('list-avatar')), findsNothing);
    expect(FocusManager.instance.primaryFocus, same(focused));
    expect(state.backs, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dragging back and committing finishes the flight and calls '
      'back once', (tester) async {
    final state = await _mountHost(tester, open: true);
    final controller = _controller(tester);
    state.update(backToSet: true, backTo: () => null);
    expect(controller.beginBack(), isTrue);
    await tester.pump();
    await tester.pump();
    controller.updateBack(0.5);
    await tester.pump();
    final dragged = tester.getRect(find.byKey(PircPaneKeys.flight));
    controller.commitBack();
    await tester.pump();
    expect(state.backs, 1);
    expect(controller.phase, PircPanePhase.back);
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    expect(
      tester.getRect(find.byKey(PircPaneKeys.flight)).left,
      greaterThanOrEqualTo(dragged.left),
    );
    await tester.pump(const Duration(milliseconds: 130));
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    expect(state.backs, 1);
    expect(find.byKey(const Key('list-avatar')), findsOneWidget);
    expect(_anchorOpacity(tester, const Key('list-avatar')), 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion, off motion and avatar movement off skip the '
      'flight while navigation still works', (tester) async {
    for (final config in [
      (PircMotionPreference.reduced, true, false, 'app reduced'),
      (PircMotionPreference.off, true, false, 'off'),
      (PircMotionPreference.full, true, true, 'system reduced'),
      (PircMotionPreference.full, false, false, 'avatar movement off'),
    ]) {
      final (preference, movement, systemReduced, label) = config;
      final state = await _mountHost(
        tester,
        preference: preference,
        avatarMovement: movement,
        systemReduced: systemReduced,
      );
      state.update(open: () => 'A');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(find.byKey(PircPaneKeys.flight), findsNothing, reason: label);
      expect(find.byKey(const Key('draft-A')), findsOneWidget, reason: label);
      await tester.pumpAndSettle();
      expect(find.byKey(PircPaneKeys.flight), findsNothing, reason: label);
      expect(find.byKey(const Key('draft-A')), findsOneWidget, reason: label);
      expect(
        _anchorOpacity(tester, const Key('header-avatar')),
        1,
        reason: label,
      );
      expect(tester.takeException(), isNull, reason: label);
    }
  });

  testWidgets('live reduced or avatar movement change retracts the overlay '
      'and shows the endpoint', (tester) async {
    final state = await _mountHost(tester);
    state.update(open: () => 'A');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    state.update(preference: PircMotionPreference.reduced);
    await tester.pump();
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    expect(_anchorOpacity(tester, const Key('header-avatar')), 1);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('draft-A')), findsOneWidget);
    expect(find.byKey(PircPaneKeys.flight), findsNothing);

    final second = await _mountHost(tester);
    second.update(open: () => 'A');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    second.update(avatarMovement: false);
    await tester.pump();
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    expect(_anchorOpacity(tester, const Key('header-avatar')), 1);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('draft-A')), findsOneWidget);
    expect(second.backs, 0);
  });

  testWidgets('side-by-side wide layouts skip flight and keep navigation', (
    tester,
  ) async {
    for (final width in [1000.0, 1300.0]) {
      final state = await _mountHost(tester, width: width);
      state.update(open: () => 'A');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(PircPaneKeys.flight), findsNothing, reason: '$width');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('draft-A')),
        findsOneWidget,
        reason: '$width',
      );
      expect(find.byKey(const Key('list-avatar')), findsOneWidget);
      expect(
        _anchorOpacity(tester, const Key('list-avatar')),
        1,
        reason: '$width',
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('missing or invisible source, missing destination and different '
      'pot identities never fly in from a corner', (tester) async {
    Future<_FlightHostState> mountCase({
      required bool sourceAnchor,
      required bool listScrolled,
      required bool destAnchor,
      required String listPotId,
      required String contentPotId,
    }) async {
      await _size(tester, 375);
      final controller = PircPaneController();
      addTearDown(controller.dispose);
      final key = GlobalKey<_FlightHostState>();
      await tester.pumpWidget(_FlightHost(key: key, controller: controller));
      final state = key.currentState!;
      state.update(
        sourceAnchor: sourceAnchor,
        listScrolled: listScrolled,
        destAnchor: destAnchor,
        listPotId: listPotId,
        potId: contentPotId,
      );
      await tester.pump();
      return state;
    }

    final cases = [
      ('no source anchor', false, false, true, 'p1', 'p1'),
      ('scrolled out source', true, true, true, 'p1', 'p1'),
      ('no destination anchor', true, false, false, 'p1', 'p1'),
      ('different pot', true, false, true, 'p2', 'p1'),
    ];
    for (final (label, source, scrolled, dest, listPot, contentPot) in cases) {
      final state = await mountCase(
        sourceAnchor: source,
        listScrolled: scrolled,
        destAnchor: dest,
        listPotId: listPot,
        contentPotId: contentPot,
      );
      state.update(open: () => 'A');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(PircPaneKeys.flight), findsNothing, reason: label);
      expect(find.byKey(const Key('draft-A')), findsOneWidget, reason: label);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: label);
    }
  });

  testWidgets('rapid A to B retracts the overlay and settles on B', (
    tester,
  ) async {
    final state = await _mountHost(tester);
    state.update(open: () => 'A');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    state.update(open: () => 'B');
    await tester.pump();
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('draft-B')), findsOneWidget);
    expect(find.byKey(const Key('draft-A')), findsNothing);
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    expect(_anchorOpacity(tester, const Key('header-avatar')), 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rotation or breakpoint crossing mid-flight retracts the '
      'overlay and shows the endpoint', (tester) async {
    final state = await _mountHost(tester);
    state.update(open: () => 'A');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    await _size(tester, 700);
    await tester.pump();
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    expect(_anchorOpacity(tester, const Key('header-avatar')), 1);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('draft-A')), findsOneWidget);
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('removing an endpoint during the flight retracts the overlay '
      'and shows the current page', (tester) async {
    final state = await _mountHost(tester);
    state.update(open: () => 'A');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    state.update(destAnchor: false);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('draft-A')), findsOneWidget);
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('other levels fly between matching header and appearance '
      'roles', (tester) async {
    final state = await _mountHost(tester, open: true);
    state.update(open: () => 'settings');
    state.update(
      contentRole: PircPaneAnchorRole.appearance,
      backToSet: true,
      backTo: () => 'A',
    );
    await tester.pump();
    await tester.pump();
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    expect(find.byKey(const Key('shuttle-appearance')), findsOneWidget);
    expect(_anchorOpacity(tester, const Key('header-avatar')), 0);
    await tester.pump(const Duration(milliseconds: 170));
    final expected = Rect.lerp(
      _destinationRect(PircPaneAnchorRole.header),
      _destinationRect(PircPaneAnchorRole.appearance),
      PircMotion.enterCurve.transform(0.5),
    )!;
    expect(
      tester.getRect(find.byKey(PircPaneKeys.flight)),
      rectMoreOrLessEquals(expected, epsilon: 0.5),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    expect(_anchorOpacity(tester, const Key('appearance-avatar')), 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an unkeyed destination child is reused as the shuttle', (
    tester,
  ) async {
    await _size(tester, 375);
    final controller = PircPaneController();
    addTearDown(controller.dispose);
    Widget app(String? open) => MaterialApp(
      theme: PircTheme.of(Brightness.light),
      home: PircMotionScope(
        preference: PircMotionPreference.full,
        child: AdaptiveScaffold(
          destinations: _destinations,
          selectedIndex: 0,
          onDestinationSelected: (_) {},
          list: const _FlightList(potId: 'p1', withAnchor: true),
          content: open == null
              ? null
              : const Material(
                  key: ValueKey('A'),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: Padding(
                      padding: EdgeInsets.all(20),
                      child: PircPaneAnchor(
                        potId: 'p1',
                        role: PircPaneAnchorRole.header,
                        child: SizedBox(
                          key: Key('unkeyed-destination'),
                          width: 40,
                          height: 40,
                        ),
                      ),
                    ),
                  ),
                ),
          paneController: controller,
          avatarMovement: true,
        ),
      ),
    );
    await tester.pumpWidget(app(null));
    await tester.pumpWidget(app('A'));
    await tester.pump();
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(PircPaneKeys.flight),
        matching: find.byWidgetPredicate(
          (w) => w is SizedBox && w.width == 40 && w.height == 40,
        ),
      ),
      findsOneWidget,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
  });

  testWidgets('portrait side open and close fly between header and profile', (
    tester,
  ) async {
    final state = await _mountHost(tester, width: 700, open: true);
    final headerRect = tester.getRect(find.byKey(const Key('header-avatar')));
    expect(headerRect.left, closeTo(177, 0.01));
    const profileFinal = Rect.fromLTWH(320, 60, 48, 48);

    state.update(showSide: true);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    expect(find.byKey(const Key('shuttle-profile')), findsOneWidget);
    expect(_anchorOpacity(tester, const Key('header-avatar')), 0);
    expect(_anchorOpacity(tester, const Key('profile-avatar')), 0);
    expect(tester.getRect(find.byKey(PircPaneKeys.flight)), headerRect);
    await tester.pump(const Duration(milliseconds: 170));
    final openExpected = Rect.lerp(
      headerRect,
      profileFinal,
      PircMotion.enterCurve.transform(0.5),
    )!;
    expect(
      tester.getRect(find.byKey(PircPaneKeys.flight)),
      rectMoreOrLessEquals(openExpected, epsilon: 1),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    expect(_anchorOpacity(tester, const Key('profile-avatar')), 1);
    expect(
      tester.getRect(find.byKey(const Key('profile-avatar'))),
      profileFinal,
    );

    state.update(showSide: false);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    expect(find.byKey(const Key('shuttle-header')), findsOneWidget);
    expect(_anchorOpacity(tester, const Key('header-avatar')), 0);
    await tester.pump(const Duration(milliseconds: 130));
    final closeExpected = Rect.lerp(
      profileFinal,
      headerRect,
      PircMotion.ease.transform(0.5),
    )!;
    expect(
      tester.getRect(find.byKey(PircPaneKeys.flight)),
      rectMoreOrLessEquals(closeExpected, epsilon: 1),
    );
    // The side panel finishes at 200ms; the avatar flight continues to 260ms.
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    expect(_anchorOpacity(tester, const Key('header-avatar')), 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact full-page profile still flies from and to the header', (
    tester,
  ) async {
    final state = await _mountHost(tester, open: true);
    final headerRect = tester.getRect(find.byKey(const Key('header-avatar')));
    const profileFinal = Rect.fromLTWH(60, 60, 48, 48);
    state.update(showSide: true);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 170));
    final expected = Rect.lerp(
      headerRect,
      profileFinal,
      PircMotion.enterCurve.transform(0.5),
    )!;
    expect(
      tester.getRect(find.byKey(PircPaneKeys.flight)),
      rectMoreOrLessEquals(expected, epsilon: 1),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    expect(_anchorOpacity(tester, const Key('profile-avatar')), 1);

    state.update(showSide: false);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    expect(_anchorOpacity(tester, const Key('header-avatar')), 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('closing the portrait profile while entering appearance flies '
      'from the profile to the appearance preview', (tester) async {
    final state = await _mountHost(tester, width: 700, open: true);
    state.update(showSide: true);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profile-avatar')), findsOneWidget);
    final profileRect = tester.getRect(find.byKey(const Key('profile-avatar')));

    state.update(
      showSide: false,
      open: () => 'settings',
      contentRole: PircPaneAnchorRole.appearance,
    );
    await tester.pump();
    await tester.pump();
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    expect(find.byKey(const Key('shuttle-appearance')), findsOneWidget);
    expect(_anchorOpacity(tester, const Key('profile-avatar')), 0);
    expect(_anchorOpacity(tester, const Key('appearance-avatar')), 0);
    await tester.pump(const Duration(milliseconds: 170));
    // Appearance anchor settles at content pane left 77 + 100, top 20.
    final appearanceFinal = Rect.fromLTWH(177, 20, 48, 48);
    final expected = Rect.lerp(
      profileRect,
      appearanceFinal,
      PircMotion.enterCurve.transform(0.5),
    )!;
    expect(
      tester.getRect(find.byKey(PircPaneKeys.flight)),
      rectMoreOrLessEquals(expected, epsilon: 1),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    expect(_anchorOpacity(tester, const Key('appearance-avatar')), 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('side panel drag flies the avatar with the finger and cancel '
      'restores the profile', (tester) async {
    final state = await _mountHost(tester, width: 700, open: true);
    state.update(showSide: true);
    await tester.pumpAndSettle();
    final headerRect = tester.getRect(find.byKey(const Key('header-avatar')));
    final profileRect = tester.getRect(find.byKey(const Key('profile-avatar')));
    expect(profileRect, const Rect.fromLTWH(320, 60, 48, 48));

    final drag = await tester.startGesture(const Offset(500, 300));
    await drag.moveBy(const Offset(0.3 * 440, 0));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    expect(_anchorOpacity(tester, const Key('profile-avatar')), 0);
    expect(_anchorOpacity(tester, const Key('header-avatar')), 0);
    final dragged = Rect.lerp(profileRect, headerRect, 0.3)!;
    expect(
      tester.getRect(find.byKey(PircPaneKeys.flight)),
      rectMoreOrLessEquals(dragged, epsilon: 1),
    );

    await tester.pump(const Duration(milliseconds: 300));
    await drag.up();
    await tester.pump();
    expect(state.sideDismissals, 0);
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 125));
    final midway = tester.getRect(find.byKey(PircPaneKeys.flight));
    expect(midway.left, greaterThan(dragged.left));
    expect(midway.left, lessThan(profileRect.left));
    await tester.pumpAndSettle();
    expect(state.sideDismissals, 0);
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    expect(_anchorOpacity(tester, const Key('profile-avatar')), 1);
    expect(
      tester.getRect(find.byKey(const Key('profile-avatar'))),
      profileRect,
    );
    expect(find.byKey(const Key('side')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('committing a side panel drag flies to the header and dismisses '
      'once', (tester) async {
    final state = await _mountHost(tester, width: 700, open: true);
    state.update(showSide: true);
    await tester.pumpAndSettle();
    final headerRect = tester.getRect(find.byKey(const Key('header-avatar')));
    final profileRect = tester.getRect(find.byKey(const Key('profile-avatar')));

    final drag = await tester.startGesture(const Offset(500, 300));
    await drag.moveBy(const Offset(0.5 * 440, 0));
    await tester.pump();
    await tester.pump();
    final dragged = Rect.lerp(profileRect, headerRect, 0.5)!;
    expect(
      tester.getRect(find.byKey(PircPaneKeys.flight)),
      rectMoreOrLessEquals(dragged, epsilon: 1),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await drag.up();
    await tester.pump();
    expect(state.sideDismissals, 1);
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 130));
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    expect(
      tester.getRect(find.byKey(PircPaneKeys.flight)).left,
      lessThan(dragged.left),
    );
    await tester.pumpAndSettle();
    expect(state.sideDismissals, 1);
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    expect(_anchorOpacity(tester, const Key('header-avatar')), 1);
    expect(find.byKey(const Key('side')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an explicit flightBuilder preserves visuals for a keyed child '
      'without duplicating keys', (tester) async {
    await _size(tester, 375);
    final controller = PircPaneController();
    addTearDown(controller.dispose);
    const visual = Color(0xFF123456);
    Widget app(String? open) => MaterialApp(
      theme: PircTheme.of(Brightness.light),
      home: PircMotionScope(
        preference: PircMotionPreference.full,
        child: AdaptiveScaffold(
          destinations: _destinations,
          selectedIndex: 0,
          onDestinationSelected: (_) {},
          list: const _FlightList(potId: 'p1', withAnchor: true),
          content: open == null
              ? null
              : Material(
                  key: const ValueKey('A'),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: PircPaneAnchor(
                        potId: 'p1',
                        role: PircPaneAnchorRole.header,
                        flightBuilder: (_) => Container(
                          decoration: const BoxDecoration(color: visual),
                          child: const Center(child: Text('K')),
                        ),
                        child: SizedBox(
                          key: const Key('keyed-dest'),
                          width: 48,
                          height: 48,
                          child: Container(
                            key: const Key('keyed-inner'),
                            decoration: const BoxDecoration(color: visual),
                            child: const Center(
                              child: Text('K', key: Key('keyed-label')),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
          paneController: controller,
          avatarMovement: true,
        ),
      ),
    );
    await tester.pumpWidget(app(null));
    await tester.pumpWidget(app('A'));
    await tester.pump();
    expect(find.byKey(PircPaneKeys.flight), findsOneWidget);
    final overlay = find.byKey(PircPaneKeys.flight);
    expect(
      find.descendant(
        of: overlay,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration! as BoxDecoration).color == visual,
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: overlay, matching: find.text('K')),
      findsOneWidget,
    );
    // The builder supplies the visual; only the original anchor subtree still
    // owns the keyed child widgets.
    expect(find.byKey(const Key('keyed-inner')), findsOneWidget);
    expect(find.byKey(const Key('keyed-label')), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an unsupported keyed child with a GlobalKey falls back safely '
      'without flying or duplicating the key', (tester) async {
    await _size(tester, 375);
    final controller = PircPaneController();
    addTearDown(controller.dispose);
    final globalKey = GlobalKey();
    Widget app(String? open) => MaterialApp(
      theme: PircTheme.of(Brightness.light),
      home: PircMotionScope(
        preference: PircMotionPreference.full,
        child: AdaptiveScaffold(
          destinations: _destinations,
          selectedIndex: 0,
          onDestinationSelected: (_) {},
          list: const _FlightList(potId: 'p1', withAnchor: true),
          content: open == null
              ? null
              : Material(
                  key: const ValueKey('A'),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: PircPaneAnchor(
                        potId: 'p1',
                        role: PircPaneAnchorRole.header,
                        child: SizedBox(
                          key: const Key('gk-wrapper'),
                          width: 40,
                          height: 40,
                          child: Semantics(
                            key: globalKey,
                            label: 'saved',
                            child: const SizedBox(width: 40, height: 40),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
          paneController: controller,
          avatarMovement: true,
        ),
      ),
    );
    await tester.pumpWidget(app(null));
    await tester.pumpWidget(app('A'));
    await tester.pump();
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    expect(_anchorOpacity(tester, const Key('gk-wrapper')), 1);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(PircPaneKeys.flight), findsNothing);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('gk-wrapper')), findsOneWidget);
    expect(globalKey.currentWidget, isNotNull);
    expect(tester.takeException(), isNull);
  });
}
