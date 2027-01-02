import 'dart:convert';

import 'package:meta/meta.dart';

import '../api_client.dart';
import '../json.dart';
import '../models/capabilities.dart';
import 'decisions_api.dart';

List<String> _strings(Object? json) => [
  for (final item in array(json) ?? const []) ?text(item),
];

/// What is left of a pot's budget in the current windows.
///
/// Provisional: the Gateway adds `budgetLeft` in M7 step 0.
@immutable
class BudgetLeft {
  const BudgetLeft({this.moneyMicros, this.tokens});

  /// The Gateway names no remainder for either unit: the pot has no limit.
  bool get noLimits => moneyMicros == null && tokens == null;

  static BudgetLeft? fromJson(Object? json) => json is Map
      ? BudgetLeft(
          moneyMicros: number(field(json, 'moneyMicros')),
          tokens: number(field(json, 'tokens')),
        )
      : null;

  /// Money left this month, in micro-dollars; null when the limit is off.
  final int? moneyMicros;

  /// Tokens left today; null when the limit is off.
  final int? tokens;
}

/// A real number from JSON (`number` cuts fractions).
double? _real(Object? value) =>
    value is num && value.isFinite ? value.toDouble() : null;

/// The picture of an image appearance and the composition the app rendered
/// its 512 x 512 thumbnail with (`profile.appearance.image`).
///
/// [centerX] and [centerY] are the crop centre as a fraction (0 to 1) of the
/// original's width and height, [scale] the zoom (1 to 3) and [brightness]
/// an integer from -50 to 50, so two devices draw the same composition. The
/// IDs come from `ImagesApi.upload` with `ImageRole.original` and
/// `ImageRole.thumbnail`.
@immutable
class PotImageAppearance {
  const PotImageAppearance({
    required this.original,
    required this.thumbnail,
    this.centerX = 0.5,
    this.centerY = 0.5,
    this.scale = 1,
    this.brightness = 0,
  });

  static PotImageAppearance? fromJson(Object? json) {
    if (json is! Map) return null;
    final original = text(field(json, 'original'));
    final thumbnail = text(field(json, 'thumbnail'));
    if (original == null || thumbnail == null) return null;
    return PotImageAppearance(
      original: original,
      thumbnail: thumbnail,
      centerX: _real(field(json, 'centerX')) ?? 0.5,
      centerY: _real(field(json, 'centerY')) ?? 0.5,
      scale: _real(field(json, 'scale')) ?? 1,
      brightness: number(field(json, 'brightness')) ?? 0,
    );
  }

  /// The original picture's image ID.
  final String original;

  /// The 512 x 512 PNG thumbnail's image ID.
  final String thumbnail;
  final double centerX;
  final double centerY;
  final double scale;
  final int brightness;

  Map<String, Object?> toJson() => {
    'original': original,
    'thumbnail': thumbnail,
    'centerX': centerX,
    'centerY': centerY,
    'scale': scale,
    'brightness': brightness,
  };

  @override
  bool operator ==(Object other) =>
      other is PotImageAppearance &&
      other.original == original &&
      other.thumbnail == thumbnail &&
      other.centerX == centerX &&
      other.centerY == centerY &&
      other.scale == scale &&
      other.brightness == brightness;

  @override
  int get hashCode =>
      Object.hash(original, thumbnail, centerX, centerY, scale, brightness);

  @override
  String toString() => 'PotImageAppearance($original, $thumbnail)';
}

/// How a pot looks (`profile.appearance`): a creature, a solid colour or a
/// picture. Which fields a [kind] takes is the Gateway's rule, and it
/// answers `400 invalid_input` with the reason when a write breaks it:
///
/// - [creatureKind]: [swatch] 1 to 8 (the `palette.default` order of
///   `docs/design/data/pot-avatar.json`) and a [shape], one of that file's 20
///   shape IDs or [randomShape]; a [seed] (0 to 4294967295) exactly when the
///   shape is [randomShape];
/// - [colorKind]: [swatch] 1 to 5 and nothing else;
/// - [imageKind]: [image] and nothing else.
@immutable
class PotAppearance {
  const PotAppearance({
    required this.kind,
    this.swatch,
    this.customColor,
    this.shape,
    this.seed,
    this.image,
  });

  /// A creature of `swatch` (1 to 8) and `shape` (a shape ID).
  const PotAppearance.creature({
    required int swatch,
    required String shape,
    String? customColor,
  }) : this(
         kind: creatureKind,
         swatch: swatch,
         customColor: customColor,
         shape: shape,
       );

  /// A creature whose shape is drawn from `seed`.
  const PotAppearance.randomCreature({
    required int swatch,
    required int seed,
    String? customColor,
  }) : this(
         kind: creatureKind,
         swatch: swatch,
         customColor: customColor,
         shape: randomShape,
         seed: seed,
       );

  /// A solid colour of `swatch` (1 to 5).
  const PotAppearance.color(int swatch, {String? customColor})
    : this(kind: colorKind, swatch: swatch, customColor: customColor);

  /// A picture and its composition.
  const PotAppearance.picture(PotImageAppearance image)
    : this(kind: imageKind, image: image);

  static const creatureKind = 'creature';
  static const colorKind = 'color';
  static const imageKind = 'image';

  /// The shape ID of a creature whose outline comes from its seed.
  static const randomShape = 'random';

  static PotAppearance? fromJson(Object? json) {
    final kind = str(field(json, 'kind'));
    if (kind == null) return null;
    return PotAppearance(
      kind: kind,
      swatch: number(field(json, 'swatch')),
      customColor: str(field(json, 'customColor')),
      shape: str(field(json, 'shape')),
      seed: number(field(json, 'seed')),
      image: PotImageAppearance.fromJson(field(json, 'image')),
    );
  }

  /// `creature`, `color` or `image`; another value is a kind a newer Gateway
  /// added.
  final String kind;
  final int? swatch;

  /// A colour of the user's own, `#RRGGBB`, for a creature or a solid colour;
  /// [swatch] is then the nearest given one. Only for a Gateway with
  /// [Capabilities.supportsCustomColors].
  final String? customColor;
  final String? shape;
  final int? seed;
  final PotImageAppearance? image;

