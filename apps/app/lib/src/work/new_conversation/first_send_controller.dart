import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../../cache/snapshot_reads.dart';
import '../../composer/composer_drafts.dart';
import '../../composer/draft_storage.dart';
import '../../connection/connection.dart';
import '../../connection/data.dart';
import '../../connection/storage.dart';
import '../../diagnostics/shown_error.dart';
import '../client_names.dart';
import '../composer/attachments.dart';
import '../composer/composer_controller.dart' show updateDrainingError;
import '../not_sent.dart';
import '../session_controller.dart';

enum FirstSendPhase {
  idle,
  sending,

  /// "Not sure it arrived": only "Check status" (the receipt) resolves it.
  uncertain,

  /// The node refused the first message; "Send again" is a separate action.
  refused,

  /// It was never dispatched (a failure before the send). The same content is
  /// sent again under the same operation; changed content replaces it.
  notSent,

  /// Admitted: the conversation exists and opens.
  done,
}

@immutable
class FirstSendState {
  const FirstSendState({
    this.phase = FirstSendPhase.idle,
    this.operationId,
    this.sessionId,
    this.workspaceId,
    this.message = '',
    this.commandId,
    this.retryEligible = false,
    this.error,
    this.errorId,
    this.digest,
    this.acceptRequested = false,
    this.draftKept = false,
    this.held = false,
    this.upload,
  });

  final FirstSendPhase phase;
  final String? operationId;
  final String? sessionId;
  final String? workspaceId;
  final String message;

  /// The refused first message's command, for "Send again".
  final String? commandId;
  final bool retryEligible;
  final String? error;

  /// The ID of the request behind [error], when it helps.
  final String? errorId;

  /// Identifies the content sent under [operationId], which the Gateway binds
  /// to it for good.
  final String? digest;

  /// The Gateway may have accepted the message under [operationId].
  final bool acceptRequested;

  /// The draft was changed after this message and has not been sent: it stays
  /// when this conversation opens.
  final bool draftKept;

  /// The changed draft was not sent, because the earlier message could not be
  /// discarded.
  final bool held;

  /// The file on its way to the Gateway, and how far it is.
  final ({String name, int percent})? upload;

  Map<String, Object?> toJson() => {
    'operationId': operationId,
    'sessionId': sessionId,
    'workspaceId': workspaceId,
    'message': message,
    'digest': digest,
    'accepting': acceptRequested,
    'draftKept': draftKept,
  };
}

/// The phase a preparation is in, as the screen shows it.
FirstSendPhase phaseOf(Preparation preparation) => switch (preparation.state) {
  'admitted' => FirstSendPhase.done,
  'admission_failed' || 'stopped' => FirstSendPhase.refused,
  'outcome_unknown' || 'sending' || 'stopping' => FirstSendPhase.uncertain,
  _ => FirstSendPhase.notSent,
};

/// The `open` value of the Work tab that shows a new conversation draft.
const newConversationKey = 'new';

/// Where the new conversation draft's text is kept.
const newConversationDraftKey = '${PrefKeys.draftPrefix}$newConversationKey';

final firstSendProvider = NotifierProvider<FirstSendController, FirstSendState>(
  FirstSendController.new,
);

/// Creates a conversation with `FirstSendClient.send`. A journal in app
/// storage lets the app check an open operation after a restart.
class FirstSendController extends Notifier<FirstSendState> {
  /// Bumped when the account or Gateway changes, so an answer for the earlier
  /// identity cannot update this one.
  int _epoch = 0;

  /// The "Send again" that has no answer yet: pressed again, it is the same
  /// retry to the Gateway.
  ({String previousCommandId, String retryId})? _retry;

  DraftStorage get _storage => ref.read(draftStorageProvider);

  bool _isCurrent(int epoch) => ref.mounted && epoch == _epoch;

