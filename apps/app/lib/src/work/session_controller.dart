import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../connection/connection.dart';
import '../connection/hints.dart';
import '../connection/reconnect.dart';
import '../connection/storage.dart';
import '../format.dart';
import 'client_names.dart';

/// This app install's control-lease client ID, kept in app storage.
final clientIdProvider = Provider<String>((ref) {
  final prefs = ref.read(sharedPreferencesProvider);
  final saved = prefs.getString(PrefKeys.clientId);
  if (saved != null && saved.isNotEmpty) return saved;
  final id = randomId();
  prefs.setString(PrefKeys.clientId, id);
  return id;
});

/// Who controls the session, as this device sees it.
enum ControlState {
  /// Not known yet (the lease is being read or taken).
  unknown,

  /// This device holds the lease: it may send.
  mine,

  /// Another client holds it: this device takes control when it sends, and
  /// explicit-control actions stay disabled.
  other,
}

/// What became of a send's wish for control.
sealed class SendLease {
  const SendLease();
}

final class LeaseGranted extends SendLease {
  const LeaseGranted(this.lease);
  final ControlLease lease;
}

/// The user left the other device in control, or the page moved on.
final class LeaseDeclined extends SendLease {
  const LeaseDeclined();
}

/// Control could not be had. [holder] names who has it, when known.
final class LeaseRefused extends SendLease {
  const LeaseRefused({this.holder, this.error});
  final String? holder;
  final PircException? error;
}

/// The [SessionView.panels] key that moves on every `panel_changed`, whatever
/// it names, and at the end of each run. Panels the agent never names
/// (files, Git, terminals) read again on it.
const anyPanelChange = '*';

@immutable
class SessionView {
  const SessionView({
    this.state,
    this.error,
    this.control = ControlState.unknown,
    this.lease,
    this.events = EventConnectionState.idle,
    this.partialOutputLost = false,
    this.transcriptMissing,
    this.workFolderMissing,
    this.stale = false,
    this.deleted = false,
    this.panels = const {},
    this.continuedOn,
  });

  /// The timeline; null until the first snapshot.
  final SessionState? state;

  /// The first snapshot failed.
  final Object? error;
  final ControlState control;
  final ControlLease? lease;
  final EventConnectionState events;
  final bool partialOutputLost;

  /// Where the missing transcript was; null when the history is there.
  final String? transcriptMissing;

  /// The folder of Work without a project, when it is gone from its host
  /// (`SessionSnapshot.workFolderMissing`).
  final String? workFolderMissing;

  /// The last read of an open page failed: what it shows may be behind the
  /// Gateway. It is read again until a read succeeds.
  final bool stale;

  /// The session was deleted elsewhere.
  final bool deleted;

  /// A counter per panel section (`context`, `background`, `checkpoints`, …)
  /// that moves on each `panel_changed` naming it: open panels read again.
  /// [anyPanelChange] moves on every `panel_changed` and when a run settles.
  final Map<String, int> panels;

  /// The name from the last `control_changed` that gave another client
  /// control; cleared when control comes back here.
  final String? continuedOn;

  SessionView copyWith({
    SessionState? state,
    Object? error,
    ControlState? control,
    ControlLease? lease,
    bool clearLease = false,
    EventConnectionState? events,
    bool? partialOutputLost,
    String? transcriptMissing,
    String? workFolderMissing,
    bool clearWorkFolderMissing = false,
    bool clearTranscriptMissing = false,
    bool? stale,
    bool? deleted,
    Map<String, int>? panels,
    String? continuedOn,
    bool clearContinuedOn = false,
  }) => SessionView(
    state: state ?? this.state,
    error: error,
    control: control ?? this.control,
    lease: clearLease ? null : lease ?? this.lease,
    events: events ?? this.events,
    partialOutputLost: partialOutputLost ?? this.partialOutputLost,
    transcriptMissing: clearTranscriptMissing
        ? null
        : transcriptMissing ?? this.transcriptMissing,
    workFolderMissing: clearWorkFolderMissing
        ? null
        : workFolderMissing ?? this.workFolderMissing,
    stale: stale ?? this.stale,
    deleted: deleted ?? this.deleted,
    panels: panels ?? this.panels,
    continuedOn: clearContinuedOn ? null : continuedOn ?? this.continuedOn,
  );
}

