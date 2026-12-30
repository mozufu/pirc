import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../platform/files.dart';
import '../work/composer/model_sheet.dart';
import 'pot_image_editor.dart';
import 'pot_look.dart';

/// The personality templates of step ① (E7).
enum PersonalityTemplate { rigorous, concise, friendly, custom }

/// "Every day", "Every hour": how often a pot reviews, in the largest unit
/// that says [intervalS] exactly (a pot may set any 1 hour to 30 days).
String reviewIntervalText(AppLocalizations l10n, int intervalS) {
  if (intervalS == 604800) return l10n.potProfileReviewWeekly;
  if (intervalS % 86400 == 0) {
    return l10n.potProfileReviewDays(intervalS ~/ 86400);
  }
  if (intervalS % 3600 == 0) {
    return l10n.potProfileReviewHours(intervalS ~/ 3600);
  }
  return l10n.potProfileReviewMinutes((intervalS / 60).round());
}

/// Autonomy review intervals of step ③: off, 1 day, 2 days, 1 week.
const reviewIntervals = <int?>[null, 86400, 172800, 604800];

/// The review a new pot starts with for [reach] (P61): off while it only
/// answers (it does not start on its own), every 2 days otherwise. The
/// Gateway applies the same default when a create request names none.
int? defaultReviewIntervalS(String reach) => reach == 'answer' ? null : 172800;

/// Step indexes of the pot form (0-based).
abstract final class PotStep {
  static const look = 0;
  static const work = 1;
  static const reach = 2;
  static const models = 3;
  static const count = 4;
}

/// A problem the user must fix before going on; each step shows its own.
enum PotIssue {
  nameMissing,
  nameTooLong,
  personalityTooLong,
  introTooLong,
  descriptionTooLong,
  moneyInvalid,
  tokensInvalid,
  outboundInvalid,
  noModel,
}

const _keep = Object();

/// Characters as the Gateway counts them: Unicode scalars after trimming.
int potTextLength(String value) => value.trim().runes.length;

/// The daily token limit a new pot starts with.
const defaultPotTokensDay = 5000000;

/// Everything the four steps edit, kept whole while the user moves
/// between steps. Step 7 (pot settings, E24) edits the same draft and
/// saves each section on its own ([profile], [work], [permissions],
/// [models], [autonomy]).
@immutable
class PotDraft {
  const PotDraft({
    this.name = '',
    this.avatarColor = 1,
    this.avatarImage,
    this.avatarBytes,
    this.look,
    this.personality = '',
    this.template = PersonalityTemplate.custom,
    this.intro = '',
    this.description = '',
    this.responsibilities = const [],
    this.reach = 'answer',
    this.observe = const [],
    this.dm = const DmRules(),
    this.workLocations = const [],
    this.maxConcurrentWorks = 2,
    this.moneyOn = true,
    this.moneyMicros = 20000000,
    this.tokensOn = true,
    this.tokens = defaultPotTokensDay,
    this.noLimitsConfirmed = false,
    this.reviewIntervalS,
    this.reviewPicked = false,
    this.main,
    this.fallbacks = const [],
    this.thinking = 'medium',
    this.thinkingAuto = false,
    this.workModels = const [],
    this.trustPreset = 'standard',
    this.outboundAllowlist = const [],
    this.keepBrowserLogins = false,
  });

