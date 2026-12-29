import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../../l10n/app_localizations.dart';
import '../../antigravity.dart';
import '../../claude_code.dart';
import '../../installed_program.dart';
import '../../composer/composer_drafts.dart';
import '../../composer/composer_input.dart';
import '../../composer/draft_storage.dart';
import '../../diagnostics/shown_error.dart';
import '../../expanded_draft.dart';
import '../../connection/connection.dart';
import '../../connection/data.dart';
import '../../connection/hints.dart';
import '../../platform/files.dart';
import '../composer/attachment_input.dart';
import '../composer/attachments.dart';
import '../composer/model_sheet.dart';
import '../composer/composer_controller.dart' show updateDrainingError;
import 'first_send_controller.dart';

export 'first_send_controller.dart' show newConversationKey;

/// A workspace the sheet offers, with why it cannot be picked.
class WorkspaceChoice {
  const WorkspaceChoice(this.workspace, {this.offline = false});
  final WorkspaceInfo workspace;

  /// Its host is not connected.
  final bool offline;
  bool get pickable => !offline && workspace.available && !workspace.deleting;
}

/// Workspaces grouped by host; offline hosts are listed but not pickable.
final workspaceChoicesProvider =
    Provider<AsyncValue<Map<String, List<WorkspaceChoice>>>>((ref) {
      final workspaces = ref.watch(workspacesProvider);
      final nodes = ref.watch(nodesProvider).value ?? const <NodeInfo>[];
      final online = {
        for (final node in nodes)
          if (node.online) node.id,
      };
      return workspaces.whenData((list) {
        final byHost = <String, List<WorkspaceChoice>>{};
        for (final workspace in list) {
          byHost
              .putIfAbsent(workspace.nodeId, () => [])
              .add(
                WorkspaceChoice(
                  workspace,
                  offline: !online.contains(workspace.nodeId),
                ),
              );
        }
        return byHost;
      });
    });

/// D2/D3: a draft with a workspace sheet. The first Send runs the first-send
/// flow; the conversation is not in the Work list until it is accepted.
class NewConversationScreen extends ConsumerStatefulWidget {
  const NewConversationScreen({super.key, this.showBack = true});
  final bool showBack;

  @override
  ConsumerState<NewConversationScreen> createState() =>
      _NewConversationScreenState();
}

class _NewConversationScreenState extends ConsumerState<NewConversationScreen> {
  late final ComposerDrafts _drafts;
  late int _draftEpoch;
  late final TextEditingController _text;
  final FocusNode _focusProbe = FocusNode(
    debugLabel: 'new-conversation-focus',
    canRequestFocus: false,
    skipTraversal: true,
  );
  bool _fieldFocused = false;
  bool _hasText = false;
  bool _showsExpand = false;
  double? _measureWidth;
  TextStyle? _measureStyle;
  TextScaler? _measureTextScaler;
  TextDirection? _measureDirection;
  String _lastText = '';
  bool _modelSheetOpen = false;
  WorkspaceInfo? _workspace;
  ModelInfo? _model;
  String? _thinking;

  /// A local picker failure or refused files, shown with the accepted
  /// attachments until the next pick.
  String? _attachmentNotice;

  List<PendingAttachment> get _attachments =>
      _drafts.attachments(newConversationKey) ?? const [];

  late final DraftStorage _storage;

