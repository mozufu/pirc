import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../cache/snapshot_reads.dart';
import '../cache/snapshot_store.dart';
import '../diagnostics/diagnostics.dart';
import '../document_host.dart' if (dart.library.io) '../document_host_io.dart';
import '../platform/media.dart';
import '../platform/push.dart';
import 'reconnect.dart';
import 'storage.dart';

/// Builds the transport; tests replace it with a fake.
typedef TransportFactory =
    Transport Function(TransportConfig config, TokenStore? tokens);

final transportFactoryProvider = Provider<TransportFactory>(
  (ref) =>
      (config, tokens) => createTransport(config, tokens: tokens),
);

/// Whether this is the Web build: no pairing, the page origin is the Gateway
/// and the browser carries the sign-in.
final isWebProvider = Provider<bool>((ref) => kIsWeb);

/// The Gateway origin of the Web build.
final webOriginProvider = Provider<Uri>(
  (ref) => Uri.base.replace(path: '/', query: '', fragment: ''),
);

/// The management grant, in memory only (step 15 fills it).
final managementGrantProvider = NotifierProvider<ManagementGrant, String?>(
  ManagementGrant.new,
);

class ManagementGrant extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? grant) {
    refusedRequest = null;
    state = grant;
  }

  /// The request the Gateway refused [set]'s grant for; null when the grant
  /// ended another way.
  ({String? requestId})? refusedRequest;

  /// The Gateway refused [grant]: it is not believed in any longer. A late
  /// refusal of an older grant changes nothing.
  void refused(String grant, String? requestId) {
    if (state != grant) return;
    refusedRequest = (requestId: requestId);
    state = null;
  }
}

/// One connection to a Gateway that answered `GET /api/capabilities`.
@immutable
class Connection {
  const Connection({
    required this.gateway,
    required this.transport,
    required this.api,
    required this.capabilities,
  });

  final Uri gateway;
  final Transport transport;
  final ApiClient api;
  final Capabilities capabilities;

  String? get account => capabilities.accountUser;
}

enum ConnectionPhase {
  /// Reading the saved Gateway and token.
  starting,

  /// The saved device token could not be read (a keychain prompt was
  /// refused, or the credential store failed). It is kept; only the user
  /// asks for another read.
  tokenUnreadable,

  /// No device token (native builds): the pairing page opens.
  unpaired,

  /// Asking the Gateway for its capabilities.
  connecting,
  online,

  /// The Gateway could not be reached; retrying with backoff.
  offline,

  /// The Gateway refused this build (426).
  upgradeRequired,

  /// The browser's sign-in ended (Web build).
  signedOut,
}

@immutable
class ConnectionStatus {
  const ConnectionStatus(
    this.phase, {
    this.connection,
    this.error,
    this.pairingExpired = false,
    this.pairingUnreadable = false,
    this.restoringSession = false,
    this.pairingSucceeded = false,
    this.pairingInProgress = false,
  });

  final ConnectionPhase phase;

  /// [ConnectionPhase.unpaired] because the Gateway refused the token (it
  /// expired or was revoked), not because the user unpaired or never paired.
  /// The settings are kept.
  final bool pairingExpired;

  /// [ConnectionPhase.unpaired] because the saved token could not be read for
  /// so long that it was given up. The settings are kept.
  final bool pairingUnreadable;

  /// The last good connection; kept while offline so screens can show what
  /// they had, marked as possibly out of date. Cleared when connecting, so
  /// no screen can use a transport that was already closed.
  final Connection? connection;
  final Object? error;

  /// While [ConnectionPhase.connecting], this retry follows an existing
  /// session (rather than first loading or switching accounts). The frame
  /// keeps the mounted router tree and blocks interaction until it settles.
  final bool restoringSession;

  /// This [ConnectionPhase.online] is the first real connection after saving
  /// a pairing. It is false while connecting, after a failure, and on an
  /// ordinary start or retry of a saved pairing.
  final bool pairingSucceeded;

  /// A genuinely new pairing saved its token and its first connection is
  /// still settling (connecting, or offline after that attempt). Used only to
  /// keep the native pairing page while its controls handle the result; an
  /// ordinary start, saved credentials or Web never sets it.
  final bool pairingInProgress;
}