  /// A pot's current settings as a draft; [templates] (the localized
  /// template texts) tell which template its personality is.
  factory PotDraft.fromPot(
    Pot pot, {
    Map<PersonalityTemplate, String> templates = const {},
  }) {
    final p = pot.permissions;
    final personality = pot.profile.personality;
    var template = PersonalityTemplate.custom;
    for (final entry in templates.entries) {
      if (entry.value == personality) template = entry.key;
    }
    return PotDraft(
      name: pot.profile.name,
      avatarColor: pot.profile.avatarColor,
      avatarImage: pot.profile.avatarImage,
      look: pot.profile.appearance == null
          ? null
          : potLookFromAppearance(pot.profile.appearance!),
      personality: personality,
      template: template,
      intro: pot.work.intro,
      description: pot.work.description,
      responsibilities: pot.work.responsibilities,
      reach: p.reach,
      observe: p.observe,
      dm: p.dm,
      workLocations: p.workLocations,
      maxConcurrentWorks: p.maxConcurrentWorks,
      moneyOn: p.budgetMoneyMonthMicros != null,
      moneyMicros: p.budgetMoneyMonthMicros ?? 20000000,
      tokensOn: p.budgetTokensDay != null,
      tokens: p.budgetTokensDay ?? defaultPotTokensDay,
      reviewIntervalS: pot.autonomy.intervalS,
      reviewPicked: true,
      main: pot.models.main,
      fallbacks: pot.models.fallbacks,
      thinking: pot.models.thinking,
      thinkingAuto: pot.models.thinkingAuto,
      workModels: pot.models.workModels,
      trustPreset: pot.trust.preset,
      outboundAllowlist: pot.trust.outboundAllowlist,
      keepBrowserLogins: pot.trust.keepBrowserLogins,
    );
  }

  final String name;

  /// 1–5.
  final int avatarColor;

  /// The uploaded picture's image ID; the colour stays the fallback.
  final String? avatarImage;

  /// The picked picture (512 × 512 PNG) for the preview; never sent.
  final Uint8List? avatarBytes;

  /// The appearance draft on a Gateway at `features.pots.version` 2 or
  /// later; null on an older Gateway, which uses [avatarColor] and
  /// [avatarImage] instead.
  final PotLook? look;
  final String personality;

  /// The last template chip chosen; picks the speech preview line.
  final PersonalityTemplate template;

  final String intro;
  final String description;
  final List<PotResponsibility> responsibilities;

  /// `answer`, `observe` or `work`.
  final String reach;

  /// Kept when reach changes, sent only when reach is not `answer`.
  final List<ObserveScope> observe;
  final DmRules dm;

  /// Kept when reach changes, sent only when reach is `work`.
  final List<WorkLocation> workLocations;
  final int maxConcurrentWorks;
  final bool moneyOn;

  /// Money per month in micro-dollars (0 while the field is not a
  /// positive amount).
  final int moneyMicros;
  final bool tokensOn;

  /// Tokens per day (0 while the field is not a positive number).
  final int tokens;

  /// The user confirmed, while editing this draft, that both limits are
  /// off. Not part of what a section sends: it goes beside it as
  /// `confirmNoLimits` ([confirmNoLimits]).
  final bool noLimitsConfirmed;

  /// Both limits are off.
  bool get noLimits => !moneyOn && !tokensOn;

  /// What a save of this draft's permissions confirms.
  bool get confirmNoLimits => noLimits && noLimitsConfirmed;

  /// Seconds between autonomy reviews; null turns them off. A new draft
  /// starts at the default of its reach (off: it only answers).
  final int? reviewIntervalS;

  /// The user picked the review interval: changing reach no longer moves
  /// it. False in a new pot until the first pick; true for a saved pot,
  /// whose stored value a reach change must not touch.
  final bool reviewPicked;

  /// Null until the model list arrives (then the Gateway's default).
  final PotModelChoice? main;
  final List<PotModelChoice> fallbacks;
  final String thinking;
  final bool thinkingAuto;

  /// Kept when reach changes, sent only when reach is `work`.
  final List<PotWorkModel> workModels;

  /// `strict`, `standard` or `trusted` (plans/security.md, Step 3).
  final String trustPreset;

  /// `https://` prefixes it may read at external trust, as typed.
  final List<String> outboundAllowlist;

  /// Keep browser logins (P49): off, the pot's browser starts signed out
  /// each time.
  final bool keepBrowserLogins;

