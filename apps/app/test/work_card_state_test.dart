import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/chat/work_card_state.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/work_fixtures.dart';

void main() {
  group('WorkRunFacts', () {
    test('reads only run facts and pending interactions', () {
      final facts = WorkRunFacts.fromSnapshot({
        'run': {
          'id': 'r1',
          'status': 'failed',
          'failureReason': '  The model stopped  ',
        },
        'interactions': [
          {'id': 'i1', 'status': 'answered'},
          {'id': 'i2'},
          {'id': 'i3', 'status': 'pending'},
        ],
        'history': [
          for (var i = 0; i < 10000; i++) {'role': 'assistant'},
        ],
      });
      expect(facts.runId, 'r1');
      expect(facts.status, 'failed');
      expect(facts.failureReason, 'The model stopped');
      expect(facts.hasPendingInteraction, isTrue);
      expect(facts.isTerminal, isTrue);
    });

    test('a snapshot without run facts is unknown, not a completion', () {
      final facts = WorkRunFacts.fromSnapshot({
        'session': {'id': 's1'},
        'interactions': [],
        'history': [],
      });
      expect(facts.hasRun, isFalse);
      expect(facts.runId, isNull);
      expect(facts.status, isNull);
      expect(facts.isTerminal, isFalse);
      expect(facts.failureReason, isNull);
    });

    test('only the gateway terminal run statuses are terminal', () {
      for (final status in [
        'succeeded',
        'failed',
        'cancelled',
        'interrupted',
      ]) {
        expect(
          WorkRunFacts.fromSnapshot({
            'run': {'status': status},
          }).isTerminal,
          isTrue,
          reason: status,
        );
      }
      for (final status in [
        'queued',
        'running',
        'waiting_input',
        'stopping',
        'future_state',
      ]) {
        expect(
          WorkRunFacts.fromSnapshot({
            'run': {'status': status},
          }).isTerminal,
          isFalse,
          reason: status,
        );
      }
    });
  });

  group('resolveWorkCardState', () {
    test('live open statuses come from the session list', () {
      expect(
        resolveWorkCardState(
          liveStatus: 'running',
          run: null,
          waitingForRun: false,
          loading: false,
        ).phase,
        WorkCardPhase.running,
      );
      expect(
        resolveWorkCardState(
          liveStatus: 'waiting_input',
          run: null,
          waitingForRun: false,
          loading: false,
        ).phase,
        WorkCardPhase.waiting,
      );
      expect(
        resolveWorkCardState(
          liveStatus: 'stopping',
          run: null,
          waitingForRun: false,
          loading: false,
        ).phase,
        WorkCardPhase.stopping,
      );
      expect(
        resolveWorkCardState(
          liveStatus: 'queued',
          run: null,
          waitingForRun: false,
          loading: false,
        ).phase,
        WorkCardPhase.queued,
      );
    });

    test('a succeeded run is a neutral completion, not proven success', () {
      final state = resolveWorkCardState(
        liveStatus: null,
        run: const WorkRunFacts(runId: 'r1', status: 'succeeded'),
        waitingForRun: false,
        loading: false,
      );
      expect(state.phase, WorkCardPhase.completed);
      expect(state.failureReason, isNull);
      expect(state.runId, 'r1');
      expect(state.resultDetails, isNull);
      final result = resolveWorkCardResult(state);
      expect(result.kind, WorkResultKind.neutral);
      expect(result.isConfirmedSuccess, isFalse);
      expect(result.hasBreakdown, isFalse);
      final display = resolveWorkCardDisplay(
        state,
        lookupAppLocalizations(const Locale('en')),
      );
      expect(display.resultStatus, ResultStatus.partial);
      expect(display.statusLabel, 'Run finished');
      expect(display.detail, isNull);
    });

    test('unknown snapshot result fields are ignored and stay neutral', () {
      final facts = WorkRunFacts.fromSnapshot({
        'run': {
          'id': 'r1',
          'status': 'succeeded',
          // A future field is not part of the current protocol and must not
          // be guessed into a success check or fabricated counts.
          'result': {'success': true, 'passed': 32, 'failed': 0},
        },
      });
      expect(facts.resultDetails, isNull);
      final state = resolveWorkCardState(
        liveStatus: null,
        run: facts,
        waitingForRun: false,
        loading: false,
      );
      expect(state.phase, WorkCardPhase.completed);
      final display = resolveWorkCardDisplay(
        state,
        lookupAppLocalizations(const Locale('en')),
      );
      expect(display.resultStatus, ResultStatus.partial);
      expect(display.statusLabel, 'Run finished');
      expect(display.detail, isNull);
    });

    test(
      'explicit result details can render a confirmed success and counts',
      () {
        final state = resolveWorkCardState(
          liveStatus: null,
          run: const WorkRunFacts(
            runId: 'r1',
            status: 'succeeded',
            resultDetails: WorkResultDetails(
              provenSuccess: true,
              passed: 32,
              failed: 0,
            ),
          ),
          waitingForRun: false,
          loading: false,
        );
        expect(state.phase, WorkCardPhase.completed);
        final result = resolveWorkCardResult(state);
        expect(result.kind, WorkResultKind.confirmedSuccess);
        expect(result.isConfirmedSuccess, isTrue);
        expect(result.hasBreakdown, isTrue);
        final en = resolveWorkCardDisplay(
          state,
          lookupAppLocalizations(const Locale('en')),
        );
        expect(en.resultStatus, ResultStatus.completed);
        expect(en.statusLabel, 'Completed');
        expect(en.statusColor, 'text.success');
        expect(en.detail, '32 passed, 0 failed');
        final zh = resolveWorkCardDisplay(
          state,
          lookupAppLocalizations(const Locale('zh')),
        );
        expect(zh.resultStatus, ResultStatus.completed);
        expect(zh.statusLabel, '已完成');
        expect(zh.detail, '32 通過、0 失敗');
      },
    );

    test('explicit partial counts stay neutral and show the breakdown', () {
      final state = resolveWorkCardState(
        liveStatus: null,
        run: const WorkRunFacts(
          runId: 'r1',
          status: 'succeeded',
          resultDetails: WorkResultDetails(passed: 32, failed: 3, skipped: 1),
        ),
        waitingForRun: false,
        loading: false,
      );
      final result = resolveWorkCardResult(state);
      expect(result.kind, WorkResultKind.partial);
      expect(result.isConfirmedSuccess, isFalse);
      final en = resolveWorkCardDisplay(
        state,
        lookupAppLocalizations(const Locale('en')),
      );
      expect(en.resultStatus, ResultStatus.partial);
      expect(en.statusLabel, 'Run finished');
      expect(en.detail, '32 passed, 3 failed, 1 skipped');
      expect(en.detailTone, WorkCardDetailTone.primary);
      final zh = resolveWorkCardDisplay(
        state,
        lookupAppLocalizations(const Locale('zh')),
      );
      expect(zh.resultStatus, ResultStatus.partial);
      expect(zh.statusLabel, '執行結束');
      expect(zh.detail, '32 通過、3 失敗、1 略過');
    });

    test(
      'proof contradicted by failed counts never shows the success check',
      () {
        final state = resolveWorkCardState(
          liveStatus: null,
          run: const WorkRunFacts(
            runId: 'r1',
            status: 'succeeded',
            resultDetails: WorkResultDetails(
              provenSuccess: true,
              passed: 32,
              failed: 3,
            ),
          ),
          waitingForRun: false,
          loading: false,
        );
        final result = resolveWorkCardResult(state);
        expect(result.kind, WorkResultKind.partial);
        expect(result.isConfirmedSuccess, isFalse);
        final display = resolveWorkCardDisplay(
          state,
          lookupAppLocalizations(const Locale('en')),
        );
        expect(display.resultStatus, ResultStatus.partial);
        expect(display.statusLabel, 'Run finished');
        expect(display.detail, '32 passed, 3 failed');
      },
    );

    test('non-completed results ignore optional success details', () {
      final state = resolveWorkCardState(
        liveStatus: null,
        run: const WorkRunFacts(
          runId: 'r1',
          status: 'failed',
          failureReason: 'Exit code 1',
          resultDetails: WorkResultDetails(provenSuccess: true, passed: 32),
        ),
        waitingForRun: false,
        loading: false,
      );
      final result = resolveWorkCardResult(state);
      expect(result.kind, WorkResultKind.neutral);
      final display = resolveWorkCardDisplay(
        state,
        lookupAppLocalizations(const Locale('en')),
      );
      expect(display.resultStatus, ResultStatus.failed);
      expect(display.statusLabel, 'Run failed');
      expect(display.detail, 'Exit code 1');
      expect(display.detailTone, WorkCardDetailTone.danger);
    });

    test('a failed run carries the real reason only', () {
      final state = resolveWorkCardState(
        liveStatus: null,
        run: const WorkRunFacts(
          runId: 'r1',
          status: 'failed',
          failureReason: 'Exit code 1',
        ),
        waitingForRun: false,
        loading: false,
      );
      expect(state.phase, WorkCardPhase.failed);
      expect(state.failureReason, 'Exit code 1');

      final noReason = resolveWorkCardState(
        liveStatus: null,
        run: const WorkRunFacts(runId: 'r1', status: 'failed'),
        waitingForRun: false,
        loading: false,
      );
      expect(noReason.phase, WorkCardPhase.failed);
      expect(noReason.failureReason, isNull);
    });

    test('cancelled and interrupted are stopped, never success', () {
      for (final status in ['cancelled', 'interrupted']) {
        final state = resolveWorkCardState(
          liveStatus: null,
          run: WorkRunFacts(runId: 'r1', status: status),
          waitingForRun: false,
          loading: false,
        );
        expect(state.phase, WorkCardPhase.cancelled, reason: status);
        expect(state.runStatus, status);
      }
    });

    test('a pending interaction needs the user even during a run', () {
      final state = resolveWorkCardState(
        liveStatus: null,
        run: const WorkRunFacts(
          runId: 'r1',
          status: 'running',
          hasPendingInteraction: true,
        ),
        waitingForRun: false,
        loading: false,
      );
      expect(state.phase, WorkCardPhase.waiting);
    });

    test('missing run facts are loading only while a read is pending', () {
      expect(
        resolveWorkCardState(
          liveStatus: null,
          run: null,
          waitingForRun: true,
          loading: false,
        ).phase,
        WorkCardPhase.loading,
      );
      final unknown = resolveWorkCardState(
        liveStatus: null,
        run: null,
        waitingForRun: false,
        loading: false,
      );
      expect(unknown.phase, WorkCardPhase.unknown);
      expect(unknown.canQuery, isTrue);
    });

    test('an unknown run status is never guessed as done', () {
      final state = resolveWorkCardState(
        liveStatus: null,
        run: const WorkRunFacts(runId: 'r1', status: 'newer_state'),
        waitingForRun: false,
        loading: false,
      );
      expect(state.phase, WorkCardPhase.unknown);
      expect(state.canQuery, isTrue);
    });
  });

  group('P79 verification outcomes', () {
    WorkCardState completed(
      Map<String, Object?> verification, {
      bool supported = true,
      String status = 'succeeded',
      String? failureReason,
      String runId = 'r1',
    }) {
      final facts = WorkRunFacts.fromSnapshot({
        'run': {
          'id': runId,
          'status': status,
          'failureReason': ?failureReason,
          if (verification.isNotEmpty) 'verification': verification,
        },
        'interactions': <Object?>[],
      });
      return resolveWorkCardState(
        liveStatus: null,
        run: facts,
        waitingForRun: false,
        loading: false,
        runChecksSupported: supported,
      );
    }

    test('verified is the only green check and shows its real counts', () {
      final state = completed(verifiedRoundJson(passed: 32));
      expect(state.phase, WorkCardPhase.completed);
      expect(state.verification!.outcome, CheckOutcome.verified);
      expect(state.resultDetails!.passed, 32);
      expect(state.resultDetails!.failed, 0);
      expect(state.canCheckAgain, isFalse);
      final result = resolveWorkCardResult(state);
      expect(result.kind, WorkResultKind.confirmedSuccess);
      final en = resolveWorkCardDisplay(
        state,
        lookupAppLocalizations(const Locale('en')),
      );
      expect(en.resultStatus, ResultStatus.completed);
      expect(en.statusLabel, 'Checks passed');
      expect(en.statusColor, 'text.success');
      expect(en.detail, '32 passed, 0 failed');
      expect(en.roundIdentity, 'r1:round-1');
      final zh = resolveWorkCardDisplay(
        state,
        lookupAppLocalizations(const Locale('zh')),
      );
      expect(zh.resultStatus, ResultStatus.completed);
      expect(zh.statusLabel, '檢查通過');
      expect(zh.detail, '32 通過、0 失敗');
    });

    test('verified counts never invent skipped or failed numbers', () {
      final state = completed(
        verificationRoundJson(
          checks: [checkSpecJson(name: 'Lint', command: 'flutter analyze')],
          results: [
            checkResultJson(
              name: 'Lint',
              command: 'flutter analyze',
              runner: null,
            ),
          ],
        ),
      );
      final display = resolveWorkCardDisplay(
        state,
        lookupAppLocalizations(const Locale('en')),
      );
      expect(display.resultStatus, ResultStatus.completed);
      expect(display.detail, isNull);
    });

    test(
      'checksFailed is neutral, never a success check, and shows counts',
      () {
        final state = completed(
          verificationRoundJson(
            outcome: 'checksFailed',
            checks: [
              checkSpecJson(),
              checkSpecJson(name: 'Analyze', command: 'flutter analyze'),
            ],
            results: [
              checkResultJson(
                state: 'failed',
                exitCode: 1,
                counts: {'passed': 32, 'failed': 3, 'skipped': 0},
              ),
              checkResultJson(
                name: 'Analyze',
                command: 'flutter analyze',
                runner: null,
              ),
            ],
            counts: {'passed': 32, 'failed': 3, 'skipped': 0},
          ),
        );
        expect(state.canCheckAgain, isTrue);
        final result = resolveWorkCardResult(state);
        expect(result.kind, WorkResultKind.partial);
        expect(result.isConfirmedSuccess, isFalse);
        final en = resolveWorkCardDisplay(
          state,
          lookupAppLocalizations(const Locale('en')),
        );
        expect(en.resultStatus, ResultStatus.partial);
        expect(en.statusLabel, 'Checks failed');
        expect(en.statusColor, 'text.secondary');
        expect(en.detail, '32 passed, 3 failed');
        expect(en.detailTone, WorkCardDetailTone.primary);
        final zh = resolveWorkCardDisplay(
          state,
          lookupAppLocalizations(const Locale('zh')),
        );
        expect(zh.statusLabel, '檢查失敗');
        expect(zh.detail, '32 通過、3 失敗');
      },
    );

    test(
      'checksFailed without counts shows failing check names, no numbers',
      () {
        final state = completed(
          verificationRoundJson(
            outcome: 'checksFailed',
            checks: [
              checkSpecJson(),
              checkSpecJson(name: 'Analyze', command: 'flutter analyze'),
            ],
            results: [
              checkResultJson(state: 'failed', exitCode: 1, counts: null),
              checkResultJson(
                state: 'timedOut',
                name: 'Analyze',
                command: 'flutter analyze',
                exitCode: null,
                runner: null,
              ),
            ],
          ),
        );
        final display = resolveWorkCardDisplay(
          state,
          lookupAppLocalizations(const Locale('en')),
        );
        expect(display.resultStatus, ResultStatus.partial);
        expect(display.detail, 'Tests, Analyze');
        expect(display.detail, isNot(contains('passed')));
        expect(display.detail, isNot(contains('failed')));
      },
    );

    test(
      'checking runs the ring and keeps the round identity into verified',
      () {
        final checking = completed(
          verificationRoundJson(
            id: 'round-2',
            seq: 2,
            outcome: 'checking',
            checks: [checkSpecJson()],
          ),
        );
        final checkingDisplay = resolveWorkCardDisplay(
          checking,
          lookupAppLocalizations(const Locale('en')),
        );
        expect(checkingDisplay.resultStatus, ResultStatus.running);
        expect(checkingDisplay.statusLabel, 'Running checks');
        expect(checkingDisplay.roundIdentity, 'r1:round-2');
        expect(checking.canCheckAgain, isFalse);

        final verified = completed(verifiedRoundJson(id: 'round-2', seq: 2));
        final verifiedDisplay = resolveWorkCardDisplay(
          verified,
          lookupAppLocalizations(const Locale('en')),
        );
        expect(verifiedDisplay.roundIdentity, checkingDisplay.roundIdentity);

        final nextRound = completed(
          verificationRoundJson(
            id: 'round-3',
            seq: 3,
            outcome: 'checking',
            checks: [checkSpecJson()],
          ),
        );
        expect(
          resolveWorkCardDisplay(
            nextRound,
            lookupAppLocalizations(const Locale('en')),
          ).roundIdentity,
          isNot(verifiedDisplay.roundIdentity),
        );
        final nextRun = completed(
          verificationRoundJson(id: 'round-2', runId: 'r2', seq: 2),
          runId: 'r2',
        );
        expect(
          resolveWorkCardDisplay(
            nextRun,
            lookupAppLocalizations(const Locale('en')),
          ).roundIdentity,
          isNot(checkingDisplay.roundIdentity),
        );
        expect(
          workVerificationRoundKey(
            WorkRunFacts.fromSnapshot({
              'run': {
                'id': 'r1',
                'status': 'succeeded',
                'verification': verificationRoundJson(
                  id: '',
                  seq: 2,
                  outcome: 'checking',
                ),
              },
            }).verification,
          ),
          'r1:2',
        );
      },
    );

    test('unknown shows the static state; host_unsupported names the host', () {
      final host = completed(
        verificationRoundJson(
          id: '',
          outcome: 'unknown',
          reason: 'host_unsupported',
          checks: [],
          results: [],
        ),
      );
      final en = resolveWorkCardDisplay(
        host,
        lookupAppLocalizations(const Locale('en')),
      );
      expect(en.resultStatus, ResultStatus.unknown);
      expect(en.statusLabel, 'Checks unknown');
      expect(en.statusColor, 'text.muted');
      expect(en.detail, 'Checks unavailable on this host');
      expect(host.canCheckAgain, isTrue);
      final zh = resolveWorkCardDisplay(
        host,
        lookupAppLocalizations(const Locale('zh')),
      );
      expect(zh.statusLabel, '無法確認檢查結果');
      expect(zh.detail, '此主機無法執行檢查');

      final superseded = completed(
        verificationRoundJson(id: '', outcome: 'unknown', reason: 'superseded'),
      );
      expect(
        resolveWorkCardDisplay(
          superseded,
          lookupAppLocalizations(const Locale('en')),
        ).detail,
        'Stopped when a new run started',
      );
      expect(
        resolveWorkCardDisplay(
          completed(
            verificationRoundJson(
              id: '',
              outcome: 'unknown',
              reason: 'stopped',
            ),
          ),
          lookupAppLocalizations(const Locale('en')),
        ).detail,
        'Stopped with the session',
      );
    });

    test('unverified and an unsupported Gateway stay neutral', () {
      for (final state in [
        completed(const {}),
        completed(verifiedRoundJson(), supported: false),
      ]) {
        final result = resolveWorkCardResult(state);
        expect(result.kind, WorkResultKind.neutral);
        final display = resolveWorkCardDisplay(
          state,
          lookupAppLocalizations(const Locale('en')),
        );
        expect(display.resultStatus, ResultStatus.partial);
        expect(display.statusLabel, 'Run finished');
        expect(display.statusColor, 'text.secondary');
        expect(display.detail, isNull);
      }
    });

    test('only the matching run round is accepted', () {
      final mismatch = completed(verifiedRoundJson(runId: 'r-old'));
      expect(mismatch.verification!.outcome, CheckOutcome.unknown);
      expect(mismatch.resultDetails, isNull);
      final display = resolveWorkCardDisplay(
        mismatch,
        lookupAppLocalizations(const Locale('en')),
      );
      expect(display.resultStatus, ResultStatus.unknown);
      expect(display.statusLabel, 'Checks unknown');
      expect(display.detail, 'The check result could not be confirmed');
      expect(display.detail, isNot(contains('32')));
      expect(resolveWorkCardResult(mismatch).kind, WorkResultKind.neutral);

      final failedWithStale = completed(
        verifiedRoundJson(),
        status: 'failed',
        failureReason: 'Exit code 1',
      );
      expect(failedWithStale.verification, isNull);
      expect(failedWithStale.resultDetails, isNull);
      final failedDisplay = resolveWorkCardDisplay(
        failedWithStale,
        lookupAppLocalizations(const Locale('en')),
      );
      expect(failedDisplay.resultStatus, ResultStatus.failed);
      expect(failedDisplay.detail, 'Exit code 1');
    });

    test('a verified outcome without passed results is never a success', () {
      for (final round in [
        verificationRoundJson(outcome: 'verified'),
        verificationRoundJson(
          outcome: 'verified',
          checks: [checkSpecJson()],
          results: [checkResultJson(state: 'failed', exitCode: 1)],
        ),
        verificationRoundJson(
          outcome: 'verified',
          checks: [checkSpecJson()],
          results: [checkResultJson()],
          counts: {'passed': 32, 'failed': 3, 'skipped': 0},
        ),
      ]) {
        final state = completed(round);
        expect(state.verification!.outcome, CheckOutcome.unknown);
        final display = resolveWorkCardDisplay(
          state,
          lookupAppLocalizations(const Locale('en')),
        );
        expect(display.resultStatus, ResultStatus.unknown);
        expect(display.statusLabel, 'Checks unknown');
        expect(resolveWorkCardResult(state).isConfirmedSuccess, isFalse);
      }
    });
  });
}
