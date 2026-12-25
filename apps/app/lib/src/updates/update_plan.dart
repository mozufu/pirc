import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../diagnostics/shown_error.dart';
import '../format.dart';
import '../settings/management_access.dart';

/// The Gateway has an updater to coordinate updates (`updatePlan`).
final updatePlanFeatureProvider = Provider<bool>(
  (ref) =>
      ref.watch(
        connectionProvider.select(
          (s) => s.connection?.capabilities.features['updatePlan']?.usable,
        ),
      ) ??
      false,
);

/// How often a plan that is moving is read; tests shorten it.
final updatePlanPollProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 3),
);

const _moving = {
  'preparing',
  'consented',
  'waiting_idle',
  'draining',
  'backing_up',
  'swapping',
  'restarting',
  'migrating',
  'all_healthy',
  'committed',
  'resuming',
  'rolling_back',
};

/// The update plan (plans/updates.md step 6a): read on the `updates_changed`
/// hint, and every few seconds while a plan moves on its own. Null when the
/// Gateway has no updater.
final updatePlanProvider = FutureProvider<UpdatePlanStatus?>((ref) async {
  watchHint(ref, 'updates_changed');
  if (!ref.watch(updatePlanFeatureProvider)) return null;
  final api = requireApi(ref);
  final UpdatePlanStatus status;
  try {
    status = await UpdatePlanApi(api).read();
  } on ApiError catch (error) {
    if (error.status == 404) return null;
    rethrow;
  }
  if (status.draining || _moving.contains(status.active?.state)) {
    final timer = Timer(ref.read(updatePlanPollProvider), ref.invalidateSelf);
    ref.onDispose(timer.cancel);
  }
  return status;
});

/// The Gateway's drain fence is up: it starts no run until the update ends.
final updateDrainingProvider = Provider<bool>(
  (ref) => ref.watch(updatePlanProvider).value?.draining ?? false,
);

/// [UpdateApprovalState.error] when the Gateway's request names another
/// digest than the plan the sheet showed.
const planChangedError = 'plan_changed';

/// [UpdateApprovalState.error] when a sent approval or consent request has an
/// unknown outcome; the sheet only checks the plan again.
const updateOutcomeUnknownError = 'outcome_unknown';

enum ApprovalPhase {
  none,
  requesting,
  waiting,
  consenting,
  consented,
  denied,
  expired,
  failed,
}

/// What the owner chose on the update sheet.
@immutable
class UpdateConsentChoice {
  const UpdateConsentChoice({
    required this.choice,
    required this.overrun,
    this.deadline,
  });

  final UpdateChoice choice;
  final UpdateOverrun overrun;
  final DateTime? deadline;
}

@immutable
class UpdateApprovalState {
  const UpdateApprovalState({
    this.phase = ApprovalPhase.none,
    this.planId,
    this.address,
    this.expiresAt,
    this.error,
    this.requestId,
  });

  final ApprovalPhase phase;

  /// The plan this approval is for.
  final String? planId;

  /// Where a browser approves the grant bound to the plan.
  final Uri? address;

  /// When the request expires, local time.
  final DateTime? expiresAt;
  final String? error;

  /// The ID of the request that failed, when it helps.
  final String? requestId;
}

final updateApprovalProvider =
    NotifierProvider<UpdateApproval, UpdateApprovalState>(UpdateApproval.new);

/// Approves one ready plan: opens the management request bound to its
/// digest (6b), shows where a browser approves it, claims the grant with
/// the digest, and spends it at once on the consent with the owner's
/// choice. The grant never leaves memory and is never used for anything
/// else.
class UpdateApproval extends Notifier<UpdateApprovalState> {
  String? _verifier;
  String? _requestId;
  UpdatePlanView? _plan;
  UpdateConsentChoice? _choice;
  Timer? _poll;
  bool _checking = false;
  bool _approving = false;

  @override
  UpdateApprovalState build() {
    ref.onDispose(() => _poll?.cancel());
    return const UpdateApprovalState();
  }

  DateTime _local(int at, int serverNow) =>
      ref.read(clockProvider)().add(Duration(milliseconds: at - serverNow));