  /// Asks about an open operation by itself, less often each time.
  Timer? _poll;
  var _pollDelay = _firstPoll;
  static const _firstPoll = Duration(seconds: 2);
  static const _lastPoll = Duration(seconds: 30);

  @override
  FirstSendState build() {
    ref.onDispose(() => _poll?.cancel());
    ref.listen(snapshotIdentityProvider, (previous, next) {
      if (previous == next) return;
      // The first connection of a new start finds the journal already read.
      if (previous == null && state.phase != FirstSendPhase.idle) return;
      if (previous != null) _epoch++;
      _poll?.cancel();
      // The journal follows the sign-in: what this one left open comes back.
      state = next == null ? const FirstSendState() : _restored();
    });
    // The app may connect only after this is built: an open operation is
    // asked about then.
    ref.listen(apiProvider, (_, api) {
      if (api != null && state.phase == FirstSendPhase.uncertain) checkStatus();
    });
    return _restored();
  }

  FirstSendState _restored() {
    final raw = _storage.firstSendJournal;
    if (raw == null) return const FirstSendState();
    final json = jsonDecode(raw);
    if (json is! Map || json['operationId'] is! String) {
      return const FirstSendState();
    }
    // An operation was open when the app stopped: check it, never resend.
    scheduleMicrotask(checkStatus);
    return FirstSendState(
      phase: FirstSendPhase.uncertain,
      operationId: json['operationId'] as String,
      sessionId: json['sessionId'] as String?,
      workspaceId: json['workspaceId'] as String?,
      message: json['message'] as String? ?? '',
      digest: json['digest'] as String?,
      // A journal that does not say was written before it could.
      acceptRequested: json['accepting'] != false,
      draftKept: json['draftKept'] == true,
    );
  }

  void _pollLater() {
    _poll?.cancel();
    _poll = Timer(_pollDelay, () async {
      if (!ref.mounted || state.phase != FirstSendPhase.uncertain) return;
      final next = _pollDelay * 2;
      _pollDelay = next > _lastPoll ? _lastPoll : next;
      await checkStatus();
      if (ref.mounted && state.phase == FirstSendPhase.uncertain) _pollLater();
    });
  }

  FirstSendClient? get _client {
    final api = ref.read(apiProvider);
    return api == null ? null : FirstSendClient(api);
  }

  void _journal(FirstSendState next) {
    if (!ref.mounted) return;
    state = next;
    if (next.phase == FirstSendPhase.done) _clearDraft(next);
    _mark(next);
    if (next.phase != FirstSendPhase.uncertain) {
      _poll?.cancel();
      _pollDelay = _firstPoll;
    } else if (!(_poll?.isActive ?? false)) {
      _pollLater();
    }
    if (next.operationId == null ||
        next.phase == FirstSendPhase.done ||
        next.phase == FirstSendPhase.idle) {
      _storage.writeFirstSendJournal(null);
    } else {
      _storage.writeFirstSendJournal(jsonEncode(next.toJson()));
    }
  }

  /// The conversation's row in the list says when its first message did not
  /// go out.
  void _mark(FirstSendState next) {
    final sessionId = next.sessionId;
    if (sessionId == null) return;
    final rows = ref.read(notSentProvider.notifier);
    switch (next.phase) {
      case FirstSendPhase.notSent || FirstSendPhase.refused:
        rows.mark(sessionId, const NotSentReason());
      case FirstSendPhase.sending || FirstSendPhase.done:
        rows.clear(sessionId);
      default:
    }
  }

  /// The accepted message is no longer a draft, whatever page is open. A
  /// draft changed since that message stays.
  void _clearDraft(FirstSendState accepted) {
    if (accepted.draftKept) return;
    final drafts = ref.read(composerDraftsProvider);
    final draft =
        drafts.text(newConversationKey)?.text ??
        _storage.read(newConversationDraftKey) ??
        '';
    if (draft.isNotEmpty && draft.trim() != accepted.message) return;
    _storage.remove(newConversationDraftKey);
    drafts.remove(newConversationKey);
  }