  PotDraft copyWith({
    String? name,
    int? avatarColor,
    Object? avatarImage = _keep,
    Object? avatarBytes = _keep,
    Object? look = _keep,
    String? personality,
    PersonalityTemplate? template,
    String? intro,
    String? description,
    List<PotResponsibility>? responsibilities,
    String? reach,
    List<ObserveScope>? observe,
    DmRules? dm,
    List<WorkLocation>? workLocations,
    int? maxConcurrentWorks,
    bool? moneyOn,
    int? moneyMicros,
    bool? tokensOn,
    int? tokens,
    bool? noLimitsConfirmed,
    Object? reviewIntervalS = _keep,
    bool? reviewPicked,
    Object? main = _keep,
    List<PotModelChoice>? fallbacks,
    String? thinking,
    bool? thinkingAuto,
    List<PotWorkModel>? workModels,
    String? trustPreset,
    List<String>? outboundAllowlist,
    bool? keepBrowserLogins,
  }) => PotDraft(
    name: name ?? this.name,
    avatarColor: avatarColor ?? this.avatarColor,
    avatarImage: identical(avatarImage, _keep)
        ? this.avatarImage
        : avatarImage as String?,
    avatarBytes: identical(avatarBytes, _keep)
        ? this.avatarBytes
        : avatarBytes as Uint8List?,
    look: identical(look, _keep) ? this.look : look as PotLook?,
    personality: personality ?? this.personality,
    template: template ?? this.template,
    intro: intro ?? this.intro,
    description: description ?? this.description,
    responsibilities: responsibilities ?? this.responsibilities,
    reach: reach ?? this.reach,
    observe: observe ?? this.observe,
    dm: dm ?? this.dm,
    workLocations: workLocations ?? this.workLocations,
    maxConcurrentWorks: maxConcurrentWorks ?? this.maxConcurrentWorks,
    moneyOn: moneyOn ?? this.moneyOn,
    moneyMicros: moneyMicros ?? this.moneyMicros,
    tokensOn: tokensOn ?? this.tokensOn,
    tokens: tokens ?? this.tokens,
    noLimitsConfirmed: noLimitsConfirmed ?? this.noLimitsConfirmed,
    reviewIntervalS: identical(reviewIntervalS, _keep)
        ? this.reviewIntervalS
        : reviewIntervalS as int?,
    reviewPicked: reviewPicked ?? this.reviewPicked,
    main: identical(main, _keep) ? this.main : main as PotModelChoice?,
    fallbacks: fallbacks ?? this.fallbacks,
    thinking: thinking ?? this.thinking,
    thinkingAuto: thinkingAuto ?? this.thinkingAuto,
    workModels: workModels ?? this.workModels,
    trustPreset: trustPreset ?? this.trustPreset,
    outboundAllowlist: outboundAllowlist ?? this.outboundAllowlist,
    keepBrowserLogins: keepBrowserLogins ?? this.keepBrowserLogins,
  );

  /// This draft with [reach] chosen: until the user picks a review interval
  /// themselves, the review follows the default of the new reach.
  PotDraft withReach(String reach) => copyWith(
    reach: reach,
    reviewIntervalS: reviewPicked
        ? reviewIntervalS
        : defaultReviewIntervalS(reach),
  );

  /// This draft with the review interval the user picked; it stays through
  /// later reach changes.
  PotDraft withReview(int? intervalS) =>
      copyWith(reviewIntervalS: intervalS, reviewPicked: true);

  /// The main model set to [model], its thinking level fitted to the
  /// levels [model] accepts.
  PotDraft withMain(ModelInfo model) => copyWith(
    main: PotModelChoice(provider: model.provider, model: model.id),
    thinking: fitThinking(thinking, model.thinkingLevels),
  );

  /// The main model from [catalog] when none is chosen yet: the Gateway's
  /// default model, else the first one. Thinking stays Medium (or the
  /// nearest lower level the model accepts).
  PotDraft withDefaultModel(ModelCatalog catalog) {
    if (main != null || catalog.models.isEmpty) return this;
    final preferred = catalog.defaultModel;
    // A default that cannot be used is no reason to pick another for the user.
    if (modelGone(preferred?.provider, preferred?.id, catalog.models) != null) {
      return this;
    }
    final model =
        (preferred == null
            ? null
            : currentModel(catalog.models, preferred.provider, preferred.id)) ??
        catalog.models.first;
    return withMain(model);
  }

  bool get mayWork => reach == 'work';

  PotProfile get profile {
    final currentLook = look;
    if (currentLook == null) {
      return PotProfile(
        name: name.trim(),
        avatarColor: avatarColor,
        personality: personality.trim(),
        avatarImage: avatarImage,
      );
    }
    final appearance = currentLook.appearance;
    return PotProfile(
      name: name.trim(),
      avatarColor: potLegacyAvatarColor(appearance),
      personality: personality.trim(),
      appearance: appearance,
    );
  }