final sessionControllerProvider = NotifierProvider.autoDispose
    .family<SessionController, SessionView, String>(SessionController.new);

/// One open session: snapshot, `SessionEventStream`, `reduceEvent`, a new
/// snapshot on `SnapshotNeeded`, and the control lease kept alive by
/// `LeaseHeartbeat` while the session is open (slower while the app is
/// hidden).
class SessionController extends Notifier<SessionView> {
  SessionController(this.sessionId);

  final String sessionId;

  Connection? _connection;
  SessionEventStream? _stream;
  StreamSubscription<EventStreamSignal>? _signals;
  LeaseHeartbeat? _heartbeat;
  Future<ControlLease?>? _acquiring;
  AppLifecycleListener? _lifecycle;
  bool _reloading = false;
  bool _reloadAgain = false;
  bool _refreshAgain = false;
  bool _disposed = false;

  /// The next read after a failed one, and how many failed in a row.
  Timer? _retry;
  int _retries = 0;

  /// The last view emitted by [build] or the controllers, kept across a
  /// same-identity transport replacement so the reading position and composer
  /// selection survive while the new snapshot loads.
  SessionView _view = const SessionView();

  /// The account and Gateway of the snapshot currently shown. A retry may
  /// keep the view only for this same identity; an account switch or a fatal
  /// gate clears it before any request for the new identity is shown.
  ({Uri gateway, String? account})? _identity;
  int _generation = 0;

  String get _clientId => ref.read(clientIdProvider);

  /// Names this browser where it holds control; a paired app is named by its
  /// device record instead.
  String? get _clientName =>
      ref.read(isWebProvider) ? ref.read(webClientNameProvider) : null;

  static bool _fatalPhase(ConnectionPhase phase) => switch (phase) {
    ConnectionPhase.unpaired ||
    ConnectionPhase.upgradeRequired ||
    ConnectionPhase.signedOut ||
    ConnectionPhase.tokenUnreadable => true,
    _ => false,
  };

  @override
  SessionView build() {
    final status = ref.watch(connectionProvider);
    final connection = status.connection;
    _disposed = false;
    _reloading = false;
    _reloadAgain = false;
    _refreshAgain = false;
    _retries = 0;
    listenSelf((_, next) => _view = next);
    ref.listen(
      webClientNameProvider,
      (_, name) => _heartbeat?.clientName = name,
    );
    // A verification update for this session rereads the snapshot; the
    // session's own `run_checks_round` event does the same. Hints are read
    // only: they never open a failed session or take control.
    ref.listen(
      hintRevisionsProvider.select(
        (revisions) =>
            revisions[HintRevisions.key(
              'run_checks_changed',
              sessionId: sessionId,
            )] ??
            0,
      ),
      (_, _) => _refreshAfterHint(),
    );
    ref.listen(reconnectSignalProvider, (_, _) => _retryNow());
    final generation = ++_generation;
    ref.onDispose(_close);
    final identity = _identity;
    final sameIdentity =
        connection != null &&
        identity != null &&
        connection.gateway == identity.gateway &&
        connection.account == identity.account;
    final preserving =
        !_fatalPhase(status.phase) &&
        (connection == null
            ? status.restoringSession && identity != null
            : sameIdentity);
    if (!preserving) {
      _detachStream();
      _connection = connection;
      _identity = connection == null
          ? null
          : (gateway: connection.gateway, account: connection.account);
      if (connection != null) _scheduleOpen(generation);
      return const SessionView();
    }

    // Keep the reading snapshot while the same session gets a new transport,
    // but never keep authorization that belonged to the old transport.
    final resetAuth = !identical(connection, _connection);
    if (resetAuth) _detachStream();
    final next = resetAuth
        ? _view.copyWith(
            control: ControlState.unknown,
            clearLease: true,
            clearContinuedOn: true,
            events: EventConnectionState.idle,
            panels: const {},
            partialOutputLost: false,
          )
        : _view;
    _connection = connection;
    if (connection != null) _scheduleOpen(generation);
    return next;
  }

