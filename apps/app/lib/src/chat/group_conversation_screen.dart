import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../connection/told_connection.dart';
import '../linked_text.dart';
import '../reason_words.dart';
import '../updates/held_sends.dart';
import '../work/composer/composer_controller.dart' show updateDrainingError;
import '../updates/update_plan.dart';
import '../../l10n/app_localizations.dart';
import '../composer/composer_drafts.dart';
import '../work/composer/attachments.dart';
import 'chat_files.dart';
import '../composer/composer_input.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../conversation_search.dart';
import '../diagnostics/shown_error.dart';
import '../platform/network_hint.dart';
import '../work/work_data.dart';
import 'chat_data.dart';
import 'chat_list_screen.dart';
import 'group_data.dart';
import 'not_sent.dart';
import 'pot_conversation_screen.dart';
import 'reply_presentation.dart';
import 'thread_cards.dart';
import 'thread_data.dart';
import 'thread_view.dart';

/// A group's conversation (E33): the header (the group's avatar, name and
/// members with the host; it opens the group's info), each pot's bubble
/// with its avatar and name (the host tagged), the user's on the right,
/// notices and cards as in a pot's conversation. The composer's @ opens
/// the members (E34) with their reach and budget, and "@all"; without a
/// mention the host answers. Opened by the group's thread ID.
class GroupConversationScreen extends ConsumerStatefulWidget {
  const GroupConversationScreen({
    super.key,
    required this.threadId,
    this.showBack = true,
  });

  final String threadId;

  /// False at 1200 and wider, where the list stays beside it.
  final bool showBack;

  @override
  ConsumerState<GroupConversationScreen> createState() =>
      _GroupConversationScreenState();
}