  /// [preparation] as the state of the operation [earlier] describes.
  FirstSendState _from(
    Preparation preparation, {
    FirstSendState? earlier,
    bool draftKept = false,
  }) {
    final base = earlier ?? state;
    final admission = preparation.messageAdmission;
    // Its conversation was deleted: there is no operation left to resume.
    final cancelled = preparation.state == 'cancelled';
    return FirstSendState(
      phase: phaseOf(preparation),
      operationId: cancelled ? null : preparation.operationId,
      sessionId: cancelled ? null : preparation.sessionId ?? base.sessionId,
      workspaceId: preparation.workspaceId ?? base.workspaceId,
      message: base.message,
      commandId: admission?.commandId,
      retryEligible: admission?.retryEligible ?? false,
      digest: base.digest,
      acceptRequested: base.acceptRequested || preparation.accepted,
      draftKept: base.draftKept || draftKept,
    );
  }

  /// prepare → upload → accept → materialize → lease → dispatch.
  Future<void> send({
    required String workspaceId,
    required String message,
    ModelInfo? model,
    String? thinking,
    List<PendingAttachment> attachments = const [],
  }) async {
    final client = _client;
    if (!ref.mounted ||
        client == null ||
        state.phase == FirstSendPhase.sending) {
      return;
    }
    final epoch = _epoch;
    final before = state;
    final List<SubmissionAttachment> declared;
    if (attachments.every((a) => a.source == null)) {
      declared = [for (final a in attachments) a.declaration];
    } else {
      // Large files are read first. Sending from here on, so that nothing
      // else starts meanwhile.
      final cancel = _upload = TransferCancel();
      state = FirstSendState(
        phase: FirstSendPhase.sending,
        operationId: before.operationId,
        workspaceId: workspaceId,
        message: message,
        upload: (
          name: attachments.firstWhere((a) => a.source != null).name,
          percent: 0,
        ),
      );
      try {
        declared = [
          for (final a in attachments) await cancel.orCancelled(a.declare()),
        ];
      } on TransferCancelled {
        if (_isCurrent(epoch)) state = before;
        return;
      } on PircException catch (error) {
        if (_isCurrent(epoch)) {
          state = before;
          state = _copy(FirstSendPhase.notSent, error: _reason(error));
        }
        return;
      }
      if (!_isCurrent(epoch)) return;
    }
    final submission = Submission(
      workspaceId: workspaceId,
      message: message,
      modelProvider: model?.provider,
      modelId: model?.id,
      thinking: thinking,
      attachments: declared,
    );
    final digest = sha256
        .convert(utf8.encode(jsonEncode(submission.toJson())))
        .toString();
    // After "not sent" the same content goes out under the same operation:
    // the Gateway dispatches an operation at most once. Changed content needs
    // a new one, and only when the earlier one can no longer be sent.
    final earlier =
        before.phase == FirstSendPhase.notSent && before.operationId != null
        ? before
        : null;
    final again = earlier != null && earlier.digest == digest;
    if (earlier != null && !again) {
      // Sending from here on, so that nothing else starts meanwhile. The
      // journal keeps the earlier operation until it is gone.
      state = FirstSendState(
        phase: FirstSendPhase.sending,
        operationId: earlier.operationId,
        workspaceId: workspaceId,
        message: message,
      );
      final kept = await _discard(client, earlier, epoch);
      if (!_isCurrent(epoch)) return;
      if (kept != null) {
        _journal(kept);
        return;
      }
    }
    final operationId = again
        ? earlier.operationId!
        : FirstSendClient.newOperationId();
    _journal(
      FirstSendState(
        phase: FirstSendPhase.sending,
        operationId: operationId,
        workspaceId: workspaceId,
        message: message,
        digest: digest,
        acceptRequested: again && earlier.acceptRequested,
      ),
    );
    final cancel = _upload = TransferCancel();
    final capabilities = ref.read(knownCapabilitiesProvider);
    try {
      final outcome = await client.send(
        operationId: operationId,
        clientId: ref.read(clientIdProvider),
        clientName: ref.read(isWebProvider)
            ? ref.read(webClientNameProvider)
            : null,
        submission: submission,
        attachments: {for (final a in attachments) a.id: a.content},
        pieceBytes: capabilities != null && capabilities.takesLargeFiles
            ? capabilities.filePieceBytes
            : null,
        cancel: cancel,
        onProgress: (id, sent, total) {
          if (!_isCurrent(epoch)) return cancel.cancel();
          final name = attachments.firstWhere((a) => a.id == id).name;
          final upload = (name: name, percent: uploadPercent(sent, total));
          if (state.upload != upload) {
            state = _copy(state.phase, upload: upload);
          }
        },
        onSession: (sessionId) {
          if (!_isCurrent(epoch)) return;
          _journal(_copy(FirstSendPhase.sending, sessionId: sessionId));
        },
        onAccept: () {
          if (!_isCurrent(epoch)) return;
          _journal(
            FirstSendState(
              phase: FirstSendPhase.sending,
              operationId: operationId,
              workspaceId: workspaceId,
              message: message,
              digest: digest,
              acceptRequested: true,
            ),
          );
        },
      );
      if (!_isCurrent(epoch)) return;
      switch (outcome) {
        case FirstSendDispatched(:final preparation):
          _journal(_from(preparation));
        case FirstSendUncertain(:final sessionId):
          _journal(
            FirstSendState(
              phase: FirstSendPhase.uncertain,
              operationId: operationId,
              sessionId: sessionId,
              workspaceId: workspaceId,
              message: message,
              digest: digest,
              acceptRequested: true,
            ),
          );
      }
    } on TransferCancelled {
      // What arrived is kept for the same message sent again.
      if (_isCurrent(epoch)) _journal(_copy(FirstSendPhase.notSent));
    } on PircException catch (error) {
      if (!_isCurrent(epoch)) return;
      final fatal = ref.read(connectionProvider.notifier).report(error);
      if (!_isCurrent(epoch)) return;
      // The app deals with the sign-in; the page must not stay at "Sending".
      if (fatal) return _interrupted();
      // The conversation this operation made was deleted, so it can never be
      // sent: the message goes out as a new one.
      if (again && error is ApiError && error.code == 'submission_cancelled') {
        _journal(
          FirstSendState(
            phase: FirstSendPhase.notSent,
            workspaceId: workspaceId,
            message: message,
          ),
        );
        return send(
          workspaceId: workspaceId,
          message: message,
          model: model,
          thinking: thinking,
          attachments: attachments,
        );
      }
      _journal(
        FirstSendState(
          phase: FirstSendPhase.notSent,
          operationId: operationId,
          sessionId: state.sessionId,
          workspaceId: workspaceId,
          message: message,
          digest: digest,
          acceptRequested: state.acceptRequested,
          error: _reason(error),
          errorId: shownRequestId(error),
        ),
      );
    } on Object {
      if (_isCurrent(epoch)) _interrupted();
      rethrow;
    }
  }

