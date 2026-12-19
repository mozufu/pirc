import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/chat/chat_list_screen.dart';
import 'package:pirc_app/src/chat/pot_avatar_adapter.dart';
import 'package:pirc_app/src/chat/reply_indicator.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/work/work_data.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _now = DateTime(2026, 12, 20, 10);

PotSummary _pot(
  String id,
  String name, {
  int color = 1,
  PotAppearance? appearance,
  String intro = '',
  String status = 'idle',
}) => PotSummary(
  id: id,
  name: name,
  avatarColor: color,
  appearance: appearance,
  intro: intro,
  status: status,
);

ThreadReply _reply(
  String id,
  String potId, {
  int version = 1,
  String threadId = 't-group',
}) => ThreadReply(
  id: id,
  threadId: threadId,
  potId: potId,
  phase: ReplyPhase.replying,
  version: version,
);

class _Config {
  _Config({
    this.replies = const [],
    this.group = false,
    this.motion = PircMotionPreference.full,
    this.systemReduced = false,
    this.show = true,
  });

  final List<ThreadReply> replies;
  final bool group;
  final PircMotionPreference motion;
  final bool systemReduced;
  final bool show;

  _Config copyWith({
    List<ThreadReply>? replies,
    bool? group,
    PircMotionPreference? motion,
    bool? systemReduced,
    bool? show,
  }) => _Config(
    replies: replies ?? this.replies,
    group: group ?? this.group,
    motion: motion ?? this.motion,
    systemReduced: systemReduced ?? this.systemReduced,
    show: show ?? this.show,
  );
}

class _Host extends StatelessWidget {
  const _Host({required this.config});