  /// The network or the app came back: the stream, and a read that failed,
  /// are tried at once.
  void _retryNow() {
    _stream?.retryNow();
    if (_retry == null) return;
    _retry?.cancel();
    _retry = null;
    unawaited(reload());
  }

  /// Routes initial and reconnected opens through the snapshot coalescer. A
  /// synchronous reload before this microtask already opens this generation.
  void _scheduleOpen(int generation) {
    scheduleMicrotask(() {
      if (_disposed || generation != _generation) return;
      if (_reloading || _stream != null) return;
      unawaited(_runRefresh(generation: generation, open: true));
    });
  }

  void _detachStream() {
    _held.clear();
    final signals = _signals;
    _signals = null;
    final stream = _stream;
    _stream = null;
    final lifecycle = _lifecycle;
    _lifecycle = null;
    if (signals != null) unawaited(signals.cancel());
    if (stream != null) unawaited(stream.close());
    lifecycle?.dispose();
  }

  Future<void> _open(int generation, Connection connection) async {
    if (_disposed || generation != _generation) return;
    final snapshot = await _snapshot(connection, generation: generation);
    if (snapshot == null || _disposed || generation != _generation) return;
    _detachStream();
    final stream = SessionEventStream(
      transport: connection.transport,
      sessionId: sessionId,
      cursor: snapshot.watermark,
      silenceTimeout: silenceTimeoutFor(connection.capabilities),
    );
    _stream = stream;
    _signals = stream.signals.listen((signal) {
      if (_disposed || generation != _generation) return;
      _onSignal(signal);
    });
    stream.start();
    _lifecycle = AppLifecycleListener(
      onStateChange: (app) {
        final resumed = app == AppLifecycleState.resumed;
        _heartbeat?.visible = resumed;
        // A hidden tab's timers can be slowed past the life of the lease.
        if (resumed && state.control == ControlState.mine) {
          unawaited(readControl());
        }
      },
    );
    await _takeControlIfFree(generation, connection);
  }

  /// Reads a snapshot into the state; null when it failed.
  Future<SessionSnapshot?> _snapshot(
    Connection connection, {
    int? generation,
  }) async {
    try {
      final raw = await connection.api.get(
        '/api/sessions/${Uri.encodeComponent(sessionId)}/snapshot',
      );
      if (_disposed || (generation != null && generation != _generation)) {
        return null;
      }
      final snapshot = SessionSnapshot.fromJson(raw);
      _retry?.cancel();
      _retry = null;
      _retries = 0;
      _applyHeld();
      state = _view.copyWith(
        state: keepShownIds(
          _view.state?.messages ?? const [],
          snapshotState(raw),
        ),
        partialOutputLost: snapshot.partialOutputLost,
        transcriptMissing: snapshot.transcriptMissing,
        clearTranscriptMissing: snapshot.transcriptMissing == null,
        workFolderMissing: snapshot.workFolderMissing,
        clearWorkFolderMissing: snapshot.workFolderMissing == null,
        stale: false,
      );
      return snapshot;
    } on PircException catch (error) {
      if (_disposed || (generation != null && generation != _generation)) {
        return null;
      }
      final handled = ref.read(connectionProvider.notifier).report(error);
      if (error is ApiError && error.status == 404) {
        _gone();
      } else if (_view.state != null) {
        _readAgainLater();
      } else if (!handled) {
        state = _view.copyWith(error: error);
      }
      return null;
    }
  }