class _GroupConversationScreenState
    extends ConsumerState<GroupConversationScreen> {
  ShownError? _postError;

  /// The last send did not reach the Gateway; the draft stays in [_draft].
  bool _notSent = false;

  /// The message whose send answer was lost, with the draft version, body
  /// and targets it was sent with: sending that same draft again could
  /// duplicate it.
  UncertainDraft? _uncertain;

  /// A status check is reading the conversation again.
  bool _checking = false;
  late final ComposerDrafts _drafts;
  late final String _draftKey;
  late final TextEditingController _draft;
  int _draftEpoch = 0;
  int _draftVersion = 0;
  bool _posting = false;
  String _lastDraftText = '';
  TextRange _lastDraftComposing = TextRange.empty;
  List<RefusedWake> _refused = const [];
  GroupTargets _targets = const GroupTargets();
  bool _mentionOpen = false;
  Object? _callbacksThreadId;
  List<PotSummary>? _callbacksPots;
  List<String>? _callbacksThreadPots;
  String? _callbacksHostId;
  Locale? _callbacksLocale;
  Widget Function(ThreadMessage message)? _avatarOf;
  String? Function(ThreadMessage message)? _nameOf;
  String? Function(ThreadMessage message)? _hostLabelOf;
  Object Function(ThreadMessage message)? _mineTextOf;

  ThreadController get _controller =>
      ref.read(threadControllerProvider(widget.threadId).notifier);

  Widget _groupAvatar(ThreadMessage message) =>
      MessageAvatar(message: message, deletedName: '');

  /// The member pots' IDs, as last built (targets outside them are not
  /// shown and not sent).
  List<String> _memberIds = const [];

  @override
  void initState() {
    super.initState();
    _drafts = ref.read(composerDraftsProvider);
    _draftKey = 'group:${widget.threadId}';
    _draftEpoch = _drafts.epoch;
    final restored = _drafts.text(_draftKey);
    _draft = TextEditingController.fromValue(restored);
    _lastDraftText = _draft.text;
    _lastDraftComposing = _draft.value.composing;
    final targets = _drafts.extra(_draftKey, 'targets');
    if (targets is GroupTargets) _targets = targets;
    final storedUncertain = _drafts.extra(_draftKey, sendUncertainKey);
    if (storedUncertain is UncertainDraft &&
        _matchesUncertain(storedUncertain)) {
      _uncertain = storedUncertain;
    } else if (storedUncertain != null) {
      _drafts.setExtra(_draftKey, sendUncertainKey, null);
    }
    _draft.addListener(_rememberDraft);
    _drafts.addListener(_onDraftsChanged);
  }

  void _rememberDraft() {
    final value = _draft.value;
    if (value.text != _lastDraftText ||
        value.composing != _lastDraftComposing) {
      _lastDraftText = value.text;
      _lastDraftComposing = value.composing;
      _draftVersion++;
    }
    _drafts.setText(_draftKey, value);
    _syncUncertainFromDrafts();
    ref.read(heldSendsProvider.notifier).check(_draftKey);
  }

  static bool _sameTargetValues(
    GroupTargets targets,
    List<String> mentions,
    bool all,
  ) =>
      targets.all == all &&
      targets.mentions.length == mentions.length &&
      [
        for (var i = 0; i < targets.mentions.length; i++)
          targets.mentions[i] == mentions[i],
      ].every((same) => same);

  static bool _sameUncertainTargets(
    GroupTargets targets,
    UncertainDraft uncertain,
  ) => _sameTargetValues(targets, uncertain.mentions, uncertain.all);

  GroupTargets _storedTargets() {
    final stored = _drafts.extra(_draftKey, 'targets');
    return stored is GroupTargets ? stored : const GroupTargets();
  }

  bool _matchesUncertain(UncertainDraft uncertain) {
    final text = _drafts.text(_draftKey);
    return _drafts.epoch == uncertain.version.epoch &&
        _drafts.textVersion(_draftKey) == uncertain.version &&
        (text?.text.trim() ?? '') == uncertain.body &&
        listEquals(_drafts.attachmentIds(_draftKey), uncertain.files) &&
        _sameUncertainTargets(_storedTargets(), uncertain);
  }

  ChatFilesController get _files =>
      ref.read(chatFilesProvider(_draftKey).notifier);

  PendingSend? _currentPending() {
    final stored = _drafts.extra(_draftKey, sendPendingKey);
    if (stored is! PendingSend) return null;
    final text = _drafts.text(_draftKey);
    final targets = _storedTargets();
    return _drafts.epoch == stored.version.epoch &&
            _drafts.textVersion(_draftKey) == stored.version &&
            (text?.text.trim() ?? '') == stored.body &&
            listEquals(_drafts.attachmentIds(_draftKey), stored.files) &&
            _sameTargetValues(targets, stored.mentions, stored.all)
        ? stored
        : null;
  }

  void _clearPending(String token) {
    final stored = _drafts.extra(_draftKey, sendPendingKey);
    if (stored is PendingSend && stored.token == token) {
      _drafts.setExtra(_draftKey, sendPendingKey, null);
    }
  }

  /// Keeps [_uncertain] tied to the exact account draft and targets it was
  /// sent from. Any edit, target change, cleared draft or account change drops
  /// it instead of attaching it to a new draft.
  void _syncUncertainFromDrafts() {
    final stored = _drafts.extra(_draftKey, sendUncertainKey);
    final target = stored is UncertainDraft && _matchesUncertain(stored)
        ? stored
        : null;
    if (stored != null && target == null) {
      _drafts.setExtra(_draftKey, sendUncertainKey, null);
    }
    if (!mounted) return;
    if (!identical(_uncertain, target)) {
      setState(() => _uncertain = target);
    }
  }

  void _onDraftsChanged() {
    if (!mounted) return;
    final accountChanged = _drafts.epoch != _draftEpoch;
    _draftEpoch = _drafts.epoch;
    final textCleared = accountChanged || _drafts.text(_draftKey) == null;
    final targetsCleared =
        accountChanged || _drafts.extra(_draftKey, 'targets') == null;
    if (textCleared &&
        (_draft.value.text.isNotEmpty ||
            _draft.value.composing != TextRange.empty)) {
      _draft.value = TextEditingValue.empty;
    }
    if (accountChanged && _mentionOpen) ComposerOverlays.unregister(this);
    if (accountChanged) {
      if (_uncertain != null ||
          _notSent ||
          _postError != null ||
          _refused.isNotEmpty ||
          !_targets.isEmpty ||
          _mentionOpen) {
        setState(() {
          _uncertain = null;
          _notSent = false;
          _postError = null;
          _refused = const [];
          _targets = const GroupTargets();
          _mentionOpen = false;
        });
      }
      return;
    }
    if (targetsCleared && !_targets.isEmpty) {
      setState(() => _targets = const GroupTargets());
    }
    _syncUncertainFromDrafts();
  }

  void _saveTargets(GroupTargets targets) {
    _drafts.setExtra(_draftKey, 'targets', targets);
  }

  void _closeMention() {
    if (!_mentionOpen) return;
    ComposerOverlays.unregister(this);
    setState(() => _mentionOpen = false);
  }

  void _toggleMention() {
    if (_mentionOpen) {
      _closeMention();
      return;
    }
    setState(() => _mentionOpen = true);
    ComposerOverlays.register(this, _dismissMentionOverlay);
  }

  bool _dismissMentionOverlay() {
    if (!mounted || !_mentionOpen) return false;
    if (!TickerMode.valuesOf(context).enabled) return false;
    _closeMention();
    return true;
  }

  @override
  void dispose() {
    ComposerOverlays.unregister(this);
    _drafts.removeListener(_onDraftsChanged);
    _draft.removeListener(_rememberDraft);
    _draft.dispose();
    super.dispose();
  }

  /// Sends the kept draft again, only when the user asks for it by name:
  /// Retry after "Not sent", or Send again after "Not sure it arrived".
  Future<void> _retry() async {
    if (_posting) return;
    final controller = _draft;
    final body = controller.text.trim();
    if (body.isEmpty && _drafts.attachmentIds(_draftKey).isEmpty) return;
    final version = _draftVersion;
    final epoch = _drafts.epoch;
    if (await _send(body, retry: true) &&
        mounted &&
        identical(_draft, controller) &&
        _draftVersion == version &&
        _drafts.epoch == epoch) {
      controller.clear();
    }
  }

  /// Records an uncertain outcome against the exact draft/account/targets it
  /// was sent from, also when this screen was disposed in the meantime, so
  /// reopening it cannot post that draft again. A newer draft or another
  /// account is left untouched.
  void _recordUncertain(UncertainDraft uncertain) {
    if (!_matchesUncertain(uncertain)) {
      if (mounted && _drafts.epoch == uncertain.version.epoch) {
        unawaited(_checkStatus());
      }
      return;
    }
    _drafts.setExtra(_draftKey, sendUncertainKey, uncertain);
    if (!mounted) return;
    setState(() {
      _uncertain = uncertain;
      _notSent = false;
      _postError = null;
      _refused = const [];
    });
    unawaited(_checkStatus());
  }

  Future<bool> _send(String body, {bool retry = false}) async {
    if (_posting) return false;
    final targets = _targets.within(_memberIds);
    if (!retry && _uncertain != null && _matchesUncertain(_uncertain!)) {
      // The same draft whose answer was lost is not posted again by Send;
      // check the conversation instead.
      unawaited(_checkStatus());
      return false;
    }
    if (_currentPending() != null) {
      // The same draft/targets already have a POST on its way from this or an
      // earlier screen; never start a second one for it.
      return false;
    }
    if (!retry && knownOfflineBeforeSend(ref)) {
      // Known offline before sending: skip the transport call, so the
      // message provably never left. Retry is never held back by the hint.
      _drafts.setExtra(_draftKey, sendUncertainKey, null);
      if (_mentionOpen) ComposerOverlays.unregister(this);
      if (mounted) {
        setState(() {
          _notSent = true;
          _uncertain = null;
          _postError = null;
          _refused = const [];
          _mentionOpen = false;
        });
      }
      return false;
    }
    // A send by hand takes the place of a held one.
    ref.read(heldSendsProvider.notifier).cancel(_draftKey);
    _posting = true;
    final textVersion = _drafts.textVersion(_draftKey);
    final targetsVersion = _drafts.extraVersion(_draftKey, 'targets');
    final token = randomId();
    final files = _drafts.attachments(_draftKey) ?? const <PendingAttachment>[];
    final fileIds = [for (final file in files) file.id];
    final uploads = _files;
    // Nothing was posted while the files are on their way.
    var uploading = files.isNotEmpty;
    final pending = PendingSend(
      token: token,
      version: textVersion,
      body: body,
      files: fileIds,
      mentions: List.unmodifiable(targets.mentions),
      all: targets.all,
    );
    _drafts.setExtra(_draftKey, sendUncertainKey, null);
    _drafts.setExtra(_draftKey, sendPendingKey, pending);
    if (_mentionOpen) ComposerOverlays.unregister(this);
    if (mounted) {
      setState(() {
        _notSent = false;
        _uncertain = null;
        _postError = null;
        _refused = const [];
        _mentionOpen = false;
      });
    }
    try {
      final posted = await _controller.post(
        body,
        mentions: targets.all ? const [] : targets.mentions,
        all: targets.all,
        files: files.isEmpty
            ? null
            : (api, threadId) async {
                final ids = await uploads.send(api, threadId, files);
                uploading = false;
                return ids;
              },
      );
      _drafts.clearTextIfVersion(_draftKey, textVersion);
      uploads.sent(fileIds);
      final targetsCleared = _drafts.clearExtraIfVersion(
        _draftKey,
        'targets',
        targetsVersion,
      );
      if (mounted && _drafts.epoch == textVersion.epoch) {
        setState(() {
          _refused = posted.refused;
          if (targetsCleared) _targets = const GroupTargets();
        });
      }
      return true;
    } on PircException catch (error) {
      if (_drafts.epoch != textVersion.epoch) return false;
      if (error is ApiError &&
          error.code == updateDrainingError &&
          mounted &&
          ref.read(updatePlanFeatureProvider) &&
          _drafts.textVersion(_draftKey) == textVersion &&
          _drafts.extraVersion(_draftKey, 'targets') == targetsVersion) {
        _holdForUpdate(body, targets, textVersion, targetsVersion);
      } else if (uploading && error is TransportException) {
        if (mounted) setState(() => _notSent = true);
      } else if (!uploading && sendOutcomeUnknown(error)) {
        _recordUncertain(
          UncertainDraft(
            version: textVersion,
            body: body,
            files: fileIds,
            mentions: List.unmodifiable(targets.mentions),
            all: targets.all,
          ),
        );
      } else if (mounted) {
        setState(() => _postError = ShownError.of(error));
      }
      return false;
    } on TransferCancelled {
      // Nothing was sent: the message and its files stay.
      return false;
    } on NotConnected {
      if (mounted && _drafts.epoch == textVersion.epoch) {
        setState(() => _notSent = true);
      }
      return false;
    } finally {
      _clearPending(token);
      _posting = false;
    }
  }

  /// Keeps the message the update refused, to post it once when the update
  /// is over, also if this screen is closed by then.
  void _holdForUpdate(
    String body,
    GroupTargets targets,
    ComposerDraftVersion version,
    ComposerDraftVersion targetsVersion,
  ) {
    final drafts = _drafts;
    final key = _draftKey;
    final uploads = _files;
    final files = drafts.attachments(key) ?? const <PendingAttachment>[];
    final fileIds = drafts.attachmentIds(key);
    final threadId = widget.threadId;
    ref
        .read(heldSendsProvider.notifier)
        .hold(
          key,
          valid: () =>
              drafts.textVersion(key) == version &&
              listEquals(drafts.attachmentIds(key), fileIds) &&
              drafts.extraVersion(key, 'targets') == targetsVersion,
          send: (api) async {
            try {
              final posted = await postHeld(
                api,
                drafts: drafts,
                key: key,
                threadId: threadId,
                body: body,
                version: version,
                uploads: uploads,
                files: files,
                mentions: targets.all ? const [] : targets.mentions,
                all: targets.all,
                targetsVersion: targetsVersion,
              );
              if (posted == null || !mounted) return;
              setState(() {
                _refused = posted.refused;
                _targets = _storedTargets();
              });
              unawaited(_controller.refresh());
            } on PircException catch (error) {
              if (!mounted || drafts.textVersion(key) != version) return;
              if (error is ApiError && error.code == updateDrainingError) {
                _holdForUpdate(body, targets, version, targetsVersion);
              } else if (!sendOutcomeUnknown(error)) {
                setState(() => _postError = ShownError.of(error));
              }
            }
          },
        );
  }

  /// Reads the conversation again after an uncertain send; never sends the
  /// draft again. There is no receipt for thread messages, so the outcome
  /// stays undetermined until the user checks the conversation.
  Future<void> _checkStatus() async {
    if (_checking || !mounted) return;
    setState(() => _checking = true);
    try {
      await _controller.refresh();
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  void _pick(String? potId) {
    final next = _targets.pick(potId);
    if (_mentionOpen) ComposerOverlays.unregister(this);
    setState(() {
      _targets = next;
      _mentionOpen = false;
    });
    _saveTargets(next);
  }

  void _removeTarget(String? id) {
    final next = _targets.remove(id);
    setState(() => _targets = next);
    _saveTargets(next);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    // The members' names and states change with the pots.
    ref.listen(
      hintRevisionsProvider.select((r) => r['pots_changed'] ?? 0),
      (_, _) => _controller.refresh(),
    );
    // Keep the device's network hint current for known-offline sends.
    ref.watch(deviceOnlineProvider);
    // The files are part of the message an answer was lost for.
    ref.listen(
      chatFilesProvider(_draftKey).select((s) => s.files),
      (_, _) => _syncUncertainFromDrafts(),
    );
    final view = ref.watch(threadControllerProvider(widget.threadId));
    final thread = view.thread;
    final pots = ref.watch(potsProvider).value ?? const <PotSummary>[];
    final members = thread == null
        ? const <PotSummary>[]
        : groupMembers(thread, pots);
    final host = members.where((p) => p.id == thread?.hostPotId).firstOrNull;
    _memberIds = [for (final p in members) p.id];
    final targets = _targets.within(_memberIds);
    final online =
        ref.watch(appConnectionStateProvider) == AppConnectionState.online;
    String nameOf(String id) =>
        members.where((p) => p.id == id).firstOrNull?.name ?? '';
    final locale = Localizations.localeOf(context);
    final threadPots = thread?.pots;
    final hostId = thread?.hostPotId;
    if (_avatarOf == null ||
        _callbacksThreadId != thread?.id ||
        !identical(_callbacksPots, pots) ||
        !identical(_callbacksThreadPots, threadPots) ||
        _callbacksHostId != hostId ||
        _callbacksLocale != locale) {
      _callbacksThreadId = thread?.id;
      _callbacksPots = pots;
      _callbacksThreadPots = threadPots;
      _callbacksHostId = hostId;
      _callbacksLocale = locale;
      _avatarOf = _groupAvatar;
      final potNames = {for (final pot in pots) pot.id: pot.name};
      final hostTag = l10n.groupHostTag;
      String? nameOfMessage(ThreadMessage message) => message.authorDeleted
          ? message.authorName
          : potNames[message.authorId] ?? message.authorName;
      _nameOf = nameOfMessage;
      _hostLabelOf = (message) =>
          !message.authorDeleted &&
              message.authorId != null &&
              message.authorId == hostId
          ? hostTag
          : null;
      _mineTextOf = (message) => mentionText(context, message, nameOf);
    }

    final Widget list;
    if (!view.loaded) {
      list = view.error == null || view.error is NotConnected
          ? const Center(child: PircProgress(size: PircProgressSize.block))
          : Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  Text(l10n.threadFailed),
                  ...requestIdLines(shownRequestId(view.error)),
                  OutlinedButton(
                    onPressed: _controller.refresh,
                    child: Text(l10n.retry),
                  ),
                ],
              ),
            );
    } else {
      list = ThreadMessageList(
        view: view,
        replies: TickerMode.valuesOf(context).enabled
            ? watchReplies(
                ref,
                view,
                l10n,
                (id) =>
                    pots.where((pot) => pot.id == id).firstOrNull?.name ?? id,
              )
            : const ReplyPresentation(),
        avatarOf: _avatarOf!,
        nameOf: _nameOf,
        hostLabelOf: _hostLabelOf,
        mineTextOf: _mineTextOf,
        onLoadOlder: _controller.loadOlder,
        onNewestShown: _controller.markNewestRead,
        onTakeBack: _controller.takeBack,
      );
    }

    final full = watchFullPots(ref, [for (final p in members) p.id]);
    final popover = MentionPopover<String?>(
      key: const ValueKey('group-mentions'),
      header: l10n.groupMentionHeader,
      semanticLabel: l10n.groupMentionLabel,
      onSelected: _pick,
      options: [
        for (final pot in members)
          MentionOption(
            value: pot.id,
            avatar: PotAvatar(
              pot: pot,
              size: AvatarSize.md,
              surface: PotSurface.group,
            ),
            name: pot.name,
            detail: potReachBudgetLine(l10n, pot, full[pot.id]),
            hostLabel: pot.id == thread?.hostPotId ? l10n.groupHostTag : null,
          ),
        MentionOption(
          value: null,
          avatar: const _EveryoneAvatar(),
          name: l10n.groupMentionAll,
          detail: l10n.groupMentionAllWarning,
        ),
      ],
    );

    final names = [
      if (targets.all) l10n.groupMentionAll,
      for (final id in targets.mentions) nameOf(id),
    ];
    final hint = names.isNotEmpty
        ? l10n.groupComposerTo(names.join(l10n.potListSeparator))
        : host != null
        ? l10n.groupComposerHint(host.name)
        : l10n.groupComposerHintNoHost;
    final notes = [
      ?_postError?.text,
      for (final wake in _refused)
        l10n.threadRefused(
          potById(ref, wake.potId)?.name ?? wake.potId,
          wake.reason.isNotEmpty
              ? replyReason(l10n, wake.reason, code: wake.code)
              : wake.code,
        ),
      if (!online &&
          connectionMissingTold(ref) &&
          !_notSent &&
          _uncertain == null)
        l10n.composerOffline,
    ];
    final bottom = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final note in notes)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              note,
              style: TextStyle(
                fontSize: PircType.caption.size,
                height: 18 / PircType.caption.size,
                color: note == l10n.composerOffline
                    ? colors['text.muted']
                    : colors['status.danger'],
              ),
            ),
          ),
        ...requestIdLines(
          _postError?.requestId,
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
        ),
        if (_uncertain != null)
          SendUncertainNote(
            checking: _checking,
            onCheck: _checkStatus,
            onSendAgain: _retry,
          ),
        if (_notSent) NotSentNote(onRetry: _retry),
        if (ref.watch(
          heldSendsProvider.select((keys) => keys.contains(_draftKey)),
        ))
          HeldSendNote(
            onCancel: () =>
                ref.read(heldSendsProvider.notifier).cancel(_draftKey),
          ),
        ChatComposer(
          draftKey: _draftKey,
          hint: hint,
          controller: _draft,
          // Typing and sending stay possible while offline: a send that
          // cannot reach the Gateway keeps the draft and says "Not sent".
          enabled: view.loaded,
          onSend: _send,
          above: targets.isEmpty
              ? null
              : _TargetRow(
                  targets: [
                    if (targets.all) (null, l10n.groupMentionAll),
                    for (final id in targets.mentions) (id, nameOf(id)),
                  ],
                  onRemove: _removeTarget,
                ),
          tools: [
            Semantics(
              expanded: _mentionOpen,
              child: SizedBox.square(
                dimension: PircSize.composerButton,
                child: IconButton(
                  key: const ValueKey('group-mention'),
                  tooltip: l10n.groupMention,
                  padding: EdgeInsets.zero,
                  color: colors['text.secondary'],
                  onPressed: view.loaded && members.isNotEmpty
                      ? _toggleMention
                      : null,
                  icon: const Icon(LucideIcons.atSign, size: 21),
                ),
              ),
            ),
          ],
        ),
      ],
    );

    final memberLine = [
      l10n.chatAuthorYou,
      for (final pot in members)
        pot.id == thread?.hostPotId ? l10n.groupMemberHost(pot.name) : pot.name,
    ].join(l10n.potListSeparator);
    final openInfo = thread == null
        ? null
        : () => context.go(groupInfoLocation(thread.id));
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _closeMention,
      },
      child: Scaffold(
        backgroundColor: colors['surface.page'],
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ThreadHeader(
              onSearch: view.loaded
                  ? ref
                        .watch(
                          conversationSearchProvider('chat:${widget.threadId}'),
                        )
                        .open
                  : null,
              avatar: thread == null
                  ? const SizedBox.square(dimension: 36)
                  : GroupThreadAvatar.of(
                      thread,
                      members: members,
                      size: AvatarSize.md,
                    ),
              name: thread?.name ?? '',
              line: thread == null ? '' : memberLine,
              showBack: widget.showBack,
              onOpen: openInfo,
              openTooltip: l10n.groupInfo,
            ),
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: ThreadSearch(
                      chatKey: widget.threadId,
                      messages: view.messages,
                      child: list,
                    ),
                  ),
                  if (_mentionOpen) ...[
                    Positioned.fill(
                      child: GestureDetector(
                        key: const ValueKey('group-mentions-barrier'),
                        behavior: HitTestBehavior.opaque,
                        onTap: _closeMention,
                      ),
                    ),
                    Positioned(left: 12, right: 12, bottom: 0, child: popover),
                  ],
                ],
              ),
            ),
            SafeArea(top: false, child: bottom),
          ],
        ),
      ),
    );
  }
}