  final ValueNotifier<_Config> config;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<_Config>(
    valueListenable: config,
    builder: (context, value, _) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: PircTheme.of(Brightness.light),
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(disableAnimations: value.systemReduced),
        child: PircMotionScope(preference: value.motion, child: child!),
      ),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 375,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (value.show)
                  ReplyIndicator(
                    key: const ValueKey('reply-indicator-under-test'),
                    replies: value.replies,
                    group: value.group,
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _Harness {
  _Harness({
    required this.tester,
    required this.container,
    required this.config,
  });

  final WidgetTester tester;
  final ProviderContainer container;
  final ValueNotifier<_Config> config;

  Future<void> update(_Config next) async {
    config.value = next;
    await tester.pump();
  }

  Future<void> dispose() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    config.dispose();
    container.dispose();
  }
}

Future<_Harness> _pump(
  WidgetTester tester,
  _Config config, {
  List<PotSummary>? pots,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(375, 700);
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final notifier = ValueNotifier<_Config>(config);
  final container = ProviderContainer(
    retry: noRetry,
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      potsProvider.overrideWith((ref) async => pots ?? _pots),
      appConnectionStateProvider.overrideWith(
        (ref) => AppConnectionState.online,
      ),
      clockProvider.overrideWith(
        (ref) =>
            () => _now,
      ),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: _Host(config: notifier),
    ),
  );
  await tester.pump();
  await tester.pump();
  return _Harness(tester: tester, container: container, config: notifier);
}

final _pots = <PotSummary>[
  _pot('p1', 'Alex', color: 1),
  _pot('p2', 'May', color: 2),
  _pot('p3', 'Sam', color: 3),
  _pot('p4', 'Zoe', color: 4),
  _pot('p5', 'Kai', color: 5),
  _pot('p6', 'Nia', color: 1),
  _pot('p7', 'Oli', color: 2),
  _pot('p8', 'Pia', color: 3),
];

void _indicatorTest(
  String description,
  Future<void> Function(WidgetTester tester) body,
) {
  testWidgets(description, (tester) async {
    try {
      await body(tester);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }
  });
}

AppLocalizations _l10n(WidgetTester tester) =>
    AppLocalizations.of(tester.element(find.byType(Scaffold).first));

double _dotOpacity(WidgetTester tester, int index) =>
    tester.widget<Opacity>(find.byKey(ValueKey('reply-dot-$index'))).opacity;

double _dotRise(WidgetTester tester, int index) {
  final transform = tester.widget<Transform>(
    find.descendant(
      of: find.byKey(ValueKey('reply-dot-$index')),
      matching: find.byType(Transform),
    ),
  );
  return -transform.transform.getTranslation().y;
}

({double opacity, double scale}) _avatarMotion(
  WidgetTester tester,
  String potId,
) {
  final root = find.byKey(ValueKey('reply-avatar-$potId'));
  final opacity = tester.widget<Opacity>(
    find.descendant(of: root, matching: find.byType(Opacity)).first,
  );
  final transform = tester.widget<Transform>(
    find.descendant(of: root, matching: find.byType(Transform)).first,
  );
  return (opacity: opacity.opacity, scale: transform.transform.storage[0]);
}

void main() {
  _indicatorTest('DM waits 250 ms, then shows the 62x40 three-dot bubble', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final h = await _pump(tester, _Config(replies: [_reply('r1', 'p1')]));
    addTearDown(h.dispose);

    expect(find.byType(ReplyIndicator), findsOneWidget);
    expect(find.byKey(const ValueKey('reply-indicator')), findsNothing);

    await tester.pump(const Duration(milliseconds: 249));
    expect(find.byKey(const ValueKey('reply-indicator')), findsNothing);

    await tester.pump(const Duration(milliseconds: 1));
    expect(find.byKey(const ValueKey('reply-indicator')), findsOneWidget);
    final bubble = find.byKey(const ValueKey('reply-bubble'));
    expect(tester.getSize(bubble), const Size(62, 40));
    final decoration =
        tester.widget<Container>(bubble).decoration! as BoxDecoration;
    final colors = PircColorTokens.of(tester.element(bubble));
    expect(decoration.color, colors['surface.subtle']);
    expect(
      decoration.borderRadius,
      const BorderRadius.only(
        topLeft: Radius.circular(18),
        topRight: Radius.circular(18),
        bottomRight: Radius.circular(18),
        bottomLeft: Radius.circular(6),
      ),
    );
    for (var i = 0; i < 3; i++) {
      expect(
        tester.getSize(find.byKey(ValueKey('reply-dot-$i'))),
        const Size(6, 6),
      );
    }
    final x0 = tester.getTopLeft(find.byKey(const ValueKey('reply-dot-0'))).dx;
    final x1 = tester.getTopLeft(find.byKey(const ValueKey('reply-dot-1'))).dx;
    final x2 = tester.getTopLeft(find.byKey(const ValueKey('reply-dot-2'))).dx;
    expect(x1 - x0, 10);
    expect(x2 - x1, 10);
    expect(
      tester.getSemantics(find.byKey(const ValueKey('reply-indicator'))).label,
      _l10n(tester).replyingNames('Alex'),
    );
    semantics.dispose();
  });

  _indicatorTest('dots loop with a 150 ms stagger and freeze for reduced/off', (
    tester,
  ) async {
    final h = await _pump(tester, _Config(replies: [_reply('r1', 'p1')]));
    addTearDown(h.dispose);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(_dotRise(tester, 0), 0);
    expect(_dotRise(tester, 1), 0);

    await tester.pump(const Duration(milliseconds: 150));
    final firstRise = _dotRise(tester, 0);
    expect(firstRise, greaterThan(0));
    expect(
      _dotOpacity(tester, 0),
      greaterThan(PircGeometry.typingDotRestOpacity),
    );
    expect(_dotRise(tester, 1), 0);

    await tester.pump(const Duration(milliseconds: 150));
    expect(_dotRise(tester, 1), greaterThan(0));

    await h.update(
      h.config.value.copyWith(motion: PircMotionPreference.reduced),
    );
    expect(_dotRise(tester, 0), 0);
    expect(_dotRise(tester, 1), 0);
    expect(_dotRise(tester, 2), 0);
    expect(_dotOpacity(tester, 0), _dotOpacity(tester, 1));
    expect(_dotOpacity(tester, 1), _dotOpacity(tester, 2));
    await tester.pump(const Duration(milliseconds: 300));
    expect(_dotRise(tester, 0), 0);
    expect(_dotRise(tester, 2), 0);
  });

