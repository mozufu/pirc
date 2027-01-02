import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart' show PotAppearance;
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../connection/hints.dart';
import '../format.dart';
import '../preferences.dart';
import 'any_color.dart';

/// Where a pot avatar appears; part of the fake-data lookup key.
@immutable
class PotAvatarSlot {
  const PotAvatarSlot(this.potId, this.surface);

  /// The pot ID, or `''` for a new pot's unsaved preview.
  final String potId;
  final PotSurface surface;

  @override
  bool operator ==(Object other) =>
      other is PotAvatarSlot &&
      other.potId == potId &&
      other.surface == surface;

  @override
  int get hashCode => Object.hash(potId, surface);
}

/// Controlled test data for one pot on one surface. Never used in production;
/// tests supply it by overriding [potAvatarFakesProvider].
@immutable
class PotAvatarFake {
  const PotAvatarFake({
    this.mode = PotMode.creature,
    this.shapeId = 'blob',
    this.seed = 1,
    this.color,
    this.mood = PotMood.idle,
    this.badge,
    this.expression,
    this.animate = true,
    this.phaseSeed,
    this.image,
    this.showInitial = true,
    this.statusLabel,
  });

  final PotMode mode;
  final String shapeId;
  final int seed;
  final Color? color;
  final PotMood mood;
  final PotBadge? badge;
  final String? expression;
  final bool animate;
  final int? phaseSeed;
  final ImageProvider? image;
  final bool showInitial;
  final String? statusLabel;
}

/// Overridable, per-ID + surface fake data. Production is empty; only tests
/// override this provider.
final potAvatarFakesProvider = Provider<Map<PotAvatarSlot, PotAvatarFake>>(
  (ref) => const {},
);

/// The real server facts currently available to the avatar adapter. Reply,
/// work, handoff and expression events are supplied separately and resolved
/// by the pure resolver in `pot_state.dart`.
@immutable
class PotAvatarFacts {
  const PotAvatarFacts({
    this.state = 'active',
    this.status = 'idle',
    this.needsYou = 0,
  });

  final String state;
  final String status;
  final int needsYou;
}

/// The resolved props for [PircPotAvatar].
@immutable
class PotAvatarResolved {
  const PotAvatarResolved({
    required this.name,
    required this.statusLabel,
    required this.color,
    required this.diameter,
    required this.surface,
    required this.shapeId,
    required this.seed,
    required this.phaseSeed,
    required this.mode,
    required this.presentation,
    required this.naturalIdle,
    required this.showInitial,
    required this.image,
  });

  final String name;
  final String statusLabel;
  final Color color;
  final double diameter;
  final PotSurface surface;
  final String shapeId;
  final int seed;
  final int phaseSeed;
  final PotMode mode;
  final PotPresentation presentation;
  final bool naturalIdle;
  final bool showInitial;
  final ImageProvider? image;
}

/// The first five F creature colours shown by the existing 1–5 picker.
final List<Color> potCreaturePalette = List<Color>.unmodifiable(
  PircPot.paletteDefault.take(5),
);

/// F creature colour for the existing 1-based `avatarColor`; out-of-range
/// values use the first colour. Only pots use this; ordinary account and
/// group avatars keep their legacy identity colours.
Color potPaletteColor(int avatarColor) {
  final index = avatarColor - 1;
  if (index < 0 || index >= potCreaturePalette.length) {
    return potCreaturePalette.first;
  }
  return potCreaturePalette[index];
}

/// F solid-mode colour for the existing 1-based `avatarColor`; out-of-range
/// values use the first colour.
Color potSolidPaletteColor(int avatarColor) {
  final index = avatarColor - 1;
  if (index < 0 || index >= PircPot.paletteMono.length) {
    return PircPot.paletteMono.first;
  }
  return PircPot.paletteMono[index];
}

/// Stable per-pot animation phase seed. It depends only on the pot ID, never
/// on its appearance or shape seed.
int potAvatarPhaseSeed(String potId) {
  var hash = 0x811C9DC5 & 0x7FFFFFFF;
  for (final unit in potId.codeUnits) {
    hash = (hash * 31 + unit) & 0x7FFFFFFF;
  }
  return hash;
}

