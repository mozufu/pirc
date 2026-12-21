import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

const _destinations = [
  PircDestination(icon: Icons.chat_bubble_outline, label: 'Chat'),
];

class _SideCounts {
  int backs = 0;
}

class _EdgeHost extends StatefulWidget {
  const _EdgeHost({required this.counts});

  final _SideCounts counts;

  @override
  State<_EdgeHost> createState() => _EdgeHostState();
}

class _EdgeHostState extends State<_EdgeHost> {
  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: PircTheme.of(Brightness.light),
    home: AdaptiveScaffold(
      destinations: _destinations,
      selectedIndex: 0,
      onDestinationSelected: (_) {},
      list: const SizedBox.expand(key: Key('list')),
      content: const SizedBox.expand(key: ValueKey('A')),
      canGoBack: true,
      onBack: () => widget.counts.backs++,
    ),
  );
}

class _DrawerHost extends StatefulWidget {
  const _DrawerHost();

  @override
  State<_DrawerHost> createState() => _DrawerHostState();
}

class _DrawerHostState extends State<_DrawerHost> {
  bool _open = false;

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: PircTheme.of(Brightness.light),
    home: Scaffold(
      body: PushDrawer(
        open: _open,
        onOpen: () => setState(() => _open = true),
        onClose: () => setState(() => _open = false),
        closeLabel: 'Close drawer',
        drawer: const SizedBox(
          key: Key('drawer'),
          width: 310,
          height: 800,
          child: Text('drawer'),
        ),
        child: const SizedBox.expand(key: Key('page'), child: Text('page')),
      ),
    ),
  );
}

List<MethodCall> _recordHaptics(WidgetTester tester) {
  final calls = <MethodCall>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'HapticFeedback.vibrate' &&
        call.arguments == 'HapticFeedbackType.lightImpact') {
      calls.add(call);
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return calls;
}

Future<BuildContext> _context(
  WidgetTester tester, {
  bool enabled = true,
  bool scope = true,
}) async {
  Widget inner = Builder(
    builder: (context) => TextButton(
      key: const Key('probe'),
      onPressed: () {},
      child: const Text('probe'),
    ),
  );
  if (scope) inner = PircHapticsScope(enabled: enabled, child: inner);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: inner)));
  return tester.element(find.byKey(const Key('probe')));
}

