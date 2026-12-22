import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../composer/composer_drafts.dart';
import '../composer/composer_input.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../conversation_search.dart';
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

/// The window height left above the live IME inset. The composer's own cap
/// reads the view metrics directly as well, because an ancestor may remove
/// the inset from the [MediaQuery] while the keyboard is still open.
double _availableHeight(BuildContext context) {
  final media = MediaQuery.of(context);
  final view = View.of(context);
  final ratio = view.devicePixelRatio;
  final rawHeight = ratio > 0
      ? view.physicalSize.height / ratio
      : media.size.height;
  final rawKeyboard = ratio > 0
      ? view.viewInsets.bottom / ratio
      : media.viewInsets.bottom;
  return rawHeight - math.max(rawKeyboard, media.viewInsets.bottom);
}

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
  String? _postError;

  /// The last send did not reach the Gateway; the draft stays in [_draft].
  bool _notSent = false;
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
    _draft = restored == null
        ? TextEditingController()
        : ComposerTextEditingController.fromValue(restored);
    _lastDraftText = _draft.text;
    _lastDraftComposing = _draft.value.composing;
    final targets = _drafts.extra(_draftKey, 'targets');
    if (targets is GroupTargets) _targets = targets;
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
    if ((targetsCleared && !_targets.isEmpty) ||
        (accountChanged && _mentionOpen)) {
      setState(() {
        if (targetsCleared) _targets = const GroupTargets();
        if (accountChanged) _mentionOpen = false;
      });
    }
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

  /// Sends the kept draft again (never automatically).
  Future<void> _retry() async {
    if (_posting) return;
    final controller = _draft;
    final body = controller.text.trim();
    if (body.isEmpty) return;
    final version = _draftVersion;
    final epoch = _drafts.epoch;
    if (await _send(body) &&
        mounted &&
        identical(_draft, controller) &&
        _draftVersion == version &&
        _drafts.epoch == epoch) {
      controller.clear();
    }
  }

  Future<bool> _send(String body) async {
    if (_posting) return false;
    _posting = true;
    final targets = _targets.within(_memberIds);
    final textVersion = _drafts.textVersion(_draftKey);
    final targetsVersion = _drafts.extraVersion(_draftKey, 'targets');
    if (_mentionOpen) ComposerOverlays.unregister(this);
    setState(() {
      _notSent = false;
      _postError = null;
      _refused = const [];
      _mentionOpen = false;
    });
    try {
      final posted = await _controller.post(
        body,
        mentions: targets.all ? const [] : targets.mentions,
        all: targets.all,
      );
      _drafts.clearTextIfVersion(_draftKey, textVersion);
      final targetsCleared = _drafts.clearExtraIfVersion(
        _draftKey,
        'targets',
        targetsVersion,
      );
      if (mounted) {
        setState(() {
          _refused = posted.refused;
          if (targetsCleared) _targets = const GroupTargets();
        });
      }
      return true;
    } on PircException catch (error) {
      if (mounted) {
        setState(() {
          if (notReachedGateway(error)) {
            _notSent = true;
          } else {
            _postError = error.message;
          }
        });
      }
      return false;
    } on NotConnected {
      if (mounted) setState(() => _notSent = true);
      return false;
    } finally {
      _posting = false;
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

    // A wrapping target row grows with every long member name. Keep it to
    // one compact scrolling line when the keyboard leaves little height or a
    // larger group would push the field off screen.
    final names = [
      if (targets.all) l10n.groupMentionAll,
      for (final id in targets.mentions) nameOf(id),
    ];
    final usableHeight = _availableHeight(context);
    final compactTargets = names.length > 3 || usableHeight < 480;
    final hint = names.isNotEmpty
        ? l10n.groupComposerTo(names.join(l10n.potListSeparator))
        : host != null
        ? l10n.groupComposerHint(host.name)
        : l10n.groupComposerHintNoHost;
    final notes = [
      ?_postError,
      for (final wake in _refused)
        l10n.threadRefused(
          potById(ref, wake.potId)?.name ?? wake.potId,
          wake.reason.isNotEmpty ? wake.reason : wake.code,
        ),
      if (!online && !_notSent) l10n.composerOffline,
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
        if (_notSent) NotSentNote(onRetry: _retry),
        ThreadComposer(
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
                  compact: compactTargets,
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
  if (names.isEmpty) return message.body;
  return TextSpan(
    children: [
      for (final name in names) ...[
        Bubble.mention(context, '@$name'),
        const TextSpan(text: ' '),
      ],
      TextSpan(text: message.body),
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
/// takes it out. When [compact] is true the pills scroll on one line so the
/// row keeps a single pill's height instead of wrapping.
class _TargetRow extends StatelessWidget {
  const _TargetRow({
    required this.targets,
    required this.onRemove,
    this.compact = false,
  });

  /// (pot ID or null for everyone, name).
  final List<(String?, String)> targets;
  final ValueChanged<String?> onRemove;
  final bool compact;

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
    if (compact) {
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
        PircSpacing.stackSm,
        PircSpacing.fieldPaddingInline,
        0,
      ),
      child: Wrap(
        spacing: PircSpacing.stackSm,
        runSpacing: PircSpacing.stackSm,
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
      button: true,
      label: l10n.groupTargetRemove(name),
      excludeSemantics: true,
      child: Material(
        color: colors['fill.hover'],
        shape: const StadiumBorder(),
        child: InkWell(
          key: ValueKey('group-target-${id ?? 'all'}'),
          customBorder: const StadiumBorder(),
          onTap: () => onRemove(id),
          child: Container(
            constraints: const BoxConstraints(minHeight: 30, maxWidth: 200),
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
                Icon(LucideIcons.x, size: 12, color: colors['text.muted']),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