  _indicatorTest('a fast reply skips the dots and its timer is cleaned up', (
    tester,
  ) async {
    final h = await _pump(tester, _Config());
    addTearDown(h.dispose);
    await h.update(_Config(replies: [_reply('r1', 'p1')]));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('reply-indicator')), findsNothing);

    await h.update(_Config());
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('reply-indicator')), findsNothing);

    await h.update(_Config(replies: [_reply('r1', 'p1')]));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const ValueKey('reply-indicator')), findsOneWidget);
    await h.update(_Config());
    expect(find.byKey(const ValueKey('reply-indicator')), findsNothing);
  });

  _indicatorTest('a new round cannot inherit dots from the previous one', (
    tester,
  ) async {
    final h = await _pump(tester, _Config(replies: [_reply('r1', 'p1')]));
    addTearDown(h.dispose);
    final bubble = find.byKey(const ValueKey('reply-bubble'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(bubble, findsOneWidget);
    await h.update(_Config(replies: [_reply('r2', 'p1')]));
    await tester.pump(const Duration(milliseconds: 249));
    expect(bubble, findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    expect(bubble, findsOneWidget);
  });

  _indicatorTest('each reply ID has its own 250 ms threshold', (tester) async {
    final h = await _pump(tester, _Config(group: true));
    addTearDown(h.dispose);
    await h.update(_Config(group: true, replies: [_reply('r1', 'p1')]));
    await tester.pump(const Duration(milliseconds: 100));
    await h.update(
      _Config(group: true, replies: [_reply('r1', 'p1'), _reply('r2', 'p2')]),
    );
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byKey(const ValueKey('reply-avatar-p1')), findsOneWidget);
    expect(find.byKey(const ValueKey('reply-avatar-p2')), findsNothing);

    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('reply-avatar-p2')), findsOneWidget);
  });

  _indicatorTest('page disposal cancels pending timers; remount waits again', (
    tester,
  ) async {
    final h = await _pump(tester, _Config(replies: [_reply('r1', 'p1')]));
    addTearDown(h.dispose);
    await tester.pump(const Duration(milliseconds: 100));
    await h.update(_Config(show: false, replies: [_reply('r1', 'p1')]));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(ReplyIndicator), findsNothing);

    await h.update(_Config(replies: [_reply('r1', 'p1')]));
    await tester.pump(const Duration(milliseconds: 249));
    expect(find.byKey(const ValueKey('reply-indicator')), findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.byKey(const ValueKey('reply-indicator')), findsOneWidget);
  });

  _indicatorTest(
    'group aggregates by pot and keeps stable join order with +N',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final replies = [
        for (var i = 1; i <= 8; i++) _reply('r$i', 'p$i', version: i),
      ];
      final h = await _pump(tester, _Config(group: true, replies: replies));
      addTearDown(h.dispose);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 400));

      for (final id in ['p1', 'p2', 'p3']) {
        expect(find.byKey(ValueKey('reply-avatar-$id')), findsOneWidget);
      }
      for (final id in ['p4', 'p5', 'p6', 'p7', 'p8']) {
        expect(find.byKey(ValueKey('reply-avatar-$id')), findsNothing);
      }
      expect(find.byKey(const ValueKey('reply-overflow')), findsOneWidget);
      expect(find.text('+5'), findsOneWidget);

      final x1 = tester
          .getTopLeft(find.byKey(const ValueKey('reply-avatar-p1')))
          .dx;
      final x2 = tester
          .getTopLeft(find.byKey(const ValueKey('reply-avatar-p2')))
          .dx;
      final x3 = tester
          .getTopLeft(find.byKey(const ValueKey('reply-avatar-p3')))
          .dx;
      expect(x2 - x1, 21);
      expect(x3 - x2, 21);
      expect(
        tester.getSize(find.byKey(const ValueKey('reply-avatars'))).width,
        91,
      );

      expect(
        tester
            .getSemantics(find.byKey(const ValueKey('reply-indicator')))
            .label,
        _l10n(tester).replyingNames('Alex, May, Sam, Zoe, Kai, Nia, Oli, Pia'),
      );
      final data = tester
          .getSemantics(find.byKey(const ValueKey('reply-indicator')))
          .getSemanticsData();
      expect(data.flagsCollection.isButton, isTrue);

      // Repeated rounds of the same pot do not add an avatar or bounce it.
      await h.update(
        _Config(
          group: true,
          replies: [...replies, _reply('r9', 'p1', version: 9)],
        ),
      );
      await tester.pump(const Duration(milliseconds: 16));
      final same = _avatarMotion(tester, 'p1');
      expect(same.opacity, 1);
      expect(same.scale, closeTo(1, 0.001));
      expect(find.byKey(const ValueKey('reply-avatar-p1')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('reply-avatars')),
          matching: find.byKey(const ValueKey('reply-avatar-p1')),
        ),
        findsOneWidget,
      );
      semantics.dispose();
    },
  );

  _indicatorTest(
    'a pot stays until its last round ends; removal fills the gap in 200 ms',
    (tester) async {
      final h = await _pump(
        tester,
        _Config(
          group: true,
          replies: [
            _reply('r1', 'p1'),
            _reply('r2', 'p1', version: 2),
            _reply('r3', 'p2'),
          ],
        ),
      );
      addTearDown(h.dispose);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('reply-avatar-p1')), findsOneWidget);
      expect(find.byKey(const ValueKey('reply-avatar-p2')), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const ValueKey('reply-avatars'))).width,
        49,
      );

      // One of p1's rounds ends while another is still open: still there.
      await h.update(
        _Config(
          group: true,
          replies: [_reply('r2', 'p1', version: 2), _reply('r3', 'p2')],
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('reply-avatar-p1')), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const ValueKey('reply-avatars'))).width,
        49,
      );

      // Last round of p1 ends: p2 fills the gap over 200 ms.
      await h.update(_Config(group: true, replies: [_reply('r3', 'p2')]));
      await tester.pump();
      expect(find.byKey(const ValueKey('reply-avatar-p1')), findsNothing);
      expect(find.byKey(const ValueKey('reply-avatar-p2')), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 100));
      final midWidth = tester
          .getSize(find.byKey(const ValueKey('reply-avatars')))
          .width;
      expect(midWidth, greaterThan(28));
      expect(midWidth, lessThan(49));
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        tester.getSize(find.byKey(const ValueKey('reply-avatars'))).width,
        28,
      );
      expect(find.byKey(const ValueKey('reply-indicator')), findsOneWidget);

      // The last round ending removes the indicator.
      await h.update(_Config(group: true));
      await tester.pump();
      expect(find.byKey(const ValueKey('reply-indicator')), findsNothing);
    },
  );

  _indicatorTest('group avatars pop in over 360 ms with the spring curve', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      _Config(group: true, replies: [_reply('r1', 'p1')]),
    );
    addTearDown(h.dispose);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    final start = _avatarMotion(tester, 'p1');
    expect(start.opacity, lessThan(0.05));
    expect(start.scale, closeTo(0.4, 0.01));

    await tester.pump(const Duration(milliseconds: 180));
    final mid = _avatarMotion(tester, 'p1');
    expect(mid.opacity, greaterThan(start.opacity));
    expect(mid.scale, greaterThan(start.scale));
    expect(mid.scale, isNot(closeTo(1, 0.001)));

    await tester.pump(const Duration(milliseconds: 180));
    final end = _avatarMotion(tester, 'p1');
    expect(end.opacity, 1);
    expect(end.scale, closeTo(1, 0.001));
  });

  _indicatorTest(
    'group avatar uses the real pot appearance and replying state',
    (tester) async {
      final appearance = const PotAppearance.creature(swatch: 2, shape: 'drop');
      final pots = [_pot('p1', 'Alex', color: 1, appearance: appearance)];
      final h = await _pump(
        tester,
        _Config(group: true, replies: [_reply('r1', 'p1')]),
        pots: pots,
      );
      addTearDown(h.dispose);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 400));

      final view = tester.widget<PotAvatarView>(find.byType(PotAvatarView));
      expect(view.potId, 'p1');
      expect(view.name, 'Alex');
      expect(view.appearance, appearance);
      expect(view.surface, PotSurface.group);
      expect(view.size, AvatarSize.sm);
      expect(view.ring, isTrue);
      expect(view.excludeSemantics, isTrue);
      final avatar = tester.widget<PircPotAvatar>(find.byType(PircPotAvatar));
      expect(avatar.shapeId, 'drop');
      expect(avatar.color, PircPot.paletteDefault[1]);
      expect(avatar.diameter, 28);
      expect(avatar.excludeSemantics, isTrue);
      expect(avatar.presentation.mood, PotMood.replying);
      expect(find.byType(Avatar), findsNothing);
    },
  );

  _indicatorTest('an unknown pot gets no fake fallback identity', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      _Config(group: true, replies: [_reply('r1', 'p-unknown')]),
      pots: const [],
    );
    addTearDown(h.dispose);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('reply-indicator')), findsNothing);
    expect(find.byType(PotAvatarView), findsNothing);
    expect(find.byType(PotAvatar), findsNothing);
    expect(find.byType(Avatar), findsNothing);
  });

  _indicatorTest(
    'reduced motion fades avatars without scale and keeps dots static',
    (tester) async {
      final h = await _pump(
        tester,
        _Config(
          group: true,
          motion: PircMotionPreference.reduced,
          replies: [_reply('r1', 'p1')],
        ),
      );
      addTearDown(h.dispose);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      final start = _avatarMotion(tester, 'p1');
      expect(start.opacity, 0);
      expect(start.scale, 1);
      await tester.pump(const Duration(milliseconds: 75));
      final mid = _avatarMotion(tester, 'p1');
      expect(mid.opacity, closeTo(0.5, 0.05));
      expect(mid.scale, 1);
      await tester.pump(const Duration(milliseconds: 75));
      expect(_avatarMotion(tester, 'p1').opacity, 1);
      expect(_avatarMotion(tester, 'p1').scale, 1);

      expect(_dotRise(tester, 0), 0);
      expect(_dotOpacity(tester, 0), _dotOpacity(tester, 1));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_dotRise(tester, 0), 0);
    },
  );

  _indicatorTest('system reduced motion wins and off shows the end state', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      _Config(group: true, systemReduced: true, replies: [_reply('r1', 'p1')]),
    );
    addTearDown(h.dispose);
    await tester.pump(const Duration(milliseconds: 250));
    expect(_avatarMotion(tester, 'p1').scale, 1);
    expect(_dotRise(tester, 0), 0);

    await h.update(
      _Config(
        group: true,
        motion: PircMotionPreference.off,
        replies: [_reply('r1', 'p1')],
      ),
    );
    await tester.pump();
    expect(_avatarMotion(tester, 'p1').opacity, 1);
    expect(_avatarMotion(tester, 'p1').scale, 1);
    expect(_dotRise(tester, 0), 0);
  });

  _indicatorTest('tapping the group indicator opens the live pirc sheet', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final h = await _pump(
      tester,
      _Config(
        group: true,
        motion: PircMotionPreference.reduced,
        replies: [
          _reply('r1', 'p1'),
          _reply('r2', 'p2'),
          _reply('r3', 'p3'),
          _reply('r4', 'p4'),
        ],
      ),
    );
    addTearDown(h.dispose);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('reply-indicator')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pirc-sheet')), findsOneWidget);
    expect(find.text(_l10n(tester).replyingTitle), findsOneWidget);
    final sheet = find.byKey(const ValueKey('reply-participants-sheet'));
    expect(sheet, findsOneWidget);
    final sheetElement = tester.element(
      find.byKey(const ValueKey('pirc-sheet')),
    );
    for (final id in ['p1', 'p2', 'p3', 'p4']) {
      expect(find.byKey(ValueKey('reply-participant-$id')), findsOneWidget);
    }
    final y1 = tester
        .getTopLeft(find.byKey(const ValueKey('reply-participant-p1')))
        .dy;
    final y2 = tester
        .getTopLeft(find.byKey(const ValueKey('reply-participant-p2')))
        .dy;
    final y3 = tester
        .getTopLeft(find.byKey(const ValueKey('reply-participant-p3')))
        .dy;
    final y4 = tester
        .getTopLeft(find.byKey(const ValueKey('reply-participant-p4')))
        .dy;
    expect(y1, lessThan(y2));
    expect(y2, lessThan(y3));
    expect(y3, lessThan(y4));
    expect(
      find.descendant(of: sheet, matching: find.byType(PotAvatar)),
      findsNWidgets(4),
    );

    // Keep focus on the sheet close button across a member change.
    final closeFocus = find.descendant(
      of: find.byType(PircSheetCloseButton),
      matching: find.byType(FocusableActionDetector),
    );
    final node = tester
        .widget<FocusableActionDetector>(closeFocus.first)
        .focusNode;
    expect(node, isNotNull);
    node!.requestFocus();
    await tester.pump();
    expect(node.hasFocus, isTrue);

    await h.update(
      _Config(
        group: true,
        motion: PircMotionPreference.reduced,
        replies: [_reply('r1', 'p1'), _reply('r3', 'p3'), _reply('r4', 'p4')],
      ),
    );
    await tester.pump();
    expect(
      tester.element(find.byKey(const ValueKey('pirc-sheet'))),
      same(sheetElement),
    );
    expect(find.byKey(const ValueKey('reply-participant-p2')), findsNothing);
    expect(find.byKey(const ValueKey('reply-participant-p1')), findsOneWidget);
    expect(find.byKey(const ValueKey('reply-participant-p3')), findsOneWidget);
    expect(find.byKey(const ValueKey('reply-participant-p4')), findsOneWidget);
    expect(node.hasFocus, isTrue);

    // A new member appears live without replacing the sheet route.
    await h.update(
      _Config(
        group: true,
        motion: PircMotionPreference.reduced,
        replies: [
          _reply('r1', 'p1'),
          _reply('r3', 'p3'),
          _reply('r4', 'p4'),
          _reply('r5', 'p5'),
        ],
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(
      tester.element(find.byKey(const ValueKey('pirc-sheet'))),
      same(sheetElement),
    );
    expect(find.byKey(const ValueKey('reply-participant-p5')), findsOneWidget);

    // No participants left closes the sheet.
    await h.update(_Config(group: true, motion: PircMotionPreference.reduced));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pirc-sheet')), findsNothing);
    semantics.dispose();
  });

  _indicatorTest('sheet closes when the indicator page is disposed', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      _Config(
        group: true,
        motion: PircMotionPreference.reduced,
        replies: [_reply('r1', 'p1'), _reply('r2', 'p2')],
      ),
    );
    addTearDown(h.dispose);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reply-indicator')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pirc-sheet')), findsOneWidget);

    await h.update(
      _Config(
        group: true,
        motion: PircMotionPreference.reduced,
        show: false,
        replies: [_reply('r1', 'p1'), _reply('r2', 'p2')],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ReplyIndicator), findsNothing);
    expect(find.byKey(const ValueKey('pirc-sheet')), findsNothing);
  });
}