  /// Only the fields that are set are sent.
  Map<String, Object?> toJson() => {
    'kind': kind,
    'swatch': ?swatch,
    'customColor': ?customColor,
    'shape': ?shape,
    'seed': ?seed,
    'image': ?image?.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is PotAppearance &&
      other.kind == kind &&
      other.swatch == swatch &&
      other.customColor == customColor &&
      other.shape == shape &&
      other.seed == seed &&
      other.image == image;

  @override
  int get hashCode =>
      Object.hash(kind, swatch, customColor, shape, seed, image);

  @override
  String toString() => 'PotAppearance(${toJson()})';
}

/// A pot as the lists need it (`GET /api/pots`).
@immutable
class PotSummary {
  const PotSummary({
    required this.id,
    required this.name,
    this.state = 'active',
    this.avatarColor = 1,
    this.avatarImage,
    this.appearance,
    this.intro = '',
    this.status = 'idle',
    this.needsYou = 0,
    this.budgetLeft,
    this.sessionId,
    this.contextTrust = 'external',
    this.contextExternalSince,
  });

  factory PotSummary.fromJson(Object? json) {
    final profile = PotProfile.fromJson(field(json, 'profile'));
    return PotSummary(
      id: text(field(json, 'id')) ?? '',
      name: profile.name,
      state: str(field(json, 'state')) ?? 'active',
      avatarColor: profile.avatarColor,
      avatarImage: profile.avatarImage,
      appearance: profile.appearance,
      intro: str(field(field(json, 'work'), 'intro')) ?? '',
      status: str(field(json, 'status')) ?? 'idle',
      needsYou: number(field(json, 'needsYou')) ?? 0,
      budgetLeft: BudgetLeft.fromJson(field(json, 'budgetLeft')),
      sessionId: text(field(json, 'sessionId')),
      contextTrust: str(field(json, 'contextTrust')) ?? 'external',
      contextExternalSince: number(field(json, 'contextExternalSince')),
    );
  }

  final String id;
  final String name;

  /// `active`, `paused` or `archived`.
  final String state;

  /// 1–5 (`avatar.<n>`): derived by the Gateway from [appearance] so an older
  /// app keeps parsing (a solid colour is its swatch; a creature's swatches
  /// 1 to 8 read as 1, 2, 3, 4, 5, 1, 3, 1; a picture reads 1).
  final int avatarColor;

  /// The thumbnail's image ID for `GET /api/images/{id}` when the pot's
  /// appearance is a picture (the Gateway no longer sends `avatarImage`).
  final String? avatarImage;

  /// How the pot looks; null from a Gateway older than `features.pots`
  /// version 2.
  final PotAppearance? appearance;

  /// The one-line introduction (`work.intro`).
  final String intro;

  /// `working`, `idle` or `unavailable` (provisional, step 0).
  final String status;

  /// How many items wait on the user (provisional, step 0).
  final int needsYou;

  /// Provisional, step 0.
  final BudgetLeft? budgetLeft;
  final String? sessionId;

  /// The trust of the pot's session context: `clean` or `external`
  /// (plans/security.md, Step 3). Unknown counts as `external`.
  final String contextTrust;

  /// When the context became external, epoch milliseconds.
  final int? contextExternalSince;

  /// The context has read outside content (P42: a neutral fact).
  bool get external => contextTrust == 'external';
}

/// How long a pot's answers are.
enum PotAnswerLength {
  short,
  normal,
  detailed;

  static PotAnswerLength? fromWire(String? wire) =>
      values.where((length) => length.name == wire).firstOrNull;
}

/// Who a pot is: the first step of the design.
@immutable
class PotProfile {
  const PotProfile({
    required this.name,
    this.avatarColor = 1,
    this.personality = '',
    this.avatarImage,
    this.appearance,
    this.answerLength,
  });

  factory PotProfile.fromJson(Object? json) {
    final appearance = PotAppearance.fromJson(field(json, 'appearance'));
    return PotProfile(
      name: str(field(json, 'name')) ?? '',
      avatarColor: number(field(json, 'avatarColor')) ?? 1,
      personality: str(field(json, 'personality')) ?? '',
      avatarImage:
          str(field(json, 'avatarImage')) ?? appearance?.image?.thumbnail,
      appearance: appearance,
      answerLength: PotAnswerLength.fromWire(str(field(json, 'answerLength'))),
    );
  }

  final String name;

  /// 1–5 (`avatar.<n>`), read only: the Gateway derives it from
  /// [appearance] so an older app keeps parsing (a solid colour is its
  /// swatch; a creature's swatches 1 to 8 read as 1, 2, 3, 4, 5, 1, 3, 1; a
  /// picture reads 1). A Gateway at `features.pots` version 2 checks it to be
  /// 1 to 5 on a write and then ignores it.
  final int avatarColor;
  final String personality;

  /// The thumbnail's image ID when [appearance] is a picture, for the
  /// screens that draw a pot from an image ID. Sent only when set, and
  /// ignored by a Gateway at `features.pots` version 2; a pot's picture is
  /// [appearance].
  final String? avatarImage;

  /// How the pot looks. A write without it keeps the stored look (a new pot
  /// gets the next creature the owner's pots do not wear). Do not send it to
  /// a Gateway whose `features.pots.version` is below 2.
  final PotAppearance? appearance;

  /// Null from a Gateway without `features.potAnswerLength`, and for a length
  /// this app does not know. A write without it keeps the stored one (a new
  /// pot answers briefly).
  final PotAnswerLength? answerLength;

  Map<String, Object?> toJson({bool includeAppearance = true}) => {
    'name': name,
    'avatarColor': avatarColor,
    'personality': personality,
    'avatarImage': ?avatarImage,
    if (includeAppearance) 'appearance': ?appearance?.toJson(),
    'answerLength': ?answerLength?.name,
  };
}

@immutable
class PotResponsibility {
  const PotResponsibility({required this.title, this.detail = ''});

  factory PotResponsibility.fromJson(Object? json) => PotResponsibility(
    title: str(field(json, 'title')) ?? '',
    detail: str(field(json, 'detail')) ?? '',
  );

  final String title;
  final String detail;

  Map<String, Object?> toJson() => {'title': title, 'detail': detail};
}

/// What a pot does: the second step of the design (the `work` section).
@immutable
class PotWorkSection {
  const PotWorkSection({
    this.intro = '',
    this.description = '',
    this.responsibilities = const [],
  });

  factory PotWorkSection.fromJson(Object? json) => PotWorkSection(
    intro: str(field(json, 'intro')) ?? '',
    description: str(field(json, 'description')) ?? '',
    responsibilities: [
      for (final item in array(field(json, 'responsibilities')) ?? const [])
        PotResponsibility.fromJson(item),
    ],
  );

  final String intro;
  final String description;
  final List<PotResponsibility> responsibilities;

  Map<String, Object?> toJson() => {
    'intro': intro,
    'description': description,
    'responsibilities': [for (final r in responsibilities) r.toJson()],
  };
}

/// A source a pot observes.
@immutable
class ObserveScope {
  const ObserveScope({required this.kind, this.ref = '', this.lead = false});

