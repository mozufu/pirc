import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../composer/draft_storage.dart';

import '../cache/snapshot_reads.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../diagnostics/startup_timings.dart';
import 'chat_data.dart';

/// A page of messages, as the Gateway sends it.
const threadPageSize = 50;

/// One pot in full (profile, permissions, revision); read again on
/// `pots_changed`. A deleted pot answers 404.
final potProvider = FutureProvider.autoDispose.family<Pot, String>((ref, id) {
  watchHint(ref, 'pots_changed');
  return PotsApi(requireApi(ref)).read(id);
});

/// A work a pot opened (its `work` card); read again on `pots_changed`.
final potWorkProvider = FutureProvider.autoDispose.family<PotWork, String>((
  ref,
  id,
) {
  watchHint(ref, 'pots_changed');
  return PotsApi(requireApi(ref)).work(id);
});

/// A causal root (its `loop_guard` card); read again on
/// `causal_roots_changed`.
final causalRootProvider = FutureProvider.autoDispose
    .family<CausalRoot, String>((ref, id) {
      watchHint(ref, 'causal_roots_changed');
      return DecisionsApi(requireApi(ref)).causalRoot(id);
    });

/// A handover (its `handover` card). Handovers have no hint of their own:
/// read again on `pots_changed` and `threads_changed`.
final handoverProvider = FutureProvider.autoDispose.family<Handover, String>((
  ref,
  id,
) {
  watchHint(ref, 'pots_changed');
  watchHint(ref, 'threads_changed');
  return DecisionsApi(requireApi(ref)).handover(id);
});

/// A conversation as the screen shows it: the thread and the messages
/// loaded so far, oldest first.
@immutable
class ThreadView {
  const ThreadView({
    this.thread,
    this.messages = const [],
    this.hasOlder = false,
    this.loadingOlder = false,
    this.error,
    this.saved = false,
  });

  final PotThread? thread;
  final List<ThreadMessage> messages;

  /// Older messages may be on the Gateway (the last page was full).
  final bool hasOlder;
  final bool loadingOlder;

  /// The last read failed (shown only while nothing is loaded).
  final Object? error;

  /// The page is the one saved by an earlier read; the Gateway's has not
  /// arrived yet.
  final bool saved;

  bool get loaded => thread != null;
  int get newestSeq => messages.isEmpty ? 0 : messages.last.seq;

  ThreadView copyWith({
    PotThread? thread,
    List<ThreadMessage>? messages,
    bool? hasOlder,
    bool? loadingOlder,
    Object? error,
    bool clearError = false,
    bool? saved,
  }) => ThreadView(
    thread: thread ?? this.thread,
    messages: messages ?? this.messages,
    hasOlder: hasOlder ?? this.hasOlder,
    loadingOlder: loadingOlder ?? this.loadingOlder,
    error: clearError ? null : error ?? this.error,
    saved: saved ?? this.saved,
  );
}

/// Messages by `seq`, oldest first, without duplicates.
List<ThreadMessage> _merge(
  Iterable<ThreadMessage> a,
  Iterable<ThreadMessage> b,
) {
  final bySeq = {for (final m in a) m.seq: m, for (final m in b) m.seq: m};
  return bySeq.values.toList()..sort((x, y) => x.seq.compareTo(y.seq));
}

/// The conversation of a Chat tab key: `pot:<id>` (the pot's direct
/// thread, made on first use) or a thread ID. Reads the thread and the
/// newest page again on `threads_changed` and merges them with what is
/// loaded, so older pages stay.
final threadControllerProvider = NotifierProvider.autoDispose
    .family<ThreadController, ThreadView, String>(ThreadController.new);

class ThreadController extends Notifier<ThreadView> {
  ThreadController(this.chatKey);

  /// `pot:<id>` or a thread ID.
  final String chatKey;

  bool _reading = false;
  bool _again = false;
  int _historyRun = 0;
  bool _historyLoading = false;

  /// The read position the Gateway has, as far as this device knows.
  int _readSeq = 0;

  String? get _potId =>
      chatKey.startsWith('pot:') ? chatKey.substring('pot:'.length) : null;

  @override
  ThreadView build() {
    ref.listen(
      hintRevisionsProvider.select((r) => r['threads_changed'] ?? 0),
      (_, _) => refresh(),
    );
    ref.listen(apiProvider, (before, now) {
      if (!identical(before, now)) cancelHistoryLoad();
      if (before == null && now != null) refresh();
    });
    ref.onDispose(cancelHistoryLoad);
    final marks = ref.read(snapshotMarksProvider.notifier);
    // A closed conversation no longer shows a saved page.
    ref.onDispose(() => Future.microtask(() => marks.dropAll([_snapshotKey])));
    // The saved page shows while the Gateway's is read, also on a start that
    // is already connected; the Gateway's replaces it in place.
    Future.microtask(() {
      unawaited(_showSaved());
      return refresh();
    });
    return const ThreadView();
  }

