import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/credentials.dart';

/// Failed providers are not retried on a timer: lists read again on hints
/// and offer "Try again".
Duration? noRetry(int retryCount, Object error) => null;

/// App settings that are not secret (language, appearance, text size, start
/// tab, Gateway URL). `main` overrides this with the loaded instance.
final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('sharedPreferencesProvider not loaded'),
);

/// Keys in [SharedPreferences].
abstract final class PrefKeys {
  static const language = 'language';

  /// The language of the app the Gateway was last told from this device, for
  /// replies that follow it.
  static const toldLanguage = 'toldLanguage';
  static const appearance = 'appearance';
  static const textScale = 'textScale';
  static const startTab = 'startTab';

  /// Whether a tab opens where it was left, and whether a sideways swipe
  /// goes to the next tab.
  static const keepTabs = 'keepTabs';
  static const swipeTabs = 'swipeTabs';

  /// A fixed UTC offset (`+05:30`) for the calendar; absent means the
  /// device's own time zone.
  static const timeZone = 'timeZone';
  static const gatewayUrl = 'gatewayUrl';
  static const clientId = 'clientId';

  /// The Web build's chosen client name; empty means the Gateway names it.
  static const clientName = 'clientName';

  /// When a token rotation whose reply was lost was sent (milliseconds);
  /// absent when no rotation outcome is unknown. Holds no secret.
  static const rotationUnknownSince = 'rotationUnknownSince';

  /// The advisory IDs whose banner the user hid on this device.
  static const hiddenAdvisories = 'hiddenAdvisories';

  /// How full the space for files was when its banner was hidden.
  static const hiddenFileLevel = 'hiddenFileLevel';

  /// Local interaction preferences: motion effects, avatar movement,
  /// character-by-character replies, proactive expressions, idle motion and
  /// haptic feedback. None is synced to the Gateway.
  static const motion = 'motion';
  static const avatarMovement = 'avatarMovement';
  static const characterReveal = 'characterReveal';
  static const proactiveExpressions = 'proactiveExpressions';
  static const idleMotion = 'idleMotion';
  static const haptics = 'haptics';

  /// When the approval mode shield stands in the message box of a Work
  /// conversation.
  static const approvalShield = 'approvalShield';

  /// What Send does while a Work conversation is working.
  static const sendWhileWorking = 'sendWhileWorking';

  /// The app icon (Android and macOS): whether it follows the app's light or
  /// dark look, and the icon to keep when it does not. Local to this device.
  static const appIconFollow = 'appIconFollow';
  static const appIconChoice = 'appIconChoice';

  /// How often Android draws the screen. Local to this device.
  static const refreshRate = 'refreshRate';

  /// Whether this device has seen the native first-run welcome. Local to this
  /// device, kept across unpairing and never synced to the Gateway.
  static const firstRunSeen = 'firstRunSeen';

  /// Whether the use of the ChatGPT plan was explained after a sign-in.
  static const chatGptPlanExplained = 'chatGptPlanExplained';

  /// macOS only: which of the app's own notifications are on (Settings →
  /// Notifications). On when absent.
  static const notifyNeedsYou = 'notifyNeedsYou';
  static const notifyMissedRuns = 'notifyMissedRuns';

  /// Web only: this is a shared computer, so saved answers stay in memory.
  static const sharedComputer = 'sharedComputer';

  /// Web only: the account that turned Web Push on here, the ID the Gateway
  /// gave this browser's subscription ("this browser") and its endpoint.
  static const webPush = 'webPush';

  /// Web Push entries the Gateway still has to remove.
  static const webPushRemovals = 'webPushRemovals';

  /// The settings of a Web Push entry that went, for the next one.
  static const webPushSettings = 'webPushSettings';

  /// Per-session drafts and the first-send journal use these prefixes.
  static const draftPrefix = 'draft.';
  static const firstSendJournal = 'firstSendJournal';

  /// Whose drafts and journal these are: a hash of the Gateway and account.
  static const draftsOwner = 'draftsOwner';

  /// Drafts and journals of another account than the present one, put aside
  /// as `heldDrafts.<owner>.<key>` until that account is back.
  static const heldDraftsPrefix = 'heldDrafts.';

  /// The sign-in or pairing ended and the saved answers are still to be
  /// deleted. Set before the deletion starts and removed after it.
  static const eraseSnapshots = 'eraseSnapshots';
}

/// Whether [key] is a saved Work draft or the first-send journal.
bool isStoredDraftKey(String key) =>
    key == PrefKeys.firstSendJournal || key.startsWith(PrefKeys.draftPrefix);

/// How long after the last key a typed draft is written to the device.
const draftWriteDelay = Duration(milliseconds: 500);

/// Typed drafts not yet written, per store.
final _typed = Expando<_TypedDrafts>();

class _TypedDrafts {
  final values = <String, String>{};
  Timer? timer;
}

/// Keeps [value] under [key] once typing pauses; [flushTypedDrafts] writes it
/// at once.
void keepTypedDraft(SharedPreferences prefs, String key, String value) {
  final typed = _typed[prefs] ??= _TypedDrafts();
  typed.values[key] = value;
  typed.timer?.cancel();
  typed.timer = Timer(draftWriteDelay, () => flushTypedDrafts(prefs));
}