  /// The conversation was deleted: nothing more is asked about it.
  void _gone() {
    _retry?.cancel();
    _retry = null;
    _heartbeat?.stop();
    _heartbeat = null;
    _detachStream();
    state = _view.copyWith(deleted: true, clearLease: true);
  }

  /// A shown page is now behind: says so and reads again, backing off.
  void _readAgainLater() {
    state = _view.copyWith(stale: true);
    _retry?.cancel();
    _retry = Timer(reconnectDelay(_retries++, 0), () {
      _retry = null;
      unawaited(reload());
    });
  }

  /// Loads a new snapshot and continues the stream from its watermark; opens
  /// the session when its first snapshot had failed (the explicit Try again
  /// path).
  ///
  /// A request while a read is in flight asks for one more read after it, so
  /// an update that arrives while an earlier snapshot is on the wire is not
  /// lost to that now-stale answer.
  Future<void> reload() async {
    if (_disposed) return;
    if (_reloading) {
      _reloadAgain = true;
      return;
    }
    final connection = _connection;
    if (connection == null) return;
    await _runRefresh(generation: _generation, open: _stream == null);
  }

  /// The user goes on without the missing transcript
  /// ([SessionView.transcriptMissing]); false when the host could not.
  Future<bool> continueWithoutTranscript() async {
    final connection = _connection;
    if (connection == null) return false;
    try {
      await connection.api.post(
        '/api/sessions/${Uri.encodeComponent(sessionId)}/transcript',
        const <String, Object?>{},
      );
    } on PircException catch (error) {
      ref.read(connectionProvider.notifier).report(error);
      return false;
    }
    await reload();
    return true;
  }

  /// Makes the folder of this Work again, empty
  /// ([SessionView.workFolderMissing]); null when it is there, else why not.
  Future<PircException?> restoreWorkFolder() async {
    final connection = _connection;
    if (connection == null) return const TransportException('offline');
    try {
      await connection.api.post(
        '/api/sessions/${Uri.encodeComponent(sessionId)}/work-folder',
        const <String, Object?>{},
      );
    } on PircException catch (error) {
      ref.read(connectionProvider.notifier).report(error);
      return error;
    }
    await reload();
    return null;
  }

  /// A hint or verification event only prompts a read of an already open
  /// session. With no stream (an initial snapshot that failed) it does
  /// nothing: reading a hint never opens a session or takes control.
  void _refreshAfterHint() {
    if (_disposed) return;
    if (_reloading) {
      _refreshAgain = true;
      return;
    }
    if (_stream == null) return;
    final connection = _connection;
    if (connection == null) return;
    unawaited(_runRefresh(generation: _generation, open: false));
  }

  Future<void> _runRefresh({
    required int generation,
    required bool open,
  }) async {
    _reloading = true;
    _reloadAgain = false;
    _refreshAgain = false;
    var shouldOpen = open;
    try {
      while (true) {
        if (_disposed || generation != _generation) return;
        final connection = _connection;
        if (connection == null) return;
        if (shouldOpen) {
          await _open(generation, connection);
        } else {
          final snapshot = await _snapshot(connection, generation: generation);
          if (snapshot != null && !_disposed && generation == _generation) {
            _resumeStream(snapshot.watermark);
          }
        }
        if (_disposed || generation != _generation) return;
        if (_reloadAgain) {
          _reloadAgain = false;
          _refreshAgain = false;
          shouldOpen = _stream == null;
        } else if (_refreshAgain) {
          _refreshAgain = false;
          if (_stream == null) return;
          shouldOpen = false;
        } else {
          return;
        }
      }
    } finally {
      if (generation == _generation) {
        _reloading = false;
        _reloadAgain = false;
        _refreshAgain = false;
      }
    }
  }

  void _resumeStream(Cursor watermark) {
    final stream = _stream;
    if (stream == null) return;
    if (stream.state == EventConnectionState.connected &&
        stream.cursor == watermark) {
      return;
    }
    stream.resumeFrom(watermark);
  }

