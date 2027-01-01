import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'connection/storage.dart';
import 'platform/app_icon.dart';
import 'platform/refresh_rate.dart';

/// The interface language: null follows the system, otherwise `en` or
/// `zh-TW`. Language belongs to this client, independently of the Gateway.
final languageProvider = NotifierProvider<LanguageNotifier, String?>(
  LanguageNotifier.new,
);

class LanguageNotifier extends Notifier<String?> {
  @override
  String? build() {
    final saved = ref.read(sharedPreferencesProvider).get(PrefKeys.language);
    return _valid(saved is String ? saved : null);
  }

  static String? _valid(String? language) =>
      language == 'en' || language == 'zh-TW' ? language : null;

  void select(String? language) {
    state = _valid(language);
    final prefs = ref.read(sharedPreferencesProvider);
    if (state == null) {
      prefs.remove(PrefKeys.language);
    } else {
      prefs.setString(PrefKeys.language, state!);
    }
  }
}

/// Light, dark or the system's appearance.
final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);

class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    final saved = ref.read(sharedPreferencesProvider).get(PrefKeys.appearance);
    if (saved is! String) return ThemeMode.system;
    return ThemeMode.values.firstWhere(
      (mode) => mode.name == saved,
      orElse: () => ThemeMode.system,
    );
  }

  void select(ThemeMode mode) {
    state = mode;
    ref
        .read(sharedPreferencesProvider)
        .setString(PrefKeys.appearance, mode.name);
  }
}

/// The text sizes the general settings offer, as a factor of the system size.
const textScales = [0.9, 1.0, 1.15, 1.3];

final textScaleProvider = NotifierProvider<TextScaleNotifier, double>(
  TextScaleNotifier.new,
);

class TextScaleNotifier extends Notifier<double> {
  @override
  double build() {
    final saved = ref.read(sharedPreferencesProvider).get(PrefKeys.textScale);
    return saved is double && textScales.contains(saved) ? saved : 1.0;
  }

  void select(double scale) {
    if (!textScales.contains(scale)) return;
    state = scale;
    ref.read(sharedPreferencesProvider).setDouble(PrefKeys.textScale, scale);
  }
}

/// Whether the app icon follows the app's light or dark look. Off by default:
/// a missing or wrong-type value means off, so the icon stays the dark one
/// until the user chooses. A launcher may lose or move an icon that changes.
/// Only used where the platform can switch its icon (`appIconPlatformProvider`).
final appIconFollowProvider = NotifierProvider<AppIconFollowNotifier, bool>(
  AppIconFollowNotifier.new,
);

class AppIconFollowNotifier extends _BoolPreferenceNotifier {
  @override
  String get preferenceKey => PrefKeys.appIconFollow;

  @override
  bool get defaultValue => false;
}

/// The icon to keep while [appIconFollowProvider] is off: dark unless the
/// stored value names light.
final appIconChoiceProvider =
    NotifierProvider<AppIconChoiceNotifier, AppIconVariant>(
      AppIconChoiceNotifier.new,
    );

class AppIconChoiceNotifier extends Notifier<AppIconVariant> {
  @override
  AppIconVariant build() =>
      AppIconVariant.named(
        ref.read(sharedPreferencesProvider).get(PrefKeys.appIconChoice),
      ) ??
      AppIconVariant.dark;

  void select(AppIconVariant variant) {
    state = variant;
    ref
        .read(sharedPreferencesProvider)
        .setString(PrefKeys.appIconChoice, variant.name);
  }
}

/// How often the screen is drawn. Only Android offers the choice
/// (`refreshRatePlatformProvider`).
final refreshRateProvider = NotifierProvider<RefreshRateNotifier, RefreshRate>(
  RefreshRateNotifier.new,
);

class RefreshRateNotifier extends Notifier<RefreshRate> {
  @override
  RefreshRate build() =>
      RefreshRate.named(
        ref.read(sharedPreferencesProvider).get(PrefKeys.refreshRate),
      ) ??
      RefreshRate.system;

  void select(RefreshRate rate) {
    state = rate;
    ref
        .read(sharedPreferencesProvider)
        .setString(PrefKeys.refreshRate, rate.name);
  }
}

/// The tab the app opens on, by path (`/chat`, `/work`, …).
final startTabProvider = NotifierProvider<StartTabNotifier, String>(
  StartTabNotifier.new,
);

const startTabs = ['/chat', '/work', '/activity', '/calendar'];

class StartTabNotifier extends Notifier<String> {
  @override
  String build() {
    final saved = ref.read(sharedPreferencesProvider).get(PrefKeys.startTab);
    return saved is String && startTabs.contains(saved) ? saved : '/chat';
  }

