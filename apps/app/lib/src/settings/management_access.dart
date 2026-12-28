import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../cache/snapshot_reads.dart' show snapshotIdentityProvider;
import '../connection/connection.dart';
import '../connection/data.dart';
import '../diagnostics/shown_error.dart';
import '../format.dart';

enum AccessPhase {
  none,
  requesting,
  waiting,
  granted,
  denied,
  expired,

  /// Approved and claimed, but the grant never reached the app.
  lost,

  /// The grant ran out its time.
  lapsed,

  /// The Gateway refused the grant (it was restarted, or ended it).
  refused,
  failed,
}

/// Why a request for access could not be made.
enum AccessFailure { tooMany, unreachable, other }

@immutable
class AccessState {
  const AccessState({
    this.phase = AccessPhase.none,
    this.request,
    this.address,
    this.capabilities = const [],
    this.expiresAt,
    this.error,
    this.failure,
    this.retrying = false,
    this.browser = false,
  });

  /// The Web build: the browser's own identity manages devices and
  /// providers, so no grant is asked for or needed.
  const AccessState.browser() : this(browser: true);

  final AccessPhase phase;
  final ManagementRequest? request;

  /// The address to open in a browser to approve.
  final Uri? address;

  /// What the current grant (or request) covers.
  final List<String> capabilities;

  /// When the grant (or the request) expires, local time.
  final DateTime? expiresAt;
  final ShownError? error;

  /// Why [AccessPhase.failed].
  final AccessFailure? failure;

  /// [AccessPhase.waiting] after the approval: collecting the grant failed
  /// and is tried again.
  final bool retrying;
  final bool browser;

  AccessState _trying() => AccessState(
    phase: phase,
    request: request,
    address: address,
    capabilities: capabilities,
    expiresAt: expiresAt,
    retrying: true,
  );

  bool covers(String capability) =>
      browser ||
      (phase == AccessPhase.granted && capabilities.contains(capability));
}

/// How often a waiting request is read; tests shorten it.
final accessPollIntervalProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 2),
);

final managementAccessProvider =
    NotifierProvider<ManagementAccess, AccessState>(ManagementAccess.new);

/// A paired app's short-lived management grant: create a request with a
/// SHA-256 challenge, show the address to open in a browser, read the
/// request until it is decided, claim it with the verifier. The grant is
/// kept in memory only and dropped when it expires, when the user unpairs
/// (the connection clears it) and when the app stops.
class ManagementAccess extends Notifier<AccessState> {
  String? _verifier;
  Timer? _poll;
  Timer? _expiry;

  /// Counts what the user asked for: a new request, a cancellation, the end of
  /// the pairing. An answer to something asked before the last one is dropped.
  int _turn = 0;

  @override
  AccessState build() {
    if (ref.watch(isWebProvider)) return const AccessState.browser();
    ref.onDispose(_stopTimers);
    // The connection drops the grant on unpair or a new pairing.
    ref.listen(managementGrantProvider, (_, grant) {
      if (grant != null || state.phase != AccessPhase.granted) return;
      _expiry?.cancel();
      final refusal = ref.read(managementGrantProvider.notifier).refusedRequest;
      state = refusal == null
          ? const AccessState()
          : AccessState(
              phase: AccessPhase.refused,
              capabilities: state.capabilities,
              error: ShownError('', requestId: refusal.requestId),
            );
    });
    // A request belongs to the pairing it was made with.
    ref.listen(snapshotIdentityProvider, (previous, next) {
      if (previous == null || previous == next) return;
      _turn++;
      _stopTimers();
      _verifier = null;
      state = const AccessState();
    });
    return const AccessState();
  }

  void _stopTimers() {
    _poll?.cancel();
    _expiry?.cancel();
  }

  static String newVerifier() {
    final random = Random.secure();
    return base64Url
        .encode(List.generate(32, (_) => random.nextInt(256)))
        .replaceAll('=', '');
  }

  static String challengeFor(String verifier) =>
      sha256.convert(utf8.encode(verifier)).toString();

  /// Local time for a Gateway time, using the reply's `serverNow`.
  DateTime _local(int at, int serverNow) {
    final now = ref.read(clockProvider)();
    return now.add(Duration(milliseconds: at - serverNow));
  }