/// The text of the user's bubble in a group: the mentions (`e-at`, or
/// "@Everyone") in front of the body.
Object mentionText(
  BuildContext context,
  ThreadMessage message,
  String Function(String potId) nameOf,
) {
  final names = [
    if (message.all) AppLocalizations.of(context).groupMentionAll,
    for (final id in message.mentions)
      if (nameOf(id).isNotEmpty) nameOf(id),
  ];
  final body = linkedText(context, message.words);
  if (names.isEmpty) return body;
  return TextSpan(
    children: [
      for (final name in names) ...[
        Bubble.mention(context, '@$name'),
        const TextSpan(text: ' '),
      ],
      body is InlineSpan ? body : TextSpan(text: message.words),
    ],
  );
}

/// "@all"'s avatar: the neutral fill with the people icon.
class _EveryoneAvatar extends StatelessWidget {
  const _EveryoneAvatar();

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: colors['fill.hoverStrong'],
        shape: BoxShape.circle,
      ),
      child: Icon(LucideIcons.users, size: 20, color: colors['text.secondary']),
    );
  }
}

/// `d-targetrow`: "To" and a pill (`d-target`) per target; tapping one
/// takes it out. On short windows the pills scroll on one line.
class _TargetRow extends StatelessWidget {
  const _TargetRow({required this.targets, required this.onRemove});

