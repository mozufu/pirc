import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../connection/hints.dart';
import '../preferences.dart';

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

/// The real server facts currently available to the legacy avatar fallback.
/// The reply and expression events of stage 5 are not part of this stage;
/// scoped facts feed the pure resolver in `pot_state.dart` and arrive through
/// [PotAvatarView.presentation] once supplied.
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

bool _globalOnly(PotSurface surface) =>
    surface == PotSurface.dm ||
    surface == PotSurface.group ||
    surface == PotSurface.work ||
    surface == PotSurface.handoff;

/// Legacy whole-pot status fallback. DM, group, work and handoff only use
/// the global unavailable/paused facts here; their thread- or item-scoped
/// facts go through the pure resolver and arrive as [PotPresentation].
PotMood _legacyMood(PotAvatarFacts facts, {required bool globalOnly}) {
  if (facts.status == 'unavailable') return PotMood.off;
  if (facts.state == 'paused') return PotMood.paused;
  if (globalOnly) return PotMood.idle;
  if (facts.needsYou > 0) return PotMood.waiting;
  if (facts.status == 'working') return PotMood.working;
  return PotMood.idle;
}

PotBadge? _legacyBadge(
  PotAvatarFacts facts, {
  required PotMode mode,
  required bool globalOnly,
}) {
  if (mode != PotMode.image) return null;
  if (facts.status == 'unavailable') return PotBadge.off;
  if (!globalOnly) {
    if (facts.needsYou > 0) return PotBadge.waiting;
    if (facts.status == 'working') return PotBadge.working;
  }
  if (facts.state == 'paused') return PotBadge.paused;
  return null;
}

/// Pure resolver for the app adapter: controlled test [fake] first, then the
/// scoped-fact [presentation] supplied by the pure state resolver, then the
/// legacy whole-pot status fallback with surface scoping.
PotAvatarResolved resolvePotAvatar({
  required String name,
  required double diameter,
  required PotSurface surface,
  required PotAvatarFacts facts,
  required ImageProvider? image,
  required PotAvatarFake? fake,
  required PotPresentation? presentation,
  required int phaseSeed,
  required Color paletteColor,
  required Color solidColor,
  required String Function(PotMood mood) statusLabelOf,
  required bool naturalIdle,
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
  } else {
    mode = hasRealImage ? PotMode.image : PotMode.creature;
    shapeId = hasRealImage ? 'circle' : 'blob';
    seed = 1;
    resolvedPhaseSeed = phaseSeed;
    resolvedImage = hasRealImage ? realImage : null;
    color = paletteColor;
    showInitial = !hasRealImage;
  }

  PotMood mood;
  PotBadge? badge;
  String? expression;
  bool animate;
  if (history) {
    mood = PotMood.idle;
    badge = null;
    expression = null;
    animate = false;
  } else if (fake != null) {
    mood = fake.mood;
    badge = fake.badge;
    expression = fake.expression;
    animate = fake.animate;
  } else if (presentation != null) {
    mood = presentation.mood;
    badge = presentation.badge;
    expression = presentation.expression;
    animate = presentation.animate;
  } else {
    final globalOnly = _globalOnly(surface);
    mood = _legacyMood(facts, globalOnly: globalOnly);
    badge = _legacyBadge(facts, mode: mode, globalOnly: globalOnly);
    expression = null;
    animate = surface != PotSurface.group;
  }

  var effectiveNaturalIdle = history ? false : naturalIdle;
  if (!history && surface == PotSurface.group) {
    // A group animates only a live speaker: no default group movement or
    // idle loop unless a fake or scoped facts ask for animation.
    final live = fake != null
        ? fake.animate
        : presentation != null
        ? presentation.animate
        : false;
    if (!live) effectiveNaturalIdle = false;
  }
  if (!connected) {
    animate = false;
    effectiveNaturalIdle = false;
  }

  final statusLabel = history ? '' : fake?.statusLabel ?? statusLabelOf(mood);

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
    presentation: PotPresentation(
      mood: mood,
      badge: badge,
      expression: expression,
      animate: animate,
    ),
    naturalIdle: effectiveNaturalIdle,
    showInitial: showInitial,
    image: resolvedImage,
  );
}

/// The app adapter around [PircPotAvatar]. It keeps the real legacy image,
/// colour and status as fallbacks, uses a supplied scoped-fact
/// [presentation] when available, and lets only a matching test override in
/// [potAvatarFakesProvider] add fake appearance or live facts.
class PotAvatarView extends ConsumerWidget {
  const PotAvatarView({
    super.key,
    required this.potId,
    required this.name,
    required this.avatarColor,
    required this.surface,
    this.size = AvatarSize.standard,
    this.diameter,
    this.image,
    this.facts = const PotAvatarFacts(),
    this.presentation,
    this.background,
    this.ring = false,
    this.excludeSemantics = false,
  });

  final String potId;
  final String name;

  /// The legacy 1–5 avatar colour, indexed into the F palette.
  final int avatarColor;
  final PotSurface surface;
  final AvatarSize size;
  final double? diameter;
  final ImageProvider? image;
  final PotAvatarFacts facts;

  /// Presentation resolved from scoped facts by the pure resolver in
  /// `pot_state.dart` once supplied; null uses the legacy status fallback.
  final PotPresentation? presentation;
  final Color? background;
  final bool ring;
  final bool excludeSemantics;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final fake = ref.watch(
      potAvatarFakesProvider.select(
        (fakes) => fakes[PotAvatarSlot(potId, surface)],
      ),
    );
    final resolved = resolvePotAvatar(
      name: name,
      diameter: diameter ?? size.diameter,
      surface: surface,
      facts: facts,
      image: image,
      fake: fake,
      presentation: presentation,
      phaseSeed: potAvatarPhaseSeed(potId),
      paletteColor: potPaletteColor(avatarColor),
      solidColor: potSolidPaletteColor(avatarColor),
      statusLabelOf: (mood) => potAvatarStateLabel(l10n, mood),
      naturalIdle: ref.watch(idleMotionProvider),
      connected:
          ref.watch(appConnectionStateProvider) == AppConnectionState.online,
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
