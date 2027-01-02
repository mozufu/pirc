import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../../cache/snapshot_reads.dart';
import '../../composer/composer_drafts.dart';
import '../../composer/draft_storage.dart';
import '../../installed_program.dart';
import '../../preferences.dart';
import '../../updates/held_sends.dart';
import '../../updates/update_plan.dart';
import '../../connection/connection.dart';
import '../../connection/storage.dart';
import '../../diagnostics/shown_error.dart';
import '../not_sent.dart';
import '../refusal.dart';
import '../session_controller.dart';
import 'attachments.dart';
import 'model_sheet.dart';

export '../../preferences.dart' show SendWhen;

/// The Gateway refused a message while it drains for an update (`409
/// update_draining`, retryable).
const updateDrainingError = 'update_draining';

/// A command whose outcome is not known ("Not sure it arrived").
@immutable
class UncertainSend {
  const UncertainSend(
    this.commandId,
    this.text, {
    this.attachments = const [],
    this.notSent = false,
  });
  final String commandId;

  /// The exact submitted draft, including whitespace the trimmed outbound
  /// payload omits. Kept to identify this entry and restore it unchanged.
  final String text;

  /// The attachments sent with [text], kept to identify this pending entry.
  final List<PendingAttachment> attachments;

  /// A status check proved this command was rejected or not received while
  /// the draft was occupied, so it stays for manual restore or removal.
  final bool notSent;

  UncertainSend copyWith({bool? notSent}) => UncertainSend(
    commandId,
    text,
    attachments: attachments,
    notSent: notSent ?? this.notSent,
  );
}

@immutable
class ComposerState {
  const ComposerState({
    this.draft = '',
    this.attachments = const [],
    this.sending = false,
    this.preparing = false,
    this.stopRequested = false,
    this.uncertainSends = const [],
    this.checkingIds = const {},
    this.error,
    this.errorId,
    this.refused = false,
    this.upload,
    this.takingControl = false,
    this.holder,
  });

  final String draft;
  final List<PendingAttachment> attachments;
  final bool sending;

  /// A send is taking the lease or uploading, before the command leaves.
  final bool preparing;

  /// A stop was accepted or is in flight for the current run: keep waiting
  /// until the host confirms and do not send the stop again.
  final bool stopRequested;

  /// Commands whose outcome is not known, or proven not sent and retained for
  /// manual restore, oldest first. Each keeps its own receipt and actions
  /// while the composer accepts new input.
  final List<UncertainSend> uncertainSends;
  final Set<String> checkingIds;

  /// The oldest pending receipt, for single-entry callers.
  UncertainSend? get uncertain =>
      uncertainSends.isEmpty ? null : uncertainSends.first;

  bool get checking => checkingIds.isNotEmpty;
  bool get sendInFlight => sending || preparing;
  bool isChecking(String commandId) => checkingIds.contains(commandId);

  /// The last refusal, shown under the composer.
  final String? error;

  /// The ID of the request behind [error], when it helps.
  final String? errorId;

  /// A send has waited half a second for control.
  final bool takingControl;

  /// Who has control, where [error] is `no_control`.
  final String? holder;

  /// The file on its way to the Gateway, and how far it is.
  final ({String name, int percent})? upload;

  /// [error] is why the work refused a message (see `refusal.dart`).
  final bool refused;

  ComposerState copyWith({
    String? draft,
    List<PendingAttachment>? attachments,
    bool? sending,
    bool? preparing,
    bool? stopRequested,
    List<UncertainSend>? uncertainSends,
    Set<String>? checkingIds,
    String? error,
    String? errorId,
    bool? refused,
    ({String name, int percent})? upload,
    bool clearUpload = false,
    bool? takingControl,
    String? holder,
    bool clearError = false,
  }) => ComposerState(
    upload: clearUpload ? null : upload ?? this.upload,
    takingControl: takingControl ?? this.takingControl,
    holder: clearError ? null : holder ?? this.holder,
    draft: draft ?? this.draft,
    attachments: attachments ?? this.attachments,
    sending: sending ?? this.sending,
    preparing: preparing ?? this.preparing,
    stopRequested: stopRequested ?? this.stopRequested,
    uncertainSends: uncertainSends ?? this.uncertainSends,
    checkingIds: checkingIds ?? this.checkingIds,
    error: clearError ? null : error ?? this.error,
    refused: !clearError && (refused ?? (error == null ? this.refused : false)),
    // The ID goes with the words it came with.
    errorId: clearError
        ? null
        : error != null
        ? errorId
        : this.errorId,
  );
}

final composerProvider = NotifierProvider.autoDispose
    .family<ComposerController, ComposerState, String>(ComposerController.new);

/// Sends commands for one session through `CommandSender` with
/// `session.binding`. Drafts are kept per session in app storage and are
/// never sent automatically; an uncertain command is resolved only with
/// "Check status" and never sent again (N8).
class ComposerController extends Notifier<ComposerState> {
  ComposerController(this.sessionId);