  /// Streamed text waiting for the next frame: a fast reply sends many pieces
  /// for each one that can be drawn.
  final _held = <EventEnvelope>[];

  void _hold(EventEnvelope envelope, MessageDelta delta) {
    final last = _held.lastOrNull;
    final before = last?.event;
    if (last == null ||
        before is! MessageDelta ||
        last.runnerEpoch != envelope.runnerEpoch ||
        before.messageId != delta.messageId ||
        before.thinking != delta.thinking) {
      if (_held.isEmpty) {
        SchedulerBinding.instance.scheduleFrameCallback((_) => _applyHeld());
      }
      _held.add(envelope);
      return;
    }
    _held.last = EventEnvelope(
      sessionId: envelope.sessionId,
      runnerEpoch: envelope.runnerEpoch,
      sequence: envelope.sequence,
      cursor: envelope.cursor,
      event: MessageDelta(
        before.delta + delta.delta,
        thinking: delta.thinking,
        messageId: delta.messageId,
      ),
    );
  }

  /// Applies the held text in one step. Also called ahead of anything else
  /// that reads or replaces the timeline, which keeps the order of arrival.
  void _applyHeld() {
    if (_disposed || _held.isEmpty) return;
    final current = state.state;
    if (current == null) {
      _held.clear();
      return;
    }
    var next = current;
    for (final envelope in _held) {
      next = reduceEvent(next, envelope);
    }
    _held.clear();
    state = state.copyWith(state: next);
    // A failed read is already waiting for its next try.
    if (next.needsSnapshot && _retry == null) unawaited(reload());
  }

  void _onSignal(EventStreamSignal signal) {
    if (signal case EventReceived(:final event) when event.type == 'pi_event') {
      final envelope = normalizeEvent(event.raw);
      if (envelope.event case final MessageDelta delta
          when state.state != null) {
        _hold(envelope, delta);
        return;
      }
    }
    _applyHeld();
    switch (signal) {
      case EventReceived(:final event):
        if (event.type == 'control_changed') {
          _applyControlEvent(event.data);
          return;
        }
        if (event.type == 'interaction_answered') {
          _applyInteractionAnswered(event.data);
          return;
        }
        if (event.type == 'run_checks_round') {
          // The round changed; only a fresh snapshot says its current outcome.
          _refreshAfterHint();
          return;
        }
        final current = state.state;
        if (current == null) return;
        final envelope = normalizeEvent(event.raw);
        switch (envelope.event) {
          case SessionDeleted():
            _gone();
            return;
          case PanelChanged(:final sections):
            _bumpPanels([...sections, anyPanelChange]);
          case CheckpointsChanged():
            _bumpPanels(const ['checkpoints']);
          default:
            // The workspace (files, Git, terminals) may have changed during
            // the run; the agent names none of those sections.
            final data = event.data;
            if (event.type == 'pi_event' &&
                data is Map &&
                data['type'] == 'agent_settled') {
              _bumpPanels(const [anyPanelChange]);
            }
        }
        final next = reduceEvent(current, envelope);
        state = state.copyWith(state: next);
        // A failed read is already waiting for its next try.
        if (next.needsSnapshot && _retry == null) unawaited(reload());
      case SnapshotNeeded():
        unawaited(reload());
      case ConnectionChanged(state: final events):
        state = state.copyWith(events: events);
        // After a reconnect the lease may have moved on.
        if (events == EventConnectionState.connected &&
            state.control != ControlState.unknown) {
          unawaited(readControl());
        }
      case HintReceived():
        break;
      case StreamStopped(:final error):
        if (error is ApiError &&
            (error.status == 404 || error.code == 'in_trash')) {
          return _gone();
        }
        ref.read(connectionProvider.notifier).report(error);
    }
  }

  void _bumpPanels(List<String> sections) => state = state.copyWith(
    panels: {
      ...state.panels,
      for (final section in sections) section: (state.panels[section] ?? 0) + 1,
    },
  );

