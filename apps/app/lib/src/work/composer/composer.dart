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

  /// A local picker failure or refused files, shown with the accepted
  /// attachments until the next pick.
  String? _attachmentNotice;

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
    return showPircConfirmSheet(
      context,
      title: l10n.takeoverConfirm(holder),
      cancelLabel: l10n.cancel,
      confirmLabel: l10n.send,
      confirmKey: const Key('send-anyway'),
    );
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
            child: uncertain == null
                ? null
                : _Uncertain(checking: checking, onCheck: actions.checkStatus),
          ),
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
                        // `c-stop2`: a round secondary button (default D,
                        // E36). Stop and send coexist while running.
                        _StopAction(
                          visible: active || serverStopping,
                          enabled: online && !stopping,
                          tooltip: stopping
                              ? l10n.stateStopping
                              : l10n.stopWork,
                          onPressed: actions.stop,
                        ),
                        ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _text,
                          builder: (context, value, _) {
                            final canSend =
                                canSendBase &&
                                (value.text.trim().isNotEmpty ||
                                    attachments.isNotEmpty);
                            return _SendAction(
                              enabled: canSend,
                              sending: sending,
                              onPressed: () => actions.send(
                                runActive: active,
                                confirmTakeover: (name) =>
                                    _confirmTakeover(context, name),
                              ),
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
                            fixedSize: const Size.square(40),
                            minimumSize: const Size.square(40),
                            backgroundColor: colors['fill.hover'],
                            foregroundColor: colors['text.primary'],
                            disabledBackgroundColor: colors['fill.hover'],
                            disabledForegroundColor: visible
                                ? colors['text.faint']
                                : colors['text.primary'],
                          ),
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
  });

  final bool enabled;
  final bool sending;
  final VoidCallback onPressed;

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
          tooltip: l10n.send,
          style: IconButton.styleFrom(
            backgroundColor: bg,
            foregroundColor: fg,
            disabledBackgroundColor: bg,
            disabledForegroundColor: fg,
            animationDuration: Duration.zero,
          ),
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
    return PircStatusBanner(
      kind: PircStatusBannerKind.warning,
      icon: const Icon(LucideIcons.circleHelp),
      message: l10n.notSureArrived,
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      actions: [
        TextButton(
          onPressed: checking ? null : onCheck,
          child: Text(l10n.checkStatus),
        ),
      ],
    );
  }
}