  Future<void> approve(UpdatePlanView plan, UpdateConsentChoice choice) async {
    final samePlan = state.planId == plan.plan.id;
    final busy =
        samePlan &&
        (state.phase == ApprovalPhase.requesting ||
            state.phase == ApprovalPhase.waiting ||
            state.phase == ApprovalPhase.consenting);
    final unknown =
        samePlan &&
        state.phase == ApprovalPhase.failed &&
        state.error == updateOutcomeUnknownError;
    if (_approving || busy || unknown) return;
    final api = ref.read(apiProvider);
    final gateway = ref.read(connectionProvider).connection?.gateway;
    if (api == null || gateway == null) return;
    _approving = true;
    _poll?.cancel();
    final verifier = ManagementAccess.newVerifier();
    _plan = plan;
    _choice = choice;
    state = UpdateApprovalState(
      phase: ApprovalPhase.requesting,
      planId: plan.plan.id,
    );
    try {
      final created = await UpdatePlanApi(api).approval(
        planId: plan.plan.id,
        digest: plan.digest,
        challenge: ManagementAccess.challengeFor(verifier),
        replace: true,
      );
      if (!ref.mounted) return;
      if (created.binding?.digest != plan.digest) {
        // Never approve something other than the plan the owner reviewed.
        unawaited(
          ManagementApi(api).cancel(created.id).then((_) {}, onError: (_) {}),
        );
        state = UpdateApprovalState(
          phase: ApprovalPhase.failed,
          planId: plan.plan.id,
          error: planChangedError,
        );
        return;
      }
      _verifier = verifier;
      _requestId = created.id;
      state = UpdateApprovalState(
        phase: ApprovalPhase.waiting,
        planId: plan.plan.id,
        address: gateway.resolve(created.verificationPath ?? '/'),
        expiresAt: _local(created.expiresAt, created.serverNow),
      );
      _poll = Timer.periodic(ref.read(accessPollIntervalProvider), (_) {
        unawaited(_check());
      });
    } on PircException catch (error) {
      if (ref.mounted) _fail(error);
    } finally {
      _approving = false;
    }
  }

  void _fail(PircException error) {
    _poll?.cancel();
    _verifier = null;
    if (ref.read(connectionProvider.notifier).report(error)) {
      state = const UpdateApprovalState();
      return;
    }
    state = UpdateApprovalState(
      phase: ApprovalPhase.failed,
      planId: state.planId,
      error: error is TransportException
          ? updateOutcomeUnknownError
          : error.message,
      requestId: shownRequestId(error),
    );
  }

  Future<void> _check() async {
    final api = ref.read(apiProvider);
    final id = _requestId;
    final verifier = _verifier;
    final plan = _plan;
    final choice = _choice;
    if (_checking ||
        api == null ||
        id == null ||
        verifier == null ||
        plan == null ||
        choice == null) {
      return;
    }
    _checking = true;
    try {
      final current = await ManagementApi(api).view(id);
      if (!ref.mounted) return;
      switch (current.status) {
        case 'approved':
          _poll?.cancel();
          _verifier = null;
          state = UpdateApprovalState(
            phase: ApprovalPhase.consenting,
            planId: plan.plan.id,
          );
          final grant = await ManagementApi(
            api,
          ).claim(id, verifier, digest: plan.digest);
          if (!ref.mounted) return;
          await UpdatePlanApi(api).consent(
            planId: plan.plan.id,
            digest: plan.digest,
            grant: grant.token,
            choice: choice.choice,
            deadline: choice.choice == UpdateChoice.whenIdle
                ? choice.deadline
                : null,
            overrun: choice.overrun,
          );
          if (!ref.mounted) return;
          state = UpdateApprovalState(
            phase: ApprovalPhase.consented,
            planId: plan.plan.id,
          );
          ref.invalidate(updatePlanProvider);
        case 'denied':
          _end(ApprovalPhase.denied);
        case 'expired' || 'revoked' || 'claimed' || 'used':
          _end(ApprovalPhase.expired);
      }
    } on ApiError catch (error) {
      if (!ref.mounted) return;
      if (state.phase == ApprovalPhase.consenting) {
        _fail(error);
      } else if (error.status == 404) {
        _end(ApprovalPhase.expired);
      }
    } on PircException catch (error) {
      // A claim or consent that failed is not tried again: the grant may be
      // spent. While waiting, the next tick reads again.
      if (ref.mounted && state.phase == ApprovalPhase.consenting) {
        _fail(error);
      }
    } finally {
      _checking = false;
    }
  }

  void _end(ApprovalPhase phase) {
    _poll?.cancel();
    _verifier = null;
    state = UpdateApprovalState(phase: phase, planId: state.planId);
  }

  /// Stops waiting and cancels the request (the plan stays ready).
  Future<void> cancel() async {
    final api = ref.read(apiProvider);
    final id = _requestId;
    _end(ApprovalPhase.none);
    _requestId = null;
    if (api != null && id != null) {
      try {
        await ManagementApi(api).cancel(id);
      } on PircException {
        // It expires by itself.
      }
    }
  }

  /// Forgets a finished approval, so the sheet starts fresh.
  void reset() {
    _poll?.cancel();
    _verifier = null;
    _requestId = null;
    state = const UpdateApprovalState();
  }
}