final connectionProvider =
    NotifierProvider<ConnectionController, ConnectionStatus>(
      ConnectionController.new,
    );

/// Whether a pairing has just succeeded: its token was saved and the
/// connection with it is really online.
final pairingSuccessProvider = Provider<bool>(
  (ref) =>
      ref.watch(connectionProvider.select((status) => status.pairingSucceeded)),
);

/// Owns the transport and the connection phase. `PairingRequired` anywhere
/// (401, close code 4401) clears the token and opens the pairing page;
/// `ClientUpgradeRequired` shows the blocking update page.
class ConnectionController extends Notifier<ConnectionStatus> {
  Timer? _retry;
  Transport? _transport;
  SecretTokenStore? _tokens;

  /// The token this connection started with. A refusal after a rotation
  /// is for that old token and must not remove the new one.
  String? _startedWith;
  String? _account;
  int _attempts = 0;
  int _generation = 0;

  /// The capability answer of the current connection, as it was recorded.
  String? _capabilities;
  bool _refreshing = false;

  /// How often a refusal that only the Gateway or the sign-in can lift is
  /// asked about again.
  static const _refusedRetry = Duration(minutes: 1);

  /// Moves whenever the pairing itself changes: saved, unpaired or refused.
  int _pairingEpoch = 0;

  /// A rotated token the store has not taken yet.
  String? _unsaved;
  Completer<void>? _saveAgain;
  ({Uri gateway, String? account})? _session;

  /// A genuinely new pairing saved its token and is waiting for its first
  /// real online connection, including offline automatic or manual retries.
  /// Cleared when that connection succeeds, a new start replaces it, or the
  /// pairing ends. Ordinary saved-credential retries leave it false.
  bool _pairing = false;
  final _random = Random();

  @override
  ConnectionStatus build() {
    ref.onDispose(() {
      _retry?.cancel();
      _transport?.close();
      _wakeSave();
    });
    ref.listen(reconnectSignalProvider, (_, _) => retryNow());
    scheduleMicrotask(start);
    return const ConnectionStatus(ConnectionPhase.starting);
  }

  /// The saved Gateway and token; null when this native build has none.
  Future<(Uri, SecretTokenStore?, String?)?> _saved() async {
    if (ref.read(isWebProvider)) {
      return (ref.read(webOriginProvider), null, null);
    }
    final url = ref
        .read(sharedPreferencesProvider)
        .getString(PrefKeys.gatewayUrl);
    // Never paired (or unpaired): the secret store is not asked.
    if (url == null) return null;
    final secrets = ref.read(secretStoreProvider);
    final token = await secrets.read(deviceTokenKey);
    if (token == null || token.isEmpty) return null;
    return (Uri.parse(url), SecretTokenStore(secrets)..replace(token), token);
  }

  /// Reads the Gateway while it refuses this build (426): `GET
  /// /api/capabilities` and `GET /api/updates` are exempt from the version
  /// check. Uses a transport of its own, closed afterwards; null when there
  /// is no saved Gateway.
  Future<T?> readWhileRefused<T>(Future<T> Function(ApiClient api) read) async {
    if (state.phase != ConnectionPhase.upgradeRequired) return null;
    final saved = await _saved();
    if (saved == null) return null;
    final (gateway, tokens, _) = saved;
    final transport = ref.read(transportFactoryProvider)(
      TransportConfig(
        baseUri: gateway,
        account: () => null,
        observer: ref.read(diagnosticsProvider),
      ),
      tokens,
    );
    try {
      return await read(ApiClient(transport));
    } finally {
      transport.close();
    }
  }

  /// Reads the saved Gateway and token, then connects. A token that cannot
  /// be read ends in [ConnectionPhase.tokenUnreadable].
  Future<void> start() => _start(pairing: false);