  factory ObserveScope.fromJson(Object? json) => ObserveScope(
    kind: str(field(json, 'kind')) ?? '',
    ref: text(field(json, 'ref')) ?? '',
    lead: field(json, 'lead') == true,
  );

  /// `project`, `workspace`, `session`, `calendar` or `schedules`.
  final String kind;
  final String ref;
  final bool lead;

  Map<String, Object?> toJson() => {'kind': kind, 'ref': ref, 'lead': lead};
}

/// A workspace where a pot may open work.
@immutable
class WorkLocation {
  const WorkLocation({required this.workspaceId, this.access = 'read'});

  factory WorkLocation.fromJson(Object? json) => WorkLocation(
    workspaceId: str(field(json, 'workspaceId')) ?? '',
    access: str(field(json, 'access')) ?? 'read',
  );

  final String workspaceId;

  /// `read` or `write`.
  final String access;

  Map<String, Object?> toJson() => {
    'workspaceId': workspaceId,
    'access': access,
  };
}

/// Who a pot may message and hear from.
@immutable
class DmRules {
  const DmRules({
    this.send = 'all',
    this.receive = 'all',
    this.sendTo = const [],
    this.receiveFrom = const [],
  });

  factory DmRules.fromJson(Object? json) => DmRules(
    send: str(field(json, 'send')) ?? 'all',
    receive: str(field(json, 'receive')) ?? 'all',
    sendTo: _strings(field(json, 'sendTo')),
    receiveFrom: _strings(field(json, 'receiveFrom')),
  );

  /// `all`, `selected` or `off`.
  final String send;
  final String receive;

  /// Pot IDs, used when [send] is `selected`.
  final List<String> sendTo;

  /// Pot IDs, used when [receive] is `selected`.
  final List<String> receiveFrom;

  Map<String, Object?> toJson() => {
    'send': send,
    'receive': receive,
    'sendTo': sendTo,
    'receiveFrom': receiveFrom,
  };
}

/// What a pot may do: the third step of the design.
@immutable
class PotPermissions {
  const PotPermissions({
    this.reach = 'answer',
    this.observe = const [],
    this.dm = const DmRules(),
    this.workLocations = const [],
    this.maxConcurrentWorks = 2,
    this.budgetMoneyMonthMicros = 20000000,
    this.budgetTokensDay = 2000000,
  });

  factory PotPermissions.fromJson(Object? json) => PotPermissions(
    reach: str(field(json, 'reach')) ?? 'answer',
    observe: [
      for (final scope in array(field(json, 'observe')) ?? const [])
        ObserveScope.fromJson(scope),
    ],
    dm: DmRules.fromJson(field(json, 'dm')),
    workLocations: [
      for (final location in array(field(json, 'workLocations')) ?? const [])
        WorkLocation.fromJson(location),
    ],
    maxConcurrentWorks: number(field(json, 'maxConcurrentWorks')) ?? 0,
    budgetMoneyMonthMicros: number(field(json, 'budgetMoneyMonthMicros')),
    budgetTokensDay: number(field(json, 'budgetTokensDay')),
  );

  /// `answer`, `observe` or `work`.
  final String reach;
  final List<ObserveScope> observe;
  final DmRules dm;
  final List<WorkLocation> workLocations;
  final int maxConcurrentWorks;

  /// Money per month in micro-dollars; null turns the limit off (step 0).
  final int? budgetMoneyMonthMicros;

  /// Tokens per day; null turns the limit off (step 0).
  final int? budgetTokensDay;

  /// Both limits are off. The Gateway saves that only with
  /// `confirmNoLimits`, or for a pot that already has none.
  bool get noLimits =>
      budgetMoneyMonthMicros == null && budgetTokensDay == null;

  Map<String, Object?> toJson() => {
    'reach': reach,
    'observe': [for (final scope in observe) scope.toJson()],
    'dm': dm.toJson(),
    'workLocations': [for (final location in workLocations) location.toJson()],
    'maxConcurrentWorks': maxConcurrentWorks,
    'budgetMoneyMonthMicros': budgetMoneyMonthMicros,
    'budgetTokensDay': budgetTokensDay,
  };
}

/// A model by provider and model ID.
@immutable
class PotModelChoice {
  const PotModelChoice({required this.provider, required this.model});

  factory PotModelChoice.fromJson(Object? json) => PotModelChoice(
    provider: str(field(json, 'provider')) ?? '',
    model: text(field(json, 'model')) ?? '',
  );

  final String provider;
  final String model;

  Map<String, Object?> toJson() => {'provider': provider, 'model': model};
}

/// A model a pot may open work with.
@immutable
class PotWorkModel {
  const PotWorkModel({
    required this.provider,
    required this.model,
    this.mode = 'direct',
  });

  factory PotWorkModel.fromJson(Object? json) => PotWorkModel(
    provider: str(field(json, 'provider')) ?? '',
    model: text(field(json, 'model')) ?? '',
    mode: str(field(json, 'mode')) ?? 'direct',
  );

  final String provider;
  final String model;

  /// `direct`, or `ask` when each start needs the user's approval.
  final String mode;

  Map<String, Object?> toJson() => {
    'provider': provider,
    'model': model,
    'mode': mode,
  };
}

/// The models a pot uses: the fourth step of the design.
@immutable
class PotModels {
  const PotModels({
    required this.main,
    this.fallbacks = const [],
    this.thinking = 'medium',
    this.thinkingAuto = false,
    this.workModels = const [],
  });

  factory PotModels.fromJson(Object? json) => PotModels(
    main: PotModelChoice.fromJson(field(json, 'main')),
    fallbacks: [
      for (final choice in array(field(json, 'fallbacks')) ?? const [])
        PotModelChoice.fromJson(choice),
    ],
    thinking: str(field(json, 'thinking')) ?? 'medium',
    thinkingAuto: field(json, 'thinkingAuto') == true,
    workModels: [
      for (final model in array(field(json, 'workModels')) ?? const [])
        PotWorkModel.fromJson(model),
    ],
  );

  final PotModelChoice main;
  final List<PotModelChoice> fallbacks;

  /// A thinking level (`off`, `minimal` … `xhigh`, `max`).
  final String thinking;

  /// "Adjust by itself".
  final bool thinkingAuto;
  final List<PotWorkModel> workModels;

  Map<String, Object?> toJson() => {
    'main': main.toJson(),
    'fallbacks': [for (final choice in fallbacks) choice.toJson()],
    'thinking': thinking,
    'thinkingAuto': thinkingAuto,
    'workModels': [for (final model in workModels) model.toJson()],
  };
}

/// How often a pot reviews its own work.
@immutable
class PotAutonomy {
  const PotAutonomy({this.intervalS = 172800});

