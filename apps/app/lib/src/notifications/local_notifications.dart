import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../../l10n/app_localizations.dart';
import '../app.dart' show resolveLocale, supportedLocales;
import '../cache/snapshot_reads.dart';
import '../calendar/calendar_data.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../connection/storage.dart';
import '../format.dart';
import '../known_text.dart';
import '../platform/notifications.dart';
import '../preferences.dart';
import '../work/work_data.dart';

/// A category of the app's own notifications, each with its switch in
/// Settings → Notifications on macOS.
enum LocalCategory {
  needsYou(PrefKeys.notifyNeedsYou),
  missedRuns(PrefKeys.notifyMissedRuns);

  const LocalCategory(this.prefKey);

  final String prefKey;
}

/// The categories that are on. Kept on this device; the Gateway's choices are
/// per push target, which this device has none of.
final localCategoriesProvider =
    NotifierProvider<LocalCategories, Set<LocalCategory>>(LocalCategories.new);

class LocalCategories extends Notifier<Set<LocalCategory>> {
  @override
  Set<LocalCategory> build() {
    final prefs = ref.read(sharedPreferencesProvider);
    return {
      for (final category in LocalCategory.values)
        if (prefs.getBool(category.prefKey) != false) category,
    };
  }

  void select(LocalCategory category, {required bool on}) {
    state = on ? {...state, category} : ({...state}..remove(category));
    unawaited(
      ref.read(sharedPreferencesProvider).setBool(category.prefKey, on),
    );
  }
}

/// Budget requests that wait for an answer; read again on
/// `budget_requests_changed`.
final _pendingBudgetRequestsProvider = FutureProvider<List<BudgetRequest>>((
  ref,
) {
  watchHint(ref, 'budget_requests_changed');
  return DecisionsApi(requireApi(ref)).budgetRequests(state: 'pending');
});

/// Handovers that wait for an answer. A proposal posts a card in a thread, so
/// they are read again on `threads_changed` and `pots_changed`.
final _proposedHandoversProvider = FutureProvider<List<Handover>>((ref) {
  watchHint(ref, 'threads_changed');
  watchHint(ref, 'pots_changed');
  return DecisionsApi(requireApi(ref)).handovers(state: 'proposed');
});

/// The confirmations the Gateway itself asks for (a schedule, a calendar
/// change, a memory), of every chat: they put no session in `waiting_input`.
/// Null while the Gateway does not list them. Read again on
/// `proposals_changed`, and on `sessions_changed` because a deleted chat takes
/// its own with it.
final _pendingProposalsProvider = FutureProvider<List<PendingProposal>?>((ref) {
  final listed = ref.watch(
    knownCapabilitiesProvider.select(
      (capabilities) => capabilities?.listsPendingProposals ?? false,
    ),
  );
  if (!listed) return null;
  watchHint(ref, 'proposals_changed');
  watchHint(ref, 'sessions_changed');
  return DecisionsApi(requireApi(ref)).pendingProposals();
});

/// While the app runs and its window is not in front, notifies what newly
/// waits for the user (macOS, which has no push). The items are those Android
/// and the Web are pushed as "needs you" and missed schedule runs, in the same
/// words. Kept alive by the app.
///
/// An item notifies once: what the first answer of the Gateway holds is
/// already there, and a list read again, or after a reconnect, only adds what
/// it did not hold before. A notification is taken back when its item no
/// longer waits.
final localNotificationsProvider = Provider<void>((ref) {
  final platform = ref.watch(notificationsPlatformProvider);
  if (platform is! LocalNotifications) return;
  _Monitor(ref, platform).start();
});

/// One item that waits for the user, and how it is worded.
class _Waiting {
  const _Waiting(this.id, this.words);

  final String id;
  final ({String title, String body, Map<String, Object?> target}) Function(
    AppLocalizations l10n,
  )
  words;
}

/// What one list has held.
class _Source {
  _Source(this.category);

  final LocalCategory category;

  /// Whether a first answer was taken; its items do not notify.
  bool baselined = false;

  /// Every item ever held.
  final seen = <String>{};

  /// The items it holds now.
  var current = <String>{};

  /// The items whose notification was shown and not taken back.
  final shown = <String>{};
}

class _Monitor {
  _Monitor(this.ref, this.platform);

  final Ref ref;
  final LocalNotifications platform;

