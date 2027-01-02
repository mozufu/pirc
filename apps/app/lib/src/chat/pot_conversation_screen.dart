import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../connection/told_connection.dart';
import '../reason_words.dart';
import '../updates/held_sends.dart';
import '../work/composer/composer_controller.dart' show updateDrainingError;
import '../updates/update_plan.dart';
import '../diagnostics/shown_error.dart';
import '../../l10n/app_localizations.dart';
import '../composer/composer_drafts.dart';
import '../work/composer/attachments.dart';
import 'chat_files.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../conversation_search.dart';
import '../format.dart';
import '../platform/network_hint.dart';
import '../work/work_data.dart';
import 'chat_data.dart';
import 'chat_list_screen.dart';
import 'effect_sheet.dart';
import 'not_sent.dart';
import 'pot_sign.dart';
import 'reply_presentation.dart';
import 'thread_cards.dart';
import 'thread_data.dart';
import 'thread_replies.dart';
import 'thread_view.dart';

/// A pot's conversation (E11): its direct thread with the header (avatar,
/// name, status; it opens the profile), the messages and cards, and the
/// composer. Opened by `pot:<id>`, or by a direct thread's ID (a deleted
/// pot's old thread, read-only). Any other thread (a group, a pot DM)
/// shows what [otherThread] builds for it once the thread is read.
class PotConversationScreen extends ConsumerStatefulWidget {
  const PotConversationScreen({
    super.key,
    required this.chatKey,
    this.showBack = true,
    this.otherThread,
  });

  /// `pot:<id>` or a thread ID.
  final String chatKey;

  /// False at 1200 and wider, where the list stays beside it.
  final bool showBack;
  final Widget Function(BuildContext context, PotThread thread)? otherThread;

  @override
  ConsumerState<PotConversationScreen> createState() =>
      _PotConversationScreenState();
}

class _PotConversationScreenState extends ConsumerState<PotConversationScreen> {
  ShownError? _postError;

  /// The last send did not reach the Gateway; the draft stays in [_draft].
  bool _notSent = false;

  /// The message whose send answer was lost, with the draft version and body
  /// it was sent with: sending that same draft again could duplicate it.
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
  String? _avatarName;
  int? _avatarColor;
  Widget Function(ThreadMessage message)? _avatarOf;

  ThreadController get _controller =>
      ref.read(threadControllerProvider(widget.chatKey).notifier);