  final String sessionId;
  CommandSender? _sender;

  /// A send is taking control or asking first; it has not started uploading.
  bool _preparing = false;

  Connection? _connection;
  ({Uri gateway, String? account})? _identity;
  ComposerState _view = const ComposerState();
  int _generation = 0;
  int _dispatchedSeq = 0;
  int? _dispatchedSend;

  /// The draft being sent, for as long as the field's text still starts with
  /// it: what follows was typed after.
  String? _sentDraft;
  bool _built = false;

  static const _uncertainExtra = 'uncertainSends';

  /// This composer in [heldSendsProvider].
  String get heldKey => 'work:$sessionId';

  /// The text and attachments of the held send.
  (String, Set<String>)? _held;

  String get _draftKey => '${PrefKeys.draftPrefix}$sessionId';

  ComposerDrafts get _drafts => ref.read(composerDraftsProvider);

  List<UncertainSend> _storedUncertain() {
    final stored = _drafts.extra(sessionId, _uncertainExtra);
    if (stored is! List) return const [];
    return [
      for (final item in stored)
        if (item is UncertainSend) item,
    ];
  }

  void _saveUncertain(List<UncertainSend> sends) {
    _drafts.setExtra(
      sessionId,
      _uncertainExtra,
      sends.isEmpty ? null : List<UncertainSend>.unmodifiable(sends),
    );
  }

  ComposerState _draftState() {
    final saved = ref.read(draftStorageProvider).read(_draftKey);
    final stored = _drafts.text(sessionId);
    return ComposerState(
      draft: stored?.text ?? saved ?? '',
      attachments: _drafts.attachments(sessionId) ?? const [],
      uncertainSends: _storedUncertain(),
      error: ref.read(notSentProvider)[sessionId]?.error,
      errorId: ref.read(notSentProvider)[sessionId]?.errorId,
      holder: ref.read(notSentProvider)[sessionId]?.holder,
      refused: ref.read(notSentProvider)[sessionId]?.refused ?? false,
    );
  }

  bool _isCurrent(int generation, Connection connection) =>
      ref.mounted &&
      generation == _generation &&
      identical(_connection, connection) &&
      identical(ref.read(connectionProvider).connection, connection);

  bool _isDispatched(int token, ({Uri gateway, String? account})? identity) =>
      ref.mounted && _dispatchedSend == token && _identity == identity;

  /// The session snapshot can say `stopping` after a reload or on another
  /// device, even when this controller never set [ComposerState.stopRequested].
  bool get _runStopping {
    final run = ref.read(sessionControllerProvider(sessionId)).state?.run;
    return run?.status == 'stopping';
  }

  /// The composer's visible stopping lock: either this controller requested
  /// a stop or the host still reports the run as stopping.
  bool get _stopping => state.stopRequested || _runStopping;

  void _resetTransport() {
    _connection = null;
    _sender = null;
    _generation++;
    _preparing = false;
  }

  ComposerState _preserve(ComposerState current) => current.copyWith(
    sending: _dispatchedSend != null,
    preparing: false,
    checkingIds: const <String>{},
    clearError: true,
  );

  void _settleSent(
    String submittedDraft,
    Set<String> submittedAttachmentIds, {
    UncertainSend? uncertain,
  }) {
    if (state.draft == submittedDraft) {
      setDraft('');
    } else if (_sentDraft == submittedDraft) {
      setDraft(state.draft.substring(submittedDraft.length));
    }
    _sentDraft = null;
    final remaining = [
      for (final attachment in state.attachments)
        if (!submittedAttachmentIds.contains(attachment.id)) attachment,
    ];
    _drafts.setAttachments(sessionId, remaining);
    final pending = state.uncertainSends;
    final uncertainSends =
        uncertain == null ||
            pending.any((send) => send.commandId == uncertain.commandId)
        ? pending
        : [...pending, uncertain];
    _saveUncertain(uncertainSends);
    state = state.copyWith(
      attachments: remaining,
      uncertainSends: uncertainSends,
    );
  }

  UncertainSend? _uncertainById(String commandId) {
    for (final send in state.uncertainSends) {
      if (send.commandId == commandId) return send;
    }
    return null;
  }

  void _removeUncertain(String commandId) {
    final pending = [
      for (final send in state.uncertainSends)
        if (send.commandId != commandId) send,
    ];
    final checking = {...state.checkingIds}..remove(commandId);
    _saveUncertain(pending);
    state = state.copyWith(uncertainSends: pending, checkingIds: checking);
  }

