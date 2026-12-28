import 'dart:async';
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
    this.restoringSession = false,
    this.pairingSucceeded = false,
    this.pairingInProgress = false,
  });

  final ConnectionPhase phase;

  /// [ConnectionPhase.unpaired] because the Gateway refused the token (it
  /// expired or was revoked), not because the user unpaired or never paired.
  /// The settings are kept.
  final bool pairingExpired;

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
      state = const ConnectionStatus(ConnectionPhase.unpaired);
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
    if (state.phase != ConnectionPhase.offline) return;
    _attempts = 0;
    unawaited(_start(pairing: _pairing));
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
  }

  /// The device token the transport sends now; null without one.
  Future<String?> currentToken() async => _tokens?.read();

  /// Token rotation: saves [token] in the secret store and only then sends
  /// it, in place of [previous]. Returns false and keeps nothing when the
  /// pairing changed meanwhile (the user unpaired or paired again).
  Future<bool> replaceToken(String token, {required String previous}) async {
    final generation = _generation;
    final tokens = _tokens;
    if (tokens == null) return false;
    final secrets = ref.read(secretStoreProvider);
    final String? saved;
    try {
      saved = await secrets.read(deviceTokenKey);
    } on Exception {
      return false;
    }
    if (saved != previous || generation != _generation) return false;
    await secrets.write(deviceTokenKey, token);
    if (generation != _generation) {
      // Unpaired while the write ran: do not bring the pairing back.
      if (state.phase == ConnectionPhase.unpaired) await _forgetToken();
      return false;
    }
    tokens.replace(token);
    return true;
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
    _pairing = false;
    _session = null;
    // Another Gateway is another set of lists: none of the old one's stay.
    final identity = ref.read(snapshotIdentityProvider);
    if (identity != null && identity.gateway != gateway.toString()) {
      await ref.read(snapshotIdentityProvider.notifier).ended();
    }
    await _closeMedia();
    await ref.read(secretStoreProvider).write(deviceTokenKey, token);
    await ref
        .read(sharedPreferencesProvider)
        .setString(PrefKeys.gatewayUrl, gateway.toString());
    // Only a real online connection after these writes reports success.
    await _start(pairing: true);
  }

  /// "Unpair this device…": removes the token and the local data.
  Future<void> unpair() async {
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