/// Localized labels for all nine avatar states.
String potAvatarStateLabel(AppLocalizations l10n, PotMood mood) =>
    switch (mood) {
      PotMood.idle => l10n.potIdle,
      PotMood.received => l10n.potReceived,
      PotMood.thinking => l10n.potThinking,
      PotMood.replying => l10n.potReplying,
      PotMood.working => l10n.potWorking,
      PotMood.waiting => l10n.potWaiting,
      PotMood.done => l10n.potDone,
      PotMood.paused => l10n.potPaused,
      PotMood.off => l10n.potUnavailable,
    };

/// Resolves the adapter props: controlled test [fake] first, otherwise the
/// pure `pot_state.dart` resolver over the status facts and scoped events.
PotAvatarResolved resolvePotAvatar({
  required String potId,
  required String name,
  required double diameter,
  required PotSurface surface,
  required PotAvatarFacts facts,
  required ImageProvider? image,
  required PotAvatarFake? fake,
  required int phaseSeed,
  required Color paletteColor,
  required Color solidColor,
  required String Function(PotMood mood) statusLabelOf,
  required bool naturalIdle,
  PotAppearance? appearance,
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
  bool connected = true,
}) {
  final history = surface == PotSurface.history;
  final realImage = image;
  final hasRealImage = realImage != null;

  final PotMode mode;
  final String shapeId;
  final int seed;
  final int resolvedPhaseSeed;
  final Color color;
  final bool showInitial;
  final ImageProvider? resolvedImage;

  if (fake != null) {
    mode = fake.mode;
    shapeId = fake.shapeId;
    seed = fake.seed;
    resolvedPhaseSeed = fake.phaseSeed ?? phaseSeed;
    resolvedImage = mode == PotMode.image ? fake.image ?? realImage : null;
    color = fake.color ?? (mode == PotMode.solid ? solidColor : paletteColor);
    showInitial = fake.showInitial;
  } else if (appearance != null) {
    mode = switch (appearance.kind) {
      PotAppearance.colorKind => PotMode.solid,
      PotAppearance.imageKind => PotMode.image,
      _ => PotMode.creature,
    };
    shapeId = mode == PotMode.creature ? appearance.shape ?? 'blob' : 'circle';
    seed = appearance.seed ?? 1;
    resolvedPhaseSeed = phaseSeed;
    resolvedImage = mode == PotMode.image ? realImage : null;
    final swatch = appearance.swatch ?? 1;
    color = switch (mode) {
      PotMode.creature || PotMode.solid when potOwnColor(appearance) != null =>
        potOwnColor(appearance)!,
      PotMode.creature
          when swatch > 0 && swatch <= PircPot.paletteDefault.length =>
        PircPot.paletteDefault[swatch - 1],
      PotMode.solid => potSolidPaletteColor(swatch),
      _ => paletteColor,
    };
    showInitial = mode == PotMode.solid;
  } else {
    mode = hasRealImage ? PotMode.image : PotMode.creature;
    shapeId = hasRealImage ? 'circle' : 'blob';
    seed = 1;
    resolvedPhaseSeed = phaseSeed;
    resolvedImage = hasRealImage ? realImage : null;
    color = paletteColor;
    showInitial = !hasRealImage;
  }

  final PotPresentation presentation;
  if (history) {
    presentation = const PotPresentation(animate: false);
  } else if (fake != null) {
    final controlled = PotPresentation(
      mood: fake.mood,
      badge: fake.badge,
      expression: fake.expression,
      animate: fake.animate,
    );
    presentation = connected ? controlled : controlled.copyWith(animate: false);
  } else {
    presentation = resolvePotPresentation(
      PotStateInput(
        potId: potId,
        surface: surface,
        mode: mode,
        now: now ?? DateTime.fromMillisecondsSinceEpoch(0),
        threadId: threadId,
        workId: workId,
        handoffId: handoffId,
        replyId: replyId,
        groupSpeakerPotId: groupSpeakerPotId,
        status: PotStatusFacts(
          paused: facts.state == 'paused',
          unavailable: facts.status == 'unavailable',
          working: facts.status == 'working',
          waiting: facts.needsYou > 0,
        ),
        events: events,
        connected: connected,
        proactiveExpressions: proactiveExpressions,
        proactiveExpressionsEnabledAt: proactiveExpressionsEnabledAt,
        playedExpressionEventIds: playedExpressionEventIds,
      ),
    );
  }

  var effectiveNaturalIdle = history ? false : naturalIdle;
  if (!history && surface == PotSurface.group && !presentation.animate) {
    effectiveNaturalIdle = false;
  }
  if (!connected) effectiveNaturalIdle = false;

  final statusLabel = history
      ? ''
      : fake?.statusLabel ?? statusLabelOf(presentation.mood);

  return PotAvatarResolved(
    name: name,
    statusLabel: statusLabel,
    color: color,
    diameter: diameter,
    surface: surface,
    shapeId: shapeId,
    seed: seed,
    phaseSeed: resolvedPhaseSeed,
    mode: mode,
    presentation: presentation,
    naturalIdle: effectiveNaturalIdle,
    showInitial: showInitial,
    image: resolvedImage,
  );
}

