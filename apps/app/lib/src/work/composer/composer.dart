import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../../l10n/app_localizations.dart';
import '../../composer/composer_drafts.dart';
import '../../composer/composer_input.dart';
import '../../connection/connection.dart';
import '../../connection/hints.dart';
import '../../platform/files.dart';
import '../session_controller.dart';
import 'attachment_input.dart';
import 'attachments.dart';
import 'composer_controller.dart';
import 'dock.dart';
import 'model_sheet.dart';

/// Runs in these states take `steer`/`follow_up` and show "Stop this work".
bool runActive(SessionState state) =>
    const {'queued', 'running', 'waiting_input'}.contains(state.run?.status);

/// The composer of an open session (`c-composer`), with the dock above it.
class SessionComposer extends ConsumerStatefulWidget {
  const SessionComposer({
    super.key,
    required this.sessionId,
    required this.view,
    this.messagesAllowed = true,
    this.lockedHint,
  });

  final String sessionId;
  final SessionView view;

  /// False while a pot coordinates the work: only Stop (and answers to
  /// questions, in their cards) remain.
  final bool messagesAllowed;

  /// The hint shown when messages are not allowed.
  final String? lockedHint;

  @override
  ConsumerState<SessionComposer> createState() => _SessionComposerState();
}

class _SessionComposerState extends ConsumerState<SessionComposer> {
  late final ComposerDrafts _drafts;
  late final TextEditingController _text;

  @override
  void initState() {
    super.initState();
    _drafts = ref.read(composerDraftsProvider);
    final draft = ref.read(composerProvider(widget.sessionId)).draft;
    final stored = _drafts.text(widget.sessionId);
    _text = stored != null && stored.text == draft
        ? ComposerTextEditingController.fromValue(stored)
        : TextEditingController(text: draft);
    _text.addListener(_rememberText);
  }

  void _rememberText() {
    _drafts.setText(widget.sessionId, _text.value);
  }

  @override
  void dispose() {
    _text.removeListener(_rememberText);
    _text.dispose();
    super.dispose();
  }

  /// Desktop Enter sends when the same rules as the button allow it, and
  /// never inserts a newline by accident.
  void _submitFromKeyboard() {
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
        state.uncertain == null &&
        (state.draft.trim().isNotEmpty || state.attachments.isNotEmpty);
    if (!canSend) return;
    ref
        .read(composerProvider(widget.sessionId).notifier)
        .send(
          runActive: active,
          confirmTakeover: (name) => _confirmTakeover(context, name),
        );
  }

