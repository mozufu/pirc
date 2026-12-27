import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../../connection/connection.dart';
import '../../connection/data.dart';
import '../../connection/hints.dart';
import '../../diagnostics/shown_error.dart';
import '../session_controller.dart';

/// Waits between reads of an open transition: 1, 2, 4, 8, 15, 30 s.
final transitionBackoffProvider = Provider<List<Duration>>(
  (ref) => const [1, 2, 4, 8, 15, 30].map((s) => Duration(seconds: s)).toList(),
);

/// Where a transition is, as the banner shows it.
enum TransitionStep {
  stopping,
  confirmingRevocation,
  needsAcknowledgement,
  blocked,
  preparingTarget,
  needsAuthority,
  uncertain,
  reviewRequired,
  cancelling,
  switched,
  cancelled,
}

@immutable
class EnvironmentState {
  const EnvironmentState({
    this.environment,
    this.status,
    this.error,
    this.errorId,
    this.busy = false,
  });

  /// `GET …/environment`.
  final Map<String, Object?>? environment;

  /// The open (or just finished) transition's status read model.
  final Map<String, Object?>? status;
  final String? error;

  /// The ID of the request behind [error], when it helps.
  final String? errorId;
  final bool busy;

  Map<String, Object?>? get active =>
      (environment?['activeTransition'] as Map?)?.cast<String, Object?>();

  String? get operationId =>
      active?['operationId'] as String? ??
      (status?['transition'] as Map?)?['operationId'] as String?;

  /// [status] when it describes [operationId]: what was read about an earlier
  /// switch says nothing about one opened since.
  Map<String, Object?>? get current =>
      (status?['transition'] as Map?)?['operationId'] == operationId
      ? status
      : null;

  /// Commands wait while a transition is open (the draft is kept).
  bool get transitioning {
    final step = this.step;
    return active != null &&
        step != TransitionStep.switched &&
        step != TransitionStep.cancelled;
  }

  Map<String, Object?>? get _progress =>
      (current?['progress'] as Map?)?.cast<String, Object?>();

  /// The source host is offline: nothing starts on the target before it
  /// confirms.
  bool get sourceOffline =>
      current?['reconciliationState'] == 'node_unavailable' ||
      _progress?['waitReason'] == 'node_unavailable' ||
      active?['state'] == 'reconciliation_required';

  /// The host was asked to cancel and has work that has not stopped.
  bool get cancelWaitsForWork =>
      (_progress?['cancellation'] as Map?)?['pendingReason'] != null;

  Map<String, Object?>? get revocation =>
      (_progress?['revocation'] as Map?)?.cast<String, Object?>();

  /// The switch finished although old access could not be proven removed.
  bool get accessUnproven =>
      (_progress?['installation'] as Map?)?['revocation'] != 'confirmed' &&
      revocation?['status'] != 'confirmed' &&
      revocation != null;

  TransitionStep? get step {
    final state =
        (current?['transition'] as Map?)?['state'] ?? active?['state'];
    if (state == null) return null;
    if (state == 'installed') return TransitionStep.switched;
    if (state == 'released' || state == 'deleted') {
      return TransitionStep.cancelled;
    }
    if (current?['cancellation'] != null) return TransitionStep.cancelling;
    final authority = current?['authority'] as Map?;
    if (authority?['reauthorizationRequired'] == true) {
      return TransitionStep.needsAuthority;
    }
    if (state == 'outcome_unknown' ||
        _progress?['stage'] == 'outcome_unknown') {
      return TransitionStep.uncertain;
    }
    if (_progress?['stage'] == 'review_required') {
      return TransitionStep.reviewRequired;
    }
    return switch ((_progress?['state'], revocation?['status'])) {
      (_, 'unproven') => TransitionStep.needsAcknowledgement,
      (_, 'blocked') => TransitionStep.blocked,
      (_, 'pending') => TransitionStep.confirmingRevocation,
      ('supervisor_drained', _) ||
      (_, 'confirmed') => TransitionStep.preparingTarget,
      _ => TransitionStep.stopping,
    };
  }

  EnvironmentState copyWith({
    Map<String, Object?>? environment,
    Map<String, Object?>? status,
    String? error,
    String? errorId,
    bool clearError = false,
    bool? busy,
  }) => EnvironmentState(
    environment: environment ?? this.environment,
    status: status ?? this.status,
    error: clearError ? null : error ?? this.error,
    errorId: clearError
        ? null
        : error != null
        ? errorId
        : this.errorId,
    busy: busy ?? this.busy,
  );
}