  @override
  void initState() {
    super.initState();
    _storage = ref.read(draftStorageProvider);
    _drafts = ref.read(composerDraftsProvider);
    _draftEpoch = _drafts.epoch;
    final stored = _drafts.text(newConversationKey);
    TextEditingValue initial;
    if (stored != null) {
      initial = stored;
    } else {
      // Only what was typed: never the text of an earlier attempt, which the
      // typed one may have replaced.
      final text =
          ref.read(draftStorageProvider).read(newConversationDraftKey) ?? '';
      initial = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    _text = TextEditingController.fromValue(stored ?? initial);
    _hasText = _text.text.isNotEmpty;
    _lastText = _text.text;
    final workspace = _drafts.extra(newConversationKey, 'workspace');
    if (workspace is WorkspaceInfo) _workspace = workspace;
    final model = _drafts.extra(newConversationKey, 'model');
    if (model is ModelInfo) _model = model;
    final thinking = _drafts.extra(newConversationKey, 'thinking');
    if (thinking is String) _thinking = thinking;
    _text.addListener(_rememberText);
    _drafts.addListener(_onDraftsCleared);
    // A send that finished while this page was closed: its draft is gone, and
    // this is a new conversation again. An open one is asked about.
    scheduleMicrotask(() {
      if (!mounted) return;
      final actions = ref.read(firstSendProvider.notifier);
      switch (ref.read(firstSendProvider).phase) {
        case FirstSendPhase.done:
          actions.reset();
        case FirstSendPhase.uncertain:
          actions.checkStatus();
        default:
      }
    });
  }

  void _rememberText() {
    final value = _text.value;
    _drafts.setText(newConversationKey, value);
    final text = value.text;
    final textChanged = text != _lastText;
    if (textChanged) _lastText = text;
    final hasText = text.isNotEmpty;
    final showsExpand = textChanged ? _needsExpand(text) : _showsExpand;
    if (hasText == _hasText && showsExpand == _showsExpand) return;
    if (mounted) {
      setState(() {
        _hasText = hasText;
        _showsExpand = showsExpand;
      });
    } else {
      _hasText = hasText;
      _showsExpand = showsExpand;
    }
  }

  bool _needsExpand(String text) {
    final width = _measureWidth;
    final style = _measureStyle;
    final textScaler = _measureTextScaler;
    final direction = _measureDirection;
    if (text.isEmpty ||
        width == null ||
        style == null ||
        textScaler == null ||
        direction == null) {
      return false;
    }
    return draftVisualLineCount(
          text,
          style: style,
          maxWidth: width,
          textDirection: direction,
          textScaler: textScaler,
        ) >=
        expandedDraftLineThreshold;
  }

  void _onDraftsCleared() {
    // A receipt for another conversation also notifies this listener.
    if (!mounted || _draftEpoch == _drafts.epoch) return;
    _draftEpoch = _drafts.epoch;
    _text.value = TextEditingValue.empty;
    setState(() {
      _hasText = false;
      _showsExpand = false;
      _measureWidth = null;
      _measureStyle = null;
      _measureTextScaler = null;
      _measureDirection = null;
      _lastText = '';
      _workspace = null;
      _model = null;
      _thinking = null;
    });
  }

  @override
  void dispose() {
    _storage.flush();
    _drafts.removeListener(_onDraftsCleared);
    _text.removeListener(_rememberText);
    _text.dispose();
    _focusProbe.dispose();
    super.dispose();
  }

  void _onFieldFocusChanged(bool focused) {
    if (!mounted || focused == _fieldFocused) return;
    setState(() => _fieldFocused = focused);
  }

  bool get _canEdit {
    final phase = ref.read(firstSendProvider).phase;
    return phase != FirstSendPhase.sending &&
        phase != FirstSendPhase.uncertain &&
        phase != FirstSendPhase.refused;
  }

  FocusNode? get _fieldFocusNode {
    for (final node in _focusProbe.descendants) {
      if (node.canRequestFocus && !node.skipTraversal) return node;
    }
    return null;
  }

  Future<void> _expandDraft() async {
    if (!mounted || !_canEdit) return;
    _fieldFocusNode?.requestFocus();
    FocusManager.instance.applyFocusChangesIfNeeded();
    await showExpandedDraft(context, controller: _text, onChanged: _saveDraft);
  }

  /// The model the first send would use, when it cannot be used: the picked
  /// one, else the Gateway's default. Sending would be refused.
  ({String provider, String id, ModelGone why})? _goneModel(
    AsyncValue<ModelCatalog> value,
  ) {
    final catalog = readModels(value);
    if (catalog == null) return null;
    final provider = _model?.provider ?? catalog.defaultModel?.provider;
    final id = _model?.id ?? catalog.defaultModel?.id;
    final why = modelGone(provider, id, catalog.models);
    if (why == null || provider == null || id == null) return null;
    return (provider: provider, id: id, why: why);
  }

  /// Whether an installed program is chosen in place of a model.
  bool get _external =>
      installedProgramName(_model?.provider, _model?.id) != null;

  Future<void> _pickModel() async {
    final gone = _goneModel(ref.read(modelCatalogProvider));
    setState(() => _modelSheetOpen = true);
    try {
      await showModelSheet(
        context,
        provider: _model?.provider ?? gone?.provider,
        modelId: _model?.id ?? gone?.id,
        thinking: _thinking,
        programNode: _workspace?.nodeId,
        onModel: (model) {
          if (!mounted) return;
          // A level chosen before is fitted to what this model accepts.
          var thinking = _thinking;
          if (thinking != null &&
              installedProgramName(model.provider, model.id) == null) {
            thinking = thinkingLevelsFor(model).isEmpty
                ? null
                : fitThinkingToLevels(thinking, model.thinkingLevels);
          }
          setState(() {
            _model = model;
            _thinking = thinking;
          });
          _rememberExtra('model', model);
          _rememberExtra('thinking', thinking);
        },
        onThinking: (level) {
          if (!mounted) return;
          setState(() => _thinking = level);
          _rememberExtra('thinking', level);
        },
      );
    } finally {
      if (mounted) setState(() => _modelSheetOpen = false);
    }
  }

  Widget _expandDraftButton(BuildContext context, {required bool enabled}) {
    if (!_showsExpand) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    return SizedBox.square(
      dimension: PircSize.composerButton,
      child: IconButton(
        key: expandDraftButtonKey,
        tooltip: l10n.expandDraft,
        padding: EdgeInsets.zero,
        color: colors['text.secondary'],
        onPressed: enabled ? _expandDraft : null,
        icon: const Icon(LucideIcons.maximize2, size: 20),
      ),
    );
  }

  void _saveDraft(String text) {
    if (!mounted) return;
    ref.read(draftStorageProvider).writeTyped(newConversationDraftKey, text);
    setState(() {});
  }

  void _setAttachments(List<PendingAttachment> next) {
    _drafts.setAttachments(newConversationKey, next);
    setState(() {});
  }

  void _rememberExtra(String name, Object? value) {
    _drafts.setExtra(newConversationKey, name, value);
  }

  Future<void> _pickWorkspace() async {
    final picked = await showPircSheet<WorkspaceInfo>(
      context,
      showCloseButton: false,
      maxHeightRatio: 0.8,
      builder: (context) => const _WorkspaceSheet(),
    );
    if (picked != null && mounted) {
      setState(() => _workspace = picked);
      _rememberExtra('workspace', picked);
    }
  }

  Future<void> _send() async {
    final workspace = _workspace;
    if (workspace == null) return _pickWorkspace();
    await ref
        .read(firstSendProvider.notifier)
        .send(
          workspaceId: workspace.id,
          message: _text.text.trim(),
          model: _model,
          // An installed program chooses how much it thinks.
          thinking: _external ? null : _thinking,
          attachments: List.of(_attachments),
        );
  }

  /// "Edit message": the refused text becomes an ordinary draft again.
  Future<void> _editRefused() async {
    final message = ref.read(firstSendProvider).message;
    if (!await ref.read(firstSendProvider.notifier).giveUp() || !mounted) {
      return;
    }
    if (_text.text.isEmpty) _text.text = message;
    _saveDraft(_text.text);
  }

  Future<void> _discardRefused() async {
    final l10n = AppLocalizations.of(context);
    final sure = await showPircConfirmSheet(
      context,
      title: l10n.firstDiscardTitle,
      message: l10n.firstDiscardBody,
      cancelLabel: l10n.cancel,
      confirmLabel: l10n.firstDiscard,
      danger: true,
    );
    if (!sure || !mounted) return;
    if (!await ref.read(firstSendProvider.notifier).giveUp() || !mounted) {
      return;
    }
    _text.clear();
    _saveDraft('');
    _setAttachments(const []);
  }

  void _setAside() {
    final held = ref.read(firstSendProvider).sessionId != null;
    ref.read(firstSendProvider.notifier).setAside();
    if (!held) return;
    _text.clear();
    _setAttachments(const []);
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
      _setAttachments([..._attachments, ...pick.files]);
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
      _setAttachments([..._attachments, ...attachments.files]);
    }
    if (!mounted) return;
    setState(
      () => _attachmentNotice = refusedAttachmentMessage(
        AppLocalizations.of(context),
        attachments,
      ),
    );
  }

