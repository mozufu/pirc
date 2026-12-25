import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../cache/snapshot_reads.dart' show sharedComputerProvider;
import '../cache/snapshot_store.dart' show SnapshotBackend;
import '../format.dart' show clockProvider;
import 'diagnostic_event.dart';
import 'diagnostic_record.dart';

/// A request answered later than this is recorded as slow.
const diagnosticSlowRequest = Duration(seconds: 5);

/// Alike events within this time are counted rather than kept, where the app
/// repeats them by itself.
const _repeatWindow = Duration(seconds: 60);

/// Requests the app makes on a timer. While they get no answer, one line a
/// minute says so.
const _periodicRoutes = {
  '/api/capabilities',
  '/api/sessions/:id/control/heartbeat',
  '/api/pairing/requests/:id',
  '/api/provider-auth/sessions/:id',
};

/// Turns what happens into [DiagnosticRecord] events. It is the observer of
/// every connection's transport; nothing it takes in is kept unless it fits a
/// field of [DiagnosticEvent].
class Diagnostics implements ClientObserver {
  Diagnostics({DateTime Function()? now, DiagnosticRecord? record})
    : _now = now ?? DateTime.now,
      record = record ?? DiagnosticRecord(now: now);

  final DateTime Function() _now;
  final DiagnosticRecord record;
  final _recent = <String, (int, int)>{};

  int get _time => _now().millisecondsSinceEpoch;

  void add(DiagnosticEvent event) => record.add(event);

  Future<void> clear() {
    _recent.clear();
    return record.clear();
  }

  /// Adds [event] unless one with the same [key] was kept within the last
  /// minute; the next one kept says how many were left out.
  void _addRepeating(String key, DiagnosticEvent event) {
    final last = _recent[key];
    if (last != null && event.time - last.$1 < _repeatWindow.inMilliseconds) {
      _recent[key] = (last.$1, last.$2 + 1);
      return;
    }
    if (_recent.length > 100) _recent.clear();
    _recent[key] = (event.time, 0);
    add(last == null || last.$2 == 0 ? event : event.withRepeats(last.$2));
  }

  @override
  void request(RequestReport report) {
    final slow = report.duration > diagnosticSlowRequest;
    if (!report.failed && !slow) return;
    final event = DiagnosticEvent(
      report.failed ? DiagnosticType.requestFailed : DiagnosticType.requestSlow,
      time: _time,
      method: report.method,
      route: report.path,
      status: report.status,
      code: report.code,
      failure: report.failure?.name,
      requestId: report.requestId,
      durationMs: report.duration.inMilliseconds,
    );
    if (report.status == null && _periodicRoutes.contains(event.route)) {
      _addRepeating('${event.method} ${event.route} ${event.failure}', event);
    } else {
      add(event);
    }
  }

  @override
  void command(CommandReport report) => add(
    DiagnosticEvent(
      report.result == null
          ? DiagnosticType.commandSent
          : DiagnosticType.commandEnded,
      time: _time,
      commandId: report.commandId,
      sessionId: report.sessionId,
      command: report.kind,
      result: report.result?.name,
      code: report.code,
      requestId: report.requestId,
      durationMs: report.duration?.inMilliseconds,
    ),
  );

  @override
  void stream(StreamReport report) => add(
    DiagnosticEvent(
      switch (report.change) {
        StreamChange.lost => DiagnosticType.streamLost,
        StreamChange.restored => DiagnosticType.streamRestored,
        StreamChange.gap => DiagnosticType.streamGap,
        StreamChange.stopped => DiagnosticType.streamStopped,
      },
      time: _time,
      stream: report.stream == StreamKind.hints
          ? DiagnosticStream.hints
          : DiagnosticStream.events,
      sessionId: report.sessionId,
      closeCode: report.closeCode,
      status: report.status,
      requestId: report.requestId,
      awayMs: report.away?.inMilliseconds,
      attempts: report.attempts,
      gap: report.reason == null ? null : _gap(report.reason!),
    ),
  );

  static DiagnosticGap _gap(String reason) => switch (reason) {
    'backpressure' => DiagnosticGap.backpressure,
    'cursor_expired_or_epoch_changed' =>
      DiagnosticGap.cursorExpiredOrEpochChanged,
    'cursor_expired' => DiagnosticGap.cursorExpired,
    _ => DiagnosticGap.other,
  };

  /// An error nothing caught: its type and where it was thrown, never what it
  /// says.
  void uncaught(Object error, StackTrace? stack, DiagnosticSource source) {
    final event = DiagnosticEvent(
      DiagnosticType.uncaughtError,
      time: _time,
      source: source,
      error: diagnosticErrorType(error),
      frames: diagnosticFrames(stack),
      buildId: diagnosticBuildId(stack),
    );
    final top = event.frames.firstOrNull;
    _addRepeating(
      'error ${event.error} ${top?.file} ${top?.line} ${top?.offset}',
      event,
    );
  }

  /// Records what Flutter and Dart report as uncaught, and then does what
  /// they did before.
  void installErrorHooks() {
    final flutter = FlutterError.onError;
    FlutterError.onError = (details) {
      // A silent one is expected (an image that did not load).
      if (!details.silent) {
        _quietly(
          () => uncaught(
            details.exception,
            details.stack,
            DiagnosticSource.flutter,
          ),
        );
      }
      (flutter ?? FlutterError.presentError)(details);
    };
    final platform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      _quietly(() => uncaught(error, stack, DiagnosticSource.platform));
      return platform?.call(error, stack) ?? false;
    };
  }

  static void _quietly(void Function() action) {
    try {
      action();
    } on Object {
      // Recording an error never raises another.
    }
  }

  void dispose() => record.dispose();
}

/// The record's storage, opened by `main`; null keeps it in memory (tests, and
/// a browser without IndexedDB).
final diagnosticStorageProvider = Provider<SnapshotBackend?>((ref) => null);

/// The instance `main` made before the first frame, so that errors of the
/// start are recorded; tests get one of their own.
final diagnosticsInstanceProvider = Provider<Diagnostics>((ref) {
  final diagnostics = Diagnostics(now: ref.watch(clockProvider));
  ref.onDispose(diagnostics.dispose);
  return diagnostics;
});

/// The diagnostic record, kept on the device unless this is a shared computer
/// ("This is a shared computer" keeps it in memory for the session). It
/// depends on nothing of the connection, which reports to it.
final diagnosticsProvider = Provider<Diagnostics>((ref) {
  final diagnostics = ref.watch(diagnosticsInstanceProvider);
  final storage = ref.watch(diagnosticStorageProvider);
  ref.listen(
    sharedComputerProvider,
    (_, shared) => diagnostics.record.use(
      shared ? null : storage,
      erase: shared ? storage : null,
    ),
    fireImmediately: true,
  );
  return diagnostics;
});