final environmentProvider = NotifierProvider.autoDispose
    .family<EnvironmentController, EnvironmentState, String>(
      EnvironmentController.new,
    );

/// Reads the environment and follows an open transition: the controlling
/// device advances it, other devices read its receipt. Read again on
/// `sessions_changed` (how the Gateway announces transition changes).
class EnvironmentController extends Notifier<EnvironmentState> {
  EnvironmentController(this.sessionId);
  final String sessionId;

  Timer? _timer;
  int _attempt = 0;
  bool _disposed = false;

  EnvironmentApi? get _api {
    final api = ref.read(apiProvider);
    return api == null ? null : EnvironmentApi(api, sessionId);
  }

  ControlLease? get _lease =>
      ref.read(sessionControllerProvider(sessionId).notifier).heldLease;

  @override
  EnvironmentState build() {
    _disposed = false;
    // Reading never advances a transition: a step can itself be announced.
    ref.listen(
      hintRevisionsProvider.select((r) => r['sessions_changed'] ?? 0),
      (_, _) => unawaited(_read()),
    );
    ref.listen(
      sessionControllerProvider(sessionId).select((view) => view.control),
      (_, control) {
        if (control == ControlState.mine && state.transitioning) {
          unawaited(_follow());
        }
      },
    );
    ref.onDispose(() {
      _disposed = true;
      _timer?.cancel();
    });
    scheduleMicrotask(load);
    return stateOrNull ?? const EnvironmentState();
  }

  Future<void> load() async {
    state = state.copyWith(clearError: true);
    _attempt = 0;
    await _read();
    if (!_disposed && state.transitioning && _lease != null) await _follow();
  }

  void _fail(PircException error) {
    state = state.copyWith(
      error: error is ApiError ? error.code : error.message,
      errorId: shownRequestId(error),
    );
  }

  /// Reads the environment and the open transition without moving it on.
  Future<void> _read() async {
    final api = _api;
    if (api == null || _disposed) return;
    try {
      final environment = await api.environment();
      if (_disposed) return;
      final wasOpen = state.transitioning;
      state = state.copyWith(environment: environment);
      final operation = state.operationId;
      if (operation != null && (state.active != null || wasOpen)) {
        final status = await api.receipt(operation);
        if (_disposed) return;
        state = state.copyWith(status: status);
      }
      if ((wasOpen || state.active != null) && !state.transitioning) {
        return await _finish();
      }
      // Another device switched: the conversation moved without this one.
      _followBinding();
      if (state.transitioning && _timer?.isActive != true) _schedule();
    } on PircException catch (error) {
      if (_disposed) return;
      if (!ref.read(connectionProvider.notifier).report(error)) _fail(error);
    }
  }

  void _followBinding() {
    final here = ref
        .read(sessionControllerProvider(sessionId))
        .state
        ?.session
        .binding;
    final there = ExpectedBinding.maybe(state.environment?['binding']);
    if (here != null && there != null && here != there) {
      unawaited(
        ref.read(sessionControllerProvider(sessionId).notifier).reload(),
      );
    }
  }

  void _schedule() {
    _timer?.cancel();
    final waits = ref.read(transitionBackoffProvider);
    _timer = Timer(waits[_attempt.clamp(0, waits.length - 1)], () {
      _attempt++;
      unawaited(_follow());
    });
  }

  /// The binding changed (or did not): read it and the snapshot again.
  Future<void> _finish() async {
    _timer?.cancel();
    unawaited(ref.read(sessionControllerProvider(sessionId).notifier).reload());
    final api = _api;
    if (api == null) return;
    try {
      final environment = await api.environment();
      if (!_disposed) state = state.copyWith(environment: environment);
    } on PircException catch (error) {
      if (!_disposed) _fail(error);
    }
  }

  /// One step of following: the controlling device advances the transition,
  /// other devices read its receipt.
  Future<void> _follow() async {
    final api = _api;
    final operation = state.operationId;
    if (api == null || operation == null || _disposed) return;
    _timer?.cancel();
    try {
      final lease = _lease;
      final status = lease != null && state.step != TransitionStep.cancelled
          ? await api.advance(operation, lease)
          : await api.receipt(operation);
      if (_disposed) return;
      // A write's error stays until the next write.
      state = state.copyWith(status: status);
    } on PircException catch (error) {
      if (_disposed) return;
      _fail(error);
    }
    final step = state.step;
    if (step == TransitionStep.switched || step == TransitionStep.cancelled) {
      return _finish();
    }
    _schedule();
  }

