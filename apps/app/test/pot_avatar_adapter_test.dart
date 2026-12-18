import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/pot_avatar_adapter.dart';
import 'package:pirc_app/src/chat/pot_conversation_screen.dart';
import 'package:pirc_app/src/chat/pot_form.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

const _creature = Color(0xFFA9BCDD);
const _identity = Color(0xFF5A6E93);

PotAvatarResolved _resolve({
  PotSurface surface = PotSurface.list,
  PotAvatarFacts facts = const PotAvatarFacts(),
  ImageProvider? image,
  PotAvatarFake? fake,
  String Function(PotMood)? labelOf,
  bool naturalIdle = true,
}) => resolvePotAvatar(
  name: 'Butler',
  diameter: 48,
  surface: surface,
  facts: facts,
  image: image,
  fake: fake,
  creatureColor: _creature,
  identityColor: _identity,
  statusLabelOf: labelOf ?? (mood) => mood.name,
  naturalIdle: naturalIdle,
);

/// A 1 × 1 PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYGD4DwABBAEAwS2OUAAAAABJRU5ErkJggg==',
);

void main() {
  group('resolvePotAvatar', () {
    test(
      'missing appearance is the default creature, not the legacy colour',
      () {
        final resolved = _resolve();
        expect(resolved.mode, PotMode.creature);
        expect(resolved.shapeId, 'blob');
        expect(resolved.seed, 1);
        expect(resolved.color, _creature);
        expect(resolved.image, isNull);
        expect(resolved.showInitial, isTrue);
        expect(resolved.presentation.mood, PotMood.idle);
        expect(resolved.presentation.badge, isNull);
        expect(resolved.presentation.expression, isNull);
        expect(resolved.presentation.animate, isTrue);
        expect(resolved.naturalIdle, isTrue);
      },
    );

    test('maps existing real statuses without inventing live facts', () {
      final working = _resolve(facts: const PotAvatarFacts(status: 'working'));
      expect(working.presentation.mood, PotMood.working);
      expect(working.presentation.badge, isNull, reason: 'creature defect');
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

    test('respects an existing uploaded image and its image badges', () {
      final image = MemoryImage(Uint8List.fromList(_png));
      final idle = _resolve(image: image);
      expect(idle.mode, PotMode.image);
      expect(idle.shapeId, 'circle');
      expect(idle.image, same(image));
      expect(idle.color, _identity);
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

      final paused = _resolve(
        image: image,
        facts: const PotAvatarFacts(state: 'paused', status: 'working'),
      );
      expect(paused.presentation.badge, PotBadge.working);
      final onlyPaused = _resolve(
        image: image,
        facts: const PotAvatarFacts(state: 'paused'),
      );
      expect(onlyPaused.presentation.badge, PotBadge.paused);

      final unavailable = _resolve(
        image: image,
        facts: const PotAvatarFacts(state: 'paused', status: 'unavailable'),
      );
      expect(unavailable.presentation.badge, PotBadge.off);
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

    test('a fake image falls back to the real image and identity colour', () {
      final image = MemoryImage(Uint8List.fromList(_png));
      final fallback = _resolve(
        fake: const PotAvatarFake(mode: PotMode.image),
        image: image,
      );
      expect(fallback.mode, PotMode.image);
      expect(fallback.image, same(image));
      expect(fallback.shapeId, 'blob');
      expect(fallback.color, _identity);

      final custom = MemoryImage(Uint8List(1));
      final chosen = _resolve(
        fake: PotAvatarFake(mode: PotMode.image, image: custom),
        image: image,
      );
      expect(chosen.image, same(custom));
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
    test('use the existing localized state labels', () {
      final en = lookupAppLocalizations(const Locale('en'));
      expect(potAvatarStateLabel(en, PotMood.idle), 'Idle');
      expect(potAvatarStateLabel(en, PotMood.working), 'Working');
      expect(potAvatarStateLabel(en, PotMood.paused), 'Paused');
      expect(potAvatarStateLabel(en, PotMood.off), 'Unavailable');
      expect(potAvatarStateLabel(en, PotMood.done), 'Done');
      for (final mood in [
        PotMood.received,
        PotMood.thinking,
        PotMood.replying,
        PotMood.waiting,
      ]) {
        expect(potAvatarStateLabel(en, mood), isEmpty, reason: mood.name);
      }
      final zh = lookupAppLocalizations(const Locale('zh', 'TW'));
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
      expect(testerAvatar.color, _creature);
      expect(testerAvatar.presentation.mood, PotMood.working);
      expect(testerAvatar.statusLabel, 'Working');

      final researcher = sole(row('Researcher'));
      expect(researcher.mode, PotMode.image);
      expect(researcher.shapeId, 'circle');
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
      expect(
        find.descendant(
          of: row('Colored group'),
          matching: find.byType(Avatar),
        ),
        findsOneWidget,
      );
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
      expect(header.color, _creature);
      expect(header.presentation.mood, PotMood.replying);
      expect(header.presentation.badge, PotBadge.typing);
      expect(header.presentation.expression, 'heart');
      expect(header.presentation.animate, isFalse);
      expect(header.statusLabel, isEmpty);

      final history = sole(
        find.byWidgetPredicate((w) => w is Bubble && !w.mine),
      );
      expect(history.surface, PotSurface.history);
      expect(history.presentation.mood, PotMood.idle);
      expect(history.presentation.badge, isNull);
      expect(history.presentation.expression, isNull);
      expect(history.presentation.animate, isFalse);
      expect(history.statusLabel, isEmpty);
      expect(tester.takeException(), isNull);
    });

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
      for (final preview in previews) {
        expect(preview.surface, PotSurface.profile);
        expect(preview.shapeId, 'cat');
        expect(preview.seed, 4);
        expect(preview.color, const Color(0xFF778899));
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
  });
}