  /// The files on their way to the Gateway.
  TransferCancel? _upload;

  /// "Cancel" beside their progress: the message stays a draft.
  void cancelUpload() => _upload?.cancel();

  /// A send that ended without an answer about the message.
  void _interrupted() => _journal(
    _copy(
      state.acceptRequested ? FirstSendPhase.uncertain : FirstSendPhase.notSent,
    ),
  );

  /// "Start another conversation" while nobody can say whether the message
  /// arrived. A conversation that exists keeps the message and offers it
  /// there, so it leaves this draft; otherwise the draft stays.
  void setAside() {
    if (state.phase != FirstSendPhase.uncertain) return;
    if (state.sessionId != null) _clearDraft(state);
    _journal(const FirstSendState());
  }

  /// Gives up [earlier], whose content the user has changed. Null when a new
  /// operation may start. Otherwise what to show instead: its message was or
  /// may have been sent, or it could not be discarded.
  Future<FirstSendState?> _discard(
    FirstSendClient client,
    FirstSendState earlier,
    int epoch,
  ) async {
    final operationId = earlier.operationId!;
    try {
      await client.cancel(operationId);
      return null;
    } on PircException catch (error) {
      if (!_isCurrent(epoch)) return null;
      if (ref.read(connectionProvider.notifier).report(error)) return earlier;
      if (!_isCurrent(epoch)) return null;
      if (error is ApiError && error.status == 404) return null;
      if (error is! ApiError || error.code != 'submission_accepted') {
        // Nothing sends a message that was never accepted, and the Gateway
        // drops its files after a few days.
        return earlier.acceptRequested ? _held(earlier, error) : null;
      }
    }
    try {
      final found = await client.receipt(operationId);
      if (!_isCurrent(epoch)) return null;
      if (found.state == 'cancelled') return null;
      final sessionId = found.sessionId;
      final neverDispatched =
          (found.state == 'accepted' || found.state == 'ready') &&
          found.messageAdmission == null;
      if (!neverDispatched || sessionId == null) {
        return _from(found, earlier: earlier, draftKept: true);
      }
      // Its conversation holds nothing but the message that was never sent.
      // Deleting it also bars a late dispatch of that message.
      await SessionsApi(client.api).delete(sessionId);
      return null;
    } on PircException catch (error) {
      if (!_isCurrent(epoch)) return null;
      if (ref.read(connectionProvider.notifier).report(error)) return earlier;
      if (!_isCurrent(epoch)) return null;
      return _held(earlier, error);
    }
  }