  Future<void> _start({required bool pairing}) async {
    _pairing = pairing;
    final generation = ++_generation;
    _retry?.cancel();
    final (Uri, SecretTokenStore?, String?)? saved;
    try {
      saved = await _saved();
    } on Exception catch (error) {
      if (generation != _generation) return;
      _set(ConnectionPhase.tokenUnreadable, error);
      return;
    }
    if (generation != _generation) return;
    if (saved == null) {
      _pairing = false;
      _session = null;
      final lost = await _tokenLost();
      if (generation != _generation) return;
      state = ConnectionStatus(
        ConnectionPhase.unpaired,
        pairingUnreadable: lost,
      );
      return;
    }
    final (gateway, tokens, startedWith) = saved;
    final previous = _session;
    final restoring = previous != null && previous.gateway == gateway;
    if (!restoring) _session = null;
    _transport?.close();
    final transport = ref.read(transportFactoryProvider)(
      TransportConfig(
        baseUri: gateway,
        account: () => _account,
        managementGrant: () => ref.read(managementGrantProvider),
        managementGrantRefused: (grant, requestId) => ref
            .read(managementGrantProvider.notifier)
            .refused(grant, requestId),
        observer: ref.read(diagnosticsProvider),
      ),
      tokens,
    );
    _transport = transport;
    _tokens = tokens;
    _startedWith = startedWith;
    _account = null;
    state = ConnectionStatus(
      ConnectionPhase.connecting,
      restoringSession: restoring,
      pairingInProgress: _pairing,
    );
    await _connect(generation, gateway, transport);
  }

  /// Whether this native build has a Gateway but gave up its token.
  Future<bool> _tokenLost() async {
    final secrets = ref.read(secretStoreProvider);
    if (ref.read(isWebProvider) || secrets is! SilentSecretStore) return false;
    if (ref.read(sharedPreferencesProvider).getString(PrefKeys.gatewayUrl) ==
        null) {
      return false;
    }
    try {
      return await secrets.wasLost();
    } on Exception {
      return false;
    }
  }

  /// Reads the token that could not be read again, without showing anything
  /// until it works or is given up.
  Future<void> _readAgain() async {
    final generation = _generation;
    _retry?.cancel();
    try {
      await ref.read(secretStoreProvider).read(deviceTokenKey);
    } on Exception {
      if (generation == _generation) _readLater();
      return;
    }
    if (generation != _generation) return;
    if (state.phase == ConnectionPhase.tokenUnreadable) await start();
  }

  void _readLater() {
    // While a rotated token waits to be saved, its save connects again.
    if (ref.read(secretStoreProvider) is! SilentSecretStore ||
        _unsaved != null) {
      return;
    }
    _retry?.cancel();
    _retry = Timer(
      reconnectDelay(_attempts++, _random.nextDouble()),
      () => unawaited(_readAgain()),
    );
  }

  Future<void> _connect(
    int generation,
    Uri gateway,
    Transport transport,
  ) async {
    final api = ApiClient(
      transport,
      // A 401 or 426 from any later request (a list read, a panel) ends the
      // connection the same way as one at connect time. Deferred, so the
      // caller's own handling and this one never run inside each other; the
      // generation check makes the second one a no-op.
      onFatal: (error) => scheduleMicrotask(() {
        if (generation == _generation) _handleFatal(error);
      }),
    );
    try {
      // The capability answer is saved too: it tells a start that has no
      // connection yet how to ask for the lists it shows.
      final probe = RecordingTransport(transport);
      final capabilities = await ApiClient(
        probe,
        onFatal: (error) => scheduleMicrotask(() {
          if (generation == _generation) _handleFatal(error);
        }),
      ).connect();
      if (generation != _generation) return;
      final scope = SnapshotScope(
        gateway: gateway.toString(),
        account: capabilities.accountUser ?? '',
      );
      await ref.read(snapshotIdentityProvider.notifier).connected(scope);
      unawaited(
        ref
            .read(snapshotStoreProvider)
            .write(scope, SnapshotKeys.capabilities, probe.toSnapshot()),
      );
      if (generation != _generation) return;
      _capabilities = utf8.decode(probe.toSnapshot().json);
      final paired = _pairing;
      _pairing = false;
      _attempts = 0;
      _account = capabilities.accountUser;
      _session = (gateway: gateway, account: capabilities.accountUser);
      state = ConnectionStatus(
        ConnectionPhase.online,
        connection: Connection(
          gateway: gateway,
          transport: transport,
          api: api,
          capabilities: capabilities,
        ),
        pairingSucceeded: paired,
      );
    } on PircException catch (error) {
      if (generation != _generation) return;
      // Keep the new pairing pending across a reachable retry; only a real
      // online connection completes it. A fatal refusal or replacement
      // clears it in _set/_start.
      if (!_handleFatal(error)) {
        _goOffline(error, () => _connect(generation, gateway, transport));
      }
    }
  }