  /// What waits for an answer in a chat: the questions of the waiting
  /// sessions and the Gateway's own confirmations. One known both ways is one
  /// item. Each of the two is silent about its own first answer.
  var _questions = _Source(LocalCategory.needsYou)..baselined = true;
  var _approvals = _Source(LocalCategory.needsYou);
  var _effects = _Source(LocalCategory.needsYou);
  var _budgets = _Source(LocalCategory.needsYou);
  var _handovers = _Source(LocalCategory.needsYou);
  var _runs = _Source(LocalCategory.missedRuns);

  /// The questions last read, by waiting session.
  final _asked = <String, List<_Waiting>>{};

  /// The sessions that already waited in the first answer, until their
  /// questions are read once: those questions do not notify.
  Set<String>? _waitingAtStart;

  /// The Gateway's confirmations last listed; null before the first answer,
  /// whose confirmations do not notify.
  List<_Waiting>? _proposed;

  /// The confirmations the list held and holds no more: closed, even where a
  /// session read earlier still shows one.
  final _closed = <String>{};

  /// The Gateway and account the sources belong to.
  (Uri, String?)? _account;

  /// Moved by [_reset]: what was being read for another account is dropped.
  int _generation = 0;
  bool _reading = false;
  bool _readAgain = false;
  bool _disposed = false;

  void start() {
    ref.onDispose(() => _disposed = true);
    ref.listen(
      connectionProvider.select(
        (status) => (
          status.phase,
          status.connection?.gateway,
          status.connection?.account,
        ),
      ),
      (_, next) => _follow(next.$1, next.$2, next.$3),
      fireImmediately: true,
    );
    // Names for the words; read with the rest so they are there in time.
    ref.listen(potsProvider, (_, _) {});
    ref.listen(sessionsProvider, (_, _) => unawaited(_readQuestions()));
    ref.listen(
      _pendingProposalsProvider,
      (_, value) => _onProposals(value),
      fireImmediately: true,
    );
    ref.listen(
      pendingApprovalsProvider,
      (_, value) => _onApprovals(value),
      fireImmediately: true,
    );
    ref.listen(
      pendingEffectApprovalsProvider,
      (_, value) => _onEffects(value),
      fireImmediately: true,
    );
    ref.listen(
      _pendingBudgetRequestsProvider,
      (_, value) => _onBudgets(value),
      fireImmediately: true,
    );
    ref.listen(
      _proposedHandoversProvider,
      (_, value) => _onHandovers(value),
      fireImmediately: true,
    );
    ref.listen(
      schedulesProvider,
      (_, value) => _onSchedules(value),
      fireImmediately: true,
    );
    scheduleMicrotask(() {
      if (!_disposed) unawaited(_readQuestions());
    });
  }

  void _follow(ConnectionPhase phase, Uri? gateway, String? account) {
    final ended =
        phase == ConnectionPhase.unpaired || phase == ConnectionPhase.signedOut;
    if (gateway == null && !ended) return;
    final next = ended ? null : (gateway!, account);
    final previous = _account;
    _account = next;
    if (previous != null && previous != next) _reset();
  }

  void _reset() {
    _generation++;
    _questions = _Source(LocalCategory.needsYou)..baselined = true;
    _approvals = _Source(LocalCategory.needsYou);
    _effects = _Source(LocalCategory.needsYou);
    _budgets = _Source(LocalCategory.needsYou);
    _handovers = _Source(LocalCategory.needsYou);
    _runs = _Source(LocalCategory.missedRuns);
    _asked.clear();
    _waitingAtStart = null;
    _proposed = null;
    _closed.clear();
    unawaited(platform.removeAll().catchError((Object _) {}));
  }

  /// The list of [value] when it is the Gateway's own answer of now: not
  /// loading, failed, or saved from an earlier visit ([savedAs]).
  T? _live<T>(AsyncValue<T> value, [String? savedAs]) {
    if (!value.hasValue || value.isLoading || value.hasError) return null;
    if (ref.read(apiProvider) == null) return null;
    if (savedAs != null &&
        ref.read(snapshotMarksProvider).containsKey(savedAs)) {
      return null;
    }
    return value.value;
  }

  /// [source] now holds [items].
  void _update(_Source source, List<_Waiting> items) {
    final ids = {for (final item in items) item.id};
    final gone = source.shown.difference(ids).toList();
    if (gone.isNotEmpty) {
      source.shown.removeAll(gone);
      unawaited(platform.remove(gone).catchError((Object _) {}));
    }
    source.current = ids;
    final fresh = [
      for (final item in items)
        if (source.seen.add(item.id)) item,
    ];
    if (!source.baselined) {
      source.baselined = true;
      return;
    }
    for (final item in fresh) {
      unawaited(_show(source, item));
    }
  }

