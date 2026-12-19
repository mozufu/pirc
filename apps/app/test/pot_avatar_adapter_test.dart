import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/chat/pot_avatar_adapter.dart';
import 'package:pirc_app/src/chat/pot_conversation_screen.dart';
import 'package:pirc_app/src/chat/pot_form.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

final _t0 = DateTime(2026, 1, 1);

PotAvatarResolved _resolve({
  String potId = 'p-butler',
  PotSurface surface = PotSurface.list,
  PotAvatarFacts facts = const PotAvatarFacts(),
  ImageProvider? image,
  PotAvatarFake? fake,
  int avatarColor = 1,
  PotAppearance? appearance,
  String Function(PotMood)? labelOf,
  bool naturalIdle = true,
  bool connected = true,
  List<PotEvent> events = const <PotEvent>[],
  DateTime? now,
  String? threadId,
  String? workId,
  String? handoffId,
  String? replyId,
  String? groupSpeakerPotId,
  bool? proactiveExpressions,
  DateTime? proactiveExpressionsEnabledAt,
  Set<String> playedExpressionEventIds = const <String>{},
}) => resolvePotAvatar(
  potId: potId,
  name: 'Butler',
  diameter: 48,
  surface: surface,
  facts: facts,
  appearance: appearance,
  image: image,
  fake: fake,
  phaseSeed: potAvatarPhaseSeed(potId),
  paletteColor: potPaletteColor(avatarColor),
  solidColor: potSolidPaletteColor(avatarColor),
  statusLabelOf: labelOf ?? (mood) => mood.name,
  naturalIdle: naturalIdle,
  events: events,
  now: now ?? _t0,
  threadId: threadId,
  workId: workId,
  handoffId: handoffId,
  replyId: replyId,
  groupSpeakerPotId: groupSpeakerPotId,
  proactiveExpressions: proactiveExpressions,
  proactiveExpressionsEnabledAt: proactiveExpressionsEnabledAt,
  playedExpressionEventIds: playedExpressionEventIds,
  connected: connected,
);

/// A 1 × 1 PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYGD4DwABBAEAwS2OUAAAAABJRU5ErkJggg==',
);