  /// The input takes dropped images on Android while it can be edited.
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
    final first = ref.watch(firstSendProvider);
    ref.listen(firstSendProvider, (_, next) {
      if (next.phase == FirstSendPhase.done && next.sessionId != null) {
        ref.read(firstSendProvider.notifier).reset();
        context.go(
          Uri(
            path: '/work',
            queryParameters: {'open': next.sessionId},
          ).toString(),
        );
      }
    });
    final files = ref.watch(filesPlatformProvider);
    final online =
        ref.watch(appConnectionStateProvider) == AppConnectionState.online;
    final busy = first.phase == FirstSendPhase.sending;
    final open =
        first.phase == FirstSendPhase.uncertain ||
        first.phase == FirstSendPhase.refused;
    final attachments = _attachments;
    final canSend =
        online &&
        !busy &&
        !open &&
        (_text.text.trim().isNotEmpty || attachments.isNotEmpty);
    final workspaceName =
        _workspace?.displayName ??
        ref
            .watch(workspacesProvider)
            .value
            ?.where((w) => w.id == first.workspaceId)
            .firstOrNull
            ?.displayName;
    final compactHeight = composerAvailableHeight(context) < 320;
    final status = _Status(
      state: first,
      onEdit: _editRefused,
      onDiscard: _discardRefused,
      onSetAside: _setAside,
    );
    // Asks the chosen folder's node once, so the model sheet knows whether to
    // offer Claude Code and Antigravity.
    final node = _workspace?.nodeId;
    if (node != null) {
      ref.watch(claudeCodeOfferedProvider(node));
      ref.watch(antigravityOfferedProvider(node));
    }
    final goneModel = _goneModel(ref.watch(modelCatalogProvider));
    return Scaffold(
      appBar: PircTopBar.appBar(
        leading: widget.showBack
            ? IconButton(
                tooltip: l10n.back,
                icon: const Icon(LucideIcons.chevronLeft),
                onPressed: () => context.go('/work'),
              )
            : null,
        title: l10n.newConversation,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            key: const Key('workspace-row'),
            dense: compactHeight,
            visualDensity: compactHeight ? VisualDensity.compact : null,
            contentPadding: compactHeight
                ? const EdgeInsets.symmetric(horizontal: 16)
                : null,
            minVerticalPadding: compactHeight ? 0 : null,
            minTileHeight: compactHeight ? PircSize.touchTargetMin : null,
            leading: const Icon(LucideIcons.folder),
            title: Text(workspaceName ?? l10n.pickWorkspace),
            subtitle: compactHeight || _workspace == null
                ? null
                : Text(_workspace!.nodeId),
            trailing: const Icon(LucideIcons.chevronDown),
            enabled: !busy && !open,
            onTap: _pickWorkspace,
          ),
          if (!compactHeight)
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(PircSpacing.stackXl),
                  child: status,
                ),
              ),
            )
          // A short window keeps the actions of a locked page within reach.
          else if (first.phase == FirstSendPhase.refused ||
              first.phase == FirstSendPhase.uncertain)
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(PircSpacing.stackMd),
                child: status,
              ),
            ),
          SafeArea(
            top: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_attachmentNotice != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: PircInlineNotice(
                      key: const ValueKey('new-conversation-attachment-notice'),
                      text: _attachmentNotice!,
                      actionLabel: l10n.retry,
                      actionKey: const ValueKey(
                        'new-conversation-attachment-retry',
                      ),
                      onAction: () => _attach(),
                    ),
                  ),
                _dropArea(
                  files,
                  enabled: !busy && !open,
                  child: Container(
                    margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    decoration: BoxDecoration(
                      color: colors['surface.input'],
                      borderRadius: BorderRadius.circular(PircRadius.panel),
                      boxShadow: Theme.of(
                        context,
                      ).extension<PircElevationTokens>()?.float,
                    ),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final canEdit = !busy && !open;
                        final expanded =
                            _fieldFocused ||
                            _hasText ||
                            attachments.isNotEmpty ||
                            _modelSheetOpen;
                        final singleRow = !expanded || compactHeight;
                        final fieldStyle =
                            Theme.of(context).textTheme.bodyLarge ??
                            PircType.bodyReading.style(
                              color: colors['text.primary'],
                            );
                        final fieldTextWidth = singleRow
                            ? math.max(
                                0.0,
                                constraints.maxWidth -
                                    6 -
                                    kMinInteractiveDimension -
                                    (expanded ? PircSize.composerButton : 0) -
                                    6 -
                                    kMinInteractiveDimension -
                                    6 -
                                    40,
                              )
                            : math.max(0.0, constraints.maxWidth - 40);
                        final direction = Directionality.of(context);
                        final textScaler = MediaQuery.textScalerOf(context);
                        if (_measureWidth != fieldTextWidth ||
                            _measureStyle != fieldStyle ||
                            _measureTextScaler != textScaler ||
                            _measureDirection != direction) {
                          _measureWidth = fieldTextWidth;
                          _measureStyle = fieldStyle;
                          _measureTextScaler = textScaler;
                          _measureDirection = direction;
                          _showsExpand = _needsExpand(_text.text);
                        }
                        final attachButton = IconButton(
                          tooltip: l10n.attach,
                          icon: const Icon(LucideIcons.plus),
                          onPressed: canEdit ? _attach : null,
                        );
                        final sendButton = IconButton.filled(
                          tooltip: l10n.send,
                          style: IconButton.styleFrom(
                            backgroundColor: colors['action.primary'],
                            foregroundColor: colors['action.onPrimary'],
                            disabledBackgroundColor: colors['surface.subtle'],
                            disabledForegroundColor: colors['text.faint'],
                          ),
                          onPressed: canSend ? _send : null,
                          icon: const Icon(LucideIcons.arrowUp),
                        );
                        final field = Focus(
                          focusNode: _focusProbe,
                          canRequestFocus: false,
                          skipTraversal: true,
                          includeSemantics: false,
                          onFocusChange: _onFieldFocusChanged,
                          child: Actions(
                            actions: pasteActions(
                              files: canEdit ? files : null,
                              onPick: _take,
                            ),
                            child: ComposerField(
                              hasAttachments: attachments.isNotEmpty,
                              fieldKey: const Key('new-conversation-field'),
                              controller: _text,
                              enabled: canEdit,
                              onChanged: _saveDraft,
                              onSubmit: () {
                                if (canSend) _send();
                              },
                              contentInsertionConfiguration: keyboardImages(
                                files: canEdit ? files : null,
                                onPick: _take,
                              ),
                              contextMenuBuilder: (context, editable) =>
                                  composerContextMenu(
                                    context,
                                    editable,
                                    files: canEdit ? files : null,
                                    onPick: _take,
                                  ),
                              decoration: InputDecoration(
                                hintText: l10n.composerHint,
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
                        );
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ComposerAttachmentRow(
                              attachments: attachments,
                              onDeleted: (id) => _setAttachments([
                                for (final a in attachments)
                                  if (a.id != id) a,
                              ]),
                            ),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Padding(
                                  padding: EdgeInsets.only(
                                    left: singleRow ? 6 : 0,
                                  ),
                                  child: singleRow
                                      ? attachButton
                                      : const SizedBox.shrink(),
                                ),
                                Expanded(child: field),
                                if (singleRow) ...[
                                  if (expanded)
                                    SizedBox(
                                      width: PircSize.composerButton,
                                      child: _expandDraftButton(
                                        context,
                                        enabled: canEdit,
                                      ),
                                    ),
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      left: 6,
                                      right: 6,
                                    ),
                                    child: sendButton,
                                  ),
                                ],
                              ],
                            ),
                            if (expanded && !singleRow)
                              SizedBox(
                                height: composerToolbarHeight,
                                child: Row(
                                  children: [
                                    const SizedBox(width: 6),
                                    attachButton,
                                    Expanded(
                                      child: Align(
                                        alignment: Alignment.centerLeft,
                                        child: TextButton(
                                          key: const Key(
                                            'new-conversation-model',
                                          ),
                                          onPressed: _pickModel,
                                          style: TextButton.styleFrom(
                                            backgroundColor:
                                                colors['fill.hover'],
                                            shape: const StadiumBorder(),
                                          ),
                                          child: Text(
                                            [
                                              if (goneModel != null)
                                                goneModelLabel(
                                                  l10n,
                                                  goneModel.why,
                                                  goneModel.id,
                                                )
                                              else
                                                _model?.name ??
                                                    l10n.modelDefault,
                                              if (_thinking != null &&
                                                  !_external)
                                                thinkingLabel(l10n, _thinking),
                                            ].join(' · '),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ),
                                    ),
                                    _expandDraftButton(
                                      context,
                                      enabled: canEdit,
                                    ),
                                    sendButton,
                                    const SizedBox(width: 6),
                                  ],
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// What became of the first send: sending, "Not sure it arrived" with
/// "Check status", refused with "Send again", or not sent.
class _Status extends ConsumerWidget {
  const _Status({
    required this.state,
    required this.onEdit,
    required this.onDiscard,
    required this.onSetAside,
  });
  final FirstSendState state;
  final VoidCallback onEdit;
  final VoidCallback onDiscard;
  final VoidCallback onSetAside;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final colors = PircColorTokens.of(context);
    final actions = ref.read(firstSendProvider.notifier);
    final (String? title, Widget? action) = switch (state.phase) {
      FirstSendPhase.idle || FirstSendPhase.done => (null, null),
      FirstSendPhase.sending => (l10n.firstSending, null),
      FirstSendPhase.uncertain => (
        l10n.notSureArrived,
        Wrap(
          alignment: WrapAlignment.center,
          spacing: PircSpacing.stackSm,
          runSpacing: PircSpacing.stackSm,
          children: [
            OutlinedButton(
              onPressed: actions.checkStatus,
              child: Text(l10n.checkStatus),
            ),
            TextButton(
              onPressed: onSetAside,
              child: Text(l10n.firstStartAnother),
            ),
          ],
        ),
      ),
      FirstSendPhase.refused => (
        l10n.firstRefused,
        Wrap(
          alignment: WrapAlignment.center,
          spacing: PircSpacing.stackSm,
          runSpacing: PircSpacing.stackSm,
          children: [
            if (state.commandId != null && state.sessionId != null)
              FilledButton(
                onPressed: actions.sendAgain,
                child: Text(l10n.sendAgain),
              ),
            OutlinedButton(onPressed: onEdit, child: Text(l10n.firstEdit)),
            TextButton(onPressed: onDiscard, child: Text(l10n.firstDiscard)),
          ],
        ),
      ),
      FirstSendPhase.notSent => (l10n.firstNotSent, null),
    };
    if (title == null) {
      return Text(l10n.newConversationEmpty, style: text.bodySmall);
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (state.phase == FirstSendPhase.sending)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: PircProgress(size: PircProgressSize.block),
          ),
        Text(title, style: text.titleSmall, textAlign: TextAlign.center),
        if (state.message.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              state.message,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: text.bodySmall,
              textAlign: TextAlign.center,
            ),
          ),
        if (state.upload case final upload?
            when state.phase == FirstSendPhase.sending)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              l10n.uploadingProgress(upload.name, upload.percent),
              style: text.bodySmall,
              textAlign: TextAlign.center,
            ),
          ),
        if (state.held)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              l10n.firstEarlierHeld,
              style: text.bodySmall,
              textAlign: TextAlign.center,
            ),
          ),
        if (state.error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              state.error == updateDrainingError
                  ? l10n.composerUpdateDraining
                  : claudeCodeRefusalText(l10n, state.error!) ??
                        antigravityRefusalText(l10n, state.error!) ??
                        state.error!,
              style: text.bodySmall?.copyWith(color: colors['status.danger']),
              textAlign: TextAlign.center,
            ),
          ),
        if (state.error != null)
          ...requestIdLines(state.errorId, textAlign: TextAlign.center),
        if (action != null)
          Padding(padding: const EdgeInsets.only(top: 12), child: action),
      ],
    );
  }
}