  /// (pot ID or null for everyone, name).
  final List<(String?, String)> targets;
  final ValueChanged<String?> onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final label = Text(
      l10n.groupTargetTo,
      style: TextStyle(
        fontSize: PircType.caption.size,
        height: 18 / PircType.caption.size,
        color: colors['text.muted'],
      ),
    );
    final pills = [
      for (final (id, name) in targets)
        _TargetPill(id: id, name: name, onRemove: onRemove),
    ];
    if (targets.length > 3 || composerAvailableHeight(context) < 480) {
      return Padding(
        key: const ValueKey('group-targets'),
        padding: const EdgeInsets.symmetric(
          horizontal: PircSpacing.fieldPaddingInline,
        ),
        child: Row(
          children: [
            label,
            const SizedBox(width: PircSpacing.stackSm),
            Expanded(
              child: SingleChildScrollView(
                key: const ValueKey('group-targets-scroll'),
                scrollDirection: Axis.horizontal,
                child: Row(spacing: PircSpacing.stackSm, children: pills),
              ),
            ),
          ],
        ),
      );
    }
    return Padding(
      key: const ValueKey('group-targets'),
      padding: const EdgeInsets.fromLTRB(
        PircSpacing.fieldPaddingInline,
        // A pill's touch area holds the rest of the gap above it.
        1,
        PircSpacing.fieldPaddingInline,
        0,
      ),
      child: Wrap(
        spacing: PircSpacing.stackSm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [label, ...pills],
      ),
    );
  }
}

class _TargetPill extends StatelessWidget {
  const _TargetPill({
    required this.id,
    required this.name,
    required this.onRemove,
  });

  final String? id;
  final String name;
  final ValueChanged<String?> onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    return Semantics(
      container: true,
      button: true,
      label: l10n.groupTargetRemove(name),
      onTap: () => onRemove(id),
      excludeSemantics: true,
      // The pill is 30 high; 44 of its row take a touch.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onRemove(id),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: PircSize.touchTargetMin),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Material(
              color: colors['fill.hover'],
              shape: const StadiumBorder(),
              child: InkWell(
                key: ValueKey('group-target-${id ?? 'all'}'),
                customBorder: const StadiumBorder(),
                onTap: () => onRemove(id),
                child: Container(
                  constraints: const BoxConstraints(
                    minHeight: 30,
                    maxWidth: 200,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: PircSpacing.tooltipPaddingInline,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: PircSpacing.stackXs,
                    children: [
                      Flexible(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: PircType.caption.size,
                            fontWeight: FontWeight.w500,
                            color: colors['text.primary'],
                          ),
                        ),
                      ),
                      Icon(
                        LucideIcons.x,
                        size: 12,
                        color: colors['text.muted'],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