  void _goOffline(Object error, Future<void> Function() again) {
    state = ConnectionStatus(
      ConnectionPhase.offline,
      connection: state.connection,
      error: error,
      restoringSession: state.restoringSession,
      pairingInProgress: _pairing,
    );
    final delay = reconnectDelay(_attempts++, _random.nextDouble());
    _retry = Timer(delay, () => unawaited(again()));
  }

  /// Connectivity regained or the app came back: try at once. A retry from
  /// the pairing page completes the pending new pairing; an ordinary offline
  /// saved pairing stays ordinary and never reports pairing success.
  void retryNow() {
    _wakeSave();
    if (state.phase == ConnectionPhase.signedOut ||
        state.phase == ConnectionPhase.upgradeRequired) {
      unawaited(_askAgain());
      return;
    }
    if (state.phase == ConnectionPhase.tokenUnreadable &&
        ref.read(secretStoreProvider) is SilentSecretStore &&
        _unsaved == null) {
      _attempts = 0;
      unawaited(_readAgain());
      return;
    }
    if (state.phase != ConnectionPhase.offline) return;
    _attempts = 0;
    unawaited(_start(pairing: _pairing));
  }

  /// Reads the capabilities of the live connection again, after its socket
  /// was lost: the Gateway may have been updated or rolled back meanwhile,
  /// and a Web page learns only from a request that its sign-in expired or
  /// that it is out of date.
  Future<void> refreshCapabilities() async {
    final current = state.connection;
    if (state.phase != ConnectionPhase.online || current == null) return;
    if (_refreshing) return;
    _refreshing = true;
    final generation = _generation;
    try {
      final probe = RecordingTransport(current.transport);
      final capabilities = await ApiClient(probe).connect();
      if (generation != _generation) return;
      final answer = utf8.decode(probe.toSnapshot().json);
      if (answer == _capabilities) return;
      if ((capabilities.accountUser ?? '') != (_account ?? '')) {
        await start();
        return;
      }
      _capabilities = answer;
      unawaited(
        ref
            .read(snapshotStoreProvider)
            .write(
              SnapshotScope(
                gateway: current.gateway.toString(),
                account: capabilities.accountUser ?? '',
              ),
              SnapshotKeys.capabilities,
              probe.toSnapshot(),
            ),
      );
      state = ConnectionStatus(
        ConnectionPhase.online,
        connection: Connection(
          gateway: current.gateway,
          transport: current.transport,
          api: current.api,
          capabilities: capabilities,
        ),
      );
    } on PircException catch (error) {
      // Anything else is the socket's to retry.
      if (generation == _generation) _handleFatal(error);
    } finally {
      _refreshing = false;
    }
  }

  /// Asks a Gateway that refused the sign-in or this build whether it still
  /// does, and connects when it does not.
  Future<void> _askAgain() async {
    final phase = state.phase;
    if (phase != ConnectionPhase.signedOut &&
        phase != ConnectionPhase.upgradeRequired) {
      return;
    }
    final generation = _generation;
    _retry?.cancel();
    try {
      final saved = await _saved();
      if (saved == null || generation != _generation) return;
      final (gateway, tokens, _) = saved;
      final transport = ref.read(transportFactoryProvider)(
        TransportConfig(
          baseUri: gateway,
          account: () => null,
          observer: ref.read(diagnosticsProvider),
        ),
        tokens,
      );
      try {
        await ApiClient(transport).connect();
      } finally {
        transport.close();
      }
    } on Exception {
      if (generation == _generation) _askLater();
      return;
    }
    if (generation == _generation) await start();
  }

  void _askLater() {
    _retry?.cancel();
    _retry = Timer(_refusedRetry, () => unawaited(_askAgain()));
  }