  @override
  void initState() {
    super.initState();
    _drafts = ref.read(composerDraftsProvider);
    _draftKey = 'pot:${widget.chatKey}';
    _draftEpoch = _drafts.epoch;
    final restored = _drafts.text(_draftKey);
    _draft = TextEditingController.fromValue(restored);
    final storedUncertain = _drafts.extra(_draftKey, sendUncertainKey);
    if (storedUncertain is UncertainDraft &&
        _matchesUncertain(storedUncertain)) {
      _uncertain = storedUncertain;
    } else if (storedUncertain != null) {
      _drafts.setExtra(_draftKey, sendUncertainKey, null);
    }
    _lastDraftText = _draft.text;
    _lastDraftComposing = _draft.value.composing;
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

  bool _matchesUncertain(UncertainDraft uncertain) {
    final text = _drafts.text(_draftKey);
    return _drafts.epoch == uncertain.version.epoch &&
        _drafts.textVersion(_draftKey) == uncertain.version &&
        (text?.text.trim() ?? '') == uncertain.body &&
        listEquals(_drafts.attachmentIds(_draftKey), uncertain.files);
  }

  ChatFilesController get _files =>
      ref.read(chatFilesProvider(_draftKey).notifier);

  PendingSend? _currentPending() {
    final stored = _drafts.extra(_draftKey, sendPendingKey);
    if (stored is! PendingSend) return null;
    final text = _drafts.text(_draftKey);
    return _drafts.epoch == stored.version.epoch &&
            _drafts.textVersion(_draftKey) == stored.version &&
            (text?.text.trim() ?? '') == stored.body &&
            listEquals(_drafts.attachmentIds(_draftKey), stored.files)
        ? stored
        : null;
  }

  void _clearPending(String token) {
    final stored = _drafts.extra(_draftKey, sendPendingKey);
    if (stored is PendingSend && stored.token == token) {
      _drafts.setExtra(_draftKey, sendPendingKey, null);
    }
  }

  /// Keeps [_uncertain] tied to the exact account draft it was sent from.
  /// Any edit, cleared draft or account change drops it instead of attaching
  /// it to a new draft.
  void _syncUncertainFromDrafts() {
    final stored = _drafts.extra(_draftKey, sendUncertainKey);
    final next = stored is UncertainDraft && _matchesUncertain(stored)
        ? stored
        : null;
    if (stored != null && next == null) {
      _drafts.setExtra(_draftKey, sendUncertainKey, null);
    }
    if (!mounted) return;
    if (!identical(_uncertain, next)) {
      setState(() => _uncertain = next);
    }
  }

  void _onDraftsChanged() {
    if (!mounted) return;
    final accountChanged = _drafts.epoch != _draftEpoch;
    _draftEpoch = _drafts.epoch;
    final textCleared = accountChanged || _drafts.text(_draftKey) == null;
    if (textCleared &&
        (_draft.value.text.isNotEmpty ||
            _draft.value.composing != TextRange.empty)) {
      _draft.value = TextEditingValue.empty;
    }
    if (accountChanged) {
      if (_uncertain != null ||
          _notSent ||
          _postError != null ||
          _refused.isNotEmpty) {
        setState(() {
          _uncertain = null;
          _notSent = false;
          _postError = null;
          _refused = const [];
        });
      }
      return;
    }
    _syncUncertainFromDrafts();
  }

  @override
  void dispose() {
    _drafts.removeListener(_onDraftsChanged);
    _draft.removeListener(_rememberDraft);
    _draft.dispose();
    super.dispose();
  }

  /// Takes a message that a stop left not sent back into the message box,
  /// behind what is there, also when this screen was closed meanwhile.
  Future<void> _putBack(ThreadMessage message) async {
    final epoch = _drafts.epoch;
    final files = _files;
    await _controller.takeBack(message.id);
    if (_drafts.epoch != epoch) return;
    files.putBack(message.files);
    if (message.words.isEmpty) return;
    final draft = (_drafts.text(_draftKey)?.text ?? '').trim();
    final text = [if (draft.isNotEmpty) draft, message.words].join('\n\n');
    final value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    if (mounted) {
      _draft.value = value;
    } else {
      _drafts.setText(_draftKey, value);
    }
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

  /// Records an uncertain outcome against the exact draft/account it was sent
  /// from, also when this screen was disposed in the meantime, so reopening it
  /// cannot post that draft again. A newer draft or another account is left
  /// untouched.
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
    if (!retry && _uncertain != null && _matchesUncertain(_uncertain!)) {
      // The same draft whose answer was lost is not posted again by Send;
      // check the conversation instead.
      unawaited(_checkStatus());
      return false;
    }
    if (_currentPending() != null) {
      // The same draft already has a POST on its way from this or an earlier
      // screen; never start a second one for it.
      return false;
    }
    if (!retry && knownOfflineBeforeSend(ref)) {
      // Known offline before sending: skip the transport call, so the
      // message provably never left. Retry is never held back by the hint.
      _drafts.setExtra(_draftKey, sendUncertainKey, null);
      if (mounted) {
        setState(() {
          _notSent = true;
          _uncertain = null;
          _postError = null;
          _refused = const [];
        });
      }
      return false;
    }
    // A send by hand takes the place of a held one.
    ref.read(heldSendsProvider.notifier).cancel(_draftKey);
    _posting = true;
    final textVersion = _drafts.textVersion(_draftKey);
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
    );
    _drafts.setExtra(_draftKey, sendUncertainKey, null);
    _drafts.setExtra(_draftKey, sendPendingKey, pending);
    if (mounted) {
      setState(() {
        _notSent = false;
        _uncertain = null;
        _postError = null;
        _refused = const [];
      });
    }
    try {
      final posted = await _controller.post(
        body,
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
      if (mounted && _drafts.epoch == textVersion.epoch) {
        setState(() => _refused = posted.refused);
      }
      return true;
    } on PircException catch (error) {
      if (_drafts.epoch != textVersion.epoch) return false;
      if (error is ApiError &&
          error.code == updateDrainingError &&
          mounted &&
          ref.read(updatePlanFeatureProvider) &&
          _drafts.textVersion(_draftKey) == textVersion) {
        _holdForUpdate(body, textVersion);
      } else if (uploading && error is TransportException) {
        if (mounted) setState(() => _notSent = true);
      } else if (!uploading && sendOutcomeUnknown(error)) {
        _recordUncertain(
          UncertainDraft(version: textVersion, body: body, files: fileIds),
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
  void _holdForUpdate(String body, ComposerDraftVersion version) {
    final drafts = _drafts;
    final key = _draftKey;
    final uploads = _files;
    final files = drafts.attachments(key) ?? const <PendingAttachment>[];
    final fileIds = drafts.attachmentIds(key);
    final threadId = ref
        .read(threadControllerProvider(widget.chatKey))
        .thread
        ?.id;
    if (threadId == null) return;
    ref
        .read(heldSendsProvider.notifier)
        .hold(
          key,
          valid: () =>
              drafts.textVersion(key) == version &&
              listEquals(drafts.attachmentIds(key), fileIds),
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
              );
              if (posted == null || !mounted) return;
              setState(() => _refused = posted.refused);
              unawaited(_controller.refresh());
            } on PircException catch (error) {
              if (!mounted || drafts.textVersion(key) != version) return;
              if (error is ApiError && error.code == updateDrainingError) {
                _holdForUpdate(body, version);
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    // Keep the device's network hint current for known-offline sends.
    ref.watch(deviceOnlineProvider);
    // The files are part of the message an answer was lost for.
    ref.listen(
      chatFilesProvider(_draftKey).select((s) => s.files),
      (_, _) => _syncUncertainFromDrafts(),
    );
    final view = ref.watch(threadControllerProvider(widget.chatKey));
    final thread = view.thread;
    if (thread != null && !thread.isDirect && widget.otherThread != null) {
      return widget.otherThread!(context, thread);
    }
    final key = widget.chatKey;
    final potId = key.startsWith('pot:')
        ? key.substring('pot:'.length)
        : thread?.pots.firstOrNull;
    final pots = ref.watch(potsProvider).value;
    final pot = potById(ref, potId);
    final deleted = pots != null && thread != null && pot == null;
    final archived = pot?.state == 'archived';
    final name = pot?.name ?? _deletedName(view);
    final online =
        ref.watch(appConnectionStateProvider) == AppConnectionState.online;
    final replies = !deleted && TickerMode.valuesOf(context).enabled
        ? watchReplies(ref, view, l10n, (_) => name)
        : const ReplyPresentation();
    final current = replies.current;
    final threadColor = thread?.avatarColor;
    if (_avatarOf == null ||
        _avatarName != name ||
        _avatarColor != threadColor) {
      _avatarName = name;
      _avatarColor = threadColor;
      _avatarOf = (message) => MessageAvatar(
        message: message,
        deletedName: name,
        deletedColor: threadColor,
      );
    }
    final Widget body;
    if (!view.loaded) {
      body = view.error == null || view.error is NotConnected
          ? const Center(child: PircProgress(size: PircProgressSize.block))
          : _Failed(error: view.error, onRetry: _controller.refresh);
    } else {
      body = ThreadMessageList(
        view: view,
        replies: replies,
        avatarOf: _avatarOf!,
        onLoadOlder: _controller.loadOlder,
        onNewestShown: _controller.markNewestRead,
        onTakeBack: _controller.takeBack,
        onPutBack: _putBack,
      );
    }

    final Widget bottom;
    if (deleted || archived) {
      bottom = Padding(
        key: const ValueKey('thread-read-only'),
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
        child: Text(
          deleted
              ? l10n.threadReadOnlyDeleted(name)
              : l10n.threadReadOnlyArchived(name),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: PircType.meta.size,
            height: 19 / PircType.meta.size,
            color: colors['text.muted'],
          ),
        ),
      );
    } else {
      final notes = [
        ?_postError?.text,
        for (final wake in _refused)
          l10n.threadRefused(
            potById(ref, wake.potId)?.name ?? name,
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
      bottom = Column(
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
            hint: l10n.threadComposerHint(name),
            controller: _draft,
            // Typing and sending stay possible while offline: a send that
            // cannot reach the Gateway keeps the draft and says "Not sent".
            enabled: view.loaded,
            stopping: current?.phase == ReplyPhase.stopping,
            onStop:
                current == null ||
                    !online ||
                    current.phase == ReplyPhase.stopping
                ? null
                : () => ref
                      .read(threadRepliesProvider(current.threadId).notifier)
                      .stop(current),
            onSend: _send,
          ),
        ],
      );
    }

    return Scaffold(
      backgroundColor: colors['surface.page'],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(
            onSearch: view.loaded
                ? ref.watch(conversationSearchProvider('chat:$key')).open
                : null,
            pot: pot,
            messages: view.messages,
            online: online,
            events: replies.events(ref.read(clockProvider)()),
            sign: replies.sign,
            open: replies.current?.id,
            name: name,
            deletedColor: thread?.avatarColor,
            showBack: widget.showBack,
            onOpen: pot == null || deleted
                ? null
                : () => context.go(potProfileLocation(pot.id)),
          ),
          Expanded(
            child: ThreadSearch(
              chatKey: key,
              messages: view.messages,
              child: body,
            ),
          ),
          SafeArea(top: false, child: bottom),
        ],
      ),
    );
  }

  /// A deleted pot's name: the thread's, else its messages'.
  static String _deletedName(ThreadView view) {
    final thread = view.thread;
    if (thread != null && thread.name.isNotEmpty) return thread.name;
    for (final message in view.messages.reversed) {
      if (message.authorName != null) return message.authorName!;
    }
    return '';
  }
}

/// The avatar of a pot's bubble: the pot's, or a deleted pot's letter.
class MessageAvatar extends ConsumerWidget {
  const MessageAvatar({
    super.key,
    required this.message,
    required this.deletedName,
    this.deletedColor,
  });

  final ThreadMessage message;
  final String deletedName;
  final int? deletedColor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pot = message.authorDeleted ? null : potById(ref, message.authorId);
    if (pot != null) {
      return PotAvatar(
        pot: pot,
        size: AvatarSize.sm,
        surface: PotSurface.history,
      );
    }
    return Avatar(
      name: message.authorName ?? deletedName,
      color: deletedColor ?? 1,
      size: AvatarSize.sm,
    );
  }
}

/// `c-top` with `e-head`: Back, the avatar (36), the name (16/600) over the
/// status line (12 muted), and the profile button.
class _Header extends ConsumerWidget {
  const _Header({
    required this.onSearch,
    required this.pot,
    required this.messages,
    required this.online,
    required this.events,
    required this.sign,
    required this.open,
    required this.name,
    required this.showBack,
    required this.onOpen,
    this.deletedColor,
  });

  final PotSummary? pot;
  final VoidCallback? onSearch;
  final List<ThreadMessage> messages;
  final bool online;
  final List<PotTypingEvent> events;
  final PotSign? sign;

  /// The reply that goes on now.
  final String? open;
  final String name;
  final int? deletedColor;
  final bool showBack;
  final VoidCallback? onOpen;

  // A pot can work in several threads. A running session alone is not
  // evidence that its title belongs in this conversation.
  String? _activity(WidgetRef ref) {
    if (!online || pot == null) return null;
    final cards = messages.reversed
        .map((m) => m.card)
        .whereType<WorkSessionCard>();
    if (cards.isEmpty) return null;
    final running = {
      for (final session
          in ref.watch(sessionsProvider).value ?? const <Session>[])
        if (session.runStatus == 'running') session.id,
    };
    for (final card in cards) {
      if (!running.contains(card.sessionId)) continue;
      final work = ref.watch(potWorkProvider(card.workId)).value;
      if (work != null &&
          work.sessionId == card.sessionId &&
          work.potId == pot!.id &&
          work.state == 'open' &&
          work.title.trim().isNotEmpty) {
        return work.title;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final summary = pot;
    final full = summary == null
        ? null
        : ref.watch(potProvider(summary.id)).value;
    final status = summary == null ? null : potStateLine(l10n, summary, full);
    final line = [
      if (summary != null && summary.intro.isNotEmpty) summary.intro,
      ?status,
      if (full != null) ?potBudgetLine(l10n, full),
    ].join(' · ');
    final avatar = summary != null
        ? PircPaneAnchor(
            potId: summary.id,
            role: PircPaneAnchorRole.header,
            child: PotSigns(
              sign: sign,
              open: open,
              builder: (context, shown) => PotAvatar(
                pot: summary,
                size: AvatarSize.md,
                surface: PotSurface.dm,
                threadId: events.firstOrNull?.threadId ?? shown?.threadId,
                events: [...events, ?shown],
                excludeSemantics: events.isEmpty,
              ),
            ),
          )
        : Avatar(name: name, color: deletedColor ?? 1, size: AvatarSize.md);
    return ThreadHeader(
      onSearch: onSearch,
      avatar: avatar,
      name: name,
      line: line,
      activity: _activity(ref),
      // P42: a neutral label, never a warning; a clean context shows none.
      badge: summary != null && summary.external
          ? TrustLabel(
              key: const ValueKey('trust-label'),
              since: summary.contextExternalSince,
            )
          : null,
      showBack: showBack,
      onOpen: onOpen,
      openTooltip: l10n.potProfileOf(name),
    );
  }
}

/// `c-top` with `e-head`: Back, the [avatar] (36), the [name] (16/600)
/// over a [line] (12 muted), and the info button; the header and the
/// button call [onOpen] (a pot's profile, a group's info).
class ThreadHeader extends StatelessWidget {
  const ThreadHeader({
    this.onSearch,
    super.key,
    this.avatar,
    required this.name,
    required this.line,
    this.activity,
    required this.showBack,
    required this.onOpen,
    required this.openTooltip,
    this.onBack,
    this.badge,
  });

  final Widget? avatar;
  final VoidCallback? onSearch;
  final String name;
  final String line;
  final String? activity;

  /// Under the bar: a pot's trust label.
  final Widget? badge;
  final bool showBack;
  final VoidCallback? onOpen;
  final String openTooltip;

  /// Where Back goes; the Chat tab's list by default.
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final bar = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: PircSize.topBar),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Row(
          spacing: 4,
          children: [
            if (showBack)
              IconButton(
                tooltip: l10n.back,
                color: colors['text.secondary'],
                onPressed: onBack ?? () => context.go('/chat'),
                icon: const Icon(LucideIcons.chevronLeft, size: 22),
              )
            else
              const SizedBox(width: 10),
            Expanded(
              child: InkWell(
                key: const ValueKey('thread-header'),
                onTap: onOpen,
                borderRadius: BorderRadius.circular(PircRadius.md),
                child: Row(
                  spacing: 8,
                  children: [
                    ?avatar,
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: PircType.titleBar.size,
                              height: 22 / PircType.titleBar.size,
                              fontWeight: FontWeight.w600,
                              color: colors['text.primary'],
                            ),
                          ),
                          if (activity != null || line.isNotEmpty)
                            Row(
                              children: [
                                if (activity != null) ...[
                                  const PircProgress(
                                    size: PircProgressSize.compact,
                                  ),
                                  const SizedBox(width: 4),
                                ],
                                Flexible(
                                  child: Text(
                                    activity ?? line,
                                    key: const ValueKey('thread-status'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: PircType.captionSmall.size,
                                      height: 16 / PircType.captionSmall.size,
                                      color: colors['text.muted'],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (onSearch case final search?)
              ConversationSearchButton(onPressed: search),
            if (onOpen != null)
              IconButton(
                tooltip: openTooltip,
                color: colors['text.secondary'],
                onPressed: onOpen,
                icon: const Icon(LucideIcons.info, size: 21),
              ),
          ],
        ),
      ),
    );
    final badge = this.badge;
    if (badge == null) return bar;
    // On its own line under the bar, so it is never cut at phone width.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        bar,
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: Align(alignment: Alignment.centerLeft, child: badge),
        ),
      ],
    );
  }
}

/// Paused, working or unavailable; else what it may do ([full]'s reach).
String? potStateLine(AppLocalizations l10n, PotSummary pot, Pot? full) {
  if (pot.state == 'paused') return l10n.potPaused;
  if (pot.status == 'working') return l10n.potWorking;
  if (pot.status == 'unavailable') return l10n.potUnavailable;
  return potReachLine(l10n, full);
}

/// What [pot] may do, in the conversation header's words.
String? potReachLine(AppLocalizations l10n, Pot? pot) =>
    switch (pot?.permissions.reach) {
      'answer' => l10n.potHeaderAnswer,
      'observe' => l10n.potHeaderObserve,
      'work' => l10n.potHeaderWork,
      _ => null,
    };

/// "This month $4.20 / $20", or today's tokens when money has no limit, or
/// that the pot has no limit at all.
String? potBudgetLine(AppLocalizations l10n, Pot pot) {
  if (pot.permissions.noLimits) return l10n.potNoBudget;
  final left = pot.budgetLeft;
  final money = pot.permissions.budgetMoneyMonthMicros;
  if (money != null && left?.moneyMicros != null) {
    return l10n.potBudgetMonthUsed(
      dollars(money - left!.moneyMicros!),
      dollars(money),
    );
  }
  final tokens = pot.permissions.budgetTokensDay;
  if (tokens != null && left?.tokens != null) {
    return l10n.potBudgetDayUsed(
      compactTokens(tokens - left!.tokens!),
      compactTokens(tokens),
    );
  }
  return null;
}

/// Dollars without cents when they are whole: `$20`, `$4.20`.
String dollars(int micros) {
  final cents = (micros / 10000).round();
  final sign = cents < 0 ? '-' : '';
  final abs = cents.abs();
  final whole = '$sign\$${abs ~/ 100}';
  return abs % 100 == 0
      ? whole
      : '$whole.${(abs % 100).toString().padLeft(2, '0')}';
}

/// Tokens in M or K with at most one decimal: `2M`, `0.8M`, `150K`. Under
/// a million, M is used only when it says the number exactly.
String compactTokens(int tokens) {
  String one(double value) {
    final text = value.toStringAsFixed(1);
    return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
  }

  if (tokens.abs() >= 1000000 ||
      (tokens.abs() >= 100000 && tokens % 100000 == 0)) {
    return '${one(tokens / 1000000)}M';
  }
  if (tokens.abs() >= 1000) return '${one(tokens / 1000)}K';
  return '$tokens';
}

class _Failed extends StatelessWidget {
  const _Failed({required this.onRetry, this.error});
  final VoidCallback onRetry;
  final Object? error;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Text(l10n.threadFailed),
          ...requestIdLines(shownRequestId(error)),
          OutlinedButton(onPressed: onRetry, child: Text(l10n.retry)),
        ],
      ),
    );
  }
}