  String get _snapshotKey => SnapshotKeys.thread(chatKey);

  /// The newest page the last read saved, shown until the Gateway answers.
  Future<void> _showSaved() async {
    if (state.loaded) return;
    final saved = await readSaved(ref, _snapshotKey, _readNewest);
    if (saved == null || !ref.mounted) return;
    if (state.loaded) {
      // The Gateway answered first: nothing saved is on screen.
      ref.read(snapshotMarksProvider.notifier).fresh(_snapshotKey);
      return;
    }
    state = state.copyWith(
      thread: saved.thread,
      messages: saved.page,
      hasOlder: saved.page.length >= threadPageSize,
      clearError: true,
      saved: true,
    );
    ref
        .read(startupTimingsProvider)
        .mark(StartupMetric.thread, StartupSource.cached);
  }

  /// The thread and its newest page.
  Future<({PotThread thread, List<ThreadMessage> page})> _readNewest(
    ApiClient api,
  ) async {
    final threads = ThreadsApi(api);
    final potId = _potId;
    final thread = potId != null
        ? await threads.direct(potId)
        : await threads.read(chatKey);
    return (thread: thread, page: await threads.messages(thread.id));
  }

  /// Reads the thread and its newest page again.
  Future<void> refresh() async {
    if (_reading) {
      _again = true;
      return;
    }
    final api = ref.read(apiProvider);
    if (api == null) return;
    _reading = true;
    final held = {for (final m in state.messages) m.seq};
    try {
      final (:thread, :page) = await readAndSave(
        ref,
        _snapshotKey,
        api,
        _readNewest,
        keep: savedThreadCount,
      );
      if (!ref.mounted) return;
      final wasSaved = state.saved;
      final had = state.messages;
      final List<ThreadMessage> messages;
      final bool hasOlder;
      if (had.isEmpty ||
          wasSaved ||
          (page.isNotEmpty && page.first.seq > had.last.seq + 1)) {
        // First read, or more than a page arrived: start again from here.
        messages = page;
        hasOlder = page.length >= threadPageSize;
      } else {
        // A message this device held when the read began and the page no
        // longer lists was taken back.
        final listed = {for (final m in page) m.seq};
        messages = _merge(
          had.where(
            (m) =>
                !held.contains(m.seq) ||
                listed.contains(m.seq) ||
                (page.isNotEmpty && m.seq < page.first.seq),
          ),
          page,
        );
        hasOlder = state.hasOlder;
      }
      // Another device may have moved it forward.
      _readSeq = math.max(_readSeq, thread.lastSeq - thread.unread);
      state = state.copyWith(
        thread: thread,
        messages: messages,
        hasOlder: hasOlder,
        clearError: true,
        saved: false,
      );
      ref
          .read(startupTimingsProvider)
          .mark(StartupMetric.thread, StartupSource.fresh);
    } on PircException catch (error) {
      if (ref.mounted) state = state.copyWith(error: error);
    } finally {
      _reading = false;
      if (_again && ref.mounted) {
        _again = false;
        refresh();
      }
    }
  }

  /// Whether [loadAllHistory] is paging older messages.
  bool get loadingAllHistory => _historyLoading;

  /// Stops [loadAllHistory] after the request in flight and drops its
  /// result. Starting a new read supersedes the previous one too.
  void cancelHistoryLoad() {
    _historyRun++;
    _historyLoading = false;
  }

  /// Loads every page before the oldest loaded message, merging each page
  /// as it arrives so a search sees the whole history.
  ///
  /// Returns true when no older page remains. Returns false when cancelled
  /// or when the connection changed (another account or Gateway), dropping
  /// a late page. Throws when a page fails; pages already merged stay.
  Future<bool> loadAllHistory() async {
    final run = ++_historyRun;
    _historyLoading = true;
    bool stale() => !ref.mounted || run != _historyRun;
    try {
      while (true) {
        if (stale()) return false;
        final view = state;
        final thread = view.thread;
        final api = ref.read(apiProvider);
        if (thread == null) return false;
        if (!view.hasOlder || view.messages.isEmpty) return true;
        if (api == null) throw const NotConnected();
        final before = view.messages.first.seq;
        final List<ThreadMessage> page;
        try {
          page = await ThreadsApi(api).messages(thread.id, before: before);
        } on Object {
          if (stale()) return false;
          rethrow;
        }
        if (stale()) return false;
        if (!identical(ref.read(apiProvider), api)) return false;
        final current = state;
        if (current.thread?.id != thread.id) return false;
        if (page.isEmpty) {
          state = current.copyWith(hasOlder: false, loadingOlder: false);
          return true;
        }
        final older = [
          for (final message in page)
            if (message.seq < before) message,
        ];
        if (older.isEmpty) {
          // A page that does not move `before` cannot advance the read.
          state = current.copyWith(hasOlder: false, loadingOlder: false);
          return true;
        }
        // The Gateway returns each page oldest first, strictly before the
        // cursor. Only a concurrent refresh can cause an overlap or gap.
        if (current.messages.isEmpty || current.messages.first.seq != before) {
          continue;
        }
        state = current.copyWith(
          messages: [...older, ...current.messages],
          hasOlder: page.length >= threadPageSize,
          loadingOlder: false,
        );
        if (page.length < threadPageSize) return true;
        if (state.messages.isEmpty || state.messages.first.seq >= before) {
          state = state.copyWith(hasOlder: false);
          return true;
        }
      }
    } finally {
      if (run == _historyRun) _historyLoading = false;
    }
  }