  bool _wanted(_Source source) {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    // Null: the system has not said otherwise since the start.
    final focused = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    return !focused &&
        ref.read(localCategoriesProvider).contains(source.category);
  }

  Future<void> _show(_Source source, _Waiting item) async {
    if (!_wanted(source)) return;
    final generation = _generation;
    try {
      final permission = await platform.permission();
      // Answered, switched off or brought to the front meanwhile.
      if (_disposed ||
          generation != _generation ||
          !permission.granted ||
          !source.current.contains(item.id) ||
          !_wanted(source)) {
        return;
      }
      final words = item.words(_l10n());
      source.shown.add(item.id);
      await platform.show(
        LocalNotification(
          id: item.id,
          title: _clip(words.title, 120),
          body: _clip(words.body, 240),
          target: jsonEncode(words.target),
        ),
      );
    } on Exception {
      // The system did not take it; the item still shows in the app.
    }
  }

  AppLocalizations _l10n() => lookupAppLocalizations(
    localeFor(ref.read(languageProvider)) ??
        resolveLocale(
          WidgetsBinding.instance.platformDispatcher.locales,
          supportedLocales,
        ),
  );

  static String _clip(String text, int length) =>
      text.characters.length > length
      ? '${text.characters.take(length - 1)}…'
      : text;

  String _potName(String potId, [String? known]) {
    for (final pot in ref.read(potsProvider).value ?? const <PotSummary>[]) {
      if (pot.id == potId && pot.name.isNotEmpty) return pot.name;
    }
    final fallback = known ?? potId;
    return fallback.isEmpty ? 'pirc' : fallback;
  }

  /// Reads the questions of the sessions that wait, one pass at a time; a
  /// change during a pass makes another.
  Future<void> _readQuestions() async {
    if (_reading) {
      _readAgain = true;
      return;
    }
    _reading = true;
    try {
      do {
        _readAgain = false;
        await _readQuestionsOnce();
      } while (_readAgain && !_disposed);
    } finally {
      _reading = false;
    }
  }

  Set<String>? _waitingSessions() {
    final sessions = _live(ref.read(sessionsProvider), SnapshotKeys.sessions);
    if (sessions == null) return null;
    return {
      for (final session in sessions)
        if (session.runStatus == 'waiting_input') session.id,
    };
  }

  Future<void> _readQuestionsOnce() async {
    final sessions = _live(ref.read(sessionsProvider), SnapshotKeys.sessions);
    final api = ref.read(apiProvider);
    if (sessions == null || api == null) return;
    final generation = _generation;
    final waiting = [
      for (final session in sessions)
        if (session.runStatus == 'waiting_input') session,
    ];
    final atStart = _waitingAtStart ??= {
      for (final session in waiting) session.id,
    };
    for (final session in waiting) {
      final List<Interaction> interactions;
      try {
        interactions = snapshotState(
          (await api.snapshot(session.id)).raw,
        ).interactions;
      } on Exception {
        // Keep what was read before; the next change reads again.
        continue;
      }
      if (_disposed || generation != _generation) return;
      final now = ref.read(clockProvider)().millisecondsSinceEpoch;
      final questions = [
        for (final interaction in interactions)
          if (interaction.status == 'pending' &&
              (interaction.expiresAt == null || interaction.expiresAt! > now))
            _question(
              sessionId: session.id,
              sessionName: session.name,
              interactionId: interaction.id,
              epoch: interaction.runnerEpoch,
              title: interaction.title,
            ),
      ];
      _asked[session.id] = questions;
      if (atStart.remove(session.id)) {
        _questions.seen.addAll(questions.map((question) => question.id));
      }
    }
    // A session answered while the others were read holds no question.
    final still = _waitingSessions();
    if (still == null) return;
    _asked.removeWhere((session, _) => !still.contains(session));
    atStart.removeWhere((session) => !still.contains(session));
    // The first answer is silent through [_waitingAtStart], session by
    // session, so that a failed read does not make an old question new.
    _updateQuestions();
  }

  void _onProposals(AsyncValue<List<PendingProposal>?> value) {
    final proposals = _live(value);
    if (proposals == null) return;
    final now = ref.read(clockProvider)().millisecondsSinceEpoch;
    final items = [
      for (final proposal in proposals)
        if (proposal.expiresAt == null || proposal.expiresAt! > now)
          _question(
            sessionId: proposal.sessionId,
            sessionName: proposal.sessionName,
            interactionId: proposal.interactionId,
            epoch: proposal.epoch,
            title: proposal.title,
          ),
    ];
    final ids = {for (final item in items) item.id};
    final before = _proposed;
    if (before == null) {
      _questions.seen.addAll(ids);
    } else {
      _closed.addAll([
        for (final item in before)
          if (!ids.contains(item.id)) item.id,
      ]);
    }
    _proposed = items;
    _updateQuestions();
  }