  /// A screen hit [error]; fatal ones change the phase. Returns whether the
  /// error was handled here.
  bool report(Object error) {
    // A panel's socket upgrade is refused with the HTTP status, unlike the
    // session and hint streams, which map it themselves.
    final fatal = switch (error) {
      EventSocketRefused(status: 401) => const PairingRequired(
        'Event socket refused (401)',
      ),
      EventSocketRefused(status: 426) => const ClientUpgradeRequired(
        'Event socket refused (426)',
      ),
      PircException exception => exception,
      _ => null,
    };
    return fatal != null && _handleFatal(fatal);
  }

  bool _handleFatal(PircException error) {
    switch (error) {
      case PairingRequired():
        if (ref.read(isWebProvider)) {
          unawaited(ref.read(snapshotIdentityProvider.notifier).ended());
          _set(ConnectionPhase.signedOut, error);
        } else {
          unawaited(_refused(_generation, _startedWith, error));
        }
        return true;
      case ClientUpgradeRequired():
        _set(ConnectionPhase.upgradeRequired, error);
        return true;
      default:
        return false;
    }
  }

  /// The Gateway refused the token. When the saved token is no longer the
  /// one this connection started with, the app rotated it meanwhile and the
  /// refusal was for the old one (its sockets close with 4401 once the new
  /// token is used): connect again with the new token. Otherwise the
  /// pairing ended; the settings are kept.
  Future<void> _refused(
    int generation,
    String? startedWith,
    PircException error,
  ) async {
    final String? saved;
    try {
      saved = await ref.read(secretStoreProvider).read(deviceTokenKey);
    } on Exception catch (failure) {
      // Whether the refused token is still the saved one is unknown: keep
      // it, and compare again once it can be read.
      if (generation != _generation) return;
      _set(ConnectionPhase.tokenUnreadable, failure);
      return;
    }
    if (generation != _generation) return;
    if (saved != null && saved.isNotEmpty && saved != startedWith) {
      await start();
      return;
    }
    if (_unsaved != null) {
      // The token that replaced the refused one is still to be saved: the
      // pairing is not over, and saving it connects again.
      _set(
        ConnectionPhase.tokenUnreadable,
        const PairingRequired('The new token is not saved yet'),
      );
      return;
    }
    _pairingEpoch++;
    unawaited(_forgetToken());
    unawaited(ref.read(snapshotIdentityProvider.notifier).ended());
    // The Gateway refused the token, so it is not asked to forget the
    // endpoint (the subscription goes with the token there).
    unawaited(_forgetPush(atGateway: false));
    unawaited(_closeMedia());
    _set(ConnectionPhase.unpaired, error, pairingExpired: true);
  }

  void _set(
    ConnectionPhase phase,
    Object error, {
    bool pairingExpired = false,
  }) {
    _pairing = false;
    _generation++;
    _retry?.cancel();
    ref.read(managementGrantProvider.notifier).set(null);
    _transport?.close();
    _transport = null;
    _tokens = null;
    _startedWith = null;
    _account = null;
    _session = null;
    state = ConnectionStatus(
      phase,
      error: error,
      pairingExpired: pairingExpired,
    );
    if (phase == ConnectionPhase.tokenUnreadable) _readLater();
    if (phase == ConnectionPhase.signedOut ||
        phase == ConnectionPhase.upgradeRequired) {
      _askLater();
    }
  }

  /// The device token the transport sends now; null without one.
  Future<String?> currentToken() async => _tokens?.read();

  /// Token rotation: saves [token] in the secret store and only then sends
  /// it, in place of [previous]. A store that fails is asked again, with a
  /// backoff and when the app comes back, for as long as the pairing stays:
  /// the old token dies some minutes from now. Returns false and keeps
  /// nothing when the pairing changed meanwhile (the user unpaired or paired
  /// again).
  Future<bool> replaceToken(String token, {required String previous}) async {
    if (_tokens == null) return false;
    final secrets = ref.read(secretStoreProvider);
    final epoch = _pairingEpoch;
    var attempt = 0;
    while (true) {
      var reading = true;
      try {
        final saved = await secrets.read(deviceTokenKey);
        reading = false;
        if (saved != previous || epoch != _pairingEpoch) break;
        await secrets.write(deviceTokenKey, token);
      } on Exception {
        // macOS may prompt: it is not asked again unasked.
        if (secrets is! SilentSecretStore) {
          if (reading) return false;
          rethrow;
        }
        _unsaved = token;
        await _pause(reconnectDelay(attempt++, _random.nextDouble()));
        if (!ref.mounted || epoch != _pairingEpoch) break;
        continue;
      }
      final waited = _unsaved != null;
      _unsaved = null;
      if (epoch != _pairingEpoch) {
        // Unpaired while the write ran: do not bring the pairing back.
        if (state.phase == ConnectionPhase.unpaired) await _forgetToken();
        return false;
      }
      _tokens?.replace(token);
      if (waited && state.phase == ConnectionPhase.tokenUnreadable) {
        unawaited(start());
      }
      return true;
    }
    _unsaved = null;
    return false;
  }