class _WorkspaceSheet extends ConsumerWidget {
  const _WorkspaceSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final choices = ref.watch(workspaceChoicesProvider);
    return SizedBox(
      key: const ValueKey<String>('workspace-sheet'),
      width: double.infinity,
      child: switch (choices) {
        AsyncValue(:final value?) when value.isEmpty => Padding(
          padding: const EdgeInsets.all(24),
          child: Text(l10n.noWorkspaces),
        ),
        AsyncValue(:final value?) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final MapEntry(key: host, value: list) in value.entries) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 4),
                child: Text(
                  list.first.offline ? l10n.hostOffline(host) : host,
                  style: text.labelMedium,
                ),
              ),
              for (final choice in list)
                ListTile(
                  enabled: choice.pickable,
                  leading: const Icon(LucideIcons.folder),
                  title: Text(choice.workspace.displayName),
                  subtitle: choice.pickable
                      ? null
                      : Text(
                          choice.offline
                              ? l10n.workspaceHostOffline
                              : l10n.workspaceUnavailable,
                        ),
                  onTap: () => Navigator.pop(context, choice.workspace),
                ),
            ],
          ],
        ),
        AsyncValue(:final error?) when error is! NotConnected => Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.listFailed),
              ...requestIdLines(shownRequestId(error)),
            ],
          ),
        ),
        _ => const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: PircProgress(size: PircProgressSize.block)),
        ),
      },
    );
  }
}