  factory PotAutonomy.fromJson(Object? json) =>
      PotAutonomy(intervalS: number(field(json, 'intervalS')));

  /// Seconds between reviews; null turns reviews off.
  final int? intervalS;

  Map<String, Object?> toJson() => {'intervalS': intervalS};
}

/// The trust presets (plans/security.md, Step 3).
const potTrustPresets = ['strict', 'standard', 'trusted'];

/// How trust limits a pot: its preset, the `https://` URL prefixes it may
/// read at external trust without the read counting as an exit (P41), and
/// whether its browser keeps its logins (P49). Changing any moves the pot's
/// revision.
@immutable
class PotTrust {
  const PotTrust({
    this.preset = 'standard',
    this.outboundAllowlist = const [],
    this.keepBrowserLogins = false,
  });

  factory PotTrust.fromJson(Object? json) => PotTrust(
    preset: str(field(json, 'preset')) ?? 'standard',
    outboundAllowlist: _strings(field(json, 'outboundAllowlist')),
    keepBrowserLogins: field(json, 'keepBrowserLogins') == true,
  );

  /// `strict`, `standard` or `trusted`.
  final String preset;
  final List<String> outboundAllowlist;

  /// The pot's browser keeps its logins between runs, in one profile per pot
  /// that stays until the pot is deleted or this is turned off. Off by
  /// default: the browser starts signed out each time.
  final bool keepBrowserLogins;

  Map<String, Object?> toJson() => {
    'preset': preset,
    'outboundAllowlist': outboundAllowlist,
    'keepBrowserLogins': keepBrowserLogins,
  };
}

/// The most outbound allowlist entries a pot may have.
const maxOutboundEntries = 50;

/// The longest outbound allowlist entry, in characters.
const maxOutboundEntryLength = 512;

/// One outbound allowlist entry as the Gateway stores it: trimmed,
/// `https://`, the host in lower case; null when the Gateway refuses it (no
/// host, user information, a fragment, whitespace or control characters, or
/// longer than [maxOutboundEntryLength]).
String? normalizeOutboundEntry(String entry) {
  final trimmed = _rustTrim(entry);
  if (!trimmed.startsWith('https://')) return null;
  final rest = trimmed.substring('https://'.length);
  final cut = rest.indexOf(RegExp(r'[/?]'));
  final host = cut < 0 ? rest : rest.substring(0, cut);
  if (host.isEmpty ||
      host.contains('@') ||
      trimmed.runes.length > maxOutboundEntryLength ||
      trimmed.contains('#') ||
      trimmed.runes.any(_whitespaceOrControl)) {
    return null;
  }
  return 'https://${_asciiLower(host)}${rest.substring(host.length)}';
}

/// Every entry normalized, sorted and without duplicates, as the Gateway
/// saves them; null when any entry is refused or there are too many.
List<String>? normalizeOutboundAllowlist(List<String> entries) {
  if (entries.length > maxOutboundEntries) return null;
  final normalized = <String>{};
  for (final entry in entries) {
    final value = normalizeOutboundEntry(entry);
    if (value == null) return null;
    normalized.add(value);
  }
  return normalized.toList()..sort(compareUtf8);
}

/// Orders strings by their UTF-8 bytes, as Rust and SQLite sort them (Dart's
/// own order compares UTF-16 code units, which differs above U+FFFF).
int compareUtf8(String a, String b) {
  final x = utf8.encode(a), y = utf8.encode(b);
  final length = x.length < y.length ? x.length : y.length;
  for (var i = 0; i < length; i++) {
    if (x[i] != y[i]) return x[i] - y[i];
  }
  return x.length - y.length;
}

/// Rust's `str::trim`: only `char::is_whitespace`. Dart's `trim` also removes
/// U+FEFF, which the Gateway keeps as part of the entry (it is neither
/// whitespace nor a control character in Rust).
String _rustTrim(String value) {
  final runes = value.runes.toList();
  var start = 0, end = runes.length;
  while (start < end && _rustWhitespace(runes[start])) {
    start++;
  }
  while (end > start && _rustWhitespace(runes[end - 1])) {
    end--;
  }
  return String.fromCharCodes(runes.sublist(start, end));
}

/// Rust's `char::is_whitespace` (Unicode White_Space).
bool _rustWhitespace(int rune) =>
    (rune >= 0x09 && rune <= 0x0d) ||
    rune == 0x20 ||
    rune == 0x85 ||
    rune == 0xa0 ||
    rune == 0x1680 ||
    (rune >= 0x2000 && rune <= 0x200a) ||
    rune == 0x2028 ||
    rune == 0x2029 ||
    rune == 0x202f ||
    rune == 0x205f ||
    rune == 0x3000;

String _asciiLower(String value) => String.fromCharCodes(
  value.codeUnits.map((c) => c >= 0x41 && c <= 0x5a ? c + 0x20 : c),
);

/// Rust's `char::is_whitespace` or `char::is_control` (category Cc).
bool _whitespaceOrControl(int rune) =>
    _rustWhitespace(rune) || rune <= 0x1f || (rune >= 0x7f && rune <= 0x9f);

/// Which legs of the Rule of Two a pot's configuration holds and whether
/// it acts unattended (plans/security.md, Step 5). The Gateway computes it;
/// [needsConfirmation] means all four meet, and then creating the pot or
/// saving its reach section needs `confirmCombination`.
@immutable
class PotCombination {
  const PotCombination({
    this.externalReading = false,
    this.sensitiveAccess = false,
    this.effectOrOutbound = false,
    this.unattended = false,
    this.needsConfirmation = false,
    this.confirmed = false,
  });

  /// Null when [json] is not an object (a Gateway without this step).
  static PotCombination? fromJson(Object? json) => json is Map
      ? PotCombination(
          externalReading: field(json, 'externalReading') == true,
          sensitiveAccess: field(json, 'sensitiveAccess') == true,
          effectOrOutbound: field(json, 'effectOrOutbound') == true,
          unattended: field(json, 'unattended') == true,
          needsConfirmation: field(json, 'needsConfirmation') == true,
          confirmed: field(json, 'confirmed') == true,
        )
      : null;

  /// It can bring outside content into its context.
  final bool externalReading;

  /// It can reach the user's private data.
  final bool sensitiveAccess;

  /// It can change something beyond its own state or send data out.
  final bool effectOrOutbound;

  /// It acts without the user's message (reviews or observe scopes).
  final bool unattended;

  /// All three legs and unattended action meet.
  final bool needsConfirmation;

  /// The user confirmed this combination when saving it.
  final bool confirmed;
}

/// Everything a pot is created with (`POST /api/pots`).
@immutable
class PotInput {
  const PotInput({
    required this.profile,
    required this.work,
    required this.permissions,
    required this.models,
    this.autonomy,
    this.trust = const PotTrust(),
  });

