import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../../composer/composer_drafts.dart';
import '../../composer/draft_storage.dart';
import '../../claude_code.dart';
import '../../connection/connection.dart';
import '../../connection/storage.dart';
import '../../diagnostics/shown_error.dart';
import '../session_controller.dart';
import 'attachments.dart';
import 'model_sheet.dart';

/// The Gateway refused a message while it drains for an update (`409
/// update_draining`, retryable).
const updateDrainingError = 'update_draining';

/// Where a message goes while a run is active: `steer` (into the current
/// turn) or `follow_up` (after it).
enum SendWhen { steer, followUp }

/// A command whose outcome is not known ("Not sure it arrived").
@immutable
class UncertainSend {
  const UncertainSend(this.commandId, this.text);
  final String commandId;

  /// The text that may have been sent; it returns to the draft only when
  /// the Gateway says the command never arrived.
  final String text;
}

@immutable
class ComposerState {
  const ComposerState({
    this.draft = '',
    this.when = SendWhen.steer,
    this.attachments = const [],
    this.sending = false,
    this.stopRequested = false,
    this.uncertain,
    this.checking = false,
    this.error,
    this.errorId,
  });

  final String draft;
  final SendWhen when;
  final List<PendingAttachment> attachments;
  final bool sending;

  /// A stop was accepted or is in flight for the current run: keep waiting
  /// until the host confirms and do not send the stop again.
  final bool stopRequested;
  final UncertainSend? uncertain;
  final bool checking;

  /// The last refusal, shown under the composer.
  final String? error;

  /// The ID of the request behind [error], when it helps.
  final String? errorId;