  void select(String path) {
    if (!startTabs.contains(path)) return;
    state = path;
    ref.read(sharedPreferencesProvider).setString(PrefKeys.startTab, path);
  }
}

/// The UTC offsets the time zone setting offers (every one in use today).
const timeZoneChoices = [
  '-12:00', '-11:00', '-10:00', '-09:30', '-09:00', '-08:00', '-07:00', //
  '-06:00', '-05:00', '-04:00', '-03:30', '-03:00', '-02:00', '-01:00', //
  '+00:00', '+01:00', '+02:00', '+03:00', '+03:30', '+04:00', '+04:30', //
  '+05:00', '+05:30', '+05:45', '+06:00', '+06:30', '+07:00', '+08:00', //
  '+08:45', '+09:00', '+09:30', '+10:00', '+10:30', '+11:00', '+12:00', //
  '+12:45', '+13:00', '+14:00',
];

/// The calendar's time zone: a fixed UTC offset from [timeZoneChoices], or
/// null for the device's own (which follows daylight saving time).
final timeZoneProvider = NotifierProvider<TimeZoneNotifier, String?>(
  TimeZoneNotifier.new,
);

class TimeZoneNotifier extends Notifier<String?> {
  @override
  String? build() {
    final saved = ref.read(sharedPreferencesProvider).get(PrefKeys.timeZone);
    return saved is String && timeZoneChoices.contains(saved) ? saved : null;
  }

  void select(String? offset) {
    final prefs = ref.read(sharedPreferencesProvider);
    if (offset == null || !timeZoneChoices.contains(offset)) {
      state = null;
      prefs.remove(PrefKeys.timeZone);
    } else {
      state = offset;
      prefs.setString(PrefKeys.timeZone, offset);
    }
  }
}

/// Motion effects: follow the system by default, or force full, reduced or
/// off. The system's reduced-motion setting always takes priority over full;
/// [PircMotionPolicy] combines both for a widget.
final motionPreferenceProvider =
    NotifierProvider<MotionPreferenceNotifier, PircMotionPreference>(
      MotionPreferenceNotifier.new,
    );

class MotionPreferenceNotifier extends Notifier<PircMotionPreference> {
  @override
  PircMotionPreference build() {
    final saved = ref.read(sharedPreferencesProvider).get(PrefKeys.motion);
    if (saved is! String) return PircMotionPreference.system;
    return PircMotionPreference.values.firstWhere(
      (value) => value.name == saved,
      orElse: () => PircMotionPreference.system,
    );
  }

  void select(PircMotionPreference value) {
    state = value;
    ref.read(sharedPreferencesProvider).setString(PrefKeys.motion, value.name);
  }
}

/// Shared storage for a boolean interaction preference. A missing or
/// wrong-type value uses [defaultValue] without throwing.
abstract class _BoolPreferenceNotifier extends Notifier<bool> {
  String get preferenceKey;
  bool get defaultValue;

  @override
  bool build() {
    final saved = ref.read(sharedPreferencesProvider).get(preferenceKey);
    return saved is bool ? saved : defaultValue;
  }

  void select(bool value) {
    state = value;
    ref.read(sharedPreferencesProvider).setBool(preferenceKey, value);
  }
}

/// Let a pot's avatar fly between visible endpoints when opening or leaving a
/// conversation. Off by default; an explicit saved true enables it. Skipped
/// under reduced motion, when motion is off, when an endpoint is not visible,
/// and when both columns are visible at once.
final avatarMovementProvider = NotifierProvider<AvatarMovementNotifier, bool>(
  AvatarMovementNotifier.new,
);

class AvatarMovementNotifier extends _BoolPreferenceNotifier {
  @override
  String get preferenceKey => PrefKeys.avatarMovement;

  @override
  bool get defaultValue => false;
}

/// Show replies that have already arrived one grapheme cluster at a time.
/// This is only a way to display received content; it does not stream or
/// block the next step. Off by default. Only used while the effective motion
/// policy allows it (`PircMotionPolicy.allowsCharacterReveal`): reduced motion
/// shows the whole received text directly, and off removes it too.
final characterRevealProvider = NotifierProvider<CharacterRevealNotifier, bool>(
  CharacterRevealNotifier.new,
);

class CharacterRevealNotifier extends _BoolPreferenceNotifier {
  @override
  String get preferenceKey => PrefKeys.characterReveal;

  @override
  bool get defaultValue => false;
}

/// Whether pots may attach their own short expressions to new replies.
/// Always off when unset or unreadable. When turned on it applies only to
/// current chat events received afterwards; turning it off removes proactive
/// expressions immediately.
final proactiveExpressionsProvider =
    NotifierProvider<ProactiveExpressionsNotifier, bool>(
      ProactiveExpressionsNotifier.new,
    );