void main() {
  group('resolvePotAvatar', () {
    test('saved identity wins over legacy colour and cached pictures', () {
      final creature = _resolve(
        appearance: const PotAppearance.randomCreature(swatch: 8, seed: 0),
        image: MemoryImage(_png),
      );
      expect(creature.color, PircPot.paletteDefault[7]);
      expect(creature.shapeId, 'random');
      expect(creature.seed, 0);
      expect(creature.image, isNull);
      final solid = _resolve(appearance: const PotAppearance.color(5));
      expect(solid.mode, PotMode.solid);
      expect(solid.color, PircPot.paletteMono[4]);
      expect(solid.showInitial, isTrue);
      final loading = _resolve(
        appearance: const PotAppearance.picture(
          PotImageAppearance(original: 'o', thumbnail: 't'),
        ),
      );
      expect(loading.mode, PotMode.image);
      expect(loading.shapeId, 'circle');
    });

    test('missing appearance is the default creature in its F colour', () {
      final resolved = _resolve();
      expect(resolved.mode, PotMode.creature);
      expect(resolved.shapeId, 'blob');
      expect(resolved.seed, 1);
      expect(resolved.color, PircPot.paletteDefault.first);
      expect(resolved.image, isNull);
      expect(resolved.showInitial, isTrue);
      expect(resolved.phaseSeed, potAvatarPhaseSeed('p-butler'));
      expect(resolved.presentation.mood, PotMood.idle);
      expect(resolved.presentation.badge, isNull);
      expect(resolved.presentation.expression, isNull);
      expect(resolved.presentation.animate, isTrue);
      expect(resolved.naturalIdle, isTrue);
    });

    test(
      'F creature palette follows the first five 1-based avatar colours',
      () {
        for (var color = 1; color <= 5; color++) {
          expect(potPaletteColor(color), PircPot.paletteDefault[color - 1]);
          expect(
            _resolve(avatarColor: color).color,
            PircPot.paletteDefault[color - 1],
          );
        }
        expect(potPaletteColor(1), isNot(potPaletteColor(2)));
        expect(potPaletteColor(1), isNot(PircPot.paletteMono.first));
        expect(potCreaturePalette, PircPot.paletteDefault.take(5));
        for (final color in [0, -1, 6, 99]) {
          expect(potPaletteColor(color), PircPot.paletteDefault.first);
        }
        for (var color = 1; color <= 5; color++) {
          expect(potSolidPaletteColor(color), PircPot.paletteMono[color - 1]);
        }
        expect(potSolidPaletteColor(0), PircPot.paletteMono.first);
        expect(potSolidPaletteColor(6), PircPot.paletteMono.first);
      },
    );

    test('phase seed is stable per pot and independent of appearance', () {
      final base = potAvatarPhaseSeed('p-butler');
      expect(base, isNot(potAvatarPhaseSeed('p-tester')));
      expect(_resolve(avatarColor: 1).phaseSeed, base);
      expect(_resolve(avatarColor: 5).phaseSeed, base);
      expect(
        _resolve(
          fake: const PotAvatarFake(
            mode: PotMode.solid,
            shapeId: 'cat',
            seed: 99,
            color: Color(0xFF112233),
          ),
        ).phaseSeed,
        base,
      );
      expect(_resolve(fake: const PotAvatarFake(phaseSeed: 77)).phaseSeed, 77);
    });

    test('maps whole-pot statuses on list/profile without live inventions', () {
      final working = _resolve(facts: const PotAvatarFacts(status: 'working'));
      expect(working.presentation.mood, PotMood.working);
      expect(working.presentation.badge, isNull, reason: 'creature default');
      expect(working.presentation.expression, isNull);

      final waiting = _resolve(
        facts: const PotAvatarFacts(status: 'working', needsYou: 2),
      );
      expect(waiting.presentation.mood, PotMood.waiting);

      final paused = _resolve(
        facts: const PotAvatarFacts(state: 'paused', status: 'working'),
      );
      expect(paused.presentation.mood, PotMood.paused);

      final unavailable = _resolve(
        facts: const PotAvatarFacts(state: 'paused', status: 'unavailable'),
      );
      expect(unavailable.presentation.mood, PotMood.off);

      for (final resolved in [working, waiting, paused, unavailable]) {
        expect([
          PotMood.received,
          PotMood.thinking,
          PotMood.replying,
          PotMood.done,
        ], isNot(contains(resolved.presentation.mood)));
        expect(resolved.presentation.expression, isNull);
      }
    });

    test('image mode keeps the uploaded image and its whole-pot badges', () {
      final image = MemoryImage(Uint8List.fromList(_png));
      final idle = _resolve(image: image, avatarColor: 3);
      expect(idle.mode, PotMode.image);
      expect(idle.shapeId, 'circle');
      expect(idle.image, same(image));
      expect(idle.color, PircPot.paletteDefault[2]);
      expect(idle.showInitial, isFalse);
      expect(idle.presentation.badge, isNull);

      final working = _resolve(
        image: image,
        facts: const PotAvatarFacts(status: 'working'),
      );
      expect(working.presentation.mood, PotMood.working);
      expect(working.presentation.badge, PotBadge.working);

      final waiting = _resolve(
        image: image,
        facts: const PotAvatarFacts(needsYou: 1, status: 'working'),
      );
      expect(waiting.presentation.badge, PotBadge.waiting);

      final pausedWorking = _resolve(
        image: image,
        facts: const PotAvatarFacts(state: 'paused', status: 'working'),
      );
      expect(pausedWorking.presentation.badge, PotBadge.working);
      final paused = _resolve(
        image: image,
        facts: const PotAvatarFacts(state: 'paused'),
      );
      expect(paused.presentation.badge, PotBadge.paused);

      final unavailable = _resolve(
        image: image,
        facts: const PotAvatarFacts(state: 'paused', status: 'unavailable'),
      );
      expect(unavailable.presentation.badge, PotBadge.off);
    });

    test('DM and group legacy facts are global only, never another '
        'thread\'s waiting or working', () {
      final image = MemoryImage(Uint8List.fromList(_png));
      for (final surface in [
        PotSurface.dm,
        PotSurface.group,
        PotSurface.work,
        PotSurface.handoff,
      ]) {
        final unresolved = _resolve(
          surface: surface,
          image: image,
          facts: const PotAvatarFacts(status: 'working', needsYou: 3),
        );
        expect(
          unresolved.presentation.mood,
          PotMood.idle,
          reason: surface.name,
        );
        expect(unresolved.presentation.badge, isNull, reason: surface.name);
        expect(unresolved.presentation.expression, isNull);

        final paused = _resolve(
          surface: surface,
          image: image,
          facts: const PotAvatarFacts(
            state: 'paused',
            status: 'working',
            needsYou: 3,
          ),
        );
        expect(paused.presentation.mood, PotMood.paused, reason: surface.name);
        expect(
          paused.presentation.badge,
          PotBadge.paused,
          reason: surface.name,
        );

        final unavailable = _resolve(
          surface: surface,
          image: image,
          facts: const PotAvatarFacts(
            state: 'paused',
            status: 'unavailable',
            needsYou: 3,
          ),
        );
        expect(
          unavailable.presentation.mood,
          PotMood.off,
          reason: surface.name,
        );
        expect(
          unavailable.presentation.badge,
          PotBadge.off,
          reason: surface.name,
        );
      }
    });

    test('group animates only a live speaker, not by default', () {
      final real = _resolve(
        surface: PotSurface.group,
        facts: const PotAvatarFacts(status: 'working'),
      );
      expect(real.presentation.mood, PotMood.idle);
      expect(real.presentation.animate, isFalse);
      expect(real.naturalIdle, isFalse);

      const liveFake = PotAvatarFake(mood: PotMood.replying, animate: true);
      final fakeLive = _resolve(surface: PotSurface.group, fake: liveFake);
      expect(fakeLive.presentation.mood, PotMood.replying);
      expect(fakeLive.presentation.animate, isTrue);
      expect(fakeLive.naturalIdle, isTrue);

      final fakeStill = _resolve(
        surface: PotSurface.group,
        fake: const PotAvatarFake(mood: PotMood.working, animate: false),
      );
      expect(fakeStill.presentation.animate, isFalse);
      expect(fakeStill.naturalIdle, isFalse);

      final typing = PotTypingEvent(
        eventId: 'typing-1',
        at: _t0,
        potId: 'p-butler',
        threadId: 'group-1',
        replyId: 'r1',
        stage: PotTypingStage.replying,
      );
      final liveFacts = _resolve(
        surface: PotSurface.group,
        threadId: 'group-1',
        now: _t0.add(const Duration(seconds: 1)),
        events: [typing],
      );
      expect(liveFacts.presentation.mood, PotMood.replying);
      expect(liveFacts.presentation.animate, isTrue);
      expect(liveFacts.naturalIdle, isTrue);

      final notSpeaker = _resolve(
        surface: PotSurface.group,
        threadId: 'group-1',
        now: _t0.add(const Duration(seconds: 1)),
        groupSpeakerPotId: 'p-other',
        events: [typing],
      );
      expect(notSpeaker.presentation.mood, PotMood.replying);
      expect(notSpeaker.presentation.animate, isFalse);
      expect(notSpeaker.naturalIdle, isFalse);
    });

    test('scoped events resolve through pot_state.dart and fake still '
        'overrides them', () {
      final typing = PotTypingEvent(
        eventId: 'typing-1',
        at: _t0,
        potId: 'p-butler',
        threadId: 'thread-1',
        replyId: 'r1',
        stage: PotTypingStage.replying,
      );
      final now = _t0.add(const Duration(seconds: 1));

      final ownThread = _resolve(
        surface: PotSurface.dm,
        threadId: 'thread-1',
        now: now,
        events: [typing],
        labelOf: (mood) => 'label-${mood.name}',
      );
      expect(ownThread.presentation.mood, PotMood.replying);
      expect(ownThread.presentation.animate, isTrue);
      expect(ownThread.statusLabel, 'label-replying');

      final otherThread = _resolve(
        surface: PotSurface.dm,
        threadId: 'thread-2',
        now: now,
        events: [typing],
      );
      expect(otherThread.presentation.mood, PotMood.idle);
      expect(otherThread.presentation.animate, isTrue);

      final noThread = _resolve(
        surface: PotSurface.dm,
        now: now,
        events: [typing],
      );
      expect(noThread.presentation.mood, PotMood.idle);

      final history = _resolve(
        surface: PotSurface.history,
        threadId: 'thread-1',
        now: now,
        events: [typing],
      );
      expect(history.presentation.mood, PotMood.idle);
      expect(history.presentation.animate, isFalse);

      final fakeWins = _resolve(
        surface: PotSurface.dm,
        threadId: 'thread-1',
        now: now,
        events: [typing],
        fake: const PotAvatarFake(
          mood: PotMood.done,
          badge: PotBadge.lead,
          expression: 'heart',
          animate: false,
        ),
      );
      expect(fakeWins.presentation.mood, PotMood.done);
      expect(fakeWins.presentation.badge, PotBadge.lead);
      expect(fakeWins.presentation.expression, 'heart');
      expect(fakeWins.presentation.animate, isFalse);
    });

    test('whole-pot waiting uses status facts only on list and profile', () {
      const facts = PotAvatarFacts(needsYou: 2, status: 'working');
      final list = _resolve(facts: facts);
      expect(list.presentation.mood, PotMood.waiting);
      final profile = _resolve(surface: PotSurface.profile, facts: facts);
      expect(profile.presentation.mood, PotMood.waiting);
      for (final surface in [
        PotSurface.dm,
        PotSurface.group,
        PotSurface.work,
        PotSurface.handoff,
      ]) {
        final resolved = _resolve(surface: surface, facts: facts);
        expect(resolved.presentation.mood, PotMood.idle, reason: surface.name);
      }
    });

    test('disconnected keeps the static look and stops live performance', () {
      final image = MemoryImage(Uint8List.fromList(_png));
      final working = _resolve(
        image: image,
        facts: const PotAvatarFacts(status: 'working'),
        connected: false,
      );
      expect(working.presentation.mood, PotMood.working);
      expect(working.presentation.badge, PotBadge.working);
      expect(working.presentation.animate, isFalse);
      expect(working.naturalIdle, isFalse);

      final fakeLive = _resolve(
        fake: const PotAvatarFake(
          mood: PotMood.replying,
          expression: 'heart',
          animate: true,
        ),
        connected: false,
      );
      expect(fakeLive.presentation.mood, PotMood.replying);
      expect(fakeLive.presentation.animate, isFalse);
      expect(fakeLive.naturalIdle, isFalse);
    });

    test('history is static identity with no live state or expression', () {
      final image = MemoryImage(Uint8List.fromList(_png));
      final resolved = _resolve(
        surface: PotSurface.history,
        image: image,
        facts: const PotAvatarFacts(
          state: 'paused',
          status: 'working',
          needsYou: 3,
        ),
        threadId: 'thread-1',
        events: [
          PotTypingEvent(
            eventId: 'typing-1',
            at: _t0,
            potId: 'p-butler',
            threadId: 'thread-1',
            replyId: 'r1',
            stage: PotTypingStage.replying,
          ),
        ],
        labelOf: (_) => 'should not be read',
      );
      expect(resolved.mode, PotMode.image);
      expect(resolved.shapeId, 'circle');
      expect(resolved.presentation.mood, PotMood.idle);
      expect(resolved.presentation.badge, isNull);
      expect(resolved.presentation.expression, isNull);
      expect(resolved.presentation.animate, isFalse);
      expect(resolved.naturalIdle, isFalse);
      expect(resolved.statusLabel, isEmpty);
    });

    test('a matching fake controls appearance and facts for its slot', () {
      const fake = PotAvatarFake(
        mode: PotMode.solid,
        shapeId: 'flower',
        seed: 7,
        color: Color(0xFF123456),
        mood: PotMood.replying,
        badge: PotBadge.typing,
        expression: 'question',
        animate: false,
        phaseSeed: 42,
        showInitial: false,
        statusLabel: 'Replying',
      );
      final image = MemoryImage(Uint8List.fromList(_png));
      final resolved = _resolve(
        fake: fake,
        image: image,
        facts: const PotAvatarFacts(status: 'working'),
      );
      expect(resolved.mode, PotMode.solid);
      expect(resolved.shapeId, 'flower');
      expect(resolved.seed, 7);
      expect(resolved.color, const Color(0xFF123456));
      expect(resolved.image, isNull, reason: 'solid does not keep an image');
      expect(resolved.showInitial, isFalse);
      expect(resolved.phaseSeed, 42);
      expect(resolved.presentation.mood, PotMood.replying);
      expect(resolved.presentation.badge, PotBadge.typing);
      expect(resolved.presentation.expression, 'question');
      expect(resolved.presentation.animate, isFalse);
      expect(resolved.statusLabel, 'Replying');
      expect(resolved.naturalIdle, isTrue);
    });

    test('a fake image falls back to the real image and palette colour', () {
      final image = MemoryImage(Uint8List.fromList(_png));
      final fallback = _resolve(
        surface: PotSurface.dm,
        avatarColor: 2,
        fake: const PotAvatarFake(mode: PotMode.image),
        image: image,
      );
      expect(fallback.mode, PotMode.image);
      expect(fallback.image, same(image));
      expect(fallback.shapeId, 'blob');
      expect(fallback.color, PircPot.paletteDefault[1]);

      final custom = MemoryImage(Uint8List(1));
      final chosen = _resolve(
        fake: PotAvatarFake(mode: PotMode.image, image: custom),
        image: image,
      );
      expect(chosen.image, same(custom));

      final solid = _resolve(
        avatarColor: 2,
        fake: const PotAvatarFake(mode: PotMode.solid),
      );
      expect(solid.color, PircPot.paletteMono[1]);
    });

    test('a fake on history still keeps identity but is static', () {
      const fake = PotAvatarFake(
        mode: PotMode.solid,
        shapeId: 'cat',
        mood: PotMood.done,
        badge: PotBadge.lead,
        expression: 'heart',
        animate: true,
        statusLabel: 'Done',
      );
      final resolved = _resolve(surface: PotSurface.history, fake: fake);
      expect(resolved.mode, PotMode.solid);
      expect(resolved.shapeId, 'cat');
      expect(resolved.presentation.mood, PotMood.idle);
      expect(resolved.presentation.badge, isNull);
      expect(resolved.presentation.expression, isNull);
      expect(resolved.presentation.animate, isFalse);
      expect(resolved.naturalIdle, isFalse);
      expect(resolved.statusLabel, isEmpty);
    });
  });

  group('labels', () {
    test('use the dedicated localized state labels', () {
      final en = lookupAppLocalizations(const Locale('en'));
      expect(potAvatarStateLabel(en, PotMood.idle), 'Idle');
      expect(potAvatarStateLabel(en, PotMood.received), 'Message received');
      expect(potAvatarStateLabel(en, PotMood.thinking), 'Thinking');
      expect(potAvatarStateLabel(en, PotMood.replying), 'Replying');
      expect(potAvatarStateLabel(en, PotMood.working), 'Working');
      expect(potAvatarStateLabel(en, PotMood.waiting), 'Waiting for you');
      expect(potAvatarStateLabel(en, PotMood.done), 'Completed');
      expect(potAvatarStateLabel(en, PotMood.paused), 'Paused');
      expect(potAvatarStateLabel(en, PotMood.off), 'Unavailable');

      final zh = lookupAppLocalizations(const Locale('zh', 'TW'));
      expect(potAvatarStateLabel(zh, PotMood.idle), '待命中');
      expect(potAvatarStateLabel(zh, PotMood.received), '已收到訊息');
      expect(potAvatarStateLabel(zh, PotMood.waiting), '等你處理');
      expect(potAvatarStateLabel(zh, PotMood.done), '已完成');
      expect(potAvatarStateLabel(zh, PotMood.paused), '已暫停');
      expect(potAvatarStateLabel(zh, PotMood.off), '無法工作');
    });
  });

  group('real app contexts', () {
    appTest('overrides are scoped by pot ID and surface; list, group stack, '
        'DM header and history keep their own resolver inputs', (tester) async {
      final fixture = ConversationFixture();
      fixture.threads.add(
        threadJson(
          't-colored',
          kind: 'group',
          name: 'Colored group',
          pots: ['p-butler', 'p-tester'],
          avatarColor: 2,
          hostPotId: 'p-butler',
          last: lastJson('hello', at(10, 58), authorId: 'p-butler'),
        ),
      );
      final gateway = fixture.install();
      gateway.json['GET /api/images/img1'] = (_) => ApiResponse(200, _png);
      fixture.pots[2]['profile'] = {
        'name': 'Researcher',
        'avatarColor': 3,
        'avatarImage': 'img1',
      };
      final fakes = {
        const PotAvatarSlot('p-butler', PotSurface.list): const PotAvatarFake(
          mode: PotMode.solid,
          shapeId: 'flower',
          seed: 3,
          color: Color(0xFF334455),
          mood: PotMood.thinking,
          badge: PotBadge.typing,
          expression: 'question',
          phaseSeed: 9,
          statusLabel: 'Thinking',
        ),
        const PotAvatarSlot('p-butler', PotSurface.dm): const PotAvatarFake(
          mood: PotMood.replying,
          badge: PotBadge.typing,
          expression: 'heart',
          animate: false,
        ),
        const PotAvatarSlot('p-butler', PotSurface.group): const PotAvatarFake(
          mode: PotMode.solid,
          shapeId: 'drop',
          seed: 5,
          color: Color(0xFF556677),
        ),
      };
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 2000,
        location: '/chat',
        overrides: [
          potAvatarFakesProvider.overrideWithValue(fakes),
          clockProvider.overrideWithValue(() => fixedNow),
        ],
        reduceMotion: true,
      );

      Finder row(String title) =>
          find.byWidgetPredicate((w) => w is ChatRow && w.title == title);
      PircPotAvatar sole(Finder scope) => tester.widget<PircPotAvatar>(
        find.descendant(of: scope, matching: find.byType(PircPotAvatar)),
      );

      final butler = sole(row('Butler'));
      expect(butler.surface, PotSurface.list);
      expect(butler.mode, PotMode.solid);
      expect(butler.shapeId, 'flower');
      expect(butler.seed, 3);
      expect(butler.color, const Color(0xFF334455));
      expect(butler.phaseSeed, 9);
      expect(butler.presentation.mood, PotMood.thinking);
      expect(butler.presentation.badge, PotBadge.typing);
      expect(butler.presentation.expression, 'question');
      expect(butler.statusLabel, 'Thinking');

      final testerAvatar = sole(row('Tester'));
      expect(testerAvatar.mode, PotMode.creature);
      expect(testerAvatar.shapeId, 'blob');
      expect(testerAvatar.color, PircPot.paletteDefault[1]);
      expect(testerAvatar.phaseSeed, potAvatarPhaseSeed('p-tester'));
      expect(testerAvatar.presentation.mood, PotMood.working);
      expect(testerAvatar.statusLabel, 'Working');

      final researcher = sole(row('Researcher'));
      expect(researcher.mode, PotMode.image);
      expect(researcher.shapeId, 'circle');
      expect(researcher.color, PircPot.paletteDefault[2]);
      expect(researcher.color, isNot(testerAvatar.color));
      expect(researcher.phaseSeed, potAvatarPhaseSeed('p-research'));
      expect(researcher.image, isA<MemoryImage>());

      final members = find.descendant(
        of: row('Mobile team'),
        matching: find.byType(PircPotAvatar),
      );
      final groupAvatars = tester.widgetList<PircPotAvatar>(members).toList();
      expect([for (final a in groupAvatars) a.shapeId], ['drop', 'circle']);
      expect(
        [for (final a in groupAvatars) a.mode],
        [PotMode.solid, PotMode.image],
      );
      expect(
        [for (final a in groupAvatars) a.surface],
        [PotSurface.group, PotSurface.group],
      );
      expect([for (final a in groupAvatars) a.ring], [false, true]);
      expect([for (final a in groupAvatars) a.excludeSemantics], [true, true]);
      // The fake is the controlled live speaker; the real member is static.
      expect(groupAvatars[0].presentation.animate, isTrue);
      expect(groupAvatars[1].presentation.animate, isFalse);
      expect(groupAvatars[1].naturalIdle, isFalse);

      final colored = tester.widget<Avatar>(
        find.descendant(
          of: row('Colored group'),
          matching: find.byType(Avatar),
        ),
      );
      expect(colored.color, 2);
      expect(colored.name, 'Colored group');
      expect(
        find.descendant(
          of: row('Colored group'),
          matching: find.byType(PircPotAvatar),
        ),
        findsNothing,
      );

      container.read(routerProvider).go('/chat?open=pot:p-butler');
      await tester.pumpAndSettle();
      final header = sole(find.byType(ThreadHeader));
      expect(header.surface, PotSurface.dm);
      expect(header.mode, PotMode.creature, reason: 'list fake is scoped');
      expect(header.shapeId, 'blob');
      expect(header.color, PircPot.paletteDefault.first);
      expect(header.phaseSeed, potAvatarPhaseSeed('p-butler'));
      expect(header.presentation.mood, PotMood.replying);
      expect(header.presentation.badge, PotBadge.typing);
      expect(header.presentation.expression, 'heart');
      expect(header.presentation.animate, isFalse);
      expect(header.statusLabel, 'Replying');
      expect(header.excludeSemantics, isTrue);

      final history = sole(
        find.byWidgetPredicate((w) => w is Bubble && !w.mine),
      );
      expect(history.surface, PotSurface.history);
      expect(history.presentation.mood, PotMood.idle);
      expect(history.presentation.badge, isNull);
      expect(history.presentation.expression, isNull);
      expect(history.presentation.animate, isFalse);
      expect(history.naturalIdle, isFalse);
      expect(history.statusLabel, isEmpty);
      expect(tester.takeException(), isNull);
    });

    appTest('DM never shows whole-pot waiting or working from another '
        'thread', (tester) async {
      final fixture = ConversationFixture();
      final gateway = fixture.install();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 2000,
        location: '/chat?open=pot:p-tester',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      PircPotAvatar header() => tester.widget<PircPotAvatar>(
        find.descendant(
          of: find.byType(ThreadHeader),
          matching: find.byType(PircPotAvatar),
        ),
      );
      // Tester's real whole-pot status is working, but the DM legacy
      // fallback cannot borrow it without thread-scoped facts.
      expect(header().presentation.mood, PotMood.idle);
      expect(header().presentation.animate, isTrue);
      expect(header().statusLabel, 'Idle');

      container.read(routerProvider).go('/chat');
      await tester.pumpAndSettle();
      final listAvatar = tester.widget<PircPotAvatar>(
        find.descendant(
          of: find.byWidgetPredicate(
            (w) => w is ChatRow && w.title == 'Tester',
          ),
          matching: find.byType(PircPotAvatar),
        ),
      );
      expect(listAvatar.presentation.mood, PotMood.working);
      expect(listAvatar.presentation.animate, isTrue);
    });

    appTest(
      'disconnected stops list performance without claiming the pot is off',
      (tester) async {
        final fixture = ConversationFixture();
        final gateway = fixture.install();
        await pumpApp(
          tester,
          gateway: gateway,
          width: 375,
          height: 2000,
          location: '/chat',
          overrides: [
            clockProvider.overrideWithValue(() => fixedNow),
            appConnectionStateProvider.overrideWith(
              (ref) => AppConnectionState.offline,
            ),
          ],
          reduceMotion: true,
        );
        final avatar = tester.widget<PircPotAvatar>(
          find.descendant(
            of: find.byWidgetPredicate(
              (w) => w is ChatRow && w.title == 'Tester',
            ),
            matching: find.byType(PircPotAvatar),
          ),
        );
        expect(avatar.presentation.mood, PotMood.working);
        expect(avatar.presentation.animate, isFalse);
        expect(avatar.naturalIdle, isFalse);
        expect(avatar.statusLabel, 'Working');
      },
    );

    appTest('profile and pot_form preview use the profile surface, keep the '
        'anchors and preserve the picker controls', (tester) async {
      final fixture = PotProfileFixture();
      final gateway = fixture.install();
      const fake = PotAvatarFake(
        mode: PotMode.solid,
        shapeId: 'cat',
        seed: 4,
        color: Color(0xFF778899),
        mood: PotMood.idle,
        phaseSeed: 11,
        statusLabel: 'Idle',
      );
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 2400,
        location: '/chat?open=pot:p-butler&side=profile',
        overrides: [
          potAvatarFakesProvider.overrideWithValue({
            const PotAvatarSlot('p-butler', PotSurface.profile): fake,
          }),
          clockProvider.overrideWithValue(() => fixedNow),
        ],
        reduceMotion: true,
      );

      final profile = tester.widget<PircPotAvatar>(
        find.descendant(
          of: find.byType(ProfileHeader),
          matching: find.byType(PircPotAvatar),
        ),
      );
      expect(profile.surface, PotSurface.profile);
      expect(profile.shapeId, 'cat');
      expect(profile.seed, 4);
      expect(profile.color, const Color(0xFF778899));
      expect(profile.diameter, AvatarSize.lg.diameter);
      expect(profile.excludeSemantics, isTrue);
      final pane = tester
          .widget<AdaptiveScaffold>(find.byType(AdaptiveScaffold))
          .paneController!;
      expect(
        pane.anchorRect(potId: 'p-butler', role: PircPaneAnchorRole.profile),
        tester.getRect(
          find.descendant(
            of: find.byType(ProfileHeader),
            matching: find.byType(PircPotAvatar),
          ),
        ),
      );

      container.read(routerProvider).go('/chat?open=settings:p-butler');
      await tester.pumpAndSettle();
      expect(find.byType(AvatarPicker), findsOneWidget);
      final previews = tester
          .widgetList<PircPotAvatar>(
            find.descendant(
              of: find.byType(PotLookForm),
              matching: find.byType(PircPotAvatar),
            ),
          )
          .toList();
      expect(previews, hasLength(2));
      expect([for (final p in previews) p.diameter], [88.0, 28.0]);
      expect([for (final p in previews) p.excludeSemantics], [false, true]);
      for (final preview in previews) {
        expect(preview.surface, PotSurface.profile);
        expect(preview.shapeId, 'cat');
        expect(preview.seed, 4);
        expect(preview.color, const Color(0xFF778899));
        expect(preview.statusLabel, 'Idle');
      }
      final large = find.descendant(
        of: find.byType(PotLookForm),
        matching: find.byWidgetPredicate(
          (w) => w is PircPotAvatar && w.diameter == AvatarSize.lg.diameter,
        ),
      );
      expect(
        pane.anchorRect(potId: 'p-butler', role: PircPaneAnchorRole.appearance),
        tester.getRect(large),
      );
      expect(tester.takeException(), isNull);
    });

    appTest('new-pot preview uses the empty-ID slot without touching its '
        'controls', (tester) async {
      final fixture = ChatFixture();
      final gateway = fixture.install();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 2000,
        location: '/chat?open=new-pot',
        overrides: [
          potAvatarFakesProvider.overrideWithValue({
            const PotAvatarSlot('', PotSurface.profile): const PotAvatarFake(
              mode: PotMode.solid,
              shapeId: 'hexagon',
              seed: 12,
              color: Color(0xFFABCDEF),
              showInitial: true,
              statusLabel: 'Idle',
            ),
          }),
          clockProvider.overrideWithValue(() => fixedNow),
        ],
        reduceMotion: true,
      );
      final previews = tester
          .widgetList<PircPotAvatar>(
            find.descendant(
              of: find.byType(PotLookForm),
              matching: find.byType(PircPotAvatar),
            ),
          )
          .toList();
      expect(previews.map((p) => p.shapeId), everyElement('hexagon'));
      expect(previews.map((p) => p.seed), everyElement(12));
      expect(
        previews.map((p) => p.color),
        everyElement(const Color(0xFFABCDEF)),
      );
      expect(
        [for (final p in previews) p.excludeSemantics],
        [false, true],
        reason: 'top preview only; small preview is excluded',
      );
      expect(find.byType(AvatarPicker), findsOneWidget);
      expect(find.byKey(const ValueKey('pot-name')), findsOneWidget);
      expect(
        container
            .read(routerProvider)
            .routeInformationProvider
            .value
            .uri
            .queryParameters['open'],
        'new-pot',
      );
    });

    appTest('pot_form swatches match the pot preview and only pots use the '
        'F palette', (tester) async {
      final fixture = ChatFixture();
      final gateway = fixture.install();
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 2000,
        location: '/chat?open=new-pot',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      PircPotAvatar preview() => tester.widget<PircPotAvatar>(
        find.descendant(
          of: find.byType(PotLookForm),
          matching: find.byWidgetPredicate(
            (w) => w is PircPotAvatar && w.diameter == AvatarSize.lg.diameter,
          ),
        ),
      );
      expect(preview().color, PircPot.paletteDefault[0]);
      for (var color = 1; color <= 5; color++) {
        final swatch = tester.widget<AvatarSwatch>(
          find.byKey(ValueKey('swatch-$color')),
        );
        expect(swatch.color, potPaletteColor(color), reason: 'swatch $color');
        expect(swatch.color, PircPot.paletteDefault[color - 1]);
        expect(swatch.color, isNot(PircPot.paletteMono[color - 1]));
      }
      await tester.tap(find.byKey(const ValueKey('swatch-3')));
      await tester.pumpAndSettle();
      final chosen = tester.widget<AvatarSwatch>(
        find.byKey(const ValueKey('swatch-3')),
      );
      expect(preview().color, chosen.color);
      expect(preview().color, PircPot.paletteDefault[2]);
      expect(preview().color, isNot(PircPot.paletteDefault[0]));
      expect(
        tester
            .widgetList<PircPotAvatar>(
              find.descendant(
                of: find.byType(PotLookForm),
                matching: find.byType(PircPotAvatar),
              ),
            )
            .map((p) => p.color),
        everyElement(PircPot.paletteDefault[2]),
      );
      final check = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const ValueKey('swatch-3')),
          matching: find.byIcon(LucideIcons.check),
        ),
      );
      expect(check.color, PircPot.eyeDark);
      expect(
        tester.widgetList<Icon>(find.byIcon(LucideIcons.check)).length,
        1,
        reason: 'only the selected swatch has the check mark',
      );
    });

    testWidgets('history reads none of the live avatar providers', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            clockProvider.overrideWith(
              (ref) => throw StateError('clockProvider read on history'),
            ),
            idleMotionProvider.overrideWith(_RejectingIdleMotion.new),
            appConnectionStateProvider.overrideWith(
              (ref) => throw StateError(
                'appConnectionStateProvider read on history',
              ),
            ),
          ],
          child: MaterialApp(
            theme: PircTheme.of(Brightness.light),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(
              body: Center(
                child: PotAvatarView(
                  potId: 'p-butler',
                  name: 'Butler',
                  avatarColor: 1,
                  surface: PotSurface.history,
                  diameter: 48,
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final avatar = tester.widget<PircPotAvatar>(find.byType(PircPotAvatar));
      expect(avatar.surface, PotSurface.history);
      expect(avatar.presentation.mood, PotMood.idle);
      expect(avatar.presentation.animate, isFalse);
      expect(avatar.naturalIdle, isFalse);
      expect(avatar.statusLabel, isEmpty);
    });

    testWidgets('live surfaces still read their motion and connection', (
      tester,
    ) async {
      var clockReads = 0;
      var idleReads = 0;
      var connectionReads = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            clockProvider.overrideWith((ref) {
              clockReads++;
              return () => fixedNow;
            }),
            idleMotionProvider.overrideWith(
              () => _CountingIdleMotion(() => idleReads++),
            ),
            appConnectionStateProvider.overrideWith((ref) {
              connectionReads++;
              return AppConnectionState.online;
            }),
          ],
          child: MaterialApp(
            theme: PircTheme.of(Brightness.light),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(
              body: Center(
                child: PotAvatarView(
                  potId: 'p-butler',
                  name: 'Butler',
                  avatarColor: 1,
                  surface: PotSurface.profile,
                  diameter: 48,
                ),
              ),
            ),
          ),
        ),
      );
      expect(clockReads, greaterThan(0));
      expect(idleReads, greaterThan(0));
      expect(connectionReads, greaterThan(0));
    });

    appTest('ordinary group picker keeps its original swatches', (
      tester,
    ) async {
      final fixture = ChatFixture();
      final gateway = fixture.install();
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 2000,
        location: '/chat?open=new-group',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      expect(find.byType(AvatarPicker), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('swatch-2')));
      await tester.pumpAndSettle();
      for (var color = 1; color <= 5; color++) {
        final swatch = tester.widget<AvatarSwatch>(
          find.byKey(ValueKey('swatch-$color')),
        );
        expect(swatch.color, PircPot.paletteMono[color - 1]);
        expect(swatch.color, isNot(PircPot.paletteDefault[color - 1]));
      }
      expect(find.byIcon(LucideIcons.check), findsNothing);
    });
  });
}

class _RejectingIdleMotion extends IdleMotionNotifier {
  @override
  bool build() => throw StateError('idleMotionProvider read on history');
}

class _CountingIdleMotion extends IdleMotionNotifier {
  _CountingIdleMotion(this.onBuild);

  final VoidCallback onBuild;

  @override
  bool build() {
    onBuild();
    return true;
  }
}