  final PotProfile profile;
  final PotWorkSection work;
  final PotPermissions permissions;
  final PotModels models;

  /// The review interval. Left null it is not sent, and the Gateway applies
  /// the default of the reach: off for a pot that only answers, 2 days for
  /// the others. `PotAutonomy(intervalS: null)` is an explicit off.
  final PotAutonomy? autonomy;
  final PotTrust trust;

  Map<String, Object?> toJson({bool includeAppearance = true}) => {
    'profile': profile.toJson(includeAppearance: includeAppearance),
    'work': work.toJson(),
    'permissions': permissions.toJson(),
    'models': models.toJson(),
    'autonomy': ?autonomy?.toJson(),
    'trust': trust.toJson(),
  };
}

/// A whole pot (`GET /api/pots/{id}`).
@immutable
class Pot {
  const Pot({
    required this.id,
    required this.profile,
    required this.work,
    required this.permissions,
    required this.models,
    this.autonomy = const PotAutonomy(),
    this.state = 'active',
    this.revision = 0,
    this.createdAt = 0,
    this.updatedAt = 0,
    this.sessionId,
    this.status = 'idle',
    this.needsYou = 0,
    this.budgetLeft,
    this.trust = const PotTrust(),
    this.contextTrust = 'external',
    this.contextExternalSince,
    this.contextStartedAt,
    this.combination,
  });

  factory Pot.fromJson(Object? json) => Pot(
    id: text(field(json, 'id')) ?? '',
    profile: PotProfile.fromJson(field(json, 'profile')),
    work: PotWorkSection.fromJson(field(json, 'work')),
    permissions: PotPermissions.fromJson(field(json, 'permissions')),
    models: PotModels.fromJson(field(json, 'models')),
    autonomy: PotAutonomy.fromJson(field(json, 'autonomy')),
    state: str(field(json, 'state')) ?? 'active',
    revision: number(field(json, 'revision')) ?? 0,
    createdAt: number(field(json, 'createdAt')) ?? 0,
    updatedAt: number(field(json, 'updatedAt')) ?? 0,
    sessionId: text(field(json, 'sessionId')),
    status: str(field(json, 'status')) ?? 'idle',
    needsYou: number(field(json, 'needsYou')) ?? 0,
    budgetLeft: BudgetLeft.fromJson(field(json, 'budgetLeft')),
    trust: PotTrust.fromJson(field(json, 'trust')),
    contextTrust: str(field(json, 'contextTrust')) ?? 'external',
    contextExternalSince: number(field(json, 'contextExternalSince')),
    contextStartedAt: number(field(json, 'contextStartedAt')),
    combination: PotCombination.fromJson(field(json, 'combination')),
  );

  final String id;
  final PotProfile profile;
  final PotWorkSection work;
  final PotPermissions permissions;
  final PotModels models;
  final PotAutonomy autonomy;

  /// `active`, `paused` or `archived`.
  final String state;

  /// Sent back with every change; a stale one is answered 409.
  final int revision;
  final int createdAt;
  final int updatedAt;
  final String? sessionId;

  /// `working`, `idle` or `unavailable` (provisional, step 0).
  final String status;

  /// Provisional, step 0.
  final int needsYou;

  /// Provisional, step 0.
  final BudgetLeft? budgetLeft;

  /// Its trust preset and outbound allowlist.
  final PotTrust trust;

  /// The trust of its session context: `clean` or `external`; unknown
  /// counts as `external`.
  final String contextTrust;

  /// When the context became external, epoch milliseconds.
  final int? contextExternalSince;

  /// When the current context started (created or reset).
  final int? contextStartedAt;

  /// Its capability combination; null from a Gateway without this step.
  final PotCombination? combination;

  String get name => profile.name;

  /// The context has read outside content (P42: a neutral fact).
  bool get external => contextTrust == 'external';

  PotInput get input => PotInput(
    profile: profile,
    work: work,
    permissions: permissions,
    models: models,
    autonomy: autonomy,
    trust: trust,
  );
}

/// The owner's limits for all pots (`/api/pots/settings`). A change sends
/// every field back with [revision].
@immutable
class PotSettings {
  const PotSettings({
    this.capMoneyMonthMicros = 0,
    this.capTokensDay = 0,
    this.onExhausted = 'ask',
    this.activityRetentionDays = 90,
    this.countSubscriptionMoney = false,
    this.loopDepth = 0,
    this.loopFanout = 0,
    this.loopNoProgressWakes = 0,
    this.loopNoProgressMessages = 0,
    this.loopPairMessagesMinute = 0,
    this.loopPairMessagesHour = 0,
    this.loopRootWakesMinute = 0,
    this.handbackCooldownS = 0,
    this.revision = 0,
  });

  factory PotSettings.fromJson(Object? json) => PotSettings(
    capMoneyMonthMicros: number(field(json, 'capMoneyMonthMicros')) ?? 0,
    capTokensDay: number(field(json, 'capTokensDay')) ?? 0,
    onExhausted: str(field(json, 'onExhausted')) ?? 'ask',
    activityRetentionDays: number(field(json, 'activityRetentionDays')) ?? 90,
    countSubscriptionMoney: field(json, 'countSubscriptionMoney') == true,
    loopDepth: number(field(json, 'loopDepth')) ?? 0,
    loopFanout: number(field(json, 'loopFanout')) ?? 0,
    loopNoProgressWakes: number(field(json, 'loopNoProgressWakes')) ?? 0,
    loopNoProgressMessages: number(field(json, 'loopNoProgressMessages')) ?? 0,
    loopPairMessagesMinute: number(field(json, 'loopPairMessagesMinute')) ?? 0,
    loopPairMessagesHour: number(field(json, 'loopPairMessagesHour')) ?? 0,
    loopRootWakesMinute: number(field(json, 'loopRootWakesMinute')) ?? 0,
    handbackCooldownS: number(field(json, 'handbackCooldownS')) ?? 0,
    revision: number(field(json, 'revision')) ?? 0,
  );

  /// Owner-wide money cap per month in micro-dollars; 0 means no cap.
  final int capMoneyMonthMicros;

  /// Owner-wide token cap per day; 0 means no cap.
  final int capTokensDay;

  /// `pause_all` or `ask`.
  final String onExhausted;
  final int activityRetentionDays;
  final bool countSubscriptionMoney;
  final int loopDepth;
  final int loopFanout;
  final int loopNoProgressWakes;
  final int loopNoProgressMessages;
  final int loopPairMessagesMinute;
  final int loopPairMessagesHour;
  final int loopRootWakesMinute;
  final int handbackCooldownS;
  final int revision;