  FirstSendState _held(FirstSendState earlier, PircException error) =>
      FirstSendState(
        phase: FirstSendPhase.notSent,
        operationId: earlier.operationId,
        workspaceId: earlier.workspaceId,
        message: earlier.message,
        digest: earlier.digest,
        acceptRequested: true,
        error: _reason(error),
        errorId: shownRequestId(error),
        held: true,
      );

  /// The refusal to show: a drain for an update and the two switch refusals of
  /// an installed program by their code (the screen says them in the user's language),
  /// anything else as the Gateway said it.
  static String _reason(PircException error) {
    const byCode = {
      updateDrainingError,
      'claude_code_disabled',
      'claude_code_work_only',
      'antigravity_disabled',
      'antigravity_work_only',
    };
    return error is ApiError && byCode.contains(error.code)
        ? error.code
        : error.message;
  }

  /// Whether an answer about [operationId] still has something to say.
  bool _asked(String operationId) =>
      state.operationId == operationId && state.phase != FirstSendPhase.sending;

  /// "Check status": reads the admission receipt; never resends.
  Future<void> checkStatus() async {
    final client = _client;
    final operationId = state.operationId;
    if (client == null || operationId == null) return;
    final epoch = _epoch;
    try {
      final found = await client.receipt(operationId);
      if (!_isCurrent(epoch) || !_asked(operationId)) return;
      _journal(_from(found));
    } on ApiError catch (error) {
      if (!_isCurrent(epoch) || !_asked(operationId)) return;
      if (error.status == 404) {
        // The Gateway never prepared it: nothing was created or sent.
        _journal(
          FirstSendState(
            phase: FirstSendPhase.notSent,
            workspaceId: state.workspaceId,
            message: state.message,
          ),
        );
      } else {
        state = _copy(
          state.phase,
          error: error.message,
          errorId: shownRequestId(error),
        );
      }
    } on PircException catch (error) {
      if (!_isCurrent(epoch)) return;
      ref.read(connectionProvider.notifier).report(error);
    }
  }