  /// `control_changed` names the new holder, or nobody on release. Another
  /// client taking over leaves a notice and keeps the composer usable.
  void _applyControlEvent(Object? data) {
    final raw = data is Map ? data : const {};
    final clientId = raw['clientId'];
    if (clientId == null) {
      _heartbeat?.stop();
      state = state.copyWith(
        control: ControlState.unknown,
        clearLease: true,
        clearContinuedOn: true,
      );
      return;
    }
    if (clientId is! String || clientId.isEmpty) return;
    final holder = raw['holder'] is Map
        ? ControlHolder.fromJson(raw['holder'])
        : null;
    // The same client ID can hold a lease this page does not: another window
    // of the browser, or the phone's quick reply.
    final held = _heartbeat;
    final holds = held != null && held.running;
    final generation = raw['generation'];
    final replaced =
        holds && generation is int && generation > held.lease.generation;
    final mine = clientId == _clientId && holds && !replaced;
    if (clientId == _clientId && !mine) {
      held?.stop();
      state = state.copyWith(
        control: replaced ? ControlState.other : ControlState.unknown,
        clearLease: true,
        clearContinuedOn: true,
      );
      return;
    }
    if (!mine) _heartbeat?.stop();
    final current = state.lease;
    final lease = mine && current != null && current.clientId == clientId
        ? current.copyWith(holder: holder)
        : ControlLease(clientId: clientId, generation: 0, holder: holder);
    final notice = mine || (holder?.name.isEmpty ?? true) ? null : holder!.name;
    state = state.copyWith(
      control: mine ? ControlState.mine : ControlState.other,
      lease: lease,
      continuedOn: notice,
      clearContinuedOn: notice == null,
    );
    if (!mine && notice == null) _resolveHolder(lease, forNotice: true);
  }

  /// `interaction_answered` carries the real end: status, answering client
  /// and time. Apply it to the open question at once; an event for a question
  /// this snapshot does not know asks for a fresh one.
  void _applyInteractionAnswered(Object? data) {
    final raw = data is Map ? data : const {};
    final id = raw['interactionId'];
    final current = state.state;
    if (id is! String || id.isEmpty || current == null) return;
    final reported = raw['status'];
    if (reported is! String && raw['cancelled'] != true) {
      // An older event without an end status: only a snapshot can say, and a
      // question that disappeared gets the neutral fallback.
      unawaited(reload());
      return;
    }
    final status = reported is String ? reported : 'cancelled';
    final answeredBy = raw['answeredBy'] is String
        ? raw['answeredBy'] as String
        : null;
    final resolvedAt = raw['resolvedAt'] is num
        ? (raw['resolvedAt'] as num).toInt()
        : null;
    var found = false;
    final interactions = [
      for (final interaction in current.interactions)
        if (interaction.id == id)
          () {
            found = true;
            return interaction.copyWith(
              status: status,
              statusKnown: true,
              answeredBy: answeredBy,
              resolvedAt: resolvedAt,
              confirmed: raw['confirmed'] is bool
                  ? raw['confirmed'] as bool
                  : null,
            );
          }()
        else
          interaction,
    ];
    if (!found) {
      unawaited(reload());
      return;
    }
    state = state.copyWith(state: current.copyWith(interactions: interactions));
  }

  /// Reads the name of a holder this Gateway did not name itself.
  void _resolveHolder(
    ControlLease? lease, {
    bool forNotice = false,
    int? generation,
  }) {
    if (lease == null ||
        (lease.holder?.name.isNotEmpty ?? false) ||
        lease.expired ||
        lease.clientId == _clientId) {
      return;
    }
    final clientId = lease.clientId;
    final guard = generation ?? _generation;
    unawaited(
      ref.read(clientNamesProvider.notifier).resolve(clientId).then((client) {
        if (_disposed || guard != _generation || client == null) return;
        final current = state.lease;
        if (current == null || current.clientId != clientId) return;
        final holder = ControlHolder(
          name: client.name,
          kind: client.kind,
          lastActionAt: current.holder?.lastActionAt,
        );
        state = state.copyWith(
          lease: current.copyWith(holder: holder),
          continuedOn: forNotice && state.control == ControlState.other
              ? client.name
              : null,
        );
      }),
    );
  }