/// The app adapter around [PircPotAvatar]. It keeps the real legacy image and
/// colour as fallbacks, resolves the presentation through the pure
/// `pot_state.dart` resolver, and lets only a matching test override in
/// [potAvatarFakesProvider] add fake appearance or live facts.
class PotAvatarView extends ConsumerWidget {
  const PotAvatarView({
    super.key,
    required this.potId,
    required this.name,
    required this.avatarColor,
    this.appearance,
    required this.surface,
    this.size = AvatarSize.standard,
    this.diameter,
    this.image,
    this.facts = const PotAvatarFacts(),
    this.events = const <PotEvent>[],
    this.now,
    this.threadId,
    this.workId,
    this.handoffId,
    this.replyId,
    this.groupSpeakerPotId,
    this.proactiveExpressions,
    this.proactiveExpressionsEnabledAt,
    this.playedExpressionEventIds = const <String>{},
    this.background,
    this.ring = false,
    this.excludeSemantics = false,
  });

  final String potId;
  final String name;

  /// The legacy 1–5 avatar colour, indexed into the F palette.
  final int avatarColor;
  final PotAppearance? appearance;
  final PotSurface surface;
  final AvatarSize size;
  final double? diameter;
  final ImageProvider? image;
  final PotAvatarFacts facts;

  /// Scoped events and filters for the pure state resolver.
  final List<PotEvent> events;
  final DateTime? now;
  final String? threadId;
  final String? workId;
  final String? handoffId;
  final String? replyId;
  final String? groupSpeakerPotId;
  final bool? proactiveExpressions;
  final DateTime? proactiveExpressionsEnabledAt;
  final Set<String> playedExpressionEventIds;

  final Color? background;
  final bool ring;
  final bool excludeSemantics;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final history = surface == PotSurface.history;
    final clock = history ? null : ref.watch(clockProvider);
    final fake = ref.watch(
      potAvatarFakesProvider.select(
        (fakes) => fakes[PotAvatarSlot(potId, surface)],
      ),
    );
    final naturalIdle = history ? false : ref.watch(idleMotionProvider);
    final connected = history
        ? true
        : ref.watch(appConnectionStateProvider) == AppConnectionState.online;
    final resolved = resolvePotAvatar(
      potId: potId,
      name: name,
      diameter: diameter ?? size.diameter,
      surface: surface,
      facts: facts,
      appearance: appearance,
      image: image,
      fake: fake,
      phaseSeed: potAvatarPhaseSeed(potId),
      paletteColor: potPaletteColor(avatarColor),
      solidColor: potSolidPaletteColor(avatarColor),
      statusLabelOf: (mood) => potAvatarStateLabel(l10n, mood),
      naturalIdle: naturalIdle,
      events: events,
      now: now ?? clock?.call(),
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
    return PircPotAvatar(
      name: resolved.name,
      statusLabel: resolved.statusLabel,
      color: resolved.color,
      diameter: resolved.diameter,
      surface: resolved.surface,
      shapeId: resolved.shapeId,
      seed: resolved.seed,
      phaseSeed: resolved.phaseSeed,
      mode: resolved.mode,
      presentation: resolved.presentation,
      naturalIdle: resolved.naturalIdle,
      background: background,
      ring: ring,
      image: resolved.image,
      showInitial: resolved.showInitial,
      excludeSemantics: excludeSemantics,
    );
  }
}
