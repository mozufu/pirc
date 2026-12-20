import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/chat/work_card_state.dart';
import 'package:pirc_ui/pirc_ui.dart';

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
}
