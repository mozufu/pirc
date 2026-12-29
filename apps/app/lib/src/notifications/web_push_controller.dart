/// Web Push of this browser (plans/roadmap.md M11 step 3): turning it on and
/// off, ending it when the account or the sign-in does, and keeping what the
/// browser holds and what the Gateway lists in step.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../cache/other_tabs.dart' show otherTabChangesProvider;
import '../cache/snapshot_reads.dart';
import '../connection/connection.dart';
import '../connection/storage.dart';
import '../platform/web_push.dart';
import '../settings/notifications_page.dart' show pushTargetsProvider;
import '../work/client_names.dart';

/// How long each step of turning push on or off may take before it is given
/// up and said.
const webPushAskLimit = Duration(seconds: 60);
const webPushWorkerLimit = Duration(seconds: 15);
const webPushBrowserLimit = Duration(seconds: 30);

/// What this browser keeps about its subscription, in [PrefKeys.webPush].
@immutable
class WebPushRecord {
  const WebPushRecord({required this.account, this.id, this.endpoint});

  /// Who turned push on.
  final String account;

  /// The Gateway's ID for the subscription ("this browser"); null until the
  /// Gateway has confirmed it.
  final String? id;

  /// The endpoint the browser gave, to notice that it changed; null until
  /// the browser has subscribed.
  final String? endpoint;

  static WebPushRecord? decode(String? saved) {
    if (saved == null) return null;
    try {
      final json = jsonDecode(saved);
      if (json is Map && json['account'] is String) {
        return WebPushRecord(
          account: json['account'] as String,
          id: json['id'] is String ? json['id'] as String : null,
          endpoint: json['endpoint'] is String
              ? json['endpoint'] as String
              : null,
        );
      }
    } on FormatException {
      // Unreadable: treated as none.
    }
    return null;
  }

  String encode() =>
      jsonEncode({'account': account, 'id': ?id, 'endpoint': ?endpoint});
}

/// An entry of [account] that the Gateway still has to remove, named by its
/// ID, its endpoint or both.
@immutable
class _Removal {
  const _Removal({
    required this.account,
    this.id,
    this.endpoint,
    this.ended = false,
    this.keepSettings = false,
  });

  final String account;
  final String? id;
  final String? endpoint;

  /// Push ended here and the Gateway may still list this browser; an entry
  /// that another one replaced is removed without a word.
  final bool ended;

  /// The user turned push off: read the entry's settings before it goes.
  final bool keepSettings;

  static List<_Removal> decode(String? saved) {
    if (saved == null) return const [];
    try {
      final json = jsonDecode(saved);
      return [
        if (json is List)
          for (final item in json)
            if (item is Map && item['account'] is String)
              _Removal(
                account: item['account'] as String,
                id: item['id'] is String ? item['id'] as String : null,
                endpoint: item['endpoint'] is String
                    ? item['endpoint'] as String
                    : null,
                ended: item['ended'] == true,
                keepSettings: item['keepSettings'] == true,
              ),
      ];
    } on FormatException {
      return const [];
    }
  }

  /// Whether the entry is the one [record] stands for. The Gateway keeps one
  /// entry per endpoint, so the same endpoint is the same entry.
  bool names(WebPushRecord record) =>
      (id != null && id == record.id) ||
      (endpoint != null && endpoint == record.endpoint);

  Map<String, Object?> toJson() => {
    'account': account,
    'id': ?id,
    'endpoint': ?endpoint,
    if (ended) 'ended': true,
    if (keepSettings) 'keepSettings': true,
  };

  @override
  bool operator ==(Object other) =>
      other is _Removal &&
      other.account == account &&
      other.id == id &&
      other.endpoint == endpoint;

  @override
  int get hashCode => Object.hash(account, id, endpoint);
}

/// What a tap on the switch is doing.
enum WebPushBusy {
  /// The browser has been asked for the permission.
  asking,
  turningOn,
  turningOff,
}