  Future<void> _takeControlIfFree(int generation, Connection connection) async {
    final leases = ControlLeaseClient(connection.api);
    try {
      final lease = await leases.read(sessionId);
      if (_disposed || generation != _generation) return;
      if (lease == null || lease.expired || lease.clientId == _clientId) {
        await takeControl(
          generation: lease?.clientId == _clientId ? lease?.generation : null,
          generationGuard: generation,
        );
      } else {
        state = state.copyWith(control: ControlState.other, lease: lease);
        _resolveHolder(lease, generation: generation);
      }
    } on PircException catch (error) {
      if (!_disposed && generation == _generation && error is LostControl) {
        await readControl(generationGuard: generation);
      }
    }
  }

  /// Takes the lease; [force] takes it from another client. Returns the held
  /// lease, or null when it could not be taken.
  Future<ControlLease?> takeControl({
    bool force = false,
    int? generation,
    int? generationGuard,
  }) async {
    // A second lease of this page would take the first one's place.
    while (_acquiring != null) {
      final other = await _acquiring!.then<ControlLease?>(
        (lease) => lease,
        onError: (Object _) => null,
      );
      if (other != null) return other;
    }
    final acquiring = _acquire(
      force: force,
      generation: generation,
      generationGuard: generationGuard,
    );
    _acquiring = acquiring;
    try {
      return await acquiring;
    } finally {
      if (identical(_acquiring, acquiring)) _acquiring = null;
    }
  }

  Future<ControlLease?> _acquire({
    required bool force,
    int? generation,
    int? generationGuard,
  }) async {
    final guard = generationGuard ?? _generation;
    final connection = _connection;
    if (connection == null) return null;
    final leases = ControlLeaseClient(connection.api);
    try {
      final lease = await leases.acquire(
        sessionId,
        clientId: _clientId,
        generation: generation,
        force: force,
        clientName: _clientName,
      );
      if (_disposed || guard != _generation) return null;
      _heartbeat?.stop();
      _heartbeat = LeaseHeartbeat(
        leases,
        sessionId,
        lease,
        visible:
            WidgetsBinding.instance.lifecycleState == null ||
            WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
        onLost: (_) {
          if (guard == _generation) {
            unawaited(readControl(generationGuard: guard));
          }
        },
        clientName: _clientName,
      )..start();
      state = state.copyWith(
        control: ControlState.mine,
        lease: lease,
        clearContinuedOn: true,
      );
      return lease;
    } on LostControl {
      if (!_disposed && guard == _generation) {
        await readControl(retake: false, generationGuard: guard);
      }
    } on ApiError catch (error) {
      if (!_disposed && guard == _generation && error.status == 409) {
        await readControl(retake: false, generationGuard: guard);
      }
    }
    return null;
  }