class ProactiveExpressionsNotifier extends _BoolPreferenceNotifier {
  @override
  String get preferenceKey => PrefKeys.proactiveExpressions;

  @override
  bool get defaultValue => false;
}

/// Idle blinking and the small special actions of shapes. Turning it off
/// stops only those; work breathing and other state indication still follow
/// the motion policy. On by default.
final idleMotionProvider = NotifierProvider<IdleMotionNotifier, bool>(
  IdleMotionNotifier.new,
);

class IdleMotionNotifier extends _BoolPreferenceNotifier {
  @override
  String get preferenceKey => PrefKeys.idleMotion;

  @override
  bool get defaultValue => true;
}

/// A tap on a tab opens what was open there. On by default; off, a phone
/// opens the tab's own page. Drafts stay either way.
final keepTabsProvider = NotifierProvider<KeepTabsNotifier, bool>(
  KeepTabsNotifier.new,
);

class KeepTabsNotifier extends _BoolPreferenceNotifier {
  @override
  String get preferenceKey => PrefKeys.keepTabs;

  @override
  bool get defaultValue => true;
}

/// Swiping sideways on the root page of a tab goes to its neighbour (phones
/// only). On by default.
final swipeTabsProvider = NotifierProvider<SwipeTabsNotifier, bool>(
  SwipeTabsNotifier.new,
);

class SwipeTabsNotifier extends _BoolPreferenceNotifier {
  @override
  String get preferenceKey => PrefKeys.swipeTabs;

  @override
  bool get defaultValue => true;
}

/// Light haptic feedback on actions. On by default; separate from visual
/// motion. Callers apply it only where the device supports haptics and the
/// system allows them.
final hapticsProvider = NotifierProvider<HapticsNotifier, bool>(
  HapticsNotifier.new,
);

class HapticsNotifier extends _BoolPreferenceNotifier {
  @override
  String get preferenceKey => PrefKeys.haptics;

  @override
  bool get defaultValue => true;
}

/// How a message sent while a Work conversation is working reaches it: steering
/// the current turn, or queued after it.
enum SendWhen { steer, followUp }

/// What a plain tap on Send and Enter do while a run is working. Holding Send
/// offers both for one message.
final sendWhileWorkingProvider =
    NotifierProvider<SendWhileWorkingNotifier, SendWhen>(
      SendWhileWorkingNotifier.new,
    );

class SendWhileWorkingNotifier extends Notifier<SendWhen> {
  @override
  SendWhen build() {
    final saved = ref
        .read(sharedPreferencesProvider)
        .get(PrefKeys.sendWhileWorking);
    return SendWhen.values.firstWhere(
      (value) => value.name == saved,
      orElse: () => SendWhen.steer,
    );
  }

  void select(SendWhen value) {
    state = value;
    ref
        .read(sharedPreferencesProvider)
        .setString(PrefKeys.sendWhileWorking, value.name);
  }
}

/// When the approval mode shield stands in the message box.
enum ApprovalShield {
  /// Only as the warning of a conversation in full access.
  fullAccess,
  always,
  never;

  /// Whether the shield stands there for a conversation in [mode].
  bool shows(String? mode) => switch (this) {
    fullAccess => mode == 'full-access',
    always => true,
    never => false,
  };
}

final approvalShieldProvider =
    NotifierProvider<ApprovalShieldNotifier, ApprovalShield>(
      ApprovalShieldNotifier.new,
    );

class ApprovalShieldNotifier extends Notifier<ApprovalShield> {
  @override
  ApprovalShield build() {
    final saved = ref
        .read(sharedPreferencesProvider)
        .get(PrefKeys.approvalShield);
    return ApprovalShield.values.firstWhere(
      (value) => value.name == saved,
      orElse: () => ApprovalShield.fullAccess,
    );
  }

  void select(ApprovalShield value) {
    state = value;
    ref
        .read(sharedPreferencesProvider)
        .setString(PrefKeys.approvalShield, value.name);
  }
}

/// The one Chinese locale of the app: Traditional Chinese as written in
/// Taiwan. Its strings come from the `zh` catalog, and Flutter's Material,
/// Cupertino and `intl` data resolve to their Traditional Chinese set.
const traditionalChinese = Locale('zh', 'TW');

/// The locale for [language]; null lets Flutter match the system locale.
Locale? localeFor(String? language) => switch (language) {
  'en' => const Locale('en'),
  'zh-TW' => traditionalChinese,
  _ => null,
};

/// The client language for a resolved [locale]: any Chinese locale uses the
/// Traditional Chinese catalog, everything else English.
String languageOf(Locale locale) =>
    locale.languageCode == 'zh' ? 'zh-TW' : 'en';