  PotSettings copyWith({
    int? capMoneyMonthMicros,
    int? capTokensDay,
    String? onExhausted,
    int? activityRetentionDays,
    bool? countSubscriptionMoney,
  }) => PotSettings(
    capMoneyMonthMicros: capMoneyMonthMicros ?? this.capMoneyMonthMicros,
    capTokensDay: capTokensDay ?? this.capTokensDay,
    onExhausted: onExhausted ?? this.onExhausted,
    activityRetentionDays: activityRetentionDays ?? this.activityRetentionDays,
    countSubscriptionMoney:
        countSubscriptionMoney ?? this.countSubscriptionMoney,
    loopDepth: loopDepth,
    loopFanout: loopFanout,
    loopNoProgressWakes: loopNoProgressWakes,
    loopNoProgressMessages: loopNoProgressMessages,
    loopPairMessagesMinute: loopPairMessagesMinute,
    loopPairMessagesHour: loopPairMessagesHour,
    loopRootWakesMinute: loopRootWakesMinute,
    handbackCooldownS: handbackCooldownS,
    revision: revision,
  );

  Map<String, Object?> toJson() => {
    'capMoneyMonthMicros': capMoneyMonthMicros,
    'capTokensDay': capTokensDay,
    'onExhausted': onExhausted,
    'activityRetentionDays': activityRetentionDays,
    'countSubscriptionMoney': countSubscriptionMoney,
    'loopDepth': loopDepth,
    'loopFanout': loopFanout,
    'loopNoProgressWakes': loopNoProgressWakes,
    'loopNoProgressMessages': loopNoProgressMessages,
    'loopPairMessagesMinute': loopPairMessagesMinute,
    'loopPairMessagesHour': loopPairMessagesHour,
    'loopRootWakesMinute': loopRootWakesMinute,
    'handbackCooldownS': handbackCooldownS,
    'revision': revision,
  };
}

/// Something a pot holds (`GET /api/pots/{id}/held`).
@immutable
class HeldItem {
  const HeldItem({required this.kind, required this.ref, this.label = ''});

  factory HeldItem.fromJson(Object? json) => HeldItem(
    kind: str(field(json, 'kind')) ?? '',
    ref: text(field(json, 'ref')) ?? '',
    label: str(field(json, 'label')) ?? '',
  );

  /// `responsibility`, `reminder`, `work` or `group_host`.
  final String kind;
  final String ref;
  final String label;

  /// The `{ kind, ref }` a handover or retire request names.
  Map<String, Object?> toRef() => {'kind': kind, 'ref': ref};
}

/// One of a pot's own notes.
@immutable
class PotNote {
  const PotNote({
    required this.id,
    required this.content,
    this.revision = 0,
    this.createdAt = 0,
    this.updatedAt = 0,
    this.trust,
    this.origin = 'unknown',
    this.wakeId,
    this.promoted = false,
    int? writtenAt,
  }) : writtenAt = writtenAt ?? updatedAt;

  factory PotNote.fromJson(Object? json) => PotNote(
    id: text(field(json, 'id')) ?? '',
    content: str(field(json, 'content')) ?? '',
    revision: number(field(json, 'revision')) ?? 0,
    createdAt: number(field(json, 'createdAt')) ?? 0,
    updatedAt: number(field(json, 'updatedAt')) ?? 0,
    writtenAt: number(field(json, 'writtenAt')),
    trust: str(field(json, 'trust')),
    origin: str(field(json, 'origin')) ?? 'unknown',
    wakeId: str(field(json, 'wakeId')),
    promoted: field(json, 'promoted') == true,
  );

  final String id;
  final String content;
  final int revision;
  final int createdAt;
  final int updatedAt;

  /// When the pot last wrote it, epoch milliseconds; the user's edits leave
  /// it. [updatedAt] when the Gateway does not send it.
  final int writtenAt;

  /// `clean` or `external`: the trust it was written at.
  final String? trust;

  /// What started the run that wrote it: `user`, `pot`, `event`, `self`,
  /// `system` or `unknown` (notes from before provenance). Other values are
  /// kept as they come.
  final String origin;

  /// The run that wrote it, when known.
  final String? wakeId;

  /// The user confirmed this revision, so it is in the pot's prompt.
  final bool promoted;

  /// A trust that is missing or not `clean` counts as external, as the
  /// Gateway counts it.
  bool get external => trust != 'clean';
}

/// A pot's memory: its notes, oldest first, and its size limit in characters.
@immutable
class PotMemory {
  const PotMemory({this.notes = const [], this.budget = 0});

  factory PotMemory.fromJson(Object? json) => PotMemory(
    notes: [
      for (final note in array(field(json, 'notes')) ?? const [])
        PotNote.fromJson(note),
    ],
    budget: number(field(json, 'budget')) ?? 0,
  );

  final List<PotNote> notes;
  final int budget;
}

/// Where one held item goes when a pot retires.
@immutable
class RetireTarget {
  const RetireTarget({required this.item, required this.to});

  final HeldItem item;

  /// A pot, the user, or [HandoverTo.none] to drop it.
  final HandoverTo to;

  Map<String, Object?> toJson() => {...item.toRef(), 'to': to.toJson()};
}

/// One held item in a retire preview.
@immutable
class RetireItem {
  const RetireItem({
    required this.item,
    required this.to,
    this.fit = 'ok',
    this.reason,
  });

  factory RetireItem.fromJson(Object? json) => RetireItem(
    item: HeldItem.fromJson(json),
    to: HandoverTo.fromJson(field(json, 'to')),
    fit: str(field(json, 'fit')) ?? 'ok',
    reason: str(field(json, 'reason')),
  );

  final HeldItem item;
  final HandoverTo to;

  /// `ok`, `narrowed` or `stop`.
  final String fit;
  final String? reason;
}

/// What retiring a pot would do (`POST /api/pots/{id}/retire/preview`).
@immutable
class RetirePreview {
  const RetirePreview({
    required this.mode,
    this.revision = 0,
    this.items = const [],
    this.stops = const [],
    this.kept = const [],
    this.blocked = const [],
    this.consents = const [],
  });

  factory RetirePreview.fromJson(Object? json) => RetirePreview(
    mode: str(field(json, 'mode')) ?? '',
    revision: number(field(json, 'revision')) ?? 0,
    items: [
      for (final item in array(field(json, 'items')) ?? const [])
        RetireItem.fromJson(item),
    ],
    stops: _strings(field(json, 'stops')),
    kept: _strings(field(json, 'kept')),
    blocked: [
      for (final item in array(field(json, 'blocked')) ?? const [])
        RetireItem.fromJson(item),
    ],
    consents: [
      for (final item in array(field(json, 'consents')) ?? const [])
        EndingConsent.fromJson(item),
    ],
  );

