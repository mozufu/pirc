import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../updates/held_sends.dart';
import '../../../l10n/app_localizations.dart';
import '../../installed_program.dart';
import '../../composer/composer_drafts.dart';
import '../../composer/draft_storage.dart';
import '../../composer/composer_input.dart';
import '../../connection/connection.dart';
import '../../updates/updates.dart';
import '../../connection/hints.dart';
import '../../diagnostics/shown_error.dart';
import '../../expanded_draft.dart';
import '../../platform/files.dart';
import '../questions.dart';
import '../session_controller.dart';
import 'attachment_input.dart';
import 'attachments.dart';
import '../not_sent.dart';
import '../refusal.dart';
import 'composer_controller.dart';
import 'takeover.dart';
import 'dock.dart';
import 'model_sheet.dart';

/// Runs in these states take `steer`/`follow_up` and show "Stop this work".
bool runActive(SessionState state) =>
    const {'queued', 'running', 'waiting_input'}.contains(state.run?.status);

/// Whether the checks of the run that ended are running: Stop ends them.
bool checksRunning(SessionState state) =>
    state.run?.status == 'succeeded' &&
    state.run?.verification?.outcome == CheckOutcome.checking;

/// The composer of an open session (`c-composer`), with the dock above it.
/// The store version of the first node that knows `remove_queued`.
const _removeQueuedNodeSchema = 2105;

class SessionComposer extends ConsumerStatefulWidget {
  const SessionComposer({
    super.key,
    required this.sessionId,
    required this.view,
    this.messagesAllowed = true,
    this.approvalModeEnabled = true,
    this.lockedHint,
  });

  final String sessionId;
  final SessionView view;

  /// False while a pot coordinates the work: only Stop (and answers to
  /// questions, in their cards) remain.
  final bool messagesAllowed;

  /// Whether changing the approval mode is allowed for the current view.
  final bool approvalModeEnabled;

  /// The hint shown when messages are not allowed.
  final String? lockedHint;

  @override
  ConsumerState<SessionComposer> createState() => _SessionComposerState();
}

class _SessionComposerState extends ConsumerState<SessionComposer> {
  late final ComposerDrafts _drafts;
  late final DraftStorage _storage;
  late final TextEditingController _text;
  final ScrollController _pendingScroll = ScrollController();

  /// A local picker failure or refused files, shown with the accepted
  /// attachments until the next pick.
  String? _attachmentNotice;

  @override
  void initState() {
    super.initState();
    _drafts = ref.read(composerDraftsProvider);
    _storage = ref.read(draftStorageProvider);
    final draft = ref.read(composerProvider(widget.sessionId)).draft;
    final stored = _drafts.text(widget.sessionId);
    _text = TextEditingController.fromValue(
      stored != null && stored.text == draft
          ? stored
          : TextEditingValue(
              text: draft,
              selection: TextSelection.collapsed(offset: draft.length),
            ),
    );
    _text.addListener(_rememberText);
  }

  void _rememberText() {
    _drafts.setText(widget.sessionId, _text.value);
  }

  @override
  void dispose() {
    _storage.flush();
    _text.removeListener(_rememberText);
    _text.dispose();
    _pendingScroll.dispose();
    super.dispose();
  }

  /// Desktop Enter sends when the same rules as the button allow it, and
  /// never inserts a newline by accident. [when] is the compact one-shot
  /// choice captured before the send; null keeps the explicit wide toggle.
  void _submitFromKeyboard([SendWhen? when]) {
    if (!mounted) return;
    final state = ref.read(composerProvider(widget.sessionId));
    final view = widget.view.state;
    if (view == null) return;
    final active = runActive(view);
    final serverStopping = view.run?.status == 'stopping';
    final stopping = serverStopping || (state.stopRequested && active);
    final online =
        ref.read(appConnectionStateProvider) == AppConnectionState.online;
    final canWrite = online && widget.messagesAllowed;
    final canSend =
        canWrite &&
        !stopping &&
        !state.sending &&
        (state.draft.trim().isNotEmpty || state.attachments.isNotEmpty);
    if (!canSend) return;
    ref
        .read(composerProvider(widget.sessionId).notifier)
        .send(
          runActive: active,
          when: active ? when : null,
          confirmTakeover: _confirmTakeover,
        );
  }

  /// The Send button and its compact gestures. [when] is captured before the
  /// send starts; null keeps the wide explicit toggle.
  void _sendFromCard(SendWhen? when) {
    if (!mounted) return;
    final view = widget.view.state;
    if (view == null) return;
    final active = runActive(view);
    ref
        .read(composerProvider(widget.sessionId).notifier)
        .send(
          runActive: active,
          when: active ? when : null,
          confirmTakeover: _confirmTakeover,
        );
  }

  Future<void> _openModel() {
    final view = widget.view.state;
    if (view == null) return Future.value();
    final actions = ref.read(composerProvider(widget.sessionId).notifier);
    return showModelSheet(
      context,
      provider: view.selectedModelProvider,
      modelId: view.selectedModelId,
      thinking: view.thinkingLevel,
      onModel: actions.changeModel,
      onThinking: actions.setThinking,
    );
  }

  Future<void> _openExpandedDraft() async {
    final actions = ref.read(composerProvider(widget.sessionId).notifier);
    await showExpandedDraft(
      context,
      controller: _text,
      onChanged: (text) {
        actions.setDraft(text);
      },
    );
  }

  /// Whether the Gateway and the node of this conversation know
  /// `remove_queued`. A node from before it answers 400. Only a newer node
  /// reports unsent messages, and the node's store version says the rest.
  bool _nodeTakesBack(SessionState state) {
    final offered =
        ref.watch(
          connectionProvider.select(
            (s) => s.connection?.capabilities.queueActions.usable,
          ),
        ) ??
        false;
    if (!offered) return false;
    if (state.notSent.isNotEmpty) return true;
    final execution = state.session.binding?.execution;
    final workspaceId = execution?.workspaceId ?? state.session.workspaceId;
    final nodeId = execution?.nodeId ?? workspaceId.split(':').first;
    final schema = ref.watch(
      updatesProvider.select(
        (report) => report.value?.nodes
            .where((node) => node.id == nodeId)
            .firstOrNull
            ?.host
            .schema,
      ),
    );
    return schema != null && schema >= _removeQueuedNodeSchema;
  }

  DockActions _dockActions(SessionState state, {required bool enabled}) {
    final composer = ref.read(composerProvider(widget.sessionId).notifier);
    final removable = _nodeTakesBack(state);
    return DockActions(
      enabled: enabled,
      // An installed program takes a queued message after its answer.
      onSendNow: installedProgramOf(state) == null
          ? (item) => composer.sendNow(item, _confirmTakeover)
          : null,
      onRemove: removable
          ? (item) => composer.removeQueued(item, _confirmTakeover)
          : null,
      onClear: () => composer.clearQueue(_confirmTakeover),
      onTakeNotSent: removable
          ? (entry, {required putBack}) =>
                composer.takeNotSent(entry, _confirmTakeover, putBack: putBack)
          : null,
    );
  }

