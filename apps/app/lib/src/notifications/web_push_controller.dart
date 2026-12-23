/// Web Push of this browser (plans/roadmap.md M11 step 3): turning it on and
/// off, ending it when the account or the sign-in does, and keeping what the
/// browser holds and what the Gateway lists in step.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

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

  /// What the Gateway could not be told to remove, kept in memory only.
  WebPushRecord? _unremoved;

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
    state = state.copyWith(
      loaded: true,
      permission: platform.permission,
      subscription: () => held,
      record: _saved,
    );
  }

  void _listChanged() {
    if (ref.mounted) ref.invalidate(pushTargetsProvider);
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
        await end(anotherAccount: true);
        return;
      }
      await _repair(connection, record, held, stale);
    }
    if (stale()) return;
    await _retryRemoval();
    await _read();
  }

  Future<void> _repair(
    Connection connection,
    WebPushRecord record,
    WebPushSubscription? held,
    bool Function() stale,
  ) async {
    final platform = _platform!;
    final api = PushApi(connection.api);
    try {
      if (platform.permission == WebPushPermission.denied) {
        await _removeAt(api, record);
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
        await api.remove(record.id!);
        if (stale()) return;
        await _save(
          WebPushRecord(account: record.account, endpoint: record.endpoint),
        );
        _listChanged();
        return;
      }
      if (record.id != null && record.endpoint == held.endpoint) return;
      // The browser gave it another endpoint, or the Gateway's answer to
      // turning it on never came.
      final target = await _register(api, held);
      final id = target['id'];
      if (id is! String) return;
      if (stale()) {
        await api.remove(id);
        return;
      }
      await _save(
        WebPushRecord(account: record.account, id: id, endpoint: held.endpoint),
      );
      final old = record.id;
      if (old != null && old != id) await api.remove(old);
      _listChanged();
    } on AccountChanged {
      await end(anotherAccount: true);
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
    WebPushSubscription held,
  ) async {
    final target = await api.subscribeBrowser(
      endpoint: held.endpoint,
      p256dh: held.p256dh,
      auth: held.auth,
      name: _deviceName(),
    );
    // Quiet hours and the summary time are read in the browser's zone, as on
    // a phone.
    final zone = _platform?.timeZone;
    final id = target['id'];
    if (zone == null || id is! String || target['timeZone'] == zone) {
      return target;
    }
    try {
      await api.update(
        id,
        revision: (target['revision'] as num?)?.toInt() ?? 0,
        timeZone: zone,
      );
    } on PircException {
      // A zone the Gateway does not know: its own stays.
    }
    return target;
  }

  /// Removes what [record] names; throws when the Gateway cannot be told.
  Future<void> _removeAt(PushApi api, WebPushRecord record) async {
    if (record.id case final id?) {
      await api.remove(id);
    } else if (record.endpoint case final endpoint?) {
      await api.removeEndpoint(endpoint);
    }
  }

  /// [_removeAt] through the connection, when it is the account's own.
  Future<bool> _tryRemove(WebPushRecord record) async {
    if (record.id == null && record.endpoint == null) return true;
    final connection = _online;
    if (connection == null || (connection.account ?? '') != record.account) {
      return false;
    }
    try {
      await _removeAt(PushApi(connection.api), record);
      _listChanged();
      return true;
    } on PircException catch (error) {
      if (ref.mounted) ref.read(connectionProvider.notifier).report(error);
      return false;
    }
  }

  Future<void> _retryRemoval() async {
    final left = _unremoved;
    final connection = _online;
    if (left == null || connection == null) return;
    // Another account cannot remove it, and its list does not show it.
    final theirs = (connection.account ?? '') == left.account;
    if (theirs && !await _tryRemove(left)) return;
    if (!ref.mounted || !identical(left, _unremoved)) return;
    _unremoved = null;
    state = state.copyWith(stillListed: false);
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
    _unremoved = null;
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

    final api = PushApi(connection.api);
    try {
      final target = await _register(api, held);
      final id = target['id'];
      if (id is! String) return WebPushFailure.gatewayUnknown;
      if (stale()) {
        await api.remove(id);
        return null;
      }
      await _save(
        WebPushRecord(account: account, id: id, endpoint: held.endpoint),
      );
      final old = before?.id;
      if (old != null && old != id) await api.remove(old);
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
      if (record != null && !await _tryRemove(record)) {
        _unremoved = record;
        if (ref.mounted) state = state.copyWith(stillListed: true);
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
    if (platform.support == WebPushSupport.supported) {
      await _quietly(platform.unsubscribe);
      await _quietly(platform.clearShown);
    }
    if (!ref.mounted) return;
    if (anotherAccount) {
      _unremoved = null;
      state = state.copyWith(stillListed: false);
    } else if (record != null &&
        (record.id != null || record.endpoint != null) &&
        !(tellGateway && await _tryRemove(record))) {
      _unremoved = record;
      if (ref.mounted) state = state.copyWith(stillListed: true);
    }
    if (!ref.mounted) return;
    state = state.copyWith(failure: () => null);
    await _read();
  }
}