  Future<void> _pause(Duration delay) {
    final wake = _saveAgain = Completer<void>();
    final timer = Timer(delay, _wakeSave);
    return wake.future.whenComplete(timer.cancel);
  }

  void _wakeSave() {
    final wake = _saveAgain;
    _saveAgain = null;
    if (wake != null && !wake.isCompleted) wake.complete();
  }

  /// Saves [token], a few times over where asking again costs the user
  /// nothing.
  Future<void> _keep(String token) async {
    final secrets = ref.read(secretStoreProvider);
    for (var attempt = 0; ; attempt++) {
      try {
        return await secrets.write(deviceTokenKey, token);
      } on Exception {
        if (secrets is! SilentSecretStore || attempt >= 2) rethrow;
        await Future<void>.delayed(reconnectDelay(attempt, 0));
      }
    }
  }

  Future<void> _forgetToken() =>
      ref.read(secretStoreProvider).delete(deviceTokenKey);

  /// Stops push and clears the background client's target (Android). With
  /// [atGateway] it runs while the token is still stored, so the Gateway
  /// forgets the endpoint too. Unpairing waits a few seconds at most: Kotlin
  /// has read the token by then and finishes on its own.
  Future<void> _forgetPush({bool atGateway = true}) async {
    try {
      await ref
          .read(pushPlatformProvider)
          ?.forget(atGateway: atGateway)
          .timeout(const Duration(seconds: 5));
    } on Exception {
      // Push is best effort; unpairing goes on.
    }
  }

  /// Stops the recordings of the pairing that ends and drops their cached
  /// copies.
  Future<void> _closeMedia() async {
    try {
      await ref.read(mediaPlayersProvider)?.closeAll();
    } on Exception {
      // The players are already gone with the engine.
    }
    // Message documents' scripts, storage and cookies end with the pairing.
    // They hold no credentials, so this does not hold up the new pairing.
    unawaited(
      closeDocumentScripts().then<void>(
        (_) {},
        // The sessions are already gone with the engine.
        onError: (Object _) {},
      ),
    );
  }

  /// Saves a checked pairing and connects with it. A pairing change is a
  /// fresh session, not a retry of the previous account's router tree.
  Future<void> savePairing(Uri gateway, String token) async {
    _pairingEpoch++;
    _wakeSave();
    _pairing = false;
    _session = null;
    // Another Gateway is another set of lists: none of the old one's stay.
    final identity = ref.read(snapshotIdentityProvider);
    if (identity != null && identity.gateway != gateway.toString()) {
      await ref.read(snapshotIdentityProvider.notifier).ended();
    }
    await _closeMedia();
    await _keep(token);
    await ref
        .read(sharedPreferencesProvider)
        .setString(PrefKeys.gatewayUrl, gateway.toString());
    // Only a real online connection after these writes reports success.
    await _start(pairing: true);
  }

  /// "Unpair this device…": removes the token and the local data.
  Future<void> unpair() async {
    _pairingEpoch++;
    _wakeSave();
    await _forgetPush();
    await _forgetToken();
    await _closeMedia();
    await ref.read(snapshotIdentityProvider.notifier).ended();
    final prefs = ref.read(sharedPreferencesProvider);
    purgeStoredDrafts(prefs);
    await prefs.remove(PrefKeys.gatewayUrl);
    _set(ConnectionPhase.unpaired, const PairingRequired('Unpaired'));
  }
}

/// The connection as screens show it.
enum AppConnectionState {
  connecting,
  online,

  /// Online, but the hint socket is reconnecting.
  reconnecting,
  offline,
  unpaired,
  upgradeRequired,
  signedOut,
  tokenUnreadable,
}