  /// The lease a send needs. Without control it reads who holds it: another
  /// client that acted within 30 seconds asks [confirm] first; then control
  /// is taken with `force` and the send goes on.
  Future<SendLease> leaseForSend({
    Future<bool> Function(String name)? confirm,
  }) async {
    final held = heldLease;
    if (held != null) return LeaseGranted(held);
    final guard = _generation;
    final connection = _connection;
    if (connection == null) return const LeaseRefused();
    bool moved() => _disposed || guard != _generation;
    final leases = ControlLeaseClient(connection.api);
    try {
      // A second round for a holder the first reading did not show: the Node
      // keeps a lease the Gateway no longer knows about.
      for (final again in const [false, true]) {
        final lease = await leases.read(sessionId);
        if (moved()) return const LeaseDeclined();
        final other =
            lease != null && !lease.expired && lease.clientId != _clientId;
        if (other) {
          var holder = lease.holder;
          if (holder == null || holder.name.isEmpty) {
            final client = await ref
                .read(clientNamesProvider.notifier)
                .resolve(lease.clientId);
            if (moved()) return const LeaseDeclined();
            if (client != null) {
              holder = ControlHolder(
                name: client.name,
                kind: client.kind,
                lastActionAt: holder?.lastActionAt,
              );
            }
          }
          state = state.copyWith(
            control: ControlState.other,
            lease: lease.copyWith(holder: holder),
          );
          final last = holder?.lastActionAt;
          final recent =
              last != null &&
              ref.read(clockProvider)().millisecondsSinceEpoch - last <
                  const Duration(seconds: 30).inMilliseconds;
          if (recent) {
            final name = holder?.name ?? '';
            if (confirm == null || !await confirm(name)) {
              return const LeaseDeclined();
            }
            if (moved()) return const LeaseDeclined();
          }
        }
        final force = other || again;
        final taken = await takeControl(force: force, generationGuard: guard);
        if (moved()) return const LeaseDeclined();
        if (taken != null) return LeaseGranted(taken);
        if (force) break;
      }
      return LeaseRefused(holder: _holderName);
    } on PircException catch (error) {
      if (moved()) return const LeaseDeclined();
      return LeaseRefused(holder: _holderName, error: error);
    }
  }

  /// The other client that has control, when its name is known.
  String? get _holderName {
    final lease = state.lease;
    if (lease == null || lease.clientId == _clientId) return null;
    final name = lease.holder?.name;
    return name == null || name.isEmpty ? null : name;
  }

  /// Reads who holds the lease now (after losing it); takes a free lease
  /// unless [retake] is false.
  Future<void> readControl({bool retake = true, int? generationGuard}) async {
    final guard = generationGuard ?? _generation;
    final connection = _connection;
    if (connection == null) return;
    final leases = ControlLeaseClient(connection.api);
    final before = _heartbeat;
    try {
      final lease = await leases.read(sessionId);
      // A lease taken while this was read is newer than the reading.
      if (_disposed || guard != _generation || before != _heartbeat) return;
      final mine =
          lease != null &&
          !lease.expired &&
          lease.clientId == _clientId &&
          (before?.running ?? false) &&
          before!.lease.generation == lease.generation;
      if (!mine) _heartbeat?.stop();
      state = state.copyWith(
        control: mine
            ? ControlState.mine
            : lease == null || lease.expired
            ? ControlState.unknown
            : ControlState.other,
        lease: lease,
        clearLease: lease == null,
        clearContinuedOn: mine,
      );
      _resolveHolder(lease, generation: guard);
      if (retake && (lease == null || lease.expired) && guard == _generation) {
        await takeControl(generationGuard: guard);
      }
    } on PircException {
      // Leave the state as it is; the next action reads it again.
    }
  }

  /// The held lease for commands; null when this device does not control.
  ControlLease? get heldLease =>
      state.control == ControlState.mine ? _heartbeat?.lease : null;

  /// A command found that the lease it named is gone.
  void lostControl() {
    dropControl();
    unawaited(readControl());
  }

  /// Forgets the lease, so that the next use takes a new one.
  void dropControl() {
    _heartbeat?.stop();
    _heartbeat = null;
    state = state.copyWith(control: ControlState.unknown, clearLease: true);
  }

  // `build` runs again on the same notifier when the connection changes, so
  // what was closed is cleared: a later close must not touch it again.
  void _close() {
    _disposed = true;
    _reloading = false;
    _reloadAgain = false;
    _refreshAgain = false;
    _retry?.cancel();
    _retry = null;
    _detachStream();
    final heartbeat = _heartbeat;
    _heartbeat = null;
    heartbeat?.stop();
    final connection = _connection;
    if (heartbeat != null && connection != null) {
      ControlLeaseClient(
        connection.api,
      ).release(sessionId, heartbeat.lease).ignore();
    }
  }
}