  @override
  ComposerState build() {
    listenSelf((_, next) {
      _view = next;
      final held = _held;
      if (held == null || _heldUnchanged(held)) return;
      _held = null;
      // Not while the composer is being built.
      scheduleMicrotask(() {
        if (ref.mounted) ref.read(heldSendsProvider.notifier).cancel(heldKey);
      });
    });
    ref.listen(
      sessionControllerProvider(
        sessionId,
      ).select((view) => (view.state?.run?.id, view.state?.run?.status)),
      (previous, next) {
        if (!state.stopRequested) return;
        final sameRun = previous?.$1 == next.$1;
        final stillOpen = const {
          'queued',
          'running',
          'waiting_input',
          'stopping',
        }.contains(next.$2);
        if (!sameRun || !stillOpen) {
          state = state.copyWith(stopRequested: false);
        }
      },
    );
    final status = ref.watch(connectionProvider);
    final connection = status.connection;
    var current = _built ? _view : _draftState();
    final wasBuilt = _built;
    _built = true;
    final fatal = switch (status.phase) {
      ConnectionPhase.unpaired ||
      ConnectionPhase.upgradeRequired ||
      ConnectionPhase.signedOut ||
      ConnectionPhase.tokenUnreadable => true,
      _ => false,
    };
    if (fatal) {
      _resetTransport();
      _dispatchedSend = null;
      _identity = null;
      return _draftState();
    }
    if (connection == null) {
      if (_connection != null || _sender != null) {
        _resetTransport();
        if (wasBuilt) current = _preserve(current);
      }
      if (_identity == null || !status.restoringSession) {
        _identity = null;
        _dispatchedSend = null;
        _preparing = false;
        return _draftState();
      }
      return current;
    }
    final identity = (gateway: connection.gateway, account: connection.account);
    if (_identity != null && _identity != identity) {
      _resetTransport();
      _dispatchedSend = null;
      _identity = identity;
      _connection = connection;
      _sender = CommandSender(connection.api);
      return _draftState();
    }
    if (!identical(_connection, connection) || _sender == null) {
      _connection = connection;
      _sender = CommandSender(connection.api);
      _generation++;
      _preparing = false;
      if (wasBuilt) current = _preserve(current);
    }
    _identity ??= identity;
    return current;
  }

  SessionController get _session =>
      ref.read(sessionControllerProvider(sessionId).notifier);