  PotWorkSection get work => PotWorkSection(
    intro: intro.trim(),
    description: description.trim(),
    responsibilities: [
      for (final r in responsibilities)
        PotResponsibility(title: r.title.trim(), detail: r.detail.trim()),
    ],
  );

  /// What the Gateway accepts for this reach: no observe scopes while it
  /// only answers, no work locations unless it may start work.
  PotPermissions get permissions => PotPermissions(
    reach: reach,
    observe: reach == 'answer' ? const [] : observe,
    dm: DmRules(
      send: dm.send,
      receive: dm.receive,
      sendTo: dm.send == 'selected' ? dm.sendTo : const [],
      receiveFrom: dm.receive == 'selected' ? dm.receiveFrom : const [],
    ),
    workLocations: mayWork ? workLocations : const [],
    maxConcurrentWorks: maxConcurrentWorks,
    // A limit left unusable while the step hides it (reach changed) is
    // sent as the default; while shown, [issues] stops the step.
    budgetMoneyMonthMicros: moneyOn
        ? (moneyMicros > 0 ? moneyMicros : 20000000)
        : null,
    budgetTokensDay: tokensOn
        ? (tokens > 0 ? tokens : defaultPotTokensDay)
        : null,
  );

  /// Work models only when it may start work.
  PotModels get models => PotModels(
    main: main ?? const PotModelChoice(provider: '', model: ''),
    fallbacks: fallbacks,
    thinking: thinking,
    thinkingAuto: thinkingAuto,
    workModels: mayWork ? workModels : const [],
  );

  PotAutonomy get autonomy => PotAutonomy(intervalS: reviewIntervalS);

  /// The preset and the allowlist as the Gateway saves it (normalized,
  /// sorted, without duplicates), so a saved draft equals the pot read
  /// back; as typed while an entry is refused ([issues] stops the step).
  PotTrust get trust => PotTrust(
    preset: trustPreset,
    outboundAllowlist:
        normalizeOutboundAllowlist(outboundAllowlist) ?? outboundAllowlist,
    keepBrowserLogins: keepBrowserLogins,
  );

  PotInput toInput() => PotInput(
    profile: profile,
    work: work,
    permissions: permissions,
    models: models,
    autonomy: autonomy,
    trust: trust,
  );

  /// What [step] sends to the Gateway, to compare two drafts section by
  /// section. Step ③ holds the permissions, the review interval and the
  /// trust settings.
  Object? sectionJson(int step) => switch (step) {
    PotStep.look => profile.toJson(),
    PotStep.work => work.toJson(),
    PotStep.reach => [permissions.toJson(), autonomy.toJson(), trust.toJson()],
    _ => models.toJson(),
  };

  PotImageEdit? get _pendingImage =>
      look?.kind == PotAppearance.imageKind ? look?.edit : null;

  /// Whether [step] sends the same as in [other].
  bool sameSection(int step, PotDraft other) =>
      (step != PotStep.look || identical(_pendingImage, other._pendingImage)) &&
      _equalJson(sectionJson(step), other.sectionJson(step));

  /// This draft with [step]'s fields taken from [other] (a pot read again
  /// keeps the user's unsaved edit of that section).
  PotDraft withSectionFrom(int step, PotDraft other) => switch (step) {
    PotStep.look => copyWith(
      name: other.name,
      avatarColor: other.avatarColor,
      avatarImage: other.avatarImage,
      avatarBytes: other.avatarBytes,
      look: other.look,
      personality: other.personality,
      template: other.template,
    ),
    PotStep.work => copyWith(
      intro: other.intro,
      description: other.description,
      responsibilities: other.responsibilities,
    ),
    PotStep.reach => copyWith(
      reach: other.reach,
      observe: other.observe,
      dm: other.dm,
      workLocations: other.workLocations,
      maxConcurrentWorks: other.maxConcurrentWorks,
      moneyOn: other.moneyOn,
      moneyMicros: other.moneyMicros,
      tokensOn: other.tokensOn,
      tokens: other.tokens,
      noLimitsConfirmed: other.noLimitsConfirmed,
      reviewIntervalS: other.reviewIntervalS,
      reviewPicked: other.reviewPicked,
      trustPreset: other.trustPreset,
      outboundAllowlist: other.outboundAllowlist,
      keepBrowserLogins: other.keepBrowserLogins,
    ),
    _ => copyWith(
      main: other.main,
      fallbacks: other.fallbacks,
      thinking: other.thinking,
      thinkingAuto: other.thinkingAuto,
      workModels: other.workModels,
    ),
  };