  /// Asks for [capabilities] (at most two); replaces a pending request.
  Future<void> request(List<String> capabilities) async {
    final api = ref.read(apiProvider);
    final gateway = ref.read(connectionProvider).connection?.gateway;
    if (api == null || gateway == null) return;
    _stopTimers();
    final turn = ++_turn;
    _verifier = null;
    final verifier = newVerifier();
    state = AccessState(
      phase: AccessPhase.requesting,
      capabilities: capabilities,
    );
    try {
      final created = await ManagementApi(api).create(
        challenge: challengeFor(verifier),
        capabilities: capabilities,
        replace: true,
      );
      if (!ref.mounted) return;
      if (turn != _turn) {
        // Cancelled, or asked for something else, while the request was sent.
        unawaited(_withdraw(api, created.id));
        return;
      }
      _verifier = verifier;
      state = AccessState(
        phase: AccessPhase.waiting,
        request: created,
        address: gateway.resolve(created.verificationPath ?? '/'),
        capabilities: created.capabilities,
        expiresAt: _local(created.expiresAt, created.serverNow),
      );
      _poll = Timer.periodic(ref.read(accessPollIntervalProvider), (_) {
        unawaited(_check());
      });
    } on PircException catch (error) {
      if (!ref.mounted || turn != _turn) return;
      if (!ref.read(connectionProvider.notifier).report(error)) {
        state = AccessState(
          phase: AccessPhase.failed,
          capabilities: capabilities,
          // The card words it; the ID is shown whatever the status.
          error: ShownError(error.message, requestId: error.requestId),
          failure: switch (error) {
            ApiError(status: 429) => AccessFailure.tooMany,
            TransportException() => AccessFailure.unreachable,
            _ => AccessFailure.other,
          },
        );
      }
    }
  }

  /// Tells the Gateway that [id] is not wanted any more, which also ends a
  /// grant that came from it.
  Future<void> _withdraw(ApiClient api, String id) async {
    try {
      await ManagementApi(api).cancel(id);
    } on PircException {
      // It expires by itself.
    }
  }

  /// The turn whose request is being read; null while none is.
  int? _checking;

  /// The turn whose request was seen approved.
  int? _approved;

  Future<void> _check() async {
    final api = ref.read(apiProvider);
    final request = state.request;
    final verifier = _verifier;
    final turn = _turn;
    if (_checking == turn ||
        api == null ||
        request == null ||
        verifier == null) {
      return;
    }
    _checking = turn;
    try {
      final current = await ManagementApi(api).view(request.id);
      if (!ref.mounted || turn != _turn) return;
      switch (current.status) {
        case 'approved':
          _approved = turn;
          final grant = await ManagementApi(api).claim(request.id, verifier);
          if (!ref.mounted || turn != _turn) return;
          _granted(grant);
        case 'denied':
          _end(AccessPhase.denied);
        case 'claimed':
          // Only this app can claim it: the answer to the claim got lost.
          // The grant nobody holds is ended.
          _end(AccessPhase.lost);
          unawaited(_withdraw(api, request.id));
        case 'expired' || 'revoked' || 'used':
          _end(AccessPhase.expired);
      }
    } on ApiError catch (error) {
      if (!ref.mounted || turn != _turn) return;
      if (error.status == 404) {
        _end(AccessPhase.expired);
      } else {
        _later(turn);
      }
    } on PircException {
      if (ref.mounted && turn == _turn) _later(turn);
    } finally {
      if (_checking == turn) _checking = null;
    }
  }

  void _granted(ManagementGrantToken grant) {
    _poll?.cancel();
    _verifier = null;
    ref.read(managementGrantProvider.notifier).set(grant.token);
    final expires = _local(grant.expiresAt, grant.serverNow);
    state = AccessState(
      phase: AccessPhase.granted,
      capabilities: grant.capabilities,
      expiresAt: expires,
    );
    _expiry?.cancel();
    _expiry = Timer(expires.difference(ref.read(clockProvider)()), _expire);
  }

  /// A read or claim failed: the next tick tries again, while the request can
  /// still be answered.
  void _later(int turn) {
    final until = state.expiresAt;
    if (until != null && ref.read(clockProvider)().isAfter(until)) {
      _end(AccessPhase.expired);
    } else if (_approved == turn) {
      state = state._trying();
    }
  }

  void _end(AccessPhase phase) {
    _poll?.cancel();
    _verifier = null;
    state = AccessState(phase: phase, capabilities: state.capabilities);
  }

  void _expire() {
    state = AccessState(
      phase: AccessPhase.lapsed,
      capabilities: state.capabilities,
    );
    ref.read(managementGrantProvider.notifier).set(null);
  }

  /// Stops waiting and cancels the request.
  Future<void> cancel() async {
    final api = ref.read(apiProvider);
    final request = state.request;
    _turn++;
    _end(AccessPhase.none);
    if (api != null && request != null) await _withdraw(api, request.id);
  }
}