  /// Loads the page before the oldest loaded message.
  Future<void> loadOlder() async {
    final view = state;
    final thread = view.thread;
    final api = ref.read(apiProvider);
    if (thread == null ||
        api == null ||
        !view.hasOlder ||
        view.loadingOlder ||
        _historyLoading ||
        view.messages.isEmpty) {
      return;
    }
    var before = view.messages.first.seq;
    state = view.copyWith(loadingOlder: true);
    try {
      while (true) {
        final page = await ThreadsApi(api).messages(thread.id, before: before);
        if (!ref.mounted) return;
        if (!identical(ref.read(apiProvider), api)) {
          state = state.copyWith(loadingOlder: false);
          return;
        }
        // The list was read anew meanwhile: this page does not connect to
        // it, so the one before its oldest message is read.
        final first = state.messages.firstOrNull?.seq;
        if (first != null && first != before) {
          if (!state.hasOlder) break;
          before = first;
          continue;
        }
        final older = [
          for (final message in page)
            if (message.seq < before) message,
        ];
        state = state.copyWith(
          messages: _merge(older, state.messages),
          hasOlder: page.length >= threadPageSize && older.isNotEmpty,
          loadingOlder: false,
        );
        return;
      }
      state = state.copyWith(loadingOlder: false);
    } on PircException {
      if (ref.mounted) state = state.copyWith(loadingOlder: false);
    }
  }

  /// Posts [body] as the user and adds the message at once (the pot's
  /// reply arrives with `threads_changed`). In a group, [mentions] (pot
  /// IDs) wake only those members and [all] every member; without either
  /// the host wakes. [files] brings the files of the message to the Gateway
  /// first and returns their IDs. Throws when it fails.
  Future<PostedMessage> post(
    String body, {
    List<String> mentions = const [],
    bool all = false,
    Future<List<String>> Function(ApiClient api, String threadId)? files,
  }) async {
    final thread = state.thread;
    final api = ref.read(apiProvider);
    if (thread == null || api == null) throw const NotConnected();
    ref.read(draftStorageProvider).flush();
    // The screen, and this with it, may be closed while files are sent.
    final fileIds = await files?.call(api, thread.id) ?? const [];
    final posted = await ThreadsApi(
      api,
    ).post(thread.id, body, mentions: mentions, all: all, fileIds: fileIds);
    final message = posted.message;
    if (message.seq <= 0 ||
        message.id.isEmpty ||
        message.threadId != thread.id ||
        message.authorKind != 'user' ||
        message.words != body.trim()) {
      // A 2xx with an empty or unreadable message is not proof that the
      // Gateway saved it: leave delivery unknown.
      throw const TransportException(
        'The Gateway answered without a readable saved message',
      );
    }
    if (ref.mounted) {
      state = state.copyWith(messages: _merge(state.messages, [message]));
    }
    return posted;
  }

  /// Takes back a message that still waits for a pot. Throws when it fails.
  Future<void> takeBack(String messageId) async {
    final thread = state.thread;
    final api = ref.read(apiProvider);
    if (thread == null || api == null) throw const NotConnected();
    final removed = await ThreadsApi(api).takeBack(thread.id, messageId);
    if (!ref.mounted) return;
    if (removed) {
      state = state.copyWith(
        messages: [
          for (final m in state.messages)
            if (m.id != messageId) m,
        ],
      );
    }
    await refresh();
  }

  /// Moves the read position to the newest message when it is past the
  /// one the Gateway has; never backwards, never twice for one message.
  void markNewestRead() {
    final thread = state.thread;
    final seq = state.newestSeq;
    final api = ref.read(apiProvider);
    if (thread == null || api == null || seq <= _readSeq) return;
    _readSeq = seq;
    ThreadsApi(api)
        .markRead(thread.id, seq)
        .then((_) {
          if (ref.mounted) ref.invalidate(threadsProvider);
        })
        .catchError((Object _) {});
  }
}
