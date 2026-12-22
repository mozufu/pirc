import 'package:pirc_client/pirc_client.dart';

/// A cautious unknown round for a succeeded run whose verification cannot be
/// trusted for that run (for example a stale round from another run, or a
/// `verified` outcome without actual passed results). It never shows a pass.
CheckRound unknownCheckVerification(String runId) => CheckRound(
  id: '',
  runId: runId,
  seq: 0,
  outcome: CheckOutcome.unknown,
  reason: CheckReason.other,
);

/// A `verified` outcome is accepted only with at least one declared check and
/// one passed result (exit 0) per check, and no failed test counts.
bool hasVerifiedCheckProof(CheckRound round) {
  if (round.checks.isEmpty) return false;
  if (round.results.length != round.checks.length) return false;
  if (!round.results.every((result) => result.passed)) return false;
  final counts = round.counts;
  return counts == null || counts.failed == 0;
}

/// The authoritative check verification of a run from `run.verification`:
/// - null when the run did not succeed or has no verification (the ordinary
///   unverified state);
/// - [unknownCheckVerification] when the round names another run or a
///   `verified` outcome lacks whole passed proof for its declared checks;
/// - the original round only when it belongs to [runId] and its proof holds.
///
/// A round whose `runId` is empty or differs from [runId] is never shown as
/// that run's result, and a `verified` outcome without whole passed proof is
/// cautiously unknown rather than a success.
CheckRound? authoritativeCheckVerification({
  required String? runId,
  required String? runStatus,
  CheckRound? verification,
}) {
  if (runStatus != 'succeeded' || verification == null) return null;
  final matchesRun =
      runId != null && runId.isNotEmpty && verification.runId == runId;
  if (!matchesRun ||
      (verification.outcome == CheckOutcome.verified &&
          !hasVerifiedCheckProof(verification))) {
    return unknownCheckVerification(runId ?? '');
  }
  return verification;
}