  /// `archive` or `delete`.
  final String mode;

  /// The pot's revision, to send with the retire request.
  final int revision;
  final List<RetireItem> items;

  /// What will stop, one sentence each.
  final List<String> stops;

  /// What is kept, one sentence each.
  final List<String> kept;

  /// What the Gateway will not leave behind: the retirement is refused until
  /// each of these has a receiver that can take it, or ends. Empty from an
  /// older Gateway.
  final List<RetireItem> blocked;

  /// The consents the retirement ends.
  final List<EndingConsent> consents;
}

/// The result of retiring a pot: the archived pot, or [deleted].
@immutable
class RetireResult {
  const RetireResult({
    this.pot,
    this.deleted = false,
    this.handovers = const [],
  });

  factory RetireResult.fromJson(Object? json) => RetireResult(
    pot: field(json, 'pot') is Map ? Pot.fromJson(field(json, 'pot')) : null,
    deleted: field(json, 'deleted') == true,
    handovers: [
      for (final handover in array(field(json, 'handovers')) ?? const [])
        Handover.fromJson(handover),
    ],
  );

  /// The archived pot; null after a delete.
  final Pot? pot;
  final bool deleted;

  /// The handovers that moved its items.
  final List<Handover> handovers;
}

/// A work session a pot opened (`GET /api/pot-works`).
@immutable
class PotWork {
  const PotWork({
    required this.id,
    required this.potId,
    required this.sessionId,
    required this.workspaceId,
    required this.title,
    this.provider,
    this.model,
    this.thinking,
    this.causalRoot,
    this.state = 'open',
    this.createdAt = 0,
    this.trust,
  });

  factory PotWork.fromJson(Object? json) => PotWork(
    id: text(field(json, 'id')) ?? '',
    potId: text(field(json, 'potId')) ?? '',
    sessionId: text(field(json, 'sessionId')) ?? '',
    workspaceId: str(field(json, 'workspaceId')) ?? '',
    title: str(field(json, 'title')) ?? '',
    provider: str(field(json, 'provider')),
    model: str(field(json, 'model')),
    thinking: str(field(json, 'thinking')),
    causalRoot: text(field(json, 'causalRoot')),
    state: str(field(json, 'state')) ?? 'open',
    createdAt: number(field(json, 'createdAt')) ?? 0,
    trust: str(field(json, 'trust')),
  );

  final String id;
  final String potId;
  final String sessionId;
  final String workspaceId;
  final String title;
  final String? provider;
  final String? model;
  final String? thinking;

  /// The causal root that started the work.
  final String? causalRoot;

  /// `open` while the pot coordinates it; `taken_over` after the user took
  /// it over.
  final String state;
  final int createdAt;

  /// `clean` or `external`: the work's trust (it starts external when an
  /// external context opened it).
  final String? trust;

  bool get open => state == 'open';
}

/// A pot's request to use a "ask you first" model (`/api/model-approvals`).
@immutable
class ModelApproval {
  const ModelApproval({
    required this.id,
    required this.potId,
    required this.workTitle,
    required this.workspaceId,
    required this.model,
    this.provider,
    this.thinking,
    this.instruction,
    this.instructionDigest,
    this.reason = '',
    this.estimateMicros = 0,
    this.remainingMicros,
    this.state = 'pending',
    this.denyReason,
    this.createdAt = 0,
    this.answeredAt,
    this.usedAt,
    this.contextTrust,
  });

  factory ModelApproval.fromJson(Object? json) => ModelApproval(
    id: text(field(json, 'id')) ?? '',
    potId: text(field(json, 'potId')) ?? '',
    workTitle: str(field(json, 'workTitle')) ?? '',
    workspaceId: str(field(json, 'workspaceId')) ?? '',
    model: str(field(json, 'model')) ?? '',
    provider: str(field(json, 'provider')),
    thinking: str(field(json, 'thinking')),
    instruction: str(field(json, 'instruction')),
    instructionDigest: str(field(json, 'instructionDigest')),
    reason: str(field(json, 'reason')) ?? '',
    estimateMicros: number(field(json, 'estimateMicros')) ?? 0,
    remainingMicros: number(field(json, 'remainingMicros')),
    state: str(field(json, 'state')) ?? 'pending',
    denyReason: str(field(json, 'denyReason')),
    createdAt: number(field(json, 'createdAt')) ?? 0,
    answeredAt: number(field(json, 'answeredAt')),
    usedAt: number(field(json, 'usedAt')),
    contextTrust: str(field(json, 'contextTrust')),
  );

  final String id;
  final String potId;
  final String workTitle;
  final String workspaceId;
  final String model;
  final String? provider;
  final String? thinking;

  /// Present only when reading one approval, not when listing approvals.
  final String? instruction;
  final String? instructionDigest;
  final String reason;

  /// The estimated cost of the work, in micro-dollars.
  final int estimateMicros;

  /// The pot's money left, in micro-dollars; null when it has no limit.
  final int? remainingMicros;

  /// `pending`, `allowed_once`, `denied`, `used` or `expired`.
  final String state;

  /// The user's reason when denied.
  final String? denyReason;
  final int createdAt;
  final int? answeredAt;
  final int? usedAt;

  /// `clean` or `external`: the trust of the context that asked (P42).
  final String? contextTrust;

  bool get pending => state == 'pending';
}

/// Pots, the works they open and their model approvals.
class PotsApi {
  const PotsApi(this.api, {this.capabilities});
  final ApiClient api;

  /// The Gateway's capabilities. Unless [Capabilities.supportsPotAppearance]
  /// is true, create and update omit `profile.appearance`; null counts as
  /// unsupported.
  final Capabilities? capabilities;

  bool get _supportsAppearance => capabilities?.supportsPotAppearance ?? false;

  static String path(String id) => '/api/pots/${Uri.encodeComponent(id)}';

  Future<List<PotSummary>> pots() async => [
    for (final pot
        in array(field(await api.get('/api/pots'), 'pots')) ?? const [])
      PotSummary.fromJson(pot),
  ];

  /// Every pot in full, archived ones included.
  Future<List<Pot>> list() async => [
    for (final pot
        in array(field(await api.get('/api/pots'), 'pots')) ?? const [])
      Pot.fromJson(pot),
  ];