void main() {
  testWidgets('PircHaptics.light calls the light impact once on Android', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final calls = _recordHaptics(tester);
    final context = await _context(tester);
    expect(PircHaptics.isSupported, isTrue);
    PircHaptics.light(context);
    await tester.pump();
    expect(calls, hasLength(1));
    expect(calls.single.arguments, 'HapticFeedbackType.lightImpact');
  });

  testWidgets('PircHaptics.light works on iOS', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final calls = _recordHaptics(tester);
    final context = await _context(tester);
    expect(PircHaptics.isSupported, isTrue);
    PircHaptics.light(context);
    await tester.pump();
    expect(calls, hasLength(1));
  });

  testWidgets('haptics disabled in the scope never call the platform', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final calls = _recordHaptics(tester);
    final context = await _context(tester, enabled: false);
    PircHaptics.light(context);
    await tester.pump();
    expect(calls, isEmpty);
  });

  testWidgets('unsupported platforms never call the platform', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final calls = _recordHaptics(tester);
    final context = await _context(tester);
    expect(PircHaptics.isSupported, isFalse);
    PircHaptics.light(context);
    await tester.pump();
    expect(calls, isEmpty);
  });

  testWidgets('a switch toggles with one light haptic; disabled is silent', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final calls = _recordHaptics(tester);
    var value = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                PircSwitch(
                  key: const Key('on'),
                  value: value,
                  onChanged: (next) => setState(() => value = next),
                ),
                const PircSwitch(key: Key('off'), value: true, onChanged: null),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('off')));
    await tester.pump();
    expect(calls, isEmpty);
    await tester.tap(find.byKey(const Key('on')));
    await tester.pump();
    expect(calls, hasLength(1));
    expect(value, isTrue);
    await tester.tap(find.byKey(const Key('on')));
    await tester.pump();
    expect(calls, hasLength(2));
    expect(value, isFalse);
  });

  testWidgets('a switch does not buzz while the preference is off', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final calls = _recordHaptics(tester);
    var value = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PircHapticsScope(
            enabled: false,
            child: StatefulBuilder(
              builder: (context, setState) => PircSwitch(
                key: const Key('on'),
                value: value,
                onChanged: (next) => setState(() => value = next),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('on')));
    await tester.pump();
    expect(calls, isEmpty);
    expect(value, isTrue);
  });

  testWidgets('a segmented value change buzzes once; the same value does not', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final calls = _recordHaptics(tester);
    var selected = 'a';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                Segmented<String>(
                  items: const [
                    SegmentedItem('a', 'All'),
                    SegmentedItem('b', 'Off'),
                  ],
                  selected: selected,
                  onSelected: (value) => setState(() => selected = value),
                ),
                const Segmented<String>(
                  key: Key('locked'),
                  items: [SegmentedItem('x', 'X'), SegmentedItem('y', 'Y')],
                  selected: 'x',
                  onSelected: null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('All'));
    await tester.pump();
    expect(calls, isEmpty);
    await tester.tap(find.text('Off'));
    await tester.pump();
    expect(calls, hasLength(1));
    expect(selected, 'b');
    await tester.tap(find.text('Off'));
    await tester.pump();
    expect(calls, hasLength(1));
    await tester.tap(find.text('X'));
    await tester.pump();
    expect(calls, hasLength(1));
  });

  testWidgets('the back drag threshold buzzes once per gesture, not while '
      'moving back and forth', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 800);
    addTearDown(tester.view.reset);
    final calls = _recordHaptics(tester);
    final counts = _SideCounts();
    await tester.pumpWidget(_EdgeHost(counts: counts));
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(const Offset(5, 300));
    await gesture.moveBy(const Offset(170, 0));
    await tester.pump();
    expect(calls, hasLength(1));
    await gesture.moveBy(const Offset(-80, 0));
    await tester.pump();
    expect(calls, hasLength(1));
    await gesture.moveBy(const Offset(90, 0));
    await tester.pump();
    expect(calls, hasLength(1));
    // Release below the threshold on purpose.
    await gesture.moveBy(const Offset(-180, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(counts.backs, 0);
    expect(calls, hasLength(1));

    final second = await tester.startGesture(const Offset(5, 300));
    await second.moveBy(const Offset(170, 0));
    await tester.pump();
    expect(calls, hasLength(2));
    await tester.pump(const Duration(milliseconds: 300));
    await second.up();
    await tester.pumpAndSettle();
    expect(counts.backs, 1);
  });

  testWidgets('the drawer drag threshold buzzes once per gesture, and not on '
      'a cancelled drag', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 800);
    addTearDown(tester.view.reset);
    final calls = _recordHaptics(tester);
    await tester.pumpWidget(const _DrawerHost());
    await tester.pumpAndSettle();

    final cancelled = await tester.startGesture(const Offset(8, 300));
    await cancelled.moveBy(const Offset(130, 0));
    await tester.pump();
    expect(calls, hasLength(1));
    await cancelled.moveBy(const Offset(-60, 0));
    await tester.pump();
    await cancelled.moveBy(const Offset(70, 0));
    await tester.pump();
    expect(calls, hasLength(1));
    await cancelled.moveBy(const Offset(-140, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await cancelled.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('drawer')), findsNothing);

    final opened = await tester.startGesture(const Offset(8, 300));
    await opened.moveBy(const Offset(130, 0));
    await tester.pump();
    expect(calls, hasLength(2));
    await opened.moveBy(const Offset(-90, 0));
    await tester.pump();
    await opened.moveBy(const Offset(90, 0));
    await tester.pump();
    expect(calls, hasLength(2));
    await tester.pump(const Duration(milliseconds: 300));
    await opened.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('drawer')), findsOneWidget);
  });
}