/// The typed text of [key] that is still waiting to be written.
String? typedDraft(SharedPreferences prefs, String key) =>
    _typed[prefs]?.values[key];

/// Forgets what waits for [key]: something newer takes its place.
void dropTypedDraft(SharedPreferences prefs, String key) {
  final typed = _typed[prefs];
  if (typed == null) return;
  typed.values.remove(key);
  if (typed.values.isEmpty) typed.timer?.cancel();
}

/// Writes the waiting drafts: the page is left, the app goes to the
/// background, or the drafts are about to change hands.
void flushTypedDrafts(SharedPreferences prefs) {
  final typed = _typed[prefs];
  if (typed == null) return;
  typed.timer?.cancel();
  final values = Map.of(typed.values);
  typed.values.clear();
  for (final MapEntry(:key, :value) in values.entries) {
    unawaited(prefs.setString(key, value));
  }
}

/// Removes every saved Work draft and the first-send journal from [prefs],
/// those put aside for another account included. Unrelated preferences are
/// kept.
void purgeStoredDrafts(SharedPreferences prefs) {
  _typed[prefs]?.timer?.cancel();
  _typed[prefs] = null;
  for (final key in prefs.getKeys().toList()) {
    if (isStoredDraftKey(key) ||
        key == PrefKeys.draftsOwner ||
        key.startsWith(PrefKeys.heldDraftsPrefix)) {
      unawaited(prefs.remove(key));
    }
  }
}

/// Makes [owner] the one whose drafts [prefs] holds. What another owner left
/// is put aside, and what [owner] left earlier comes back. Drafts without an
/// owner (written by an earlier version) become [owner]'s.
void switchStoredDrafts(SharedPreferences prefs, String owner) {
  // What was just typed belongs to the owner that is leaving.
  flushTypedDrafts(prefs);
  final previous = prefs.getString(PrefKeys.draftsOwner);
  if (previous == owner) return;
  void move(String from, String to) {
    final value = prefs.getString(from);
    if (value != null) unawaited(prefs.setString(to, value));
    unawaited(prefs.remove(from));
  }

  final keys = prefs.getKeys().toList();
  if (previous != null) {
    for (final key in keys.where(isStoredDraftKey)) {
      move(key, '${PrefKeys.heldDraftsPrefix}$previous.$key');
    }
    final held = '${PrefKeys.heldDraftsPrefix}$owner.';
    for (final key in keys.where((key) => key.startsWith(held))) {
      move(key, key.substring(held.length));
    }
  }
  unawaited(prefs.setString(PrefKeys.draftsOwner, owner));
}

/// Secrets: the device token. Android keeps it in the Keystore through the
/// credentials channel, macOS in the login keychain through
/// `flutter_secure_storage` (default A); the Web build has no token. A store
/// that fails throws: the token is never kept anywhere else.
abstract interface class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// A store whose reads and writes never ask the user anything, so one that
/// failed can be repeated unasked. The macOS keychain is not one: it may
/// prompt, and a refused prompt is the user's answer.
abstract interface class SilentSecretStore implements SecretStore {
  /// Whether the saved token was given up as unreadable since the last save.
  Future<bool> wasLost();
}

class SecureSecretStore implements SecretStore {
  const SecureSecretStore([
    this._storage = const FlutterSecureStorage(
      // The login keychain. The data protection keychain needs an entitlement
      // that only a provisioned signing identity grants, and the macOS build
      // is ad-hoc signed (apps/app/README.md, "The device token").
      mOptions: MacOsOptions(usesDataProtectionKeychain: false),
    ),
  ]);

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Android: the device token through the `org.mozufu.pirc/credentials`
/// channel, which holds only that one secret.
class CredentialsSecretStore implements SilentSecretStore {
  const CredentialsSecretStore([
    this._credentials = const ChannelCredentials(),
  ]);

  final Credentials _credentials;

  static void _check(String key) {
    if (key != deviceTokenKey) {
      throw ArgumentError.value(key, 'key', 'only the device token is kept');
    }
  }

  @override
  Future<bool> wasLost() => _credentials.tokenLost();

  @override
  Future<String?> read(String key) {
    _check(key);
    return _credentials.readToken();
  }

  @override
  Future<void> write(String key, String value) {
    _check(key);
    return _credentials.saveToken(value);
  }

  @override
  Future<void> delete(String key) {
    _check(key);
    return _credentials.deleteToken();
  }
}

/// For tests and the Web build.
class MemorySecretStore implements SecretStore {
  MemorySecretStore([Map<String, String>? values]) : values = values ?? {};

  final Map<String, String> values;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

final secretStoreProvider = Provider<SecretStore>(
  (ref) => !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      ? const CredentialsSecretStore()
      : const SecureSecretStore(),
);

const deviceTokenKey = 'deviceToken';

/// The transport's [TokenStore]: the saved device token, cached after the
/// first read so each request does not reach the secure store.
class SecretTokenStore implements TokenStore {
  SecretTokenStore(this._secrets);

  final SecretStore _secrets;
  String? _cached;
  bool _loaded = false;

  @override
  Future<String?> read() async {
    if (!_loaded) {
      _cached = await _secrets.read(deviceTokenKey);
      _loaded = true;
    }
    return _cached;
  }

  /// Uses [token] from now on; it is already saved (token rotation).
  void replace(String token) {
    _cached = token;
    _loaded = true;
  }
}