  /// Runs a transition write; returns whether it succeeded. Without control
  /// it is taken first ([confirm] asks before taking it from a device in use).
  Future<bool> _write(
    Future<Map<String, Object?>> Function(
      EnvironmentApi api,
      ControlLease lease,
    )
    action, {
    Future<bool> Function(String name)? confirm,
    bool withoutControl = false,
  }) async {
    final api = _api;
    if (api == null) return false;
    var lease = _lease;
    // An offline host holds no lease for anyone; the Gateway records a
    // cancellation without one.
    if (lease == null && !(withoutControl && state.sourceOffline)) {
      final answer = await ref
          .read(sessionControllerProvider(sessionId).notifier)
          .leaseForSend(confirm: confirm);
      if (_disposed) return false;
      switch (answer) {
        case LeaseGranted(lease: final granted):
          lease = granted;
        case LeaseDeclined():
          return false;
        case LeaseRefused(:final error) when !withoutControl:
          if (error == null) {
            state = state.copyWith(error: 'lost_control');
          } else {
            _fail(error);
          }
          return false;
        // The Gateway still refuses a cancel without control while the host
        // is reachable.
        case LeaseRefused():
          break;
      }
    }
    if (lease == null && withoutControl) {
      lease = ControlLease(clientId: ref.read(clientIdProvider), generation: 0);
    }
    if (lease == null) return false;
    state = state.copyWith(busy: true, clearError: true);
    try {
      final status = await action(api, lease);
      if (_disposed) return false;
      state = state.copyWith(status: status, busy: false);
      return true;
    } on LostControl {
      ref.read(sessionControllerProvider(sessionId).notifier).lostControl();
      state = state.copyWith(busy: false, error: 'lost_control');
    } on PircException catch (error) {
      state = state.copyWith(busy: false);
      _fail(error);
    }
    return false;
  }

  /// Confirms a preview; the transition starts.
  Future<bool> confirm(Map<String, Object?> preview) async {
    final operation = (preview['preview'] as Map?)?['operationId'] as String?;
    final planHash = (preview['preview'] as Map?)?['planHash'] as String?;
    if (operation == null || planHash == null) return false;
    final ok = await _write(
      (api, lease) => api.confirm(
        operation,
        planHash: planHash,
        observationHash:
            (preview['resourcePreflight'] as Map?)?['observationHash']
                as String?,
        lease: lease,
      ),
    );
    if (ok) await load();
    return ok;
  }

  Future<void> acknowledge({
    Future<bool> Function(String name)? confirm,
  }) async {
    final revocation = state.revocation;
    final operation = state.operationId;
    if (revocation == null || operation == null) return;
    await _write(
      (api, lease) => api.acknowledge(
        operation,
        digest: '${revocation['digest']}',
        evaluationId: revocation['evaluationId'] as String?,
        lease: lease,
      ),
      confirm: confirm,
    );
    _attempt = 0;
    await _follow();
  }

  Future<void> cancel({Future<bool> Function(String name)? confirm}) async {
    final operation = state.operationId;
    if (operation == null) return;
    await _write(
      (api, lease) => api.cancel(operation, lease),
      confirm: confirm,
      withoutControl: true,
    );
    _attempt = 0;
    await _follow();
  }

  /// Renews the operation's authority; `plan_changed` means a new preview
  /// is needed.
  Future<void> reauthorize({
    Future<bool> Function(String name)? confirm,
  }) async {
    final operation = state.operationId;
    if (operation == null) return;
    await _write(
      (api, lease) => api.reauthorize(operation, lease),
      confirm: confirm,
    );
  }

  /// Grants a folder (`read`, `write` or `deny`).
  Future<void> addGrant(String path, String access) async {
    final api = _api;
    final lease = _lease;
    if (api == null || lease == null) return;
    try {
      await api.addGrant(path, access, lease);
    } on PircException catch (error) {
      state = state.copyWith(
        error: error is ApiError ? error.code : error.message,
        errorId: shownRequestId(error),
      );
    }
  }

  Future<void> revokeGrant(String grantId) async {
    final api = _api;
    final lease = _lease;
    if (api == null || lease == null) return;
    try {
      await api.revokeGrant(grantId, lease);
    } on PircException catch (error) {
      state = state.copyWith(
        error: error is ApiError ? error.code : error.message,
        errorId: shownRequestId(error),
      );
    }
  }
}