  /// What keeps [step] from going on.
  Set<PotIssue> issues(int step) => switch (step) {
    PotStep.look => {
      if (potTextLength(name) == 0) PotIssue.nameMissing,
      if (potTextLength(name) > 40) PotIssue.nameTooLong,
      if (potTextLength(personality) > 8000) PotIssue.personalityTooLong,
    },
    PotStep.work => {
      if (potTextLength(intro) > 200) PotIssue.introTooLong,
      if (potTextLength(description) > 8000) PotIssue.descriptionTooLong,
    },
    PotStep.reach => {
      if (mayWork && moneyOn && moneyMicros <= 0) PotIssue.moneyInvalid,
      if (mayWork && tokensOn && tokens <= 0) PotIssue.tokensInvalid,
      if (normalizeOutboundAllowlist(outboundAllowlist) == null)
        PotIssue.outboundInvalid,
    },
    PotStep.models => {if (main == null) PotIssue.noModel},
    _ => const {},
  };
}

bool _equalJson(Object? a, Object? b) {
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.keys.every((key) => b.containsKey(key) && _equalJson(a[key], b[key]));
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_equalJson(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

/// [current] fitted to [levels]: kept when the model accepts it, else the
/// nearest lower level it accepts, else its lowest level. Off (or a model
/// without thinking, which gets `off`) starts again from Medium.
String fitThinking(String current, List<String> levels) =>
    fitThinkingToLevels(current, levels);

/// The thinking levels [model] accepts, lowest first.
List<String> thinkingLevelsOf(ModelInfo? model) => thinkingLevelsFor(model);

/// The step a refused create or save concerns. The Gateway's 400s carry
/// only a code and a message, so this reads them; null when it cannot
/// tell (the current step shows it).
int? potErrorStep(ApiError error) {
  if (error.code == 'unknown_model') return PotStep.models;
  if (error.status != 400 && error.status != 404) return null;
  final message = error.serverMessage.toLowerCase();
  bool starts(String text) => message.startsWith(text);
  bool has(String text) => message.contains(text);
  if (starts('name ') ||
      has('avatarcolor') ||
      starts('personality') ||
      has('picture')) {
    return PotStep.look;
  }
  if (starts('intro') || starts('description') || has('responsibilit')) {
    return PotStep.work;
  }
  if (has('thinking') || has('model')) return PotStep.models;
  if (has('maxconcurrentworks') ||
      has('limit') ||
      has('work location') ||
      has('observ') ||
      has('scope') ||
      has('peers') ||
      has('session') ||
      has('autonomy') ||
      has('outbound') ||
      has('trust') ||
      has('workspace')) {
    return PotStep.reach;
  }
  return null;
}

/// Whether the connected Gateway takes a pot's appearance
/// (`features.pots.version` 2 or later). The form uses it to show the
/// creature, colour and picture editor; an older Gateway keeps the old
/// avatar picker and is never sent an `appearance` or role uploads.
final potAppearanceEnabledProvider = Provider<bool>((ref) {
  final capabilities = ref.watch(
    connectionProvider.select((status) => status.connection?.capabilities),
  );
  return capabilities?.supportsPotAppearance ?? false;
});

/// Whether the connected Gateway lets both of a pot's limits be turned off
/// (`features.potNoLimits`). Without it, the form keeps one of them on.
final potNoLimitsEnabledProvider = Provider<bool>((ref) {
  final capabilities = ref.watch(
    connectionProvider.select((status) => status.connection?.capabilities),
  );
  return capabilities?.supportsPotNoLimits ?? false;
});

/// The creature a new pot starts with before the existing pots are read.
PotLook defaultPotLook() =>
    const PotLook(creature: PotAppearance.creature(swatch: 1, shape: 'blob'));

/// A saved [appearance] as an editable look. Null for a kind or value this
/// build cannot edit (a newer Gateway's appearance).
PotLook? potLookFromAppearance(PotAppearance appearance) {
  final fallback = defaultPotLook();
  switch (appearance.kind) {
    case PotAppearance.creatureKind:
      final swatch = appearance.swatch;
      final shape = appearance.shape;
      if (swatch == null ||
          swatch < 1 ||
          swatch > 8 ||
          shape == null ||
          shape.isEmpty) {
        return null;
      }
      if (shape != PotAppearance.randomShape && appearance.seed != null) {
        return null;
      }
      if (shape == PotAppearance.randomShape && appearance.seed == null) {
        return null;
      }
      if (!PircPotGeometry.shapesById.containsKey(shape) &&
          shape != PotAppearance.randomShape) {
        return null;
      }
      return PotLook(
        creature: appearance,
        color: potLegacyAvatarColor(appearance),
        kind: PotAppearance.creatureKind,
      );
    case PotAppearance.colorKind:
      final swatch = appearance.swatch;
      if (swatch == null || swatch < 1 || swatch > 5) return null;
      return PotLook(
        creature: fallback.creature,
        color: swatch,
        kind: PotAppearance.colorKind,
      );
    case PotAppearance.imageKind:
      final image = appearance.image;
      if (image == null) return null;
      return PotLook(
        creature: fallback.creature,
        color: fallback.color,
        image: image,
        kind: PotAppearance.imageKind,
      );
    default:
      return null;
  }
}

/// The 1 to 5 `avatarColor` an older app reads for [appearance], matching
/// the Gateway: a creature maps its eight swatches to the nearest of five,
/// a solid colour is its swatch, and a picture reads 1.
int potLegacyAvatarColor(PotAppearance appearance) {
  const creature = [1, 2, 3, 4, 5, 1, 3, 1];
  switch (appearance.kind) {
    case PotAppearance.creatureKind:
      final swatch = appearance.swatch ?? 1;
      return creature[swatch.clamp(1, 8) - 1];
    case PotAppearance.colorKind:
      final swatch = appearance.swatch ?? 1;
      return swatch.clamp(1, 5);
    default:
      return 1;
  }
}

/// The next creature for a new pot, walking the owner's pots by colour
/// first and then shape (as the Gateway does): the first combination no
/// existing pot wears, or the least worn one once all 160 are taken.
PotLook nextPotLook(Iterable<PotSummary> existing) {
  final worn = <String, int>{};
  for (final pot in existing) {
    final appearance = pot.appearance;
    if (appearance == null || appearance.kind != PotAppearance.creatureKind) {
      continue;
    }
    final shape = appearance.shape;
    final swatch = appearance.swatch;
    if (shape == null ||
        shape == PotAppearance.randomShape ||
        !PircPotGeometry.shapesById.containsKey(shape) ||
        swatch == null ||
        swatch < 1 ||
        swatch > 8) {
      continue;
    }
    final key = '$swatch:$shape';
    worn[key] = (worn[key] ?? 0) + 1;
  }
  String? bestShape;
  var bestSwatch = 1;
  int? bestCount;
  for (final shape in PircPotGeometry.shapes) {
    for (var swatch = 1; swatch <= 8; swatch++) {
      final count = worn['$swatch:${shape.id}'] ?? 0;
      if (count == 0) {
        return PotLook(
          creature: PotAppearance.creature(swatch: swatch, shape: shape.id),
        );
      }
      if (bestCount == null || count < bestCount) {
        bestCount = count;
        bestSwatch = swatch;
        bestShape = shape.id;
      }
    }
  }
  return PotLook(
    creature: PotAppearance.creature(swatch: bestSwatch, shape: bestShape!),
  );
}

/// Remembers the picture IDs already uploaded for one pending image edit,
/// so a failed thumbnail upload, a refused save or a conflict retry does
/// not upload the same bytes again. Cancel leaves the uploads unreferenced
/// for the Gateway to sweep.
class PotLookUploads {
  // Replacing the draft releases the original bytes, even on a long-lived
  // settings screen. A retry can reuse IDs only on the same connection.
  final _ids = Expando<({ApiClient api, String original, String? thumbnail})>();
}

/// Uploads the pending picture of [look] on its final save, using the
/// original and thumbnail roles, and returns the look with those image IDs
/// and the stored composition. A look whose source is not a picture, or
/// that already has its picture stored, is returned unchanged.
///
/// Only call this on a Gateway whose `features.pots.version` is 2 or later:
/// an older Gateway does not know the upload roles.
Future<PotLook> uploadPotLook(
  PotLook look, {
  required ApiClient api,
  PotLookUploads? uploads,
}) async {
  if (look.kind != PotAppearance.imageKind) return look;
  final edit = look.edit;
  if (edit == null) return look;
  final cache = uploads ?? PotLookUploads();
  final images = ImagesApi(api);
  final cached = cache._ids[edit];
  final reuse = identical(cached?.api, api);
  var original = reuse ? cached?.original : null;
  if (original == null) {
    original = await images.upload(
      edit.original,
      contentType: edit.contentType,
      role: ImageRole.original,
    );
    cache._ids[edit] = (api: api, original: original, thumbnail: null);
  }
  var thumbnail = reuse ? cached?.thumbnail : null;
  if (thumbnail == null) {
    thumbnail = await images.upload(
      edit.thumbnail,
      contentType: 'image/png',
      role: ImageRole.thumbnail,
    );
    cache._ids[edit] = (api: api, original: original, thumbnail: thumbnail);
  }
  final composition = edit.composition;
  final image = PotImageAppearance(
    original: original,
    thumbnail: thumbnail,
    centerX: composition.centerX,
    centerY: composition.centerY,
    scale: composition.scale,
    brightness: composition.brightness,
  );
  return PotLook(
    creature: look.creature,
    color: look.color,
    image: image,
    kind: look.kind,
    edit: null,
  );
}

/// Picks a picture and returns it cropped to a centred square and scaled
/// to 512 × 512 PNG, or null when the user picks nothing. Tests replace
/// it.
final avatarPicturePickerProvider = Provider<Future<Uint8List?> Function()>((
  ref,
) {
  final files = ref.watch(filesPlatformProvider);
  if (files != null) {
    // Android: the system picker; a refused picture throws its reason. The
    // source may be larger than an upload: it is cropped to 512 × 512.
    return () async {
      final pick = await files.pick(
        multiple: false,
        mimeTypes: const ['image/png', 'image/jpeg', 'image/webp'],
        maxBytes: FilesPlatform.maxPickBytes,
      );
      if (pick.refused.isNotEmpty) {
        throw FilesFailure(pick.refused.first.reason);
      }
      if (pick.files.isEmpty) return null;
      return squareAvatarPng(pick.files.first.bytes);
    };
  }
  return () async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'images',
          extensions: ['png', 'jpg', 'jpeg', 'webp'],
          mimeTypes: ['image/png', 'image/jpeg', 'image/webp'],
          uniformTypeIdentifiers: [
            'public.png',
            'public.jpeg',
            'org.webmproject.webp',
          ],
        ),
      ],
    );
    if (file == null) return null;
    return squareAvatarPng(await file.readAsBytes());
  };
});

/// [bytes] (any image the engine decodes) cropped to a centred square and
/// scaled to [size] × [size], as PNG.
Future<Uint8List> squareAvatarPng(Uint8List bytes, {int size = 512}) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final image = (await codec.getNextFrame()).image;
  codec.dispose();
  final side = math.min(image.width, image.height).toDouble();
  final source = Rect.fromLTWH(
    (image.width - side) / 2,
    (image.height - side) / 2,
    side,
    side,
  );
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawImageRect(
    image,
    source,
    Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.high,
  );
  final picture = recorder.endRecording();
  final square = await picture.toImage(size, size);
  picture.dispose();
  image.dispose();
  final data = await square.toByteData(format: ui.ImageByteFormat.png);
  square.dispose();
  return data!.buffer.asUint8List();
}