  /// Creates a pot. A configuration that needs confirmation (see
  /// [PotCombination]) is refused with [CombinationUnconfirmed] unless
  /// [confirmCombination] is true. Both limits off is refused with
  /// [LimitsUnconfirmed] unless [confirmNoLimits] is true. A [creationId]
  /// sent before returns the pot it made; only for a Gateway with
  /// [Capabilities.supportsPotCreationId].
  Future<Pot> create(
    PotInput input, {
    bool confirmCombination = false,
    bool confirmNoLimits = false,
    String? creationId,
  }) async => Pot.fromJson(
    field(
      await api.post('/api/pots', {
        ...input.toJson(includeAppearance: _supportsAppearance),
        if (confirmCombination) 'confirmCombination': true,
        if (confirmNoLimits) 'confirmNoLimits': true,
        'creationId': ?creationId,
      }),
      'pot',
    ),
  );

  Future<Pot> read(String id) async =>
      Pot.fromJson(field(await api.get(path(id)), 'pot'));

  /// Replaces each given section whole. A stale [revision] is answered 409.
  /// A save with [permissions], [autonomy] or [trust] whose result needs
  /// confirmation (see [PotCombination]) is refused with
  /// [CombinationUnconfirmed] unless [confirmCombination] is true. A save
  /// that turns off both limits is refused with [LimitsUnconfirmed] unless
  /// [confirmNoLimits] is true.
  Future<Pot> update(
    String id, {
    required int revision,
    PotProfile? profile,
    PotWorkSection? work,
    PotPermissions? permissions,
    PotModels? models,
    PotAutonomy? autonomy,
    PotTrust? trust,
    bool confirmCombination = false,
    bool confirmNoLimits = false,
  }) async => Pot.fromJson(
    field(
      await api.patch(path(id), {
        'revision': revision,
        if (confirmCombination) 'confirmCombination': true,
        if (confirmNoLimits) 'confirmNoLimits': true,
        'profile': ?profile?.toJson(includeAppearance: _supportsAppearance),
        'work': ?work?.toJson(),
        'permissions': ?permissions?.toJson(),
        'models': ?models?.toJson(),
        'autonomy': ?autonomy?.toJson(),
        'trust': ?trust?.toJson(),
      }),
      'pot',
    ),
  );

  Future<Pot> pause(String id, {required int revision}) =>
      _transition(id, 'pause', revision);

  Future<Pot> resume(String id, {required int revision}) =>
      _transition(id, 'resume', revision);

  /// Brings an archived pot back, paused.
  Future<Pot> restore(String id, {required int revision}) =>
      _transition(id, 'restore', revision);

  /// Starts a fresh session context: the transcript stays readable, but
  /// nothing from before is in the model's context and no summary is kept.
  /// A stale [revision] is answered 409.
  Future<Pot> resetTrust(String id, {required int revision}) =>
      _transition(id, 'reset-trust', revision);

  Future<Pot> _transition(String id, String action, int revision) async =>
      Pot.fromJson(
        field(
          await api.post('${path(id)}/$action', {'revision': revision}),
          'pot',
        ),
      );

  /// Responsibilities, pending reminders, works and groups it hosts.
  Future<List<HeldItem>> held(String id) async => [
    for (final item
        in array(field(await api.get('${path(id)}/held'), 'items')) ?? const [])
      HeldItem.fromJson(item),
  ];

  Future<PotMemory> memory(String id) async =>
      PotMemory.fromJson(await api.get('${path(id)}/memory'));

  /// Forgets a note. With [baseRevision], a note changed since is
  /// answered 409 `revision_conflict`.
  Future<void> forget(String id, String entryId, {int? baseRevision}) =>
      api.delete(
        _notePath(id, entryId),
        query: {'baseRevision': ?baseRevision?.toString()},
      );

  /// Replaces a note's text; its trust, origin and run stay. A stale
  /// [baseRevision] is answered 409 `revision_conflict`.
  Future<PotNote> editNote(
    String id,
    String entryId, {
    required String content,
    required int baseRevision,
  }) async => PotNote.fromJson(
    field(
      await api.put(_notePath(id, entryId), {
        'content': content,
        'baseRevision': baseRevision,
      }),
      'note',
    ),
  );

  /// Confirms a note, which puts it in the pot's prompt, or takes that
  /// back. A stale [baseRevision] is answered 409 `revision_conflict`.
  Future<PotNote> promoteNote(
    String id,
    String entryId, {
    required bool promoted,
    required int baseRevision,
  }) async => PotNote.fromJson(
    field(
      await api.post('${_notePath(id, entryId)}/promote', {
        'promoted': promoted,
        'baseRevision': baseRevision,
      }),
      'note',
    ),
  );

  static String _notePath(String id, String entryId) =>
      '${path(id)}/memory/${Uri.encodeComponent(entryId)}';

  /// [mode] is `archive` or `delete`. Items without a target go nowhere.
  Future<RetirePreview> retirePreview(
    String id, {
    required String mode,
    List<RetireTarget> targets = const [],
  }) async => RetirePreview.fromJson(
    await api.post('${path(id)}/retire/preview', {
      'mode': mode,
      'targets': [for (final target in targets) target.toJson()],
    }),
  );

  /// Archives or deletes the pot after handing over its items.
  Future<RetireResult> retire(
    String id, {
    required String mode,
    required int revision,
    List<RetireTarget> targets = const [],
  }) async => RetireResult.fromJson(
    await api.post('${path(id)}/retire', {
      'mode': mode,
      'revision': revision,
      'targets': [for (final target in targets) target.toJson()],
    }),
  );

  Future<PotSettings> settings() async => PotSettings.fromJson(
    field(await api.get('/api/pots/settings'), 'settings'),
  );

  /// Saves every field of [settings] with its revision.
  Future<PotSettings> updateSettings(PotSettings settings) async =>
      PotSettings.fromJson(
        field(
          await api.patch('/api/pots/settings', settings.toJson()),
          'settings',
        ),
      );

  /// The works pots opened, newest first; [potId] keeps one pot's.
  Future<List<PotWork>> works({String? potId}) async => [
    for (final work
        in array(
              field(
                await api.get('/api/pot-works', query: {'potId': ?potId}),
                'works',
              ),
            ) ??
            const [])
      PotWork.fromJson(work),
  ];

  Future<PotWork> work(String id) async => PotWork.fromJson(
    field(await api.get('/api/pot-works/${Uri.encodeComponent(id)}'), 'work'),
  );

  /// Takes the work over: the pot sends no more instructions to it.
  Future<PotWork> takeOver(String workId) async => PotWork.fromJson(
    field(
      await api.post('/api/pot-works/${Uri.encodeComponent(workId)}/take-over'),
      'work',
    ),
  );

  /// The same list as [DecisionsApi.approvals].
  Future<List<ModelApproval>> approvals({String? state}) =>
      DecisionsApi(api).approvals(state: state);
}
