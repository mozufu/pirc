import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../connection/connection.dart';
import '../format.dart' show clockProvider;
import 'diagnostic_event.dart';
import 'diagnostics.dart';

/// Records the app starting, leaving and returning, and the connection's state
/// changes. Watched by the app for as long as it runs.
final diagnosticsRecorderProvider = Provider<void>((ref) {
  final diagnostics = ref.watch(diagnosticsProvider);
  final now = ref.watch(clockProvider);
  int time() => now().millisecondsSinceEpoch;

  diagnostics.add(DiagnosticEvent(DiagnosticType.appStarted, time: time()));

  int? backgroundedAt;
  final lifecycle = AppLifecycleListener(
    onStateChange: (state) {
      switch (state) {
        case AppLifecycleState.hidden ||
            AppLifecycleState.paused ||
            AppLifecycleState.detached:
          if (backgroundedAt != null) return;
          backgroundedAt = time();
          diagnostics.add(
            DiagnosticEvent(DiagnosticType.appBackgrounded, time: time()),
          );
          // The app may be stopped while it is away.
          unawaited(diagnostics.record.flush());
        case AppLifecycleState.resumed:
          final since = backgroundedAt;
          if (since == null) return;
          backgroundedAt = null;
          diagnostics.add(
            DiagnosticEvent(
              DiagnosticType.appResumed,
              time: time(),
              awayMs: time() - since,
            ),
          );
        case AppLifecycleState.inactive:
          break;
      }
    },
  );
  ref.onDispose(lifecycle.dispose);

  DiagnosticState? last;
  int? lostAt;
  ref.listen(connectionProvider, (_, status) {
    final state = _stateOf(status.phase);
    if (state == null || state == last) return;
    final wasOnline = last == DiagnosticState.online;
    last = state;
    final online = state == DiagnosticState.online;
    final error = online ? null : status.error;
    diagnostics.add(
      DiagnosticEvent(
        DiagnosticType.connection,
        time: time(),
        state: state,
        reason: _reasonOf(status, error),
        status: error is ApiError ? error.status : null,
        code: error is ApiError ? error.code : null,
        requestId: error is PircException ? error.requestId : null,
        awayMs: online && lostAt != null ? time() - lostAt! : null,
      ),
    );
    if (online) {
      lostAt = null;
    } else if (wasOnline) {
      lostAt = time();
    }
  }, fireImmediately: true);
});

DiagnosticState? _stateOf(ConnectionPhase phase) => switch (phase) {
  ConnectionPhase.starting || ConnectionPhase.connecting => null,
  ConnectionPhase.online => DiagnosticState.online,
  ConnectionPhase.offline => DiagnosticState.offline,
  ConnectionPhase.unpaired => DiagnosticState.unpaired,
  ConnectionPhase.upgradeRequired => DiagnosticState.upgradeRequired,
  ConnectionPhase.signedOut => DiagnosticState.signedOut,
  ConnectionPhase.tokenUnreadable => DiagnosticState.tokenUnreadable,
};

DiagnosticReason? _reasonOf(ConnectionStatus status, Object? error) {
  if (status.pairingExpired) return DiagnosticReason.unauthorized;
  return switch (error) {
    null => null,
    RequestTimeout() => DiagnosticReason.timeout,
    TransportException() => DiagnosticReason.network,
    PairingRequired() => DiagnosticReason.unauthorized,
    ClientUpgradeRequired() => DiagnosticReason.upgrade,
    ApiError() => DiagnosticReason.http,
    _ =>
      status.phase == ConnectionPhase.tokenUnreadable
          ? DiagnosticReason.credentials
          : DiagnosticReason.other,
  };
}