/// Why the last try did not work; each has its own words and can be tried
/// again.
enum WebPushFailure {
  /// The permission question was closed without an answer.
  dismissed,

  /// The browser did not answer the permission question.
  unanswered,

  /// The app's service worker is not there.
  noWorker,

  /// The browser could not subscribe with its push service.
  subscribeFailed,

  /// The Gateway refused the subscription.
  gatewayRefused,

  /// Not sure the Gateway got the subscription.
  gatewayUnknown,

  /// The browser kept the subscription.
  turnOffFailed,
}

/// Where this browser stands, derived from the browser and the Gateway.
enum WebPushStatus {
  loading,
  unsupported,
  shared,
  blocked,
  off,
  on,

  /// The browser is subscribed, the Gateway has not confirmed it.
  unconfirmed,

  /// The browser no longer holds the subscription it had.
  dropped,

  /// The subscription was made with another VAPID key.
  keyChanged,

  /// The Gateway no longer lists this browser.
  gone,
}

@immutable
class WebPushState {
  const WebPushState({
    this.loaded = false,
    this.support = WebPushSupport.unsupported,
    this.permission = WebPushPermission.undecided,
    this.subscription,
    this.record,
    this.busy,
    this.failure,
    this.stillListed = false,
  });

  /// Whether the browser has been read.
  final bool loaded;
  final WebPushSupport support;
  final WebPushPermission permission;
  final WebPushSubscription? subscription;
  final WebPushRecord? record;
  final WebPushBusy? busy;
  final WebPushFailure? failure;

  /// Push ended here, but the Gateway could not be told and may still list
  /// this browser.
  final bool stillListed;

  WebPushState copyWith({
    bool? loaded,
    WebPushPermission? permission,
    WebPushSubscription? Function()? subscription,
    WebPushRecord? Function()? record,
    WebPushBusy? Function()? busy,
    WebPushFailure? Function()? failure,
    bool? stillListed,
  }) => WebPushState(
    loaded: loaded ?? this.loaded,
    support: support,
    permission: permission ?? this.permission,
    subscription: subscription != null ? subscription() : this.subscription,
    record: record != null ? record() : this.record,
    busy: busy != null ? busy() : this.busy,
    failure: failure != null ? failure() : this.failure,
    stillListed: stillListed ?? this.stillListed,
  );

  /// The state, given what the Gateway says when it has: its [publicKey] and
  /// the IDs of the [targets] of the signed-in account.
  WebPushStatus status({
    required bool shared,
    String? publicKey,
    Set<String>? targets,
  }) {
    if (!loaded) return WebPushStatus.loading;
    if (support != WebPushSupport.supported) return WebPushStatus.unsupported;
    if (shared) return WebPushStatus.shared;
    if (permission == WebPushPermission.denied) return WebPushStatus.blocked;
    final record = this.record;
    final held = subscription;
    if (record == null) return WebPushStatus.off;
    if (held == null) {
      return record.endpoint == null
          ? WebPushStatus.off
          : WebPushStatus.dropped;
    }
    if (publicKey != null && !held.madeWith(publicKey)) {
      return WebPushStatus.keyChanged;
    }
    if (record.id == null || record.endpoint != held.endpoint) {
      return WebPushStatus.unconfirmed;
    }
    if (targets != null && !targets.contains(record.id)) {
      return WebPushStatus.gone;
    }
    return WebPushStatus.on;
  }
}

/// Kept alive by the app so that sign-out, another account and "This is a
/// shared computer" end push wherever they happen.
final webPushProvider = NotifierProvider<WebPushController, WebPushState>(
  WebPushController.new,
);

class WebPushController extends Notifier<WebPushState> {
  /// Moves on whenever push is turned off or ended, so that a step already
  /// under way does not bring it back.
  var _generation = 0;

  Future<void>? _syncing;
  var _syncAgain = false;
  Future<void> _last = Future<void>.value();