  Future<bool> _confirmTakeover(String name) async {
    // The page was left while control was read: nobody can be asked, so the
    // message stays a draft.
    if (!mounted) return false;
    return confirmTakeover(context, name);
  }

  Future<void> _attach() async {
    if (!mounted) return;
    setState(() => _attachmentNotice = null);
    final result = await pickAttachments(context, ref);
    if (!mounted) return;
    final pick = result.pick;
    if (pick == null) {
      setState(() => _attachmentNotice = result.failure);
      return;
    }
    if (pick.files.isNotEmpty) {
      ref
          .read(composerProvider(widget.sessionId).notifier)
          .addAttachments(pick);
    }
    setState(
      () => _attachmentNotice = refusedAttachmentMessage(
        AppLocalizations.of(context),
        pick,
      ),
    );
  }

  /// Images pasted or dropped onto the composer.
  void _take(FilePick pick) {
    final attachments = AttachmentPick.from(pick);
    if (attachments.files.isNotEmpty) {
      ref
          .read(composerProvider(widget.sessionId).notifier)
          .addAttachments(attachments);
    }
    if (!mounted) return;
    setState(
      () => _attachmentNotice = refusedAttachmentMessage(
        AppLocalizations.of(context),
        attachments,
      ),
    );
  }

  /// The input takes dropped images on Android while messages are allowed.
  Widget _dropArea(
    FilesPlatform? files, {
    required bool enabled,
    required Widget child,
  }) => files == null
      ? child
      : ComposerDropTarget(
          files: files,
          enabled: enabled,
          onPick: _take,
          child: child,
        );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final files = ref.watch(filesPlatformProvider);
    final (
      attachments,
      sendWhen,
      sending,
      stopRequested,
      uncertainSends,
      checkingIds,
      error,
      errorId,
      refused,
      upload,
      takingControl,
      holder,
    ) = ref.watch(
      composerProvider(widget.sessionId).select(
        (s) => (
          s.attachments,
          s.when,
          s.sending,
          s.stopRequested,
          s.uncertainSends,
          s.checkingIds,
          s.error,
          s.errorId,
          s.refused,
          s.upload,
          s.takingControl,
          s.holder,
        ),
      ),
    );
    final actions = ref.read(composerProvider(widget.sessionId).notifier);
    // A stop or a "never arrived" check may change the draft.
    ref.listen(composerProvider(widget.sessionId).select((s) => s.draft), (
      _,
      draft,
    ) {
      if (_text.text != draft) {
        _text.value = TextEditingValue(
          text: draft,
          selection: TextSelection.collapsed(offset: draft.length),
        );
      }
    });
    final state = widget.view.state!;
    final active = runActive(state);
    final serverStopping = state.run?.status == 'stopping';
    final stopping = serverStopping || (stopRequested && active);
    final online =
        ref.watch(appConnectionStateProvider) == AppConnectionState.online;
    final mine = widget.view.control == ControlState.mine;
    // Sending takes control for this device; only an explicit-control action
    // (model, thinking) waits for the lease. While stopping, sending waits
    // for the host to confirm instead of racing the stop.
    final canWrite = online && widget.messagesAllowed;
    final canCommand = canWrite && mine && !stopping;
    final canSendBase = canWrite && !stopping && !sending;
    final hint = !widget.messagesAllowed
        ? widget.lockedHint ?? l10n.composerLocked
        : !online
        ? l10n.composerOffline
        : stopping
        ? l10n.stateStopping
        : l10n.composerHint;
    final catalog = ref.watch(modelsProvider);
    final model = currentModel(
      catalog.value ?? const <ModelInfo>[],
      state.selectedModelProvider,
      state.selectedModelId,
    );
    final selectedId = state.selectedModelId;
    // An installed program: its name alone on the chip, which opens nothing.
    final program = installedProgramOf(state);
    final gone = modelGone(
      state.selectedModelProvider,
      selectedId,
      readModels(catalog),
    );
    final modelLabel =
        program ??
        [
          if (gone != null && selectedId != null)
            goneModelLabel(l10n, gone, selectedId)
          else
            model?.name ?? selectedId ?? l10n.modelDefault,
          if (state.thinkingLevel != null)
            thinkingLabel(l10n, state.thinkingLevel),
        ].join(' · ');
    final errorText = switch (error) {
      null => null,
      'rejected' => l10n.commandRejected,
      'stale_environment' => l10n.staleEnvironment,
      NotSentReason.notSent => l10n.firstNotSent,
      'no_control' =>
        holder == null ? l10n.noControlNotSent : l10n.heldNotSent(holder),
      updateDrainingError => l10n.composerUpdateDraining,
      final reason when refused =>
        knownRefusal(l10n, reason) ?? l10n.refusedBecause(reason),
      final message => message,
    };
    final held = ref.watch(
      heldSendsProvider.select(
        (keys) => keys.contains('work:${widget.sessionId}'),
      ),
    );
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ComposerDock(
            state: state,
            actions: _dockActions(state, enabled: canWrite && !stopping),
          ),
          if (_attachmentNotice != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: PircInlineNotice(
                key: const ValueKey('composer-attachment-notice'),
                text: _attachmentNotice!,
                actionLabel: l10n.retry,
                actionKey: const ValueKey('composer-attachment-retry'),
                onAction: () => _attach(),
              ),
            ),
          PircStatusBannerSlot(
            child: uncertainSends.isEmpty
                ? null
                : _PendingBanners(
                    sessionId: widget.sessionId,
                    uncertainSends: uncertainSends,
                    checkingIds: checkingIds,
                    actions: actions,
                    scrollController: _pendingScroll,
                    maxHeight: _pendingMaxHeight(context),
                  ),
          ),
          if (takingControl)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: PircSpacing.stackXs,
              ),
              child: Text(
                l10n.takingControl,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (upload != null)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: PircSpacing.stackXs,
              ),
              child: Text(
                l10n.uploadingProgress(upload.name, upload.percent),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (held)
            HeldSendNote(onCancel: actions.cancelHeld)
          else if (errorText != null)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: PircSpacing.stackXs,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    errorText,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors['status.danger'],
                    ),
                  ),
                  ...requestIdLines(errorId),
                ],
              ),
            ),
          _dropArea(
            files,
            enabled: canWrite,
            child: Container(
              margin: const EdgeInsets.fromLTRB(
                PircSpacing.composerSideInset,
                0,
                PircSpacing.composerSideInset,
                PircSpacing.stackMd,
              ),
              decoration: composerSurface(context),
              child: _WorkComposerCard(
                controller: _text,
                state: state,
                composerWhen: sendWhen,
                attachments: attachments,
                sending: sending,
                active: active,
                serverStopping: serverStopping,
                stopping: stopping,
                online: online,
                mine: mine,
                canWrite: canWrite,
                canCommand: canCommand,
                canSendBase: canSendBase,
                hint: hint,
                modelLabel: modelLabel,
                external: program != null,
                approvalModeEnabled: widget.approvalModeEnabled,
                files: files,
                onAttach: _attach,
                onTake: _take,
                onDraftChanged: actions.setDraft,
                onRemoveAttachment: actions.removeAttachment,
                onOpenModel: _openModel,
                onSetWhen: actions.setWhen,
                onSend: _sendFromCard,
                onSubmitKeyboard: _submitFromKeyboard,
                onStop: actions.stop,
                onSetApprovalMode: (mode) =>
                    unawaited(actions.setApprovalMode(mode)),
                onOpenExpandedDraft: _openExpandedDraft,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The composer body: one ~52 row with attach, the field and the
/// always-visible Stop/Send actions. Expanded by focus, content, attachments
/// or a transient menu, the field has the whole width and the actions stand in
/// the tool row under it (attach, model, approval shield, expanded draft, wide
/// steer/queue toggle, Stop, Send). Compact active runs use Send gestures
/// instead of the toggle: tap steers immediately; long press opens the
/// drag-to-choose Steer/Queue targets and releases once over a target, while
/// releasing outside cancels.
class _WorkComposerCard extends StatefulWidget {
  const _WorkComposerCard({
    required this.controller,
    required this.state,
    required this.composerWhen,
    required this.attachments,
    required this.sending,
    required this.active,
    required this.serverStopping,
    required this.stopping,
    required this.online,
    required this.mine,
    required this.canWrite,
    required this.canCommand,
    required this.canSendBase,
    required this.hint,
    required this.modelLabel,
    required this.external,
    required this.approvalModeEnabled,
    required this.files,
    required this.onAttach,
    required this.onTake,
    required this.onDraftChanged,
    required this.onRemoveAttachment,
    required this.onOpenModel,
    required this.onSetWhen,
    required this.onSend,
    required this.onSubmitKeyboard,
    required this.onStop,
    required this.onSetApprovalMode,
    required this.onOpenExpandedDraft,
  });

  final TextEditingController controller;
  final SessionState state;
  final SendWhen composerWhen;
  final List<PendingAttachment> attachments;
  final bool sending;
  final bool active;
  final bool serverStopping;
  final bool stopping;
  final bool online;
  final bool mine;
  final bool canWrite;
  final bool canCommand;
  final bool canSendBase;
  final String hint;
  final String modelLabel;

  /// An installed program takes a message sent while it runs after its answer, so
  /// there is no steer or queue choice, and its model cannot be changed.
  final bool external;
  final bool approvalModeEnabled;
  final FilesPlatform? files;
  final Future<void> Function() onAttach;
  final void Function(FilePick pick) onTake;
  final ValueChanged<String> onDraftChanged;
  final ValueChanged<String> onRemoveAttachment;
  final Future<void> Function() onOpenModel;
  final ValueChanged<SendWhen> onSetWhen;
  final void Function(SendWhen? when) onSend;
  final void Function(SendWhen? when) onSubmitKeyboard;
  final VoidCallback onStop;
  final ValueChanged<String> onSetApprovalMode;
  final Future<void> Function() onOpenExpandedDraft;

  @override
  State<_WorkComposerCard> createState() => _WorkComposerCardState();
}

class _WorkComposerCardState extends State<_WorkComposerCard> {
  final FocusNode _focus = FocusNode(
    debugLabel: 'work-composer',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final FocusNode _sendFocus = FocusNode(debugLabel: 'work-composer-send');
  final GlobalKey _steerChoiceKey = GlobalKey(debugLabel: 'send-steer');
  final GlobalKey _queueChoiceKey = GlobalKey(debugLabel: 'send-queue');
  final ValueNotifier<SendWhen?> _choiceHover = ValueNotifier(null);
  final Set<Object> _holds = <Object>{};
  final Object _approvalHold = Object();
  final Object _chooserHold = Object();

  bool _choiceOpen = false;
  bool _choicePointerMode = false;
  bool _choiceCommitted = false;
  bool _hapticFired = false;
  FocusNode? _focusBeforeChooser;
  bool _hasText = false;
  bool _gestureMode = false;
  bool _wasExpanded = false;

  // These move between the one-line row and the tool row: a press, the focus
  // or an animation under way goes with them.
  final _attachSlot = GlobalKey();
  final _stopSlot = GlobalKey();
  final _sendSlot = GlobalKey();

  @override
  void initState() {
    super.initState();
    _hasText = widget.controller.text.isNotEmpty;
    widget.controller.addListener(_onTextChanged);
    _focus.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onTextChanged);
      widget.controller.addListener(_onTextChanged);
      _hasText = widget.controller.text.isNotEmpty;
    }
    if (_choiceOpen && !widget.canWrite) _closeChooser(restoreFocus: false);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTextChanged);
    _focus.removeListener(_onFocusChanged);
    _choiceOpen = false;
    _sendFocus.dispose();
    _focus.dispose();
    final notifier = _choiceHover;
    WidgetsBinding.instance.addPostFrameCallback((_) => notifier.dispose());
    super.dispose();
  }

  bool get _expanded =>
      _hasText ||
      widget.attachments.isNotEmpty ||
      _focus.hasFocus ||
      _holds.isNotEmpty ||
      _choiceOpen;

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  void _onTextChanged() {
    final hasText = widget.controller.text.isNotEmpty;
    if (_choiceOpen && !_canSendNow()) {
      _closeChooser(restoreFocus: false);
    } else if (hasText != _hasText) {
      if (mounted) setState(() => _hasText = hasText);
    }
  }

  bool _canSendNow() =>
      widget.canSendBase &&
      (widget.controller.text.trim().isNotEmpty ||
          widget.attachments.isNotEmpty);

  void _setHold(Object token, bool held) {
    final changed = held ? _holds.add(token) : _holds.remove(token);
    if (changed && mounted) setState(() {});
  }

  Future<void> _withHold(Object token, Future<void> Function() action) async {
    _setHold(token, true);
    try {
      await action();
    } finally {
      _setHold(token, false);
    }
  }

  void _onApprovalOpenChanged(bool open) {
    // A collapsed full-access warning opens its menu in place; holding it
    // open would move the button while the menu is up and drop the choice.
    if (open) {
      if (_wasExpanded || _expanded) _setHold(_approvalHold, true);
    } else {
      _setHold(_approvalHold, false);
    }
  }

  bool _fitsExplicitToggle(BuildContext context, double width) {
    final l10n = AppLocalizations.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final style = Theme.of(context).textTheme.labelLarge;
    double labelWidth(String label) {
      final painter = TextPainter(
        text: TextSpan(
          text: label,
          style: style?.copyWith(fontSize: PircType.segment.size),
        ),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final value = painter.width;
      painter.dispose();
      return value;
    }

    final maxLabel = math.max(
      labelWidth(l10n.whenSteer),
      labelWidth(l10n.whenQueue),
    );
    final cell = math.max(maxLabel + 8.0, PircSize.touchTargetMin);
    final toggle = cell * 2 + 2.0 + 6.0;
    const shield = 44.0;
    const expand = 48.0;
    const attach = 48.0;
    const stop = 52.0;
    const send = 48.0;
    const margins = 12.0;
    final modelMin = scaler.scale(160.0);
    return width >=
        attach + shield + expand + toggle + stop + send + margins + modelMin;
  }

  void _openKeyboardChooser() {
    if (!_canSendNow() || !_gestureMode) return;
    _openChooser(pointerMode: false, initial: SendWhen.steer);
  }

  void _openChooser({required bool pointerMode, required SendWhen initial}) {
    if (_choiceOpen || !mounted) return;
    _choicePointerMode = pointerMode;
    _choiceCommitted = false;
    _hapticFired = false;
    _focusBeforeChooser = FocusManager.instance.primaryFocus;
    _choiceHover.value = null;
    _choiceOpen = true;
    _holds.add(_chooserHold);
    setState(() {});
  }

  void _closeChooser({bool restoreFocus = true}) {
    if (!_choiceOpen) return;
    final previousFocus = _focusBeforeChooser;
    _choiceOpen = false;
    _holds.remove(_chooserHold);
    _choiceHover.value = null;
    _focusBeforeChooser = null;
    if (restoreFocus && previousFocus != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (previousFocus.context != null && previousFocus.canRequestFocus) {
          previousFocus.requestFocus();
        }
      });
    }
    if (mounted) setState(() {});
  }

  void _commitChoice(SendWhen choice) {
    if (!_choiceOpen || _choiceCommitted) return;
    _choiceCommitted = true;
    _closeChooser();
    widget.onSend(choice);
  }

  void _cancelChooser() {
    if (!_choiceOpen) return;
    _closeChooser();
  }

  SendWhen? _choiceAt(Offset globalPosition) {
    bool inside(GlobalKey key) {
      final box = key.currentContext?.findRenderObject();
      return box is RenderBox &&
          box.hasSize &&
          (box.localToGlobal(Offset.zero) & box.size).contains(globalPosition);
    }

    if (inside(_steerChoiceKey)) return SendWhen.steer;
    if (inside(_queueChoiceKey)) return SendWhen.followUp;
    return null;
  }

  void _onLongPressStart(LongPressStartDetails details) {
    if (!_canSendNow() || !_gestureMode) return;
    _openChooser(pointerMode: true, initial: SendWhen.steer);
  }

  void _onLongPressMove(LongPressMoveUpdateDetails details) {
    if (!_choiceOpen || !_choicePointerMode) return;
    final next = _choiceAt(details.globalPosition);
    if (next == _choiceHover.value) return;
    _choiceHover.value = next;
    if (next != null && !_hapticFired) {
      _hapticFired = true;
      PircHaptics.light(context);
    }
  }

  void _onLongPressEnd(LongPressEndDetails details) {
    if (!_choiceOpen || !_choicePointerMode) return;
    final choice = _choiceAt(details.globalPosition) ?? _choiceHover.value;
    if (choice == null) {
      _cancelChooser();
    } else {
      _commitChoice(choice);
    }
  }

  void _onLongPressCancel() {
    if (_choiceOpen && _choicePointerMode) _cancelChooser();
  }

  KeyEventResult _handleSendKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final menuKey =
        key == LogicalKeyboardKey.contextMenu ||
        (key == LogicalKeyboardKey.f10 &&
            HardwareKeyboard.instance.isShiftPressed);
    if (menuKey && _canSendNow() && _gestureMode) {
      _openKeyboardChooser();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // A caret that only moves changes nothing the count depends on.
  Object? _longFor;
  bool _long = false;

  bool _draftIsLong(BuildContext context, String text, double width) {
    final style = Theme.of(context).textTheme.bodyLarge ?? const TextStyle();
    final direction = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final inputs = (text, style, width, direction, textScaler);
    if (inputs != _longFor) {
      _longFor = inputs;
      final lines = draftVisualLineCount(
        text,
        style: style,
        maxWidth: width,
        textDirection: direction,
        textScaler: textScaler,
      );
      _long = lines >= expandedDraftLineThreshold;
    }
    return _long;
  }

  Widget _sendButton(BuildContext context, {required bool gestureMode}) {
    final l10n = AppLocalizations.of(context);
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: widget.controller,
      builder: (context, value, _) {
        final canSend =
            widget.canSendBase &&
            (value.text.trim().isNotEmpty || widget.attachments.isNotEmpty);
        if (!gestureMode) {
          return _SendAction(
            enabled: canSend,
            sending: widget.sending,
            onPressed: () => widget.onSend(null),
          );
        }
        final send = _SendAction(
          enabled: canSend,
          sending: widget.sending,
          focusNode: _sendFocus,
          showTooltip: false,
          onPressed: () {
            if (canSend) widget.onSend(SendWhen.steer);
          },
        );
        final withGesture = Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _handleSendKey,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onSecondaryTap: canSend ? _openKeyboardChooser : null,
            onLongPressStart: canSend ? _onLongPressStart : null,
            onLongPressMoveUpdate: canSend ? _onLongPressMove : null,
            onLongPressEnd: canSend ? _onLongPressEnd : null,
            onLongPressCancel: canSend ? _onLongPressCancel : null,
            child: send,
          ),
        );
        return Semantics(
          button: true,
          enabled: canSend,
          label: l10n.send,
          hint: l10n.sendChoiceHint,
          excludeSemantics: true,
          onTap: canSend ? () => widget.onSend(SendWhen.steer) : null,
          onLongPress: canSend ? _openKeyboardChooser : null,
          customSemanticsActions: canSend
              ? {
                  CustomSemanticsAction(label: l10n.sendSteerAction): () =>
                      widget.onSend(SendWhen.steer),
                  CustomSemanticsAction(label: l10n.sendQueueAction): () =>
                      widget.onSend(SendWhen.followUp),
                }
              : null,
          child: Tooltip(
            message: l10n.send,
            triggerMode: TooltipTriggerMode.manual,
            child: withGesture,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final state = widget.state;
    return TapRegion(
      onTapOutside: _choiceOpen && !_choicePointerMode
          ? (_) => _cancelChooser()
          : null,
      child: Focus(
        focusNode: _focus,
        canRequestFocus: false,
        skipTraversal: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final gestureMode =
                !widget.external &&
                widget.active &&
                widget.canWrite &&
                !widget.stopping &&
                !_fitsExplicitToggle(context, width);
            _gestureMode = gestureMode;
            if (_choiceOpen && !gestureMode && mounted) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _choiceOpen) _cancelChooser();
              });
            }
            final expanded = _expanded;
            _wasExpanded = expanded;
            final field = Actions(
              actions: pasteActions(
                files: widget.canWrite ? widget.files : null,
                onPick: widget.onTake,
              ),
              child: ComposerField(
                hasAttachments: widget.attachments.isNotEmpty,
                fieldKey: const Key('composer-field'),
                controller: widget.controller,
                enabled: widget.canWrite,
                onChanged: widget.onDraftChanged,
                onSubmit: () => widget.onSubmitKeyboard(
                  gestureMode ? SendWhen.steer : null,
                ),
                contentInsertionConfiguration: keyboardImages(
                  files: widget.canWrite ? widget.files : null,
                  onPick: widget.onTake,
                ),
                contextMenuBuilder: (context, editable) => composerContextMenu(
                  context,
                  editable,
                  files: widget.canWrite ? widget.files : null,
                  onPick: widget.onTake,
                ),
                decoration: InputDecoration(
                  hintText: widget.hint,
                  hintMaxLines: 1,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  errorBorder: InputBorder.none,
                  focusedErrorBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: PircSpacing.stackMd,
                  ),
                ),
              ),
            );
            final stopVisible =
                widget.active ||
                widget.serverStopping ||
                checksRunning(widget.state);
            final stop = _StopAction(
              visible: stopVisible,
              enabled: widget.online && !widget.stopping,
              tooltip: widget.stopping ? l10n.stateStopping : l10n.stopWork,
              onPressed: widget.onStop,
            );
            final attach = ComposerRowAction(
              key: _attachSlot,
              child: IconButton(
                tooltip: l10n.attach,
                icon: const Icon(LucideIcons.plus),
                onPressed: widget.canWrite
                    ? () => _withHold(Object(), widget.onAttach)
                    : null,
              ),
            );
            // At the end of the lowest row: beside the one line, or in the
            // tool row under a field that has grown.
            final actions = [
              ComposerRowAction(key: _stopSlot, child: stop),
              ComposerRowAction(
                key: _sendSlot,
                child: _sendButton(context, gestureMode: gestureMode),
              ),
              const SizedBox(width: 2),
            ];
            final fieldWidth = math.max(1.0, width - 40.0);
            final fieldRow = Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (!expanded) attach,
                // Keyed: what stands around the field comes and goes.
                Expanded(key: const ValueKey('field-slot'), child: field),
                if (!expanded) ...[
                  if (state.approvalMode == 'full-access')
                    ComposerRowAction(
                      child: ApprovalModeButton(
                        mode: state.approvalMode,
                        external: widget.external,
                        enabled: widget.approvalModeEnabled,
                        onSelected: widget.onSetApprovalMode,
                        onOpenChanged: _onApprovalOpenChanged,
                      ),
                    ),
                  ...actions,
                ],
              ],
            );
            final choiceReserve = 48.0 + 2.0 + (stopVisible ? 52.0 : 0.0);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ComposerAttachmentRow(
                  attachments: widget.attachments,
                  onDeleted: widget.onRemoveAttachment,
                ),
                fieldRow,
                if (expanded)
                  SizedBox(
                    height: composerToolbarHeight,
                    child: Stack(
                      children: [
                        Row(
                          children: [
                            attach,
                            Expanded(
                              child: Row(
                                children: [
                                  Flexible(
                                    child: TextButton(
                                      key: const Key('model-button'),
                                      onPressed:
                                          widget.canCommand && !widget.external
                                          ? () => _withHold(
                                              Object(),
                                              widget.onOpenModel,
                                            )
                                          : null,
                                      style: TextButton.styleFrom(
                                        backgroundColor: colors['fill.hover'],
                                        // A chip that names, not a control that
                                        // is off.
                                        disabledBackgroundColor: widget.external
                                            ? colors['fill.hover']
                                            : null,
                                        disabledForegroundColor: widget.external
                                            ? colors['text.secondary']
                                            : null,
                                      ).merge(composerChipStyle),
                                      child: Text(
                                        widget.modelLabel,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                  ApprovalModeButton(
                                    mode: state.approvalMode,
                                    external: widget.external,
                                    enabled: widget.approvalModeEnabled,
                                    onSelected: widget.onSetApprovalMode,
                                    onOpenChanged: _onApprovalOpenChanged,
                                  ),
                                  ValueListenableBuilder<TextEditingValue>(
                                    valueListenable: widget.controller,
                                    builder: (context, value, _) {
                                      if (!_draftIsLong(
                                        context,
                                        value.text,
                                        fieldWidth,
                                      )) {
                                        return const SizedBox.shrink();
                                      }
                                      return IconButton(
                                        key: const ValueKey('expand-draft'),
                                        tooltip: l10n.expandDraft,
                                        icon: const Icon(LucideIcons.maximize2),
                                        onPressed: widget.canWrite
                                            ? () => _withHold(
                                                Object(),
                                                widget.onOpenExpandedDraft,
                                              )
                                            : null,
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ),
                            if (!widget.external &&
                                widget.active &&
                                widget.canWrite &&
                                !widget.stopping &&
                                !gestureMode) ...[
                              const SizedBox(width: 4),
                              _WhenToggle(
                                when: widget.composerWhen,
                                onChanged: widget.onSetWhen,
                              ),
                              const SizedBox(width: 4),
                            ],
                            ...actions,
                          ],
                        ),
                        if (_choiceOpen)
                          Positioned(
                            left: 0,
                            top: 0,
                            bottom: 0,
                            right: choiceReserve,
                            child: _SendChoiceOverlay(
                              highlighted: _choiceHover,
                              steerKey: _steerChoiceKey,
                              queueKey: _queueChoiceKey,
                              steerLabel: l10n.whenSteer,
                              queueLabel: l10n.whenQueue,
                              pointerMode: _choicePointerMode,
                              initial: SendWhen.steer,
                              onActivate: _commitChoice,
                              onCancel: _cancelChooser,
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The two drag/keyboard targets shown in place of the draft row on compact
/// active runs, left of Stop and Send.
class _SendChoiceOverlay extends StatefulWidget {
  const _SendChoiceOverlay({
    required this.highlighted,
    required this.steerKey,
    required this.queueKey,
    required this.steerLabel,
    required this.queueLabel,
    required this.pointerMode,
    required this.initial,
    required this.onActivate,
    required this.onCancel,
  });

  final ValueListenable<SendWhen?> highlighted;
  final GlobalKey steerKey;
  final GlobalKey queueKey;
  final String steerLabel;
  final String queueLabel;
  final bool pointerMode;
  final SendWhen initial;
  final ValueChanged<SendWhen> onActivate;
  final VoidCallback onCancel;

  @override
  State<_SendChoiceOverlay> createState() => _SendChoiceOverlayState();
}

class _SendChoiceOverlayState extends State<_SendChoiceOverlay> {
  final FocusNode _steerFocus = FocusNode(debugLabel: 'send-choice-steer');
  final FocusNode _queueFocus = FocusNode(debugLabel: 'send-choice-queue');
  late SendWhen _focusedChoice = widget.initial;

  @override
  void initState() {
    super.initState();
    if (!widget.pointerMode) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _focusFor(_focusedChoice).requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _steerFocus.dispose();
    _queueFocus.dispose();
    super.dispose();
  }

  FocusNode _focusFor(SendWhen choice) =>
      choice == SendWhen.steer ? _steerFocus : _queueFocus;

  void _moveFocus(SendWhen choice) {
    if (_focusedChoice == choice) return;
    setState(() => _focusedChoice = choice);
    _focusFor(choice).requestFocus();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      widget.onCancel();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowUp) {
      _moveFocus(SendWhen.steer);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.arrowDown) {
      _moveFocus(SendWhen.followUp);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    // In place of the tools it covers, inside the corner of the box.
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors['surface.input'],
        borderRadius: const BorderRadius.only(
          bottomLeft: Radius.circular(PircRadius.panel),
        ),
      ),
      child: Center(
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _handleKey,
          child: ValueListenableBuilder<SendWhen?>(
            valueListenable: widget.highlighted,
            builder: (context, highlighted, _) {
              Widget choice(
                SendWhen value,
                String label,
                IconData icon,
                GlobalKey key,
                FocusNode focusNode,
              ) {
                final selected =
                    highlighted == value ||
                    (!widget.pointerMode && _focusedChoice == value);
                return KeyedSubtree(
                  key: key,
                  child: PircPressable(
                    semanticLabel: label,
                    button: true,
                    selected: selected,
                    inMutuallyExclusiveGroup: true,
                    shape: PircPressableShape.pill,
                    selectedBackground: colors['accent.soft'],
                    baseColor: colors['fill.hover'],
                    focusNode: focusNode,
                    onTap: () => widget.onActivate(value),
                    constraints: const BoxConstraints(
                      minHeight: PircSize.touchTargetMin,
                      minWidth: 64,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: PircSpacing.stackMd,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          icon,
                          size: PircSize.iconInline,
                          color: selected
                              ? colors['accent.onSoft']
                              : colors['text.secondary'],
                        ),
                        const SizedBox(width: PircSpacing.stackXs),
                        Text(
                          label,
                          maxLines: 1,
                          style: text.labelLarge?.copyWith(
                            color: selected
                                ? colors['accent.onSoft']
                                : colors['text.primary'],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }

              return FittedBox(
                fit: BoxFit.scaleDown,
                child: Semantics(
                  container: true,
                  explicitChildNodes: true,
                  child: Padding(
                    key: const ValueKey('send-choice-overlay'),
                    padding: const EdgeInsets.all(PircSpacing.stackXs),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        choice(
                          SendWhen.steer,
                          widget.steerLabel,
                          LucideIcons.arrowUp,
                          widget.steerKey,
                          _steerFocus,
                        ),
                        const SizedBox(width: PircSpacing.stackXs),
                        choice(
                          SendWhen.followUp,
                          widget.queueLabel,
                          LucideIcons.listPlus,
                          widget.queueKey,
                          _queueFocus,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// The round Stop button (`.c-stop2`) that enters and leaves beside Send
/// with a `fast` transition: full motion expands its slot and scales it in
/// from the left; reduced motion keeps the 150 ms linear fade only; off
/// switches at once. While leaving it is removed from hit testing, focus and
/// semantics, so the exiting button is never a second tappable area.
class _StopAction extends StatefulWidget {
  const _StopAction({
    required this.visible,
    required this.enabled,
    required this.tooltip,
    required this.onPressed,
  });

  final bool visible;
  final bool enabled;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  State<_StopAction> createState() => _StopActionState();
}

class _StopActionState extends State<_StopAction>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  PircMotionPolicy _policy = const PircMotionPolicy(PircMotionLevel.full);
  Curve _curve = PircMotion.ease;
  bool _tickerEnabled = true;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: PircMotion.fast,
      value: widget.visible ? 1 : 0,
      animationBehavior: AnimationBehavior.preserve,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = PircMotionPolicy.of(context);
    final ticker = TickerMode.valuesOf(context).enabled;
    final policyChanged = next != _policy;
    final tickerChanged = ticker != _tickerEnabled;
    _policy = next;
    _tickerEnabled = ticker;
    final target = widget.visible ? 1.0 : 0.0;
    if (!_tickerEnabled || next.isOff) {
      _controller.stop();
      _controller.value = target;
      return;
    }
    if ((!policyChanged && !tickerChanged) || !_controller.isAnimating) {
      return;
    }
    final current = _curve.transform(_controller.value.clamp(0.0, 1.0));
    _curve = Curves.linear;
    _controller.stop();
    _controller.value = current.clamp(0.0, 1.0);
    _controller.animateTo(
      target,
      duration: next.fadeDuration,
      curve: Curves.linear,
    );
  }

  @override
  void didUpdateWidget(_StopAction old) {
    super.didUpdateWidget(old);
    if (old.visible != widget.visible) _sync();
  }

  void _sync() {
    final target = widget.visible ? 1.0 : 0.0;
    final duration = _policy.transition(PircMotion.fast);
    if (!_tickerEnabled || _policy.isOff || duration == Duration.zero) {
      _controller.stop();
      _controller.value = target;
      return;
    }
    _curve = _policy.transitionCurve(PircMotion.ease);
    _controller.animateTo(target, duration: duration, curve: Curves.linear);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final visible = widget.visible;
    return ExcludeFocus(
      excluding: !visible,
      child: IgnorePointer(
        ignoring: !visible,
        child: ExcludeSemantics(
          excluding: !visible,
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final raw = _controller.value.clamp(0.0, 1.0);
              if (!visible && raw <= 0) return const SizedBox.shrink();
              final progress = _curve.transform(raw).clamp(0.0, 1.0);
              final moves = _policy.moves;
              final factor = moves ? progress : 1.0;
              final opacity = _policy.isOff ? 1.0 : progress;
              return ClipRect(
                key: const ValueKey('stop-slot'),
                child: Align(
                  alignment: Alignment.centerLeft,
                  widthFactor: factor,
                  child: Transform.scale(
                    key: const ValueKey('stop-scale'),
                    scale: moves ? progress : 1.0,
                    alignment: Alignment.centerLeft,
                    child: Opacity(
                      key: const ValueKey('stop-opacity'),
                      opacity: opacity,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: IconButton(
                          key: const Key('stop-button'),
                          tooltip: visible ? widget.tooltip : null,
                          style: IconButton.styleFrom(
                            backgroundColor: colors['fill.hover'],
                            foregroundColor: colors['text.primary'],
                            disabledBackgroundColor: colors['fill.hover'],
                            disabledForegroundColor: visible
                                ? colors['text.faint']
                                : colors['text.primary'],
                          ).merge(composerActionStyle),
                          onPressed: visible && widget.enabled
                              ? widget.onPressed
                              : null,
                          icon: const _StopGlyph(),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// The Send button: enabled/disabled colors and the arrow <-> sending
/// spinner swap follow `fast` motion. Full runs the shared ease; reduced
/// keeps a 150 ms linear fade without movement; off changes at once.
/// Sends still wait for the original `canSend` and controller checks.
class _SendAction extends StatefulWidget {
  const _SendAction({
    required this.enabled,
    required this.sending,
    required this.onPressed,
    this.focusNode,
    this.showTooltip = true,
  });

  final bool enabled;
  final bool sending;
  final VoidCallback onPressed;
  final FocusNode? focusNode;
  final bool showTooltip;

  @override
  State<_SendAction> createState() => _SendActionState();
}

class _SendActionState extends State<_SendAction>
    with TickerProviderStateMixin {
  late final AnimationController _colors = AnimationController(
    vsync: this,
    duration: PircMotion.fast,
    value: 1,
    animationBehavior: AnimationBehavior.preserve,
  );
  late final AnimationController _icon = AnimationController(
    vsync: this,
    duration: PircMotion.fast,
    value: 1,
    animationBehavior: AnimationBehavior.preserve,
  );
  late final Listenable _animation = Listenable.merge([_colors, _icon]);
  PircMotionPolicy _policy = const PircMotionPolicy(PircMotionLevel.full);
  PircColorTokens? _tokens;
  Curve _colorCurve = PircMotion.ease;
  Curve _iconCurve = PircMotion.ease;
  Color _bgFrom = const Color(0x00000000);
  Color _bgTo = const Color(0x00000000);
  Color _fgFrom = const Color(0x00000000);
  Color _fgTo = const Color(0x00000000);
  double _arrowFrom = 1;
  double _arrowTo = 1;
  bool _started = false;
  bool _tickerEnabled = true;

  static Color _background(PircColorTokens colors, bool enabled) =>
      enabled ? colors['action.primary'] : colors['surface.subtle'];

  static Color _foreground(PircColorTokens colors, bool enabled) =>
      enabled ? colors['action.onPrimary'] : colors['text.faint'];

  static double _eased(AnimationController controller, Curve curve) =>
      curve.transform(controller.value.clamp(0.0, 1.0)).clamp(0.0, 1.0);

  static Color _colorAt(
    Color from,
    Color to,
    AnimationController controller,
    Curve curve,
  ) => Color.lerp(from, to, _eased(controller, curve))!;

  static double _doubleAt(
    double from,
    double to,
    AnimationController controller,
    Curve curve,
  ) => from + (to - from) * _eased(controller, curve);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = PircMotionPolicy.of(context);
    final ticker = TickerMode.valuesOf(context).enabled;
    final tickerChanged = ticker != _tickerEnabled;
    _tickerEnabled = ticker;
    final tokens = PircColorTokens.of(context);
    final bg = _background(tokens, widget.enabled);
    final fg = _foreground(tokens, widget.enabled);
    final arrow = widget.sending ? 0.0 : 1.0;
    if (!_started) {
      _started = true;
      _policy = next;
      _tokens = tokens;
      _bgFrom = _bgTo = bg;
      _fgFrom = _fgTo = fg;
      _arrowFrom = _arrowTo = arrow;
      _colors.value = 1;
      _icon.value = 1;
      return;
    }
    final policyChanged = next != _policy;
    final themeChanged = !identical(tokens, _tokens);
    _policy = next;
    _tokens = tokens;
    if (themeChanged || !ticker) {
      _bgFrom = _bgTo = bg;
      _fgFrom = _fgTo = fg;
      _colors.stop();
      _colors.value = 1;
      if (!ticker) {
        _arrowFrom = _arrowTo = arrow;
        _icon.stop();
        _icon.value = 1;
      }
    }
    if (!_tickerEnabled || next.isOff) {
      _bgFrom = _bgTo = bg;
      _fgFrom = _fgTo = fg;
      _arrowFrom = _arrowTo = arrow;
      _colors.stop();
      _colors.value = 1;
      _icon.stop();
      _icon.value = 1;
      return;
    }
    if (!policyChanged && !tickerChanged) return;
    if (_colors.isAnimating) {
      final current = _colorCurve.transform(_colors.value.clamp(0.0, 1.0));
      _colorCurve = Curves.linear;
      _colors.stop();
      _colors.value = current.clamp(0.0, 1.0);
      _colors.animateTo(1, duration: next.fadeDuration, curve: Curves.linear);
    }
    if (_icon.isAnimating) {
      final current = _iconCurve.transform(_icon.value.clamp(0.0, 1.0));
      _iconCurve = Curves.linear;
      _icon.stop();
      _icon.value = current.clamp(0.0, 1.0);
      _icon.animateTo(1, duration: next.fadeDuration, curve: Curves.linear);
    }
  }

  @override
  void didUpdateWidget(_SendAction old) {
    super.didUpdateWidget(old);
    if (!_started) return;
    final tokens = _tokens!;
    final bg = _background(tokens, widget.enabled);
    final fg = _foreground(tokens, widget.enabled);
    if (bg != _bgTo || fg != _fgTo) _startColor(bg, fg);
    if (widget.sending != old.sending) _startIcon(widget.sending);
  }

  void _startColor(Color bg, Color fg) {
    final duration = _policy.transition(PircMotion.fast);
    if (!_tickerEnabled || _policy.isOff || duration == Duration.zero) {
      _bgFrom = _bgTo = bg;
      _fgFrom = _fgTo = fg;
      _colors.stop();
      _colors.value = 1;
      return;
    }
    _bgFrom = _colorAt(_bgFrom, _bgTo, _colors, _colorCurve);
    _fgFrom = _colorAt(_fgFrom, _fgTo, _colors, _colorCurve);
    _bgTo = bg;
    _fgTo = fg;
    _colorCurve = _policy.transitionCurve(PircMotion.ease);
    _colors.duration = duration;
    _colors.forward(from: 0);
  }

  void _startIcon(bool sending) {
    final target = sending ? 0.0 : 1.0;
    if (_arrowTo == target) return;
    final duration = _policy.transition(PircMotion.fast);
    if (!_tickerEnabled || _policy.isOff || duration == Duration.zero) {
      _arrowFrom = _arrowTo = target;
      _icon.stop();
      _icon.value = 1;
      return;
    }
    _arrowFrom = _doubleAt(_arrowFrom, _arrowTo, _icon, _iconCurve);
    _arrowTo = target;
    _iconCurve = _policy.transitionCurve(PircMotion.ease);
    _icon.duration = duration;
    _icon.forward(from: 0);
  }

  @override
  void dispose() {
    _colors.dispose();
    _icon.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AnimatedBuilder(
      animation: _animation,
      builder: (context, _) {
        final bg = _colorAt(_bgFrom, _bgTo, _colors, _colorCurve);
        final fg = _colorAt(_fgFrom, _fgTo, _colors, _colorCurve);
        final arrow = _doubleAt(
          _arrowFrom,
          _arrowTo,
          _icon,
          _iconCurve,
        ).clamp(0.0, 1.0);
        final spinner = (1 - arrow).clamp(0.0, 1.0);
        return IconButton.filled(
          key: const Key('send-button'),
          tooltip: widget.showTooltip ? l10n.send : null,
          focusNode: widget.focusNode,
          style: IconButton.styleFrom(
            backgroundColor: bg,
            foregroundColor: fg,
            disabledBackgroundColor: bg,
            disabledForegroundColor: fg,
            animationDuration: Duration.zero,
          ).merge(composerActionStyle),
          onPressed: widget.enabled ? widget.onPressed : null,
          icon: Stack(
            alignment: Alignment.center,
            children: [
              if (arrow > 0)
                IgnorePointer(
                  child: ExcludeSemantics(
                    child: Opacity(
                      key: const ValueKey('send-arrow'),
                      opacity: arrow,
                      child: const Icon(LucideIcons.arrowUp),
                    ),
                  ),
                ),
              if (spinner > 0)
                IgnorePointer(
                  child: ExcludeSemantics(
                    excluding: spinner < 1,
                    child: Opacity(
                      key: const ValueKey('send-spinner'),
                      opacity: spinner,
                      child: const PircProgress(size: PircProgressSize.inline),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// ■: the prototype's filled `rect` (14 of 24 units, radius 2) drawn at
/// 14 px, in the button's icon colour so a disabled Stop dims too.
class _StopGlyph extends StatelessWidget {
  const _StopGlyph();

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 14,
    child: Center(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: IconTheme.of(context).color,
          borderRadius: BorderRadius.circular(1.2),
        ),
        child: const SizedBox.square(dimension: 8.2),
      ),
    ),
  );
}

/// Steer the current turn, or queue after it.
class _WhenToggle extends StatelessWidget {
  const _WhenToggle({required this.when, required this.onChanged});
  final SendWhen when;
  final ValueChanged<SendWhen> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Segmented<SendWhen>(
      key: const ValueKey('when-toggle'),
      items: [
        SegmentedItem(SendWhen.steer, l10n.whenSteer),
        SegmentedItem(SendWhen.followUp, l10n.whenQueue),
      ],
      selected: when,
      onSelected: onChanged,
    );
  }
}

double _pendingMaxHeight(BuildContext context) {
  final available = composerAvailableHeight(context);
  return math.max(0.0, math.min(available / 3, available - 126));
}

String _compactPreview(String text, {int max = 120}) {
  final compact = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final runes = compact.runes;
  if (runes.length <= max) return compact;
  return '${String.fromCharCodes(runes.take(max)).trimRight()}...';
}

String _attachmentsPreview(List<PendingAttachment> attachments) {
  final names = [
    for (final attachment in attachments)
      if (attachment.name.trim().isNotEmpty) attachment.name.trim(),
  ];
  return _compactPreview(names.join(', '));
}

class _PendingBanners extends ConsumerWidget {
  const _PendingBanners({
    required this.sessionId,
    required this.uncertainSends,
    required this.checkingIds,
    required this.actions,
    required this.scrollController,
    required this.maxHeight,
  });

  final String sessionId;
  final List<UncertainSend> uncertainSends;
  final Set<String> checkingIds;
  final ComposerController actions;
  final ScrollController scrollController;
  final double maxHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canRestore = ref.watch(
      composerProvider(sessionId).select(
        (s) =>
            s.draft.isEmpty &&
            s.attachments.isEmpty &&
            !s.sending &&
            !s.preparing,
      ),
    );
    return ConstrainedBox(
      key: const ValueKey('composer-pending'),
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Scrollbar(
        controller: scrollController,
        thumbVisibility: uncertainSends.length > 1,
        child: SingleChildScrollView(
          key: const ValueKey('composer-pending-scroll'),
          controller: scrollController,
          primary: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final uncertain in uncertainSends)
                _Uncertain(
                  key: ValueKey('uncertain-${uncertain.commandId}'),
                  send: uncertain,
                  checking: checkingIds.contains(uncertain.commandId),
                  canRestore: canRestore,
                  actionKey: ValueKey('check-status-${uncertain.commandId}'),
                  onCheck: () => actions.checkStatus(uncertain.commandId),
                  onRestore: () => actions.restoreNotSent(uncertain.commandId),
                  onRemove: () => actions.removeNotSent(uncertain.commandId),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Uncertain extends StatelessWidget {
  const _Uncertain({
    super.key,
    required this.send,
    required this.checking,
    required this.canRestore,
    required this.onCheck,
    required this.onRestore,
    required this.onRemove,
    this.actionKey,
  });
  final UncertainSend send;
  final bool checking;
  final bool canRestore;
  final VoidCallback onCheck;
  final VoidCallback onRestore;
  final VoidCallback onRemove;
  final Key? actionKey;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = _compactPreview(send.text);
    final attachments = _attachmentsPreview(send.attachments);
    final notSent = send.notSent;
    final detailColor = colors[notSent ? 'status.danger' : 'text.warning'];
    final child = text.isEmpty && attachments.isEmpty && !notSent
        ? null
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (text.isNotEmpty)
                Text(
                  text,
                  key: ValueKey('pending-text-${send.commandId}'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              if (attachments.isNotEmpty)
                Padding(
                  padding: EdgeInsets.only(
                    top: text.isEmpty ? 0 : PircSpacing.stackXs,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        LucideIcons.paperclip,
                        size: PircSize.iconInline,
                        color: detailColor,
                      ),
                      const SizedBox(width: PircSpacing.stackXs),
                      Expanded(
                        child: Text(
                          attachments,
                          key: ValueKey(
                            'pending-attachments-${send.commandId}',
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              if (notSent && !canRestore)
                Padding(
                  padding: const EdgeInsets.only(top: PircSpacing.stackXs),
                  child: Text(
                    l10n.composerRestoreBlocked,
                    key: ValueKey('restore-blocked-${send.commandId}'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          );
    if (notSent) {
      return PircStatusBanner(
        kind: PircStatusBannerKind.danger,
        icon: const Icon(LucideIcons.circleAlert),
        message: l10n.sendNotSent,
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        actions: [
          TextButton(
            key: ValueKey('restore-not-sent-${send.commandId}'),
            onPressed: canRestore ? onRestore : null,
            child: Text(l10n.memoryRestore),
          ),
          TextButton(
            key: ValueKey('remove-not-sent-${send.commandId}'),
            onPressed: onRemove,
            child: Text(l10n.providersRemove),
          ),
        ],
        child: child,
      );
    }
    return PircStatusBanner(
      kind: PircStatusBannerKind.warning,
      icon: const Icon(LucideIcons.circleHelp),
      message: l10n.notSureArrived,
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      actions: [
        TextButton(
          key: actionKey,
          onPressed: checking ? null : onCheck,
          child: Text(l10n.checkStatus),
        ),
      ],
      child: child,
    );
  }
}