  /// "Send again" after a refusal: a new retry of the refused command.
  Future<void> sendAgain() async {
    final client = _client;
    final operationId = state.operationId;
    final sessionId = state.sessionId;
    final commandId = state.commandId;
    if (client == null ||
        operationId == null ||
        sessionId == null ||
        commandId == null ||
        state.phase == FirstSendPhase.sending) {
      return;
    }
    final retry = _retry?.previousCommandId == commandId
        ? _retry!
        : _retry = (previousCommandId: commandId, retryId: randomId());
    final epoch = _epoch;
    state = _copy(FirstSendPhase.sending);
    try {
      final lease = await client.control.acquire(
        sessionId,
        clientId: ref.read(clientIdProvider),
        clientName: ref.read(isWebProvider)
            ? ref.read(webClientNameProvider)
            : null,
      );
      if (!_isCurrent(epoch)) return;
      final retried = await client.retry(
        operationId,
        retryId: retry.retryId,
        previousCommandId: commandId,
        lease: lease,
      );
      if (!_isCurrent(epoch)) return;
      _retry = null;
      _journal(_from(retried));
    } on TransportException {
      if (!_isCurrent(epoch)) return;
      _journal(_copy(FirstSendPhase.uncertain));
    } on PircException catch (error) {
      if (!_isCurrent(epoch)) return;
      // A refusal answers the retry; a server error may not have.
      if (error is ApiError && error.status < 500) _retry = null;
      if (ref.read(connectionProvider.notifier).report(error)) return;
      if (!_isCurrent(epoch)) return;
      state = _copy(
        FirstSendPhase.refused,
        error: _reason(error),
        errorId: shownRequestId(error),
      );
    }
  }

  FirstSendState _copy(
    FirstSendPhase phase, {
    String? sessionId,
    String? error,
    String? errorId,
    ({String name, int percent})? upload,
  }) => FirstSendState(
    upload: upload,
    phase: phase,
    operationId: state.operationId,
    sessionId: sessionId ?? state.sessionId,
    workspaceId: state.workspaceId,
    message: state.message,
    commandId: state.commandId,
    retryEligible: state.retryEligible,
    error: error,
    errorId: errorId,
    digest: state.digest,
    acceptRequested: state.acceptRequested,
    draftKept: state.draftKept,
  );

  /// Gives up a first message that was refused or stopped before the agent
  /// took it. Its conversation holds nothing else and is deleted; the screen
  /// keeps or clears the draft. False when the conversation could not be
  /// deleted, and the state says why.
  Future<bool> giveUp() async {
    final client = _client;
    final sessionId = state.sessionId;
    if (client == null || state.phase != FirstSendPhase.refused) return false;
    final epoch = _epoch;
    final refused = state;
    state = _copy(FirstSendPhase.sending);
    if (sessionId != null) {
      try {
        await SessionsApi(client.api).delete(sessionId);
      } on PircException catch (error) {
        if (!_isCurrent(epoch)) return false;
        ref.read(connectionProvider.notifier).report(error);
        if (!_isCurrent(epoch)) return false;
        if (error is! ApiError || error.status != 404) {
          state = FirstSendState(
            phase: refused.phase,
            operationId: refused.operationId,
            sessionId: refused.sessionId,
            workspaceId: refused.workspaceId,
            message: refused.message,
            commandId: refused.commandId,
            retryEligible: refused.retryEligible,
            error: error.message,
            errorId: shownRequestId(error),
            digest: refused.digest,
            acceptRequested: refused.acceptRequested,
          );
          return false;
        }
      }
      if (!_isCurrent(epoch)) return false;
      ref.read(notSentProvider.notifier).clear(sessionId);
      ref.invalidate(sessionsProvider);
    }
    _journal(const FirstSendState());
    return true;
  }

  /// Back to an empty draft once the conversation opened.
  void reset() => _journal(const FirstSendState());
}