  /// The removals of a shared computer, which keeps nothing.
  var _unsaved = <_Removal>[];

  WebPushPlatform? get _platform => ref.read(webPushPlatformProvider);

  @override
  WebPushState build() {
    final platform = ref.watch(webPushPlatformProvider);
    if (platform == null) return const WebPushState();
    ref.listen(
      connectionProvider.select(
        (status) => (status.phase, status.connection?.account),
      ),
      (_, next) => _follow(next.$1),
    );
    ref.listen(sharedComputerProvider, (_, shared) {
      if (shared) unawaited(end(tellGateway: true));
    });
    final lifecycle = AppLifecycleListener(onResume: () => unawaited(sync()));
    ref.onDispose(lifecycle.dispose);
    // Turned on or off in another tab. Only read: that tab does the work.
    final tabs = ref.watch(otherTabChangesProvider).listen((name) async {
      if (name != null && name != PrefKeys.webPush) return;
      await ref.read(sharedPreferencesProvider).reload();
      if (ref.mounted && state.loaded) await _read();
    });
    ref.onDispose(tabs.cancel);
    scheduleMicrotask(() {
      if (ref.mounted) _follow(ref.read(connectionProvider).phase);
    });
    return WebPushState(
      support: platform.support,
      permission: platform.permission,
    );
  }

  void _follow(ConnectionPhase phase) {
    if (phase == ConnectionPhase.signedOut) {
      unawaited(end());
    } else {
      unawaited(sync());
    }
  }

  bool get _shared =>
      ref.read(sharedComputerProvider) ||
      // Chosen in another tab.
      ref.read(sharedPreferencesProvider).getBool(PrefKeys.sharedComputer) ==
          true;

  /// The connection, only while the Gateway is really there.
  Connection? get _online {
    final status = ref.read(connectionProvider);
    return status.phase == ConnectionPhase.online ? status.connection : null;
  }

  WebPushRecord? _saved() => WebPushRecord.decode(
    ref.read(sharedPreferencesProvider).getString(PrefKeys.webPush),
  );

  Future<void> _save(WebPushRecord? record) async {
    final prefs = ref.read(sharedPreferencesProvider);
    if (record == null) {
      await prefs.remove(PrefKeys.webPush);
    } else {
      await prefs.setString(PrefKeys.webPush, record.encode());
    }
  }

  /// The entries still to remove, kept until the Gateway has removed them.
  List<_Removal> get _removals => _shared
      ? _unsaved
      : _Removal.decode(
          ref
              .read(sharedPreferencesProvider)
              .getString(PrefKeys.webPushRemovals),
        );

  Future<void> _setRemovals(List<_Removal> removals) async {
    // A Gateway that stays away must not make the list grow without end.
    final kept = removals.length > 20
        ? removals.sublist(removals.length - 20)
        : removals;
    final prefs = ref.read(sharedPreferencesProvider);
    _unsaved = _shared ? kept : [];
    if (_shared || kept.isEmpty) {
      await prefs.remove(PrefKeys.webPushRemovals);
    } else {
      await prefs.setString(
        PrefKeys.webPushRemovals,
        jsonEncode([for (final removal in kept) removal.toJson()]),
      );
    }
  }

  Future<void> _queueRemoval(_Removal removal) => _setRemovals([
    for (final other in _removals)
      if (other != removal) other,
    removal,
  ]);

  Future<void> _dropRemoval(_Removal removal) => _setRemovals([
    for (final other in _removals)
      if (other != removal) other,
  ]);

  /// Whether the Gateway may still list a browser whose push ended.
  bool get _stillListed {
    final account = _online?.account;
    return _removals.any(
      (removal) =>
          removal.ended && (account == null || removal.account == account),
    );
  }

  static Map<String, Object?>? _targetIn(
    Map<String, Object?> gateway,
    String? id,
  ) {
    for (final target in gateway['subscriptions'] as List? ?? const []) {
      if (target is Map && id != null && target['id'] == id) {
        return target.cast<String, Object?>();
      }
    }
    return null;
  }