  /// Writes the draft to storage and keeps the account-scoped in-memory copy
  /// in step, preserving its selection and composition when the text is the
  /// same.
  void _writeDraft(String text, {bool typed = false}) {
    if (!ref.mounted) return;
    final storage = ref.read(draftStorageProvider);
    typed
        ? storage.writeTyped(_draftKey, text)
        : storage.write(_draftKey, text);
    final stored = _drafts.text(sessionId);
    if (text.isEmpty) {
      _drafts.setText(sessionId, TextEditingValue.empty);
    } else if (stored == null || stored.text != text) {
      _drafts.setText(
        sessionId,
        TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        ),
      );
    }
  }

  void setDraft(String text) {
    final sent = _sentDraft;
    if (sent != null && !text.startsWith(sent)) _sentDraft = null;
    state = state.copyWith(draft: text, clearError: true);
    _writeDraft(text, typed: true);
    // Nothing left to send.
    if (text.isEmpty && state.attachments.isEmpty) _notSent.clear(sessionId);
  }

  NotSentMessages get _notSent => ref.read(notSentProvider.notifier);

  bool _canRestoreDraft() =>
      state.draft.isEmpty && state.attachments.isEmpty && !state.sendInFlight;

  bool canRestoreNotSent(String commandId) {
    final send = _uncertainById(commandId);
    return send != null && send.notSent && _canRestoreDraft();
  }

  /// Manual restore for one proven-not-sent entry. Never sends and removes
  /// only that entry; the caller guards an occupied draft.
  bool restoreNotSent(String commandId) {
    final send = _uncertainById(commandId);
    if (send == null || !send.notSent || !canRestoreNotSent(commandId)) {
      return false;
    }
    final pending = [
      for (final item in state.uncertainSends)
        if (item.commandId != commandId) item,
    ];
    final checking = {...state.checkingIds}..remove(commandId);
    final restored = [...send.attachments];
    _writeDraft(send.text);
    _drafts.setAttachments(sessionId, restored);
    _saveUncertain(pending);
    state = state.copyWith(
      draft: send.text,
      attachments: restored,
      uncertainSends: pending,
      checkingIds: checking,
      clearError: true,
    );
    return true;
  }

  /// Remove one proven-not-sent entry without touching the current draft.
  bool removeNotSent(String commandId) {
    final send = _uncertainById(commandId);
    if (send == null || !send.notSent) return false;
    final pending = [
      for (final item in state.uncertainSends)
        if (item.commandId != commandId) item,
    ];
    final checking = {...state.checkingIds}..remove(commandId);
    _saveUncertain(pending);
    state = state.copyWith(
      uncertainSends: pending,
      checkingIds: checking,
      clearError: true,
    );
    return true;
  }

  void _returnUncertain(
    UncertainSend uncertain, {
    String? error,
    bool clearError = false,
  }) {
    final pending = [
      for (final send in state.uncertainSends)
        if (send.commandId != uncertain.commandId) send,
    ];
    final checking = {...state.checkingIds}..remove(uncertain.commandId);
    if (!_canRestoreDraft()) {
      // A changed or occupied draft stays intact. Retain the exact entry for
      // manual Restore or Remove instead of dropping, merging or overwriting.
      final retained = [
        for (final send in state.uncertainSends)
          if (send.commandId == uncertain.commandId)
            send.copyWith(notSent: true)
          else
            send,
      ];
      _saveUncertain(retained);
      state = state.copyWith(
        uncertainSends: retained,
        checkingIds: checking,
        error: error,
        refused: error != null,
        clearError: clearError,
      );
      return;
    }
    final restored = [...uncertain.attachments];
    _writeDraft(uncertain.text);
    _drafts.setAttachments(sessionId, restored);
    _saveUncertain(pending);
    state = state.copyWith(
      draft: uncertain.text,
      attachments: restored,
      uncertainSends: pending,
      checkingIds: checking,
      error: error,
      refused: error != null,
      clearError: clearError,
    );
  }

  /// Adds picked, pasted or dropped files to the next message.
  void addAttachments(AttachmentPick picked) {
    if (picked.files.isEmpty) return;
    final next = [...state.attachments, ...picked.files];
    _drafts.setAttachments(sessionId, next);
    state = state.copyWith(attachments: next);
  }

  void removeAttachment(String id) {
    final next = [
      for (final a in state.attachments)
        if (a.id != id) a,
    ];
    _drafts.setAttachments(sessionId, next);
    state = state.copyWith(attachments: next);
  }

  /// [id] was edited, or its original brought back.
  void replaceAttachment(String id, PendingAttachment edited) {
    final next = attachmentsWith(state.attachments, id, edited);
    _drafts.setAttachments(sessionId, next);
    state = state.copyWith(attachments: next);
  }

  /// Sends the draft: a `prompt` when idle, `steer` or `follow_up` while a
  /// run is active. Sending takes control; [confirmTakeover] asks first when
  /// another client acted in this session within the last 30 seconds.
  ///
  /// [when] is the per-send choice for an active run: it is captured before
  /// the first await (control lease and uploads), and a one-shot choice does
  /// not change the stored preference. Null keeps the stored preference.
  bool _heldUnchanged((String, Set<String>) held) =>
      _view.draft == held.$1 &&
      setEquals(held.$2, {for (final a in _view.attachments) a.id});

  /// Keeps the send the update refused, to make it once when the update is
  /// over: the same draft, under the same [commandId].
  void _holdForUpdate(String commandId, {SendWhen? when}) {
    if (!ref.read(updatePlanFeatureProvider)) return;
    final held = (
      state.draft,
      {for (final attachment in state.attachments) attachment.id},
    );
    final version = _drafts.textVersion(sessionId);
    final drafts = _drafts;
    final alive = ref.keepAlive();
    _held = held;
    ref
        .read(heldSendsProvider.notifier)
        .hold(
          heldKey,
          valid: () =>
              ref.mounted &&
              drafts.epoch == version.epoch &&
              drafts.textVersion(sessionId) == version &&
              _heldUnchanged(held),
          send: (_) async {
            _held = null;
            // The host may have restarted: its binding is read again.
            await _session.reload();
            if (!ref.mounted ||
                drafts.textVersion(sessionId) != version ||
                !_heldUnchanged(held)) {
              return;
            }
            final run = ref
                .read(sessionControllerProvider(sessionId))
                .state
                ?.run
                ?.status;
            await send(
              runActive: const {
                'queued',
                'running',
                'waiting_input',
              }.contains(run),
              when: when,
              commandId: commandId,
            );
          },
          release: alive.close,
        );
  }

  /// Takes the message out of [heldSendsProvider]; the draft stays.
  void cancelHeld() {
    _held = null;
    ref.read(heldSendsProvider.notifier).cancel(heldKey);
    if (state.error == updateDrainingError) {
      state = state.copyWith(clearError: true);
      _notSent.clear(sessionId);
    }
  }

  Future<void> send({
    required bool runActive,
    SendWhen? when,
    Future<bool> Function(String name)? confirmTakeover,
    String? commandId,
  }) async {
    if (_stopping) return;
    // Fixed now, so that a send held for an update keeps it.
    final choice = when ?? ref.read(sendWhileWorkingProvider);
    final submittedDraft = state.draft;
    // An installed program takes a message sent while it runs after its
    // answer.
    final effectiveWhen =
        installedProgramOf(
              ref.read(sessionControllerProvider(sessionId)).state,
            ) !=
            null
        ? SendWhen.followUp
        : choice;
    final text = submittedDraft.trim();
    if ((text.isEmpty && state.attachments.isEmpty) ||
        state.sending ||
        _preparing) {
      return;
    }
    // A send by hand takes the place of a held one.
    cancelHeld();
    final key = commandId ?? randomId();
    var posted = false;
    _sentDraft = submittedDraft;
    final generation = _generation;
    final connection = ref.read(connectionProvider).connection;
    final sender = _sender;
    final identity = _identity;
    if (connection == null ||
        sender == null ||
        identity == null ||
        !_isCurrent(generation, connection)) {
      return;
    }
    ref.read(draftStorageProvider).flush();
    _preparing = true;
    state = state.copyWith(clearError: true, preparing: true);
    final keepAlive = ref.keepAlive();
    _notSent.clear(sessionId);
    int? dispatched;
    var left = false;
    try {
      final control = await _leaseForSend(confirmTakeover);
      if (!_isCurrent(generation, connection) || _stopping) return;
      if (control is! LeaseGranted) {
        if (control is LeaseRefused) _refuseControl(control);
        return;
      }
      state = state.copyWith(sending: true);
      final uploads = <String>[];
      final submitted = [...state.attachments];
      final submittedIds = {for (final attachment in submitted) attachment.id};
      PendingAttachment? uploading;
      try {
        for (final attachment in submitted) {
          if (attachment.uploadId case final kept?) {
            uploads.add(kept);
            continue;
          }
          uploading = attachment;
          // Stored by an earlier attempt: not sent again.
          var id = _storedUploads()[attachment.id];
          if (id == null) {
            final cancel = _upload = TransferCancel();
            if (attachment.source != null) _showUpload(attachment.name, 0);
            id = await uploadAttachment(
              connection.api,
              sessionId,
              attachment,
              capabilities: ref.read(knownCapabilitiesProvider),
              cancel: cancel,
              onProgress: (sent, total) {
                if (_isCurrent(generation, connection)) {
                  _showUpload(attachment.name, uploadPercent(sent, total));
                } else {
                  cancel.cancel();
                }
              },
            );
            if (ref.mounted && _identity == identity) {
              _drafts.setExtra(sessionId, _uploadsExtra, {
                ..._storedUploads(),
                attachment.id: id,
              });
            }
          }
          if (!_isCurrent(generation, connection) || _stopping) return;
          uploads.add(id);
        }
        if (state.upload != null) state = state.copyWith(clearUpload: true);
      } on TransferCancelled {
        // Nothing was sent: the draft and the attachments stay.
        return;
      } on PircException catch (error) {
        if (!_isCurrent(generation, connection)) return;
        // Nothing was sent: the draft and the attachments stay.
        if (error is ApiError && error.code == updateDrainingError) {
          state = state.copyWith(error: updateDrainingError);
        } else if (!ref.read(connectionProvider.notifier).report(error)) {
          final name = uploading?.name;
          state = state.copyWith(
            error: name == null || name.isEmpty
                ? error.message
                : '$name: ${error.message}',
            errorId: shownRequestId(error),
          );
        }
        return;
      }
      if (!_isCurrent(generation, connection) || _stopping) return;
      final ids = uploads.isEmpty ? null : uploads;
      final payload = !runActive
          ? CommandPayload.prompt(text, uploadIds: ids)
          : effectiveWhen == SendWhen.steer
          ? CommandPayload.steer(text, uploadIds: ids)
          : CommandPayload.followUp(text, uploadIds: ids);
      final token = ++_dispatchedSeq;
      _dispatchedSend = token;
      dispatched = token;
      var lost = false;
      Future<CommandOutcome?> post(
        ControlLease lease,
        void Function() onLost,
      ) => _send(
        payload,
        lease: lease,
        sender: sender,
        generation: generation,
        connection: connection,
        commandId: () {
          if (posted) return randomId();
          posted = true;
          return key;
        }(),
        stillCurrent: () => _isDispatched(token, identity),
        onLostControl: onLost,
      );
      var outcome = await post(control.lease, () => lost = true);
      if (!_isDispatched(token, identity)) return;
      if (lost) {
        // The lease was gone and the command did not run: take control and
        // send it once more, as a command of its own.
        _session.dropControl();
        final again = await _leaseForSend(confirmTakeover);
        if (!_isDispatched(token, identity) || _stopping) return;
        if (again is LeaseGranted) {
          outcome = await post(again.lease, () {
            _session.lostControl();
            _refuseControl(const LeaseRefused());
          });
          if (!_isDispatched(token, identity)) return;
        } else if (again is LeaseRefused) {
          _refuseControl(again);
        }
      }
      // Settled or refused: a later send uploads anew, so that an upload the
      // host no longer has cannot block the draft.
      if (outcome != null) _drafts.setExtra(sessionId, _uploadsExtra, null);
      switch (outcome) {
        case CommandAccepted() || CommandDuplicate():
          left = true;
          _settleSent(submittedDraft, submittedIds);
        case CommandUncertain(:final commandId):
          left = true;
          _settleSent(
            submittedDraft,
            submittedIds,
            uncertain: UncertainSend(
              commandId,
              submittedDraft,
              attachments: submitted,
            ),
          );
        case CommandRejected() || CommandNotReceived() || null:
          break;
      }
    } finally {
      if (ref.mounted) {
        final owns = dispatched != null && _dispatchedSend == dispatched;
        if (owns) _dispatchedSend = null;
        // A send cut short by a Stop or another account is not a failure.
        // Nor is one the page has moved on from without a word.
        if (!left &&
            _identity == identity &&
            !_stopping &&
            (state.error != null || state.draft == submittedDraft)) {
          _notSent.mark(
            sessionId,
            NotSentReason(
              error: state.error ?? NotSentReason.notSent,
              errorId: state.errorId,
              refused: state.refused,
              holder: state.holder,
            ),
          );
          if (state.error == null) {
            state = state.copyWith(error: NotSentReason.notSent);
          }
        }
        if (!left &&
            _identity == identity &&
            state.error == updateDrainingError &&
            state.draft == submittedDraft) {
          _holdForUpdate(key, when: choice);
        }
        if (owns || _isCurrent(generation, connection)) {
          _preparing = false;
          if (state.sending || state.preparing || state.upload != null) {
            state = state.copyWith(
              sending: false,
              preparing: false,
              clearUpload: true,
            );
          }
        }
      }
      keepAlive.close();
    }
  }

  /// Sends [text] as a message of its own to ask for a cut-off reply again,
  /// and leaves the draft as it is.
  Future<void> tryAgain(
    String text, {
    Future<bool> Function(String name)? confirmTakeover,
  }) async {
    if (_stopping || _preparing || state.sending) return;
    final generation = _generation;
    final connection = ref.read(connectionProvider).connection;
    if (connection == null || !_isCurrent(generation, connection)) return;
    _preparing = true;
    state = state.copyWith(clearError: true, preparing: true);
    final keepAlive = ref.keepAlive();
    try {
      final control = await _leaseForSend(confirmTakeover);
      if (!_isCurrent(generation, connection) || _stopping) return;
      if (control is! LeaseGranted) {
        if (control is LeaseRefused) _refuseControl(control);
        return;
      }
      await _send(CommandPayload.prompt(text), lease: control.lease);
    } finally {
      if (_isCurrent(generation, connection)) {
        _preparing = false;
        state = state.copyWith(preparing: false);
      }
      keepAlive.close();
    }
  }

  /// [SessionController.leaseForSend], saying so when it takes a while.
  Future<SendLease> _leaseForSend(
    Future<bool> Function(String name)? confirm,
  ) async {
    final slow = Timer(const Duration(milliseconds: 500), () {
      if (ref.mounted) state = state.copyWith(takingControl: true);
    });
    try {
      return await _session.leaseForSend(confirm: confirm);
    } finally {
      slow.cancel();
      if (ref.mounted && state.takingControl) {
        state = state.copyWith(takingControl: false);
      }
    }
  }

  void _refuseControl(LeaseRefused refusal) {
    final error = refusal.error;
    if (error is ApiError && error.code == updateDrainingError) {
      // Taking control is a write too.
      state = state.copyWith(error: updateDrainingError);
      return;
    }
    state = state.copyWith(
      error: 'no_control',
      holder: refusal.holder,
      errorId: error == null ? null : shownRequestId(error),
    );
    if (error != null) ref.read(connectionProvider.notifier).report(error);
  }

  static const _uploadsExtra = 'uploads';

  /// Upload IDs of this draft's attachments the Gateway already stored.
  Map<String, String> _storedUploads() {
    final stored = _drafts.extra(sessionId, _uploadsExtra);
    return stored is Map<String, String> ? stored : const {};
  }

  /// The file on its way to the host.
  TransferCancel? _upload;

  /// "Cancel" beside the progress of a file: the message stays a draft.
  void cancelUpload() => _upload?.cancel();

  void _showUpload(String name, int percent) {
    if (state.upload?.name == name && state.upload?.percent == percent) return;
    state = state.copyWith(upload: (name: name, percent: percent));
  }

  /// "Stop this work". What the stop cleared from the queue returns to the
  /// draft.
  Future<void> stop() async {
    if (_stopping) return;
    cancelUpload();
    final generation = _generation;
    final connection = _connection;
    final sender = _sender;
    if (connection == null ||
        sender == null ||
        !_isCurrent(generation, connection)) {
      return;
    }
    // Only an open run is waited for: stopping the checks of an ended one
    // changes nothing about the run.
    final status = ref
        .read(sessionControllerProvider(sessionId))
        .state
        ?.run
        ?.status;
    if (const {'queued', 'running', 'waiting_input'}.contains(status)) {
      state = state.copyWith(stopRequested: true);
    }
    final outcome = await _send(
      CommandPayload.stop(),
      sender: sender,
      generation: generation,
      connection: connection,
    );
    if (!_isCurrent(generation, connection)) return;
    if (outcome is CommandAccepted || outcome is CommandDuplicate) {
      if (outcome case CommandAccepted(:final command)) {
        _returnToDraft(_clearedTexts(command.result));
      }
      return;
    }
    if (outcome is CommandUncertain) return;
    // Refused, never received or invalid: let the owner ask again.
    if (ref.mounted && state.stopRequested) {
      state = state.copyWith(stopRequested: false);
    }
  }

  /// The texts a stop or "Clear queue" took out of the queue, from the
  /// command's result.
  static List<String> _clearedTexts(Object? result) {
    Object? read(Object? value, String key) => value is Map ? value[key] : null;
    final data = read(result, 'data');
    final cleared = read(data, 'cleared') ?? data;
    return [
      for (final queue in const ['steering', 'followUp'])
        if (read(cleared, queue) case final List<Object?> texts)
          ...texts.whereType<String>(),
    ];
  }

  void _returnToDraft(List<String> texts) {
    if (texts.isEmpty) return;
    final draft = state.draft.trim();
    setDraft([if (draft.isNotEmpty) draft, ...texts].join('\n\n'));
  }

  /// A queue action of the dock, under this device's control of the session.
  /// Whether the node took it.
  Future<CommandAccepted?> _queueAction(
    CommandPayload payload,
    Future<bool> Function(String holder) confirmTakeover,
  ) async {
    final generation = _generation;
    final connection = _connection;
    if (connection == null || !_isCurrent(generation, connection)) return null;
    state = state.copyWith(clearError: true);
    CommandOutcome? outcome;
    // Like a message: when the lease was gone the action did not happen, so
    // control is taken and it is sent once more.
    for (final again in const [false, true]) {
      final control = await _leaseForSend(confirmTakeover);
      if (!_isCurrent(generation, connection)) return null;
      if (control is! LeaseGranted) {
        if (control is LeaseRefused) _refuseControl(control);
        return null;
      }
      var lost = false;
      outcome = await _send(
        payload,
        lease: control.lease,
        onLostControl: () => lost = true,
      );
      if (!_isCurrent(generation, connection)) return null;
      if (!lost) break;
      if (again) {
        _session.lostControl();
        _refuseControl(const LeaseRefused());
      } else {
        _session.dropControl();
      }
    }
    return outcome is CommandAccepted ? outcome : null;
  }

  static String _queueName(QueueItem item) =>
      item.kind == 'steer' ? 'steering' : 'followUp';

  Future<void> sendNow(
    QueueItem item,
    Future<bool> Function(String holder) confirmTakeover,
  ) => _queueAction(
    CommandPayload.sendNow(_queueName(item), item.index, item.content),
    confirmTakeover,
  );

  /// Takes a waiting message back into the draft.
  Future<void> removeQueued(
    QueueItem item,
    Future<bool> Function(String holder) confirmTakeover,
  ) async {
    final done = await _queueAction(
      CommandPayload.removeQueued(_queueName(item), item.index, item.content),
      confirmTakeover,
    );
    if (done != null) _returnToDraft([item.content]);
  }

  /// Takes every waiting message back into the draft.
  Future<void> clearQueue(
    Future<bool> Function(String holder) confirmTakeover,
  ) async {
    final done = await _queueAction(
      CommandPayload.clearQueue(),
      confirmTakeover,
    );
    if (done != null) _returnToDraft(_clearedTexts(done.command.result));
  }

  /// Takes a message that was not sent off its list and, with [putBack],
  /// into the draft with its attachments.
  Future<void> takeNotSent(
    NotSentMessage entry,
    Future<bool> Function(String holder) confirmTakeover, {
    required bool putBack,
  }) async {
    final done = await _queueAction(
      CommandPayload.removeQueued('notSent', entry.index, entry.message),
      confirmTakeover,
    );
    if (done == null || !putBack) return;
    if (entry.attachments.isNotEmpty) {
      final attachments = [
        ...state.attachments,
        for (final file in entry.attachments)
          PendingAttachment(
            id: randomId(),
            name: file.name,
            mimeType: file.mimeType,
            bytes: Uint8List(0),
            uploadId: file.uploadId,
          ),
      ];
      _drafts.setAttachments(sessionId, attachments);
      state = state.copyWith(attachments: attachments);
    }
    _returnToDraft([entry.message]);
  }

  Future<CommandOutcome?> setModel(ModelInfo model) =>
      _setting(CommandPayload.setModel(model.provider, model.id));

  /// A setting has no event of its own: an accepted one is read back, so the
  /// composer shows what the next run uses.
  Future<CommandOutcome?> _setting(CommandPayload payload) async {
    final outcome = await _send(payload);
    if (ref.mounted && _accepted(outcome)) {
      await ref.read(sessionControllerProvider(sessionId).notifier).reload();
    }
    return outcome;
  }

  static bool _accepted(CommandOutcome? outcome) =>
      outcome is CommandAccepted || outcome is CommandDuplicate;

  /// Sets [model] and, when its levels no longer accept the chosen thinking
  /// level, the nearest lower one the model accepts (the pot forms' rule).
  Future<void> changeModel(ModelInfo model) async {
    final before = ref
        .read(sessionControllerProvider(sessionId))
        .state
        ?.thinkingLevel;
    final next = before == null
        ? null
        : fitThinkingToLevels(before, model.thinkingLevels);
    final generation = _generation;
    final connection = _connection;
    if (connection == null || !_isCurrent(generation, connection)) return;
    final outcome = await setModel(model);
    if (!_accepted(outcome) || !_isCurrent(generation, connection)) return;
    if (next != null && next != before) await setThinking(next);
  }

  Future<CommandOutcome?> setThinking(String level) =>
      _setting(CommandPayload.setThinking(level));

  Future<CommandOutcome?> setApprovalMode(String mode) =>
      _send(CommandPayload.setApprovalMode(mode));

  /// "Check status" of one genuinely uncertain command; never sends it again.
  Future<void> checkStatus(String commandId) async {
    final uncertain = _uncertainById(commandId);
    final sender = _sender;
    final connection = _connection;
    if (uncertain == null ||
        uncertain.notSent ||
        sender == null ||
        connection == null ||
        state.checkingIds.contains(commandId)) {
      return;
    }
    final generation = _generation;
    if (!_isCurrent(generation, connection)) return;
    state = state.copyWith(checkingIds: {...state.checkingIds, commandId});
    final keepAlive = ref.keepAlive();
    try {
      final outcome = await sender.resolve(sessionId, commandId);
      if (!_isCurrent(generation, connection)) return;
      if (_uncertainById(commandId) == null) return;
      switch (outcome) {
        case CommandAccepted() || CommandDuplicate():
          _removeUncertain(commandId);
        case CommandRejected():
          _returnUncertain(uncertain, error: refusalReason(outcome.command));
        case CommandNotReceived():
          // It never arrived, so it did not run: the text is the user's again
          // when the draft is empty; otherwise it stays for manual restore.
          _returnUncertain(uncertain, clearError: true);
        case CommandUncertain():
          break;
      }
    } on PircException catch (error) {
      if (!_isCurrent(generation, connection)) return;
      state = state.copyWith(
        error: error.message,
        errorId: shownRequestId(error),
      );
    } finally {
      if (_isCurrent(generation, connection) &&
          state.checkingIds.contains(commandId)) {
        final checking = {...state.checkingIds}..remove(commandId);
        state = state.copyWith(checkingIds: checking);
      }
      keepAlive.close();
    }
  }

  /// Sends [payload] under [lease]; a plain Stop needs no lease and goes
  /// with this device's client ID alone.
  Future<CommandOutcome?> _send(
    CommandPayload payload, {
    ControlLease? lease,
    CommandSender? sender,
    int? generation,
    Connection? connection,
    String? commandId,
    bool Function()? stillCurrent,
    void Function()? onLostControl,
  }) async {
    final guard = generation ?? _generation;
    final conn = connection ?? ref.read(connectionProvider).connection;
    final useSender = sender ?? _sender;
    final view = ref.read(sessionControllerProvider(sessionId));
    final control = lease ?? _session.heldLease;
    final stop = payload.type == 'stop';
    if (useSender == null ||
        conn == null ||
        !_isCurrent(guard, conn) ||
        (!stop && control == null) ||
        view.state == null) {
      return null;
    }
    final live = conn;
    bool transportCurrent() => _isCurrent(guard, live);
    bool current() => stillCurrent?.call() ?? transportCurrent();
    try {
      final outcome = await useSender.send(
        sessionId: sessionId,
        payload: payload,
        lease: control,
        clientId: ref.read(clientIdProvider),
        binding: view.state!.session.binding,
        commandId: commandId,
      );
      if (!current()) return null;
      if (outcome is CommandRejected) {
        if (!transportCurrent()) return null;
        state = state.copyWith(
          error: refusalReason(outcome.command),
          refused: true,
        );
      }
      return outcome;
    } on StaleEnvironment {
      if (!transportCurrent()) return null;
      // The draft stays; a new snapshot brings the current binding.
      unawaited(_session.reload());
      state = state.copyWith(error: 'stale_environment');
    } on LostControl {
      if (!transportCurrent()) return null;
      if (onLostControl != null) {
        onLostControl();
      } else {
        _session.lostControl();
      }
    } on PircException catch (error) {
      if (!transportCurrent()) return null;
      if (error is ApiError && error.code == updateDrainingError) {
        // The Gateway drains for an update: nothing was sent, the draft
        // stays, and the owner sends it again once the update is done.
        state = state.copyWith(error: updateDrainingError);
        return null;
      }
      if (!ref.read(connectionProvider.notifier).report(error)) {
        final code = error is ApiError ? error.code : null;
        final known = code != null && isKnownRefusal(code);
        state = state.copyWith(
          error: known ? code : error.message,
          errorId: shownRequestId(error),
          refused: known,
        );
      }
    } on ArgumentError {
      if (!transportCurrent()) return null;
      // No binding yet: load it again.
      unawaited(_session.reload());
    }
    return null;
  }
}