  Future<bool> _confirmTakeover(BuildContext context, String name) async {
    final l10n = AppLocalizations.of(context);
    final holder = name.isEmpty ? l10n.anotherDevice : name;
    final send = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.takeoverConfirm(holder)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const Key('send-anyway'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.send),
          ),
        ],
      ),
    );
    return send == true;
  }

  Future<void> _attach() async {
    final pick = await pickAttachments(context, ref);
    if (pick == null || !mounted) return;
    ref.read(composerProvider(widget.sessionId).notifier).addAttachments(pick);
  }

  /// Images pasted or dropped onto the composer.
  void _take(FilePick pick) {
    final attachments = AttachmentPick.from(pick);
    ref
        .read(composerProvider(widget.sessionId).notifier)
        .addAttachments(attachments);
    showRefusedAttachments(
      ScaffoldMessenger.maybeOf(context),
      AppLocalizations.of(context),
      attachments,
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
    final elevation = Theme.of(context).extension<PircElevationTokens>();
    final files = ref.watch(filesPlatformProvider);
    final (
      attachments,
      sendWhen,
      sending,
      stopRequested,
      uncertain,
      checking,
      error,
    ) = ref.watch(
      composerProvider(widget.sessionId).select(
        (s) => (
          s.attachments,
          s.when,
          s.sending,
          s.stopRequested,
          s.uncertain,
          s.checking,
          s.error,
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
    final canSendBase = canWrite && !stopping && !sending && uncertain == null;
    final hint = !widget.messagesAllowed
        ? widget.lockedHint ?? l10n.composerLocked
        : !online
        ? l10n.composerOffline
        : stopping
        ? l10n.stateStopping
        : l10n.composerHint;
    final model = currentModel(
      ref.watch(modelsProvider).value ?? const [],
      state.selectedModelProvider,
      state.selectedModelId,
    );
    final errorText = switch (error) {
      null => null,
      'rejected' => l10n.commandRejected,
      'stale_environment' => l10n.staleEnvironment,
      updateDrainingError => l10n.composerUpdateDraining,
      final message => message,
    };
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ComposerDock(state: state),
          if (uncertain != null)
            _Uncertain(checking: checking, onCheck: actions.checkStatus),
          if (errorText != null)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: PircSpacing.stackXs,
              ),
              child: Text(
                errorText,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors['status.danger']),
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
              decoration: BoxDecoration(
                color: colors['surface.input'],
                borderRadius: BorderRadius.circular(PircRadius.panel),
                boxShadow: elevation?.float,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ComposerAttachmentRow(
                    attachments: attachments,
                    onDeleted: actions.removeAttachment,
                  ),
                  Actions(
                    actions: pasteActions(
                      files: canWrite ? files : null,
                      onPick: _take,
                    ),
                    child: ComposerField(
                      fieldKey: const Key('composer-field'),
                      controller: _text,
                      enabled: canWrite,
                      onChanged: actions.setDraft,
                      onSubmit: _submitFromKeyboard,
                      contentInsertionConfiguration: keyboardImages(
                        files: canWrite ? files : null,
                        onPick: _take,
                      ),
                      contextMenuBuilder: (context, editable) =>
                          composerContextMenu(
                            context,
                            editable,
                            files: canWrite ? files : null,
                            onPick: _take,
                          ),
                      decoration: InputDecoration(
                        hintText: hint,
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        disabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        errorBorder: InputBorder.none,
                        focusedErrorBorder: InputBorder.none,
                        contentPadding: const EdgeInsets.fromLTRB(
                          20,
                          16,
                          20,
                          8,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 52,
                    child: Row(
                      children: [
                        const SizedBox(width: 6),
                        // The left group takes the room the buttons leave.
                        // The steer/queue toggle keeps its size beside + when
                        // it fits and scales down when it does not; the model
                        // button keeps readable room beside the toggle at
                        // phone widths instead of collapsing to an empty pill.
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, box) {
                              final tight =
                                  active &&
                                  canWrite &&
                                  !stopping &&
                                  box.maxWidth < 300;
                              return Row(
                                children: [
                                  IconButton(
                                    tooltip: l10n.attach,
                                    icon: const Icon(LucideIcons.plus),
                                    onPressed: canWrite ? _attach : null,
                                  ),
                                  Flexible(
                                    child: TextButton(
                                      key: const Key('model-button'),
                                      onPressed: canCommand
                                          ? () => showModelSheet(
                                              context,
                                              provider:
                                                  state.selectedModelProvider,
                                              modelId: state.selectedModelId,
                                              thinking: state.thinkingLevel,
                                              onModel: actions.changeModel,
                                              onThinking: actions.setThinking,
                                            )
                                          : null,
                                      style: TextButton.styleFrom(
                                        backgroundColor: colors['fill.hover'],
                                        shape: const StadiumBorder(),
                                        padding: tight
                                            ? const EdgeInsets.symmetric(
                                                horizontal: PircSpacing.stackMd,
                                              )
                                            : null,
                                      ),
                                      child: Text(
                                        [
                                          model?.name ??
                                              state.selectedModelId ??
                                              l10n.modelDefault,
                                          if (state.thinkingLevel != null)
                                            thinkingLabel(
                                              l10n,
                                              state.thinkingLevel,
                                            ),
                                        ].join(' · '),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                  if (active && canWrite && !stopping) ...[
                                    const SizedBox(width: 4),
                                    ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxWidth:
                                            (box.maxWidth -
                                                    52 -
                                                    (tight ? 80 : 0))
                                                .clamp(0.0, double.infinity),
                                      ),
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: _WhenToggle(
                                          when: sendWhen,
                                          onChanged: actions.setWhen,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              );
                            },
                          ),
                        ),
                        // `c-stop2`: a round secondary button (default D, E36).
                        if (active || serverStopping) ...[
                          IconButton(
                            key: const Key('stop-button'),
                            tooltip: stopping
                                ? l10n.stateStopping
                                : l10n.stopWork,
                            style: IconButton.styleFrom(
                              fixedSize: const Size.square(40),
                              minimumSize: const Size.square(40),
                              backgroundColor: colors['fill.hover'],
                              foregroundColor: colors['text.primary'],
                              disabledBackgroundColor: colors['fill.hover'],
                              disabledForegroundColor: colors['text.faint'],
                            ),
                            onPressed: online && !stopping
                                ? actions.stop
                                : null,
                            icon: const _StopGlyph(),
                          ),
                          const SizedBox(width: 4),
                        ],
                        ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _text,
                          builder: (context, value, _) {
                            final canSend =
                                canSendBase &&
                                (value.text.trim().isNotEmpty ||
                                    attachments.isNotEmpty);
                            return IconButton.filled(
                              tooltip: l10n.send,
                              style: IconButton.styleFrom(
                                backgroundColor: colors['action.primary'],
                                foregroundColor: colors['action.onPrimary'],
                                disabledBackgroundColor:
                                    colors['surface.subtle'],
                                disabledForegroundColor: colors['text.faint'],
                              ),
                              onPressed: canSend
                                  ? () => actions.send(
                                      runActive: active,
                                      confirmTakeover: (name) =>
                                          _confirmTakeover(context, name),
                                    )
                                  : null,
                              icon: sending
                                  ? const SizedBox.square(
                                      dimension: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(LucideIcons.arrowUp),
                            );
                          },
                        ),
                        const SizedBox(width: 6),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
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
    return SegmentedButton<SendWhen>(
      showSelectedIcon: false,
      style: const ButtonStyle(visualDensity: VisualDensity.compact),
      segments: [
        ButtonSegment(value: SendWhen.steer, label: Text(l10n.whenSteer)),
        ButtonSegment(value: SendWhen.followUp, label: Text(l10n.whenQueue)),
      ],
      selected: {when},
      onSelectionChanged: (value) => onChanged(value.single),
    );
  }
}

class _Uncertain extends StatelessWidget {
  const _Uncertain({required this.checking, required this.onCheck});
  final bool checking;
  final VoidCallback onCheck;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: colors['status.warningSoft'],
        borderRadius: BorderRadius.circular(PircRadius.md),
      ),
      child: Row(
        children: [
          Icon(LucideIcons.circleHelp, size: 16, color: colors['text.warning']),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l10n.notSureArrived,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: colors['text.warning']),
            ),
          ),
          TextButton(
            onPressed: checking ? null : onCheck,
            child: Text(l10n.checkStatus),
          ),
        ],
      ),
    );
  }
}