  ComposerState copyWith({
    String? draft,
    SendWhen? when,
    List<PendingAttachment>? attachments,
    bool? sending,
    bool? stopRequested,
    UncertainSend? uncertain,
    bool clearUncertain = false,
    bool? checking,
    String? error,
    String? errorId,
    bool clearError = false,
  }) => ComposerState(
    draft: draft ?? this.draft,
    when: when ?? this.when,
    attachments: attachments ?? this.attachments,
    sending: sending ?? this.sending,
    stopRequested: stopRequested ?? this.stopRequested,
    uncertain: clearUncertain ? null : uncertain ?? this.uncertain,
    checking: checking ?? this.checking,
    error: clearError ? null : error ?? this.error,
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
  bool _built = false;

  String get _draftKey => '${PrefKeys.draftPrefix}$sessionId';

  ComposerDrafts get _drafts => ref.read(composerDraftsProvider);

  ComposerState _draftState() {
    final saved = ref.read(draftStorageProvider).read(_draftKey);
    final stored = _drafts.text(sessionId);
    final when = _drafts.extra(sessionId, 'when');
    return ComposerState(
      draft: stored?.text ?? saved ?? '',
      when: when is SendWhen ? when : SendWhen.steer,
      attachments: _drafts.attachments(sessionId) ?? const [],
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
    checking: false,
    clearError: true,
  );

  void _settleSent(
    String submittedDraft,
    Set<String> submittedAttachmentIds, {
    UncertainSend? uncertain,
  }) {
    if (state.draft == submittedDraft) setDraft('');
    final remaining = [
      for (final attachment in state.attachments)
        if (!submittedAttachmentIds.contains(attachment.id)) attachment,
    ];
    _drafts.setAttachments(sessionId, remaining);
    state = state.copyWith(attachments: remaining, uncertain: uncertain);
  }

  @override
  ComposerState build() {
    listenSelf((_, next) => _view = next);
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
  void _writeDraft(String text) {
    if (!ref.mounted) return;
    ref.read(draftStorageProvider).write(_draftKey, text);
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
    state = state.copyWith(draft: text, clearError: true);
    _writeDraft(text);
  }

  String _recoverDraft(String current, String returned) {
    if (returned.isEmpty) return current;
    if (current.isEmpty) return returned;
    if (current.trim() == returned.trim()) return current;
    return '$current\n\n$returned';
  }

  void _returnUncertain(
    UncertainSend uncertain, {
    String? error,
    bool clearError = false,
  }) {
    final next = _recoverDraft(state.draft, uncertain.text);
    _writeDraft(next);
    state = state.copyWith(
      draft: next,
      clearUncertain: true,
      error: error,
      clearError: clearError,
    );
  }

  void setWhen(SendWhen when) {
    state = state.copyWith(when: when);
    _drafts.setExtra(sessionId, 'when', when);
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

  /// Sends the draft: a `prompt` when idle, `steer` or `follow_up` while a
  /// run is active. Sending takes control; [confirmTakeover] asks first when
  /// another client acted in this session within the last 30 seconds.
  ///
  /// [when] is the per-send choice for an active run: it is captured before
  /// the first await (control lease and uploads), and a one-shot choice does
  /// not change the stored preference. Null keeps the stored preference.
  Future<void> send({
    required bool runActive,
    SendWhen? when,
    Future<bool> Function(String name)? confirmTakeover,
  }) async {
    if (_stopping) return;
    final submittedDraft = state.draft;
    // Claude Code takes a message sent while it runs after its answer.
    final effectiveWhen =
        isClaudeCodeSession(
          ref.read(sessionControllerProvider(sessionId)).state,
        )
        ? SendWhen.followUp
        : when ?? state.when;
    final text = submittedDraft.trim();
    if ((text.isEmpty && state.attachments.isEmpty) ||
        state.sending ||
        _preparing ||
        state.uncertain != null) {
      return;
    }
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
    _preparing = true;
    state = state.copyWith(clearError: true);
    int? dispatched;
    try {
      final lease = await _session.leaseForSend(confirm: confirmTakeover);
      if (lease == null || !_isCurrent(generation, connection) || _stopping) {
        return;
      }
      state = state.copyWith(sending: true);
      final uploads = <String>[];
      final submitted = [...state.attachments];
      final submittedIds = {for (final attachment in submitted) attachment.id};
      PendingAttachment? uploading;
      try {
        for (final attachment in submitted) {
          uploading = attachment;
          final id = await SessionsApi(connection.api).upload(
            sessionId,
            attachment.bytes,
            filename: attachment.name,
            contentType: attachment.mimeType,
          );
          if (!_isCurrent(generation, connection) || _stopping) return;
          uploads.add(id);
        }
      } on PircException catch (error) {
        if (!_isCurrent(generation, connection)) return;
        // Nothing was sent: the draft and the attachments stay.
        if (!ref.read(connectionProvider.notifier).report(error)) {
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
      final outcome = await _send(
        payload,
        lease: lease,
        sender: sender,
        generation: generation,
        connection: connection,
        commandId: randomId(),
        stillCurrent: () => _isDispatched(token, identity),
      );
      if (!_isDispatched(token, identity)) return;
      switch (outcome) {
        case CommandAccepted() || CommandDuplicate():
          _settleSent(submittedDraft, submittedIds);
        case CommandUncertain(:final commandId):
          _settleSent(
            submittedDraft,
            submittedIds,
            uncertain: UncertainSend(commandId, text),
          );
        case CommandRejected() || CommandNotReceived() || null:
          break;
      }
    } finally {
      if (ref.mounted) {
        final owns = dispatched != null && _dispatchedSend == dispatched;
        if (owns) _dispatchedSend = null;
        if (owns || _isCurrent(generation, connection)) {
          _preparing = false;
          if (state.sending) state = state.copyWith(sending: false);
        }
      }
    }
  }

  /// "Stop this work". The queue Pi clears returns to the draft.
  Future<void> stop() async {
    if (_stopping) return;
    final queued = [
      for (final item
          in ref.read(sessionControllerProvider(sessionId)).state?.queue ??
              const <QueueItem>[])
        item.content,
    ];
    final generation = _generation;
    final connection = _connection;
    final sender = _sender;
    if (connection == null ||
        sender == null ||
        !_isCurrent(generation, connection)) {
      return;
    }
    state = state.copyWith(stopRequested: true);
    final outcome = await _send(
      CommandPayload.stop(),
      sender: sender,
      generation: generation,
      connection: connection,
    );
    if (!_isCurrent(generation, connection)) return;
    if (outcome is CommandAccepted || outcome is CommandDuplicate) {
      if (outcome is CommandAccepted &&
          queued.isNotEmpty &&
          _isCurrent(generation, connection)) {
        final draft = state.draft.trim();
        setDraft([if (draft.isNotEmpty) draft, ...queued].join('\n\n'));
      }
      return;
    }
    if (outcome is CommandUncertain) return;
    // Refused, never received or invalid: let the owner ask again.
    if (ref.mounted && state.stopRequested) {
      state = state.copyWith(stopRequested: false);
    }
  }

  Future<CommandOutcome?> setModel(ModelInfo model) =>
      _send(CommandPayload.setModel(model.provider, model.id));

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
    await setModel(model);
    if (!_isCurrent(generation, connection)) return;
    if (next != null && next != before) await setThinking(next);
  }

  Future<CommandOutcome?> setThinking(String level) =>
      _send(CommandPayload.setThinking(level));

  Future<CommandOutcome?> setApprovalMode(String mode) =>
      _send(CommandPayload.setApprovalMode(mode));

  /// "Check status" of an uncertain command; never sends it again.
  Future<void> checkStatus() async {
    final uncertain = state.uncertain;
    final sender = _sender;
    final connection = _connection;
    if (uncertain == null ||
        sender == null ||
        connection == null ||
        state.checking) {
      return;
    }
    final generation = _generation;
    if (!_isCurrent(generation, connection)) return;
    state = state.copyWith(checking: true);
    try {
      final outcome = await sender.resolve(sessionId, uncertain.commandId);
      if (!_isCurrent(generation, connection)) return;
      switch (outcome) {
        case CommandAccepted() || CommandDuplicate():
          state = state.copyWith(clearUncertain: true);
        case CommandRejected():
          _returnUncertain(uncertain, error: _rejected);
        case CommandNotReceived():
          // It never arrived, so it did not run: the text is the user's again.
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
      if (_isCurrent(generation, connection) && state.checking) {
        state = state.copyWith(checking: false);
      }
    }
  }

  static const _rejected = 'rejected';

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
          error: switch (outcome.command?.error) {
            {'code': updateDrainingError} => updateDrainingError,
            final Map<Object?, Object?> error =>
              '${error['message'] ?? _rejected}',
            _ => _rejected,
          },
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
      _session.lostControl();
    } on PircException catch (error) {
      if (!transportCurrent()) return null;
      if (error is ApiError && error.code == updateDrainingError) {
        // The Gateway drains for an update: nothing was sent, the draft
        // stays, and the owner sends it again once the update is done.
        state = state.copyWith(error: updateDrainingError);
        return null;
      }
      if (!ref.read(connectionProvider.notifier).report(error)) {
        state = state.copyWith(
          error: error.message,
          errorId: shownRequestId(error),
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