  /// Keeps the settings of [target], an entry of [account] that is going, for
  /// the one that takes its place. A shared computer keeps nothing.
  Future<void> _remember(String account, Map<String, Object?>? target) async {
    if (target == null || _shared) return;
    await ref
        .read(sharedPreferencesProvider)
        .setString(
          PrefKeys.webPushSettings,
          jsonEncode({
            'account': account,
            'from': target['id'],
            'levels': target['levels'],
            'quietHours': target['quietHours'],
            'digestAt': target['digestAt'],
          }),
        );
  }

  Map<Object?, Object?>? _remembered(String account) {
    final saved = ref
        .read(sharedPreferencesProvider)
        .getString(PrefKeys.webPushSettings);
    if (saved == null) return null;
    try {
      final json = jsonDecode(saved);
      return json is Map && json['account'] == account ? json : null;
    } on FormatException {
      return null;
    }
  }

  Future<void> _forgetSettings() =>
      ref.read(sharedPreferencesProvider).remove(PrefKeys.webPushSettings);

  /// Gives [target], this browser's entry, the browser's time zone when it
  /// has another, and a new entry the settings of the one it replaces.
  /// Quiet hours and the summary time are read in that zone, as on a phone.
  Future<void> _bringUpToDate(
    PushApi api,
    String account,
    Map<String, Object?> target,
  ) async {
    final id = target['id'];
    if (id is! String) return;
    final revision = (target['revision'] as num?)?.toInt() ?? 0;
    var settings = _remembered(account);
    // The same entry has them still, and one changed since it was made has
    // its own.
    if (settings != null && (settings['from'] == id || revision > 1)) {
      await _forgetSettings();
      settings = null;
    }
    final zone = _platform?.timeZone;
    if (settings == null && (zone == null || target['timeZone'] == zone)) {
      return;
    }
    final levels = settings?['levels'];
    final quiet = settings?['quietHours'];
    final digestAt = settings?['digestAt'];
    Future<void> send(String? timeZone) => api.update(
      id,
      revision: revision,
      levels: levels is Map
          ? {for (final e in levels.entries) '${e.key}': '${e.value}'}
          : null,
      setQuietHours: quiet is Map,
      quietHours: quiet is Map
          ? (start: '${quiet['start']}', end: '${quiet['end']}')
          : null,
      digestAt: digestAt is String ? digestAt : null,
      timeZone: timeZone,
    );
    try {
      try {
        await send(zone);
      } on ApiError {
        // A zone the Gateway does not know: its own stays.
        if (settings == null || zone == null) rethrow;
        await send(null);
      }
      if (settings != null) await _forgetSettings();
      _listChanged();
    } on PircException {
      // The next sync tries again.
    }
  }

  /// A browser call that must not hold up or break what ends push.
  Future<T?> _quietly<T>(Future<T> Function() call) async {
    try {
      return await call().timeout(webPushBrowserLimit);
    } on Object {
      return null;
    }
  }

  Future<void> _read() async {
    final platform = _platform;
    if (platform == null || !ref.mounted) return;
    final supported = platform.support == WebPushSupport.supported;
    final held = supported ? await _quietly(platform.subscription) : null;
    if (!ref.mounted) return;
    final before = state.record;
    final saved = _saved();
    // Another account's is not this tab's to show.
    final account = _online?.account;
    final record = account == null || saved?.account == account ? saved : null;
    final changed = before?.id != record?.id;
    final confirmed = record?.id != null && record?.endpoint == held?.endpoint;
    final listStale = state.loaded && changed;
    state = state.copyWith(
      loaded: true,
      permission: platform.permission,
      subscription: () => held,
      record: () => record,
      stillListed: _stillListed,
      // Another tab got the answer this one is not sure of.
      failure:
          changed && confirmed && state.failure == WebPushFailure.gatewayUnknown
          ? () => null
          : null,
    );
    if (listStale) _listChanged();
  }