  void _updateQuestions() {
    final items = <String, _Waiting>{
      for (final list in _asked.values)
        for (final item in list)
          if (!_closed.contains(item.id)) item.id: item,
      for (final item in _proposed ?? const <_Waiting>[]) item.id: item,
    };
    _update(_questions, [...items.values]);
  }

  _Waiting _question({
    required String sessionId,
    required String sessionName,
    required String interactionId,
    required String epoch,
    required String title,
  }) => _Waiting(
    'question:$sessionId:$interactionId:$epoch',
    (l10n) => (
      title: l10n.localQuestionTitle(sessionTitle(l10n, sessionName)),
      body: title.trim().isEmpty
          ? l10n.localQuestionBody
          : questionTitle(l10n, title),
      target: {
        'type': 'question',
        'sessionId': sessionId,
        'interactionId': interactionId,
        'epoch': epoch,
      },
    ),
  );

  void _onApprovals(AsyncValue<List<ModelApproval>> value) {
    final approvals = _live(value, SnapshotKeys.pendingApprovals);
    if (approvals == null) return;
    _update(_approvals, [
      for (final approval in approvals)
        if (approval.state == 'pending')
          _Waiting(
            'approval:${approval.id}',
            (l10n) => (
              title: l10n.localApprovalTitle(_potName(approval.potId)),
              body: l10n.localApprovalBody,
              target: {'type': 'approval', 'approvalId': approval.id},
            ),
          ),
    ]);
  }

  void _onEffects(AsyncValue<List<EffectApproval>> value) {
    final approvals = _live(value, SnapshotKeys.pendingEffectApprovals);
    if (approvals == null) return;
    _update(_effects, [
      for (final approval in approvals)
        if (approval.pending)
          _Waiting(
            'effect-approval:${approval.id}',
            (l10n) => (
              title: l10n.localEffectApprovalTitle(
                _potName(approval.potId, approval.potName),
              ),
              body: l10n.localEffectApprovalBody,
              target: {
                'type': 'effectApproval',
                'effectApprovalId': approval.id,
              },
            ),
          ),
    ]);
  }

  void _onBudgets(AsyncValue<List<BudgetRequest>> value) {
    final requests = _live(value);
    if (requests == null) return;
    _update(_budgets, [
      for (final request in requests)
        if (request.pending)
          _Waiting(
            'budget-request:${request.id}',
            (l10n) => (
              title: l10n.localBudgetTitle(_potName(request.potId)),
              body: l10n.localBudgetBody,
              target: {'type': 'budget', 'budgetRequestId': request.id},
            ),
          ),
    ]);
  }

  void _onHandovers(AsyncValue<List<Handover>> value) {
    final handovers = _live(value);
    if (handovers == null) return;
    _update(_handovers, [
      for (final handover in handovers)
        // The user's own proposal is not news to them.
        if (handover.state == 'proposed' && handover.proposedBy == 'pot')
          _Waiting(
            'handover:${handover.id}',
            (l10n) => (
              title: l10n.localHandoverTitle(
                _potName(handover.fromPotId ?? ''),
              ),
              body: l10n.localHandoverBody,
              target: handover.threadId == null
                  ? {'type': 'activity'}
                  : {'type': 'thread', 'threadId': handover.threadId},
            ),
          ),
    ]);
  }

  void _onSchedules(AsyncValue<List<Map<String, Object?>>> value) {
    final schedules = _live(value);
    if (schedules == null) return;
    final missed = <_Waiting>[];
    for (final schedule in schedules) {
      // A schedule told not to notify is not pushed either.
      if (schedule['notify'] == 'none') continue;
      final run = schedule['lastRun'];
      if (run is! Map || run['status'] != 'missed') continue;
      final runId = '${run['id']}';
      final title = '${schedule['title'] ?? ''}';
      missed.add(
        _Waiting(
          'run:$runId',
          (l10n) => (
            title: l10n.localMissedRunTitle(title),
            body: l10n.localMissedRunBody,
            target: {
              'type': 'run',
              'runId': runId,
              'scheduleId': '${schedule['id']}',
              'action': 'view',
            },
          ),
        ),
      );
    }
    _update(_runs, missed);
  }
}
