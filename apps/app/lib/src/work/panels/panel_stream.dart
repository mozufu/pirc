import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../../l10n/app_localizations.dart';
import '../../connection/connection.dart';
import '../../connection/reconnect.dart';
import '../../diagnostics/shown_error.dart';

/// A terminal or browser stream that attaches again by itself. The stream
/// counts as cut from the moment its socket ends until [streamLive] is called
/// for a frame of the next one, and nothing is sent meanwhile.
mixin PanelStreamState<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  EventSocket? _socket;
  StreamSubscription<Object?>? _frames;
  Timer? _retry;
  int _attempts = 0;

  /// The attempt that counts: a later one replaces it, and what an earlier
  /// one brings is closed or ignored.
  int _current = 0;

  /// An attempt is on its way.
  bool _opening = false;

  /// The longest one attempt may take, as for the other event sockets.
  static const connectTimeout = Duration(seconds: 15);

  /// The stream ended and the next one has not answered yet.
  bool cut = false;

  /// The Gateway refused the stream for good: its close code (4403, 4404),
  /// also for an attempt it answered with 403 or 404.
  int? refused;

  /// The first connection has not settled yet.
  bool connecting = true;

  /// An error of the connection itself, such as a request ID to show.
  ShownError? connectFailure;

  String get streamPath;

  void onFrame(Object? frame);

  /// Sends [message] to a connected stream; drops it otherwise.
  void sendFrame(Object? message) {
    if (!cut && refused == null) _socket?.send(message);
  }

  /// The stream answered: it is connected again.
  void streamLive() {
    _attempts = 0;
    if (!cut && connectFailure == null) return;
    setState(() {
      cut = false;
      connectFailure = null;
    });
  }

  @override
  void initState() {
    super.initState();
    ref.listenManual(reconnectSignalProvider, (_, _) {
      // Only a stream that is waiting or trying: not a live or stopped one.
      if (_retry != null || _opening) retryStream();
    });
  }

  /// No further attempt: the stream has nothing left to say (an exit).
  void stopStream() {
    _current++;
    _opening = false;
    _retry?.cancel();
    _retry = null;
    _drop();
  }

  /// Lets go of the socket in place; nothing of it is heard again.
  void _drop() {
    unawaited(_frames?.cancel());
    _frames = null;
    unawaited(_socket?.close(1000, 'Closed'));
    _socket = null;
  }

  Future<void> connectStream() async {
    final attempt = ++_current;
    _retry?.cancel();
    _retry = null;
    _drop();
    final transport = ref.read(connectionProvider).connection?.transport;
    if (transport == null) return _lost();
    _opening = true;
    try {
      final pending = transport.connectEvents(Uri(path: streamPath));
      final socket = await pending.timeout(
        connectTimeout,
        onTimeout: () {
          // Close the socket if the abandoned attempt still succeeds.
          unawaited(
            pending.then(
              (abandoned) => abandoned.close(1000, 'Timed out'),
              onError: (Object _) {},
            ),
          );
          throw const TransportException('Panel socket connect timed out');
        },
      );
      if (!mounted || attempt != _current) {
        unawaited(socket.close());
        return;
      }
      _socket = socket;
      _frames = socket.messages.listen(
        onFrame,
        onError: (Object _) {},
        onDone: () {
          if (attempt == _current) _ended(socket.closeCode);
        },
      );
    } on PircException catch (error) {
      if (!mounted || attempt != _current) return;
      if (ref.read(connectionProvider.notifier).report(error)) return;
      // Refused for good, as by the close codes. A browser hides the status.
      if (error case EventSocketRefused(
        :final status?,
      ) when status == 403 || status == 404) {
        setState(() {
          cut = false;
          connectFailure = null;
          refused = 4000 + status;
        });
        return;
      }
      // No answer or a refused upgrade is tried again; anything else is
      // said as it is.
      setState(() => connectFailure = ShownError.of(error));
      if (error is TransportException) _lost();
    } finally {
      if (attempt == _current) {
        _opening = false;
        if (mounted && connecting) setState(() => connecting = false);
      }
    }
  }

  void _ended(int? code) {
    if (!mounted) return;
    _socket = null;
    if (code == 4401) {
      ref
          .read(connectionProvider.notifier)
          .report(const EventSocketRefused(401, 'Stream closed (4401)'));
    }
    if (code == 4401 || code == 4403 || code == 4404) {
      setState(() {
        cut = false;
        refused = code;
      });
      return;
    }
    _lost();
  }

  /// Marks the stream as cut and attaches again after a backoff.
  void _lost() {
    if (!mounted) return;
    setState(() => cut = true);
    _retry?.cancel();
    _retry = Timer(reconnectDelay(_attempts++, 0), () {
      _retry = null;
      unawaited(connectStream());
    });
  }

  /// Tries at once, from the notice's action.
  void retryStream() {
    _attempts = 0;
    unawaited(connectStream());
  }

  @override
  void dispose() {
    _current++;
    _retry?.cancel();
    _drop();
    super.dispose();
  }

  /// "Disconnected", with a try at once. Only while [cut].
  Widget disconnectedNotice(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: PircInlineNotice(
        key: const ValueKey('stream-disconnected'),
        tone: PircInlineNoticeTone.warning,
        icon: LucideIcons.cloudOff,
        text: l10n.panelDisconnected,
        reference: requestReference(context, connectFailure?.requestId),
        actionLabel: l10n.retry,
        actionKey: const ValueKey('stream-retry'),
        onAction: retryStream,
      ),
    );
  }
}