  /// Whether the Gateway still takes this tab for its account. Another tab
  /// may have signed in as someone else, and what is saved is then theirs.
  Future<bool> _signedInHere(Connection connection) async {
    try {
      await PushApi(connection.api).status();
      return true;
    } on PircException catch (error) {
      if (ref.mounted) ref.read(connectionProvider.notifier).report(error);
      return false;
    }
  }

  /// Ends push for [account], which left, unless the saved record has passed
  /// to another one meanwhile.
  Future<void> _endFor(String account) async {
    await ref.read(sharedPreferencesProvider).reload();
    if (ref.mounted && _saved()?.account == account) {
      await end(anotherAccount: true);
    }
  }

  void _listChanged() {
    if (ref.mounted) ref.invalidate(pushTargetsProvider);
  }

  /// Runs [step] after the one before it, so that only one registration or
  /// round of removals talks to the Gateway at a time.
  Future<T> _oneAtATime<T>(Future<T> Function() step) {
    final result = _last.then((_) => step());
    _last = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// Takes back an entry the Gateway made for [account] after push ended.
  /// While this browser still has push on for that account the entry is the
  /// current one and stays.
  Future<void> _takeBack(PushApi api, String id, String account) async {
    if (_saved()?.account != account) await api.remove(id);
  }

  /// Reads the browser again and repairs what differs: another account's
  /// subscription goes, a changed endpoint is sent to the Gateway, and one
  /// the browser dropped or blocked is removed there.
  Future<void> sync() {
    final running = _syncing;
    if (running != null) {
      _syncAgain = true;
      return running;
    }
    return _syncing = () async {
      do {
        _syncAgain = false;
        await _syncOnce();
      } while (_syncAgain && ref.mounted);
    }().whenComplete(() => _syncing = null);
  }

  Future<void> _syncOnce() async {
    final platform = _platform;
    if (platform == null || !ref.mounted) return;
    // A tap under way reads the browser again when it is done.
    if (state.busy != null) return;
    if (platform.support != WebPushSupport.supported) return _read();
    final generation = _generation;
    bool stale() => !ref.mounted || generation != _generation;
    // Another tab may have turned push on or off.
    await ref.read(sharedPreferencesProvider).reload();
    if (stale()) return;
    final record = _saved();
    final held = await _quietly(platform.subscription);
    if (stale()) return;
    final connection = _online;
    final account = connection?.account ?? '';
    if (_shared) {
      if (record != null || held != null) {
        await end(tellGateway: true);
        return;
      }
    } else if (record == null) {
      // Nobody here turned it on: whose it is cannot be known.
      if (held != null) await _quietly(platform.unsubscribe);
    } else if (connection != null) {
      if (record.account != account) {
        // Another account is signed in: the one that left gets no more.
        if (await _signedInHere(connection) && !stale()) {
          await _endFor(record.account);
        }
        return _read();
      }
      await _oneAtATime(() => _repair(connection, stale));
    }
    if (stale()) return;
    await _oneAtATime(_retryRemovals);
    await _read();
  }

  Future<void> _repair(Connection connection, bool Function() stale) async {
    if (stale()) return;
    final platform = _platform!;
    // Read now: the step before this one may have changed both.
    final record = _saved();
    final held = await _quietly(platform.subscription);
    if (stale() || record == null) return;
    if (record.account != (connection.account ?? '')) return;
    final api = PushApi(connection.api);
    try {
      if (platform.permission == WebPushPermission.denied) {
        await _queueRemoval(
          _Removal(
            account: record.account,
            id: record.id,
            endpoint: record.id == null ? record.endpoint : null,
          ),
        );
        await _quietly(platform.unsubscribe);
        if (!stale()) await _save(null);
        _listChanged();
        return;
      }
      if (held == null && record.id == null) {
        // Turned on and never got as far as a subscription.
        if (record.endpoint == null) await _save(null);
        return;
      }
      final gateway = await api.status();
      if (stale()) return;
      final publicKey = '${gateway['publicKey'] ?? ''}';
      if (held == null || !held.madeWith(publicKey)) {
        // Nothing can be delivered to the Gateway's entry any more; the
        // record stays so the page can say why push is off.
        if (record.id == null) return;
        await _remember(record.account, _targetIn(gateway, record.id));
        await _queueRemoval(_Removal(account: record.account, id: record.id));
        if (stale()) return;
        await _save(
          WebPushRecord(account: record.account, endpoint: record.endpoint),
        );
        return;
      }
      final listed = _targetIn(gateway, record.id);
      if (record.id != null && record.endpoint == held.endpoint) {
        // The browser may be in another time zone now.
        if (listed != null) {
          await _bringUpToDate(api, record.account, listed);
        }
        return;
      }
      // The browser gave it another endpoint, or the Gateway's answer to
      // turning it on never came.
      if (record.endpoint != held.endpoint) {
        await _remember(record.account, listed);
      }
      final target = await _register(api, record.account, held);
      final id = target['id'];
      if (id is! String) return;
      if (stale()) {
        await _takeBack(api, id, record.account);
        return;
      }
      // Confirmed now: what an earlier try said no longer holds.
      state = state.copyWith(failure: () => null);
      await _save(
        WebPushRecord(account: record.account, id: id, endpoint: held.endpoint),
      );
      final old = record.id;
      if (old != null && old != id) {
        await _queueRemoval(_Removal(account: record.account, id: old));
      }
      _listChanged();
    } on AccountChanged {
      await _endFor(record.account);
    } on PircException catch (error) {
      // The page shows the state as it is; the next sync tries again.
      if (ref.mounted) ref.read(connectionProvider.notifier).report(error);
    }
  }

  String _deviceName() {
    // The name the user gave this browser (Settings → This device), else its
    // browser and system.
    final chosen = ref.read(webClientNameProvider);
    final name = chosen ?? _platform!.deviceName;
    return name.length > 100 ? name.substring(0, 100) : name;
  }

  Future<Map<String, Object?>> _register(
    PushApi api,
    String account,
    WebPushSubscription held,
  ) async {
    final target = await api.subscribeBrowser(
      endpoint: held.endpoint,
      p256dh: held.p256dh,
      auth: held.auth,
      name: _deviceName(),
    );
    await _bringUpToDate(api, account, target);
    return target;
  }

  /// Removes at the Gateway what is queued for the signed-in account. What
  /// fails stays for the next time; another account's entries wait for it.
  Future<void> _retryRemovals() async {
    final connection = _online;
    if (connection == null) return;
    final api = PushApi(connection.api);
    for (final removal in _removals) {
      if (removal.account != (connection.account ?? '')) continue;
      // Never the current entry: the same subscription was confirmed again.
      final current = _saved();
      if (current != null && removal.names(current)) {
        await _dropRemoval(removal);
        continue;
      }
      try {
        if (removal.keepSettings && removal.id != null) {
          await _remember(
            removal.account,
            _targetIn(await api.status(), removal.id),
          );
        }
        if (removal.id case final id?) {
          await api.remove(id);
        } else if (removal.endpoint case final endpoint?) {
          await api.removeEndpoint(endpoint);
        }
      } on PircException catch (error) {
        if (ref.mounted) ref.read(connectionProvider.notifier).report(error);
        continue;
      }
      if (!ref.mounted) return;
      await _dropRemoval(removal);
      _listChanged();
    }
  }

  /// Turns push on for this browser. Call it straight from the tap: the
  /// permission is asked before anything is awaited. A second call while one
  /// runs does nothing.
  Future<void> enable(String publicKey) async {
    final platform = _platform;
    if (platform == null || state.busy != null || _shared) return;
    final Future<WebPushPermission> asked =
        platform.permission == WebPushPermission.granted
        ? Future.value(WebPushPermission.granted)
        : platform.requestPermission();
    final generation = ++_generation;
    bool stale() => !ref.mounted || generation != _generation;
    state = state.copyWith(
      busy: () => WebPushBusy.asking,
      failure: () => null,
      stillListed: false,
    );
    WebPushFailure? failure;
    try {
      failure = await _enable(platform, publicKey, asked, stale);
    } finally {
      if (ref.mounted) {
        // Ended meanwhile: that reason says more than this failure.
        state = state.copyWith(
          busy: () => null,
          failure: () => stale() ? null : failure,
        );
        await _read();
        _listChanged();
      }
    }
  }

  Future<WebPushFailure?> _enable(
    WebPushPlatform platform,
    String publicKey,
    Future<WebPushPermission> asked,
    bool Function() stale,
  ) async {
    try {
      final permission = await asked.timeout(webPushAskLimit);
      if (stale()) return null;
      state = state.copyWith(
        permission: permission,
        busy: () => WebPushBusy.turningOn,
      );
      // The page says it is blocked.
      if (permission == WebPushPermission.denied) return null;
      if (permission != WebPushPermission.granted) {
        return WebPushFailure.dismissed;
      }
    } on TimeoutException {
      return WebPushFailure.unanswered;
    } on Object {
      return WebPushFailure.dismissed;
    }
    // "This is a shared computer" may have been chosen in another tab while
    // the question was open.
    await ref.read(sharedPreferencesProvider).reload();
    final connection = ref.read(connectionProvider).connection;
    if (stale() || _shared) return null;
    if (connection == null) return WebPushFailure.gatewayUnknown;
    try {
      await platform.workerReady().timeout(webPushWorkerLimit);
    } on Object {
      return WebPushFailure.noWorker;
    }
    if (stale()) return null;

    final account = connection.account ?? '';
    final saved = _saved();
    // Nothing of another account's is touched from a tab that is no longer
    // signed in as this one.
    if (saved != null && saved.account != account) {
      try {
        await PushApi(connection.api).status();
      } on TransportException {
        return WebPushFailure.gatewayUnknown;
      } on PircException catch (error) {
        if (ref.mounted) ref.read(connectionProvider.notifier).report(error);
        return WebPushFailure.gatewayRefused;
      }
      if (stale()) return null;
    }
    final before = saved?.account == account ? saved : null;
    // Written first, so another tab does not take the new subscription for
    // one nobody asked for.
    if (before == null) await _save(WebPushRecord(account: account));
    final WebPushSubscription held;
    try {
      held = await platform.subscribe(publicKey).timeout(webPushBrowserLimit);
    } on Object {
      if (!stale()) await _save(before);
      return WebPushFailure.subscribeFailed;
    }
    if (stale()) {
      await _quietly(platform.unsubscribe);
      await _save(null);
      return null;
    }
    // Unconfirmed until the Gateway answers; the next sync sends it again.
    final same = before?.endpoint == held.endpoint;
    await _save(
      WebPushRecord(
        account: account,
        id: same ? before?.id : null,
        endpoint: held.endpoint,
      ),
    );

    return _oneAtATime(
      () => _confirm(
        platform,
        connection,
        held,
        before?.id,
        replaces: before?.endpoint != held.endpoint,
        stale: stale,
      ),
    );
  }

  /// Sends the new subscription to the Gateway, the last part of turning
  /// push on; [old] is the entry from before, which it [replaces] when the
  /// browser gave another endpoint.
  Future<WebPushFailure?> _confirm(
    WebPushPlatform platform,
    Connection connection,
    WebPushSubscription held,
    String? old, {
    required bool replaces,
    required bool Function() stale,
  }) async {
    if (stale()) return null;
    final account = connection.account ?? '';
    final api = PushApi(connection.api);
    try {
      // First what is still to remove, which may hold the settings to keep.
      await _retryRemovals();
      if (replaces && old != null) {
        try {
          await _remember(account, _targetIn(await api.status(), old));
        } on PircException {
          // The new entry starts with the default settings.
        }
      }
      if (stale()) return null;
      final target = await _register(api, account, held);
      final id = target['id'];
      if (id is! String) return WebPushFailure.gatewayUnknown;
      if (stale()) {
        await _takeBack(api, id, account);
        return null;
      }
      await _save(
        WebPushRecord(account: account, id: id, endpoint: held.endpoint),
      );
      // On again: what ended before needs no more words. The new entry
      // stays when an old one cannot be removed now.
      await _setRemovals([
        for (final removal in _removals)
          _Removal(
            account: removal.account,
            id: removal.id,
            endpoint: removal.endpoint,
            keepSettings: removal.keepSettings,
          ),
      ]);
      if (old != null && old != id) {
        await _queueRemoval(_Removal(account: account, id: old));
      }
      await _retryRemovals();
      return null;
    } on TransportException {
      return WebPushFailure.gatewayUnknown;
    } on PircException catch (error) {
      await _quietly(platform.unsubscribe);
      if (!stale()) await _save(null);
      if (ref.mounted) ref.read(connectionProvider.notifier).report(error);
      return WebPushFailure.gatewayRefused;
    }
  }

  /// Turns push off for this browser: the browser's subscription first, which
  /// works without the Gateway, then the Gateway's entry.
  Future<void> disable() async {
    final platform = _platform;
    if (platform == null || state.busy != null) return;
    _generation++;
    state = state.copyWith(
      busy: () => WebPushBusy.turningOff,
      failure: () => null,
      stillListed: false,
    );
    WebPushFailure? failure;
    try {
      final record = _saved();
      if (await _quietly(platform.unsubscribe) != true) {
        failure = WebPushFailure.turnOffFailed;
        return;
      }
      await _save(null);
      if (record != null && (record.id != null || record.endpoint != null)) {
        await _queueRemoval(
          _Removal(
            account: record.account,
            id: record.id,
            endpoint: record.endpoint,
            ended: true,
            keepSettings: true,
          ),
        );
        await _retryRemovals();
      }
    } finally {
      if (ref.mounted) {
        state = state.copyWith(busy: () => null, failure: () => failure);
        await _read();
        _listChanged();
      }
    }
  }

  /// Ends push in this browser: the sign-in ended, another account is signed
  /// in, or this is now a shared computer. The browser's side ends whether or
  /// not the Gateway can be told; [tellGateway] says to try, which needs the
  /// account that turned push on. With [anotherAccount] the Gateway is not
  /// asked: only that account could remove its entry, which the Gateway
  /// drops when a notification to it is refused.
  Future<void> end({
    bool tellGateway = false,
    bool anotherAccount = false,
  }) async {
    final platform = _platform;
    if (platform == null) return;
    _generation++;
    final record = _saved();
    await _save(null);
    // Signed out, another account or a shared computer: nothing to keep.
    await _forgetSettings();
    if (platform.support == WebPushSupport.supported) {
      await _quietly(platform.unsubscribe);
      await _quietly(platform.clearShown);
    }
    if (!ref.mounted) return;
    // A shared computer keeps the list in memory only.
    if (_shared) {
      await _setRemovals([
        ..._Removal.decode(
          ref
              .read(sharedPreferencesProvider)
              .getString(PrefKeys.webPushRemovals),
        ),
        ..._unsaved,
      ]);
    }
    if (record != null && (record.id != null || record.endpoint != null)) {
      // Another account's entry only that account can remove.
      await _queueRemoval(
        _Removal(
          account: record.account,
          id: record.id,
          endpoint: record.endpoint,
          ended: !anotherAccount,
        ),
      );
    }
    if (tellGateway) await _retryRemovals();
    if (!ref.mounted) return;
    state = state.copyWith(failure: () => null);
    await _read();
  }
}
