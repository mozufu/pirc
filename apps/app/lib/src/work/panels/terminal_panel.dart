import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:xterm/xterm.dart';

import '../../../l10n/app_localizations.dart';
import '../../connection/connection.dart';
import '../../connection/data.dart';
import '../../diagnostics/shown_error.dart';
import '../../route_transition.dart';
import '../session_controller.dart';
import 'panel_common.dart';
import 'panel_stream.dart';

/// How long to wait between reads of a terminal still being prepared.
final terminalPollProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 1),
);

/// 10b. Terminals: the list (`GET|POST …/terminals`, `…/close`) and the
/// full-screen terminal on the stream socket. Create, type, resize and
/// close need the control lease; without it the screen is read-only.
class TerminalsPanel extends ConsumerStatefulWidget {
  const TerminalsPanel({super.key, required this.sessionId});
  final String sessionId;

  @override
  ConsumerState<TerminalsPanel> createState() => _TerminalsPanelState();
}

class _TerminalsPanelState extends ConsumerState<TerminalsPanel> {
  bool _creating = false;
  ({String text, bool unknown, VoidCallback? action, String? requestId})?
  _failure;

  PanelKey get _key =>
      panelKey(widget.sessionId, 'terminals', sections: const [anyPanelChange]);

  String _notStarted(AppLocalizations l10n, Object? code, Object? state) =>
      code == 'isolated_terminal_unavailable'
      ? l10n.terminalIsolatedUnavailable
      : l10n.terminalNotStarted('${code ?? state ?? '-'}');

  Future<void> _create() async {
    if (!mounted || _creating || (_failure?.unknown ?? false)) return;
    final body = leaseBody(ref, widget.sessionId);
    final api = ref.read(apiProvider);
    if (body == null || api == null) return;
    final poll = ref.read(terminalPollProvider);
    setState(() {
      _creating = true;
      _failure = null;
    });
    final requestId = randomId();
    final path = sessionPath(widget.sessionId, 'terminals');
    try {
      var reply = await api.post(path, {
        ...body,
        'executionPath': 'isolated_work',
        'requestId': requestId,
        'cols': 80,
        'rows': 24,
      });
      // 202 while the work environment is prepared: read until it is ready.
      for (var i = 0; i < 60 && (reply as Map?)?['terminal'] == null; i++) {
        final request = reply is Map ? reply['workRequest'] : null;
        final state = request is Map ? request['state'] : null;
        if (state == 'not_started' || state == 'outcome_unknown') break;
        await Future<void>.delayed(poll);
        if (!mounted) return;
        reply = await api.get(path, query: {'workRequestId': requestId});
      }
      if (!mounted) return;
      ref.invalidate(panelReadProvider(_key));
      final terminal = (reply as Map?)?['terminal'];
      if (terminal is Map) {
        _open(terminal);
        return;
      }
      final request = reply is Map ? reply['workRequest'] : null;
      final code = request is Map ? request['errorCode'] : null;
      final state = request is Map ? request['state'] : null;
      final l10n = AppLocalizations.of(context);
      if (state == 'not_started') {
        setState(() {
          _failure = (
            text: _notStarted(l10n, code, state),
            unknown: false,
            action: () => _create(),
            requestId: null,
          );
        });
      } else if (state == 'outcome_unknown') {
        setState(() {
          _failure = (
            text: l10n.terminalStartUnknown,
            unknown: true,
            action: () => _check(requestId),
            requestId: null,
          );
        });
      } else {
        // The environment was still being prepared after the last read.
        setState(() {
          _failure = (
            text: l10n.terminalStillStarting,
            unknown: true,
            action: () => _check(requestId),
            requestId: null,
          );
        });
      }
    } on PircException catch (error) {
      if (!mounted) return;
      final routed = ref.read(connectionProvider.notifier).report(error);
      if (!mounted) return;
      if (routed) return;
      final l10n = AppLocalizations.of(context);
      final unknown = error is TransportException;
      setState(() {
        _failure = (
          text: unknown
              ? l10n.terminalStartUnknown
              : l10n.actionFailed(error.message),
          unknown: unknown,
          action: unknown ? () => _check(requestId) : () => _create(),
          requestId: shownRequestId(error),
        );
      });
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  /// Only reads this request's state; never creates another terminal. The
  /// unknown start and its notice stay until the read resolves it.
  Future<void> _check(String requestId) async {
    if (!mounted || _creating || _failure?.unknown != true) return;
    final api = ref.read(apiProvider);
    if (api == null) return;
    setState(() => _creating = true);
    final path = sessionPath(widget.sessionId, 'terminals');
    try {
      final reply = await api.get(path, query: {'workRequestId': requestId});
      if (!mounted) return;
      ref.invalidate(panelReadProvider(_key));
      final terminal = (reply as Map?)?['terminal'];
      if (terminal is Map) {
        setState(() => _failure = null);
        _open(terminal);
        return;
      }
      final request = reply is Map ? reply['workRequest'] : null;
      final state = request is Map ? request['state'] : null;
      final code = request is Map ? request['errorCode'] : null;
      final l10n = AppLocalizations.of(context);
      if (state == 'not_started') {
        setState(() {
          _failure = (
            text: _notStarted(l10n, code, state),
            unknown: false,
            action: () => _create(),
            requestId: null,
          );
        });
      } else if (state == 'outcome_unknown') {
        setState(() {
          _failure = (
            text: l10n.terminalStartUnknown,
            unknown: true,
            action: () => _check(requestId),
            requestId: null,
          );
        });
      } else {
        setState(() {
          _failure = (
            text: l10n.terminalStillStarting,
            unknown: true,
            action: () => _check(requestId),
            requestId: null,
          );
        });
      }
    } on PircException catch (error) {
      if (!mounted) return;
      final routed = ref.read(connectionProvider.notifier).report(error);
      if (!mounted) return;
      if (routed) return;
      final l10n = AppLocalizations.of(context);
      // The host never had the request: the wait is over.
      if (error is ApiError && error.code == 'terminal_request_not_found') {
        setState(() {
          _failure = (
            text: l10n.terminalRequestLost,
            unknown: false,
            action: () => _create(),
            requestId: null,
          );
        });
        return;
      }
      setState(() {
        _failure = (
          text: l10n.terminalStartUnknown,
          unknown: true,
          action: () => _check(requestId),
          requestId: shownRequestId(error),
        );
      });
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  void _open(Map terminal) => pushPircPage<void>(
    context,
    'terminal',
    TerminalPage(
      sessionId: widget.sessionId,
      terminalId: '${terminal['id']}',
      title: '${terminal['title'] ?? ''}',
    ),
    rootNavigator: false,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final control = canControl(ref, widget.sessionId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!control) ReadOnlyNote(sessionId: widget.sessionId),
        Padding(
          padding: const EdgeInsets.all(8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonalIcon(
              onPressed: control && !_creating && !(_failure?.unknown ?? false)
                  ? _create
                  : null,
              icon: const Icon(LucideIcons.plus, size: 16),
              label: Text(_creating ? l10n.terminalStarting : l10n.terminalNew),
            ),
          ),
        ),
        if (_failure != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: PircInlineNotice(
              key: const ValueKey('terminal-error'),
              tone: _failure!.unknown
                  ? PircInlineNoticeTone.warning
                  : PircInlineNoticeTone.danger,
              text: _failure!.text,
              reference: requestReference(context, _failure!.requestId),
              actionLabel: _failure!.action == null
                  ? null
                  : _failure!.unknown
                  ? l10n.checkStatus
                  : l10n.retry,
              actionKey: const ValueKey('terminal-error-action'),
              onAction: _creating ? null : _failure!.action,
            ),
          ),
        Expanded(
          child: PanelBody<Object?>(
            value: ref.watch(panelReadProvider(_key)),
            onRetry: () => ref.invalidate(panelReadProvider(_key)),
            emptyText: l10n.terminalsEmpty,
            isEmpty: (d) =>
                ((d as Map?)?['terminals'] as List?)?.isEmpty ?? true,
            builder: (d) => ListView(
              children: [
                for (final t in ((d! as Map)['terminals'] as List).cast<Map>())
                  ListTile(
                    leading: const Icon(LucideIcons.squareTerminal, size: 18),
                    title: Text('${t['title']}'),
                    subtitle: Text(
                      t['exited'] == true
                          ? l10n.terminalExited('${t['exitCode'] ?? '?'}')
                          : '${t['cwd']}',
                    ),
                    onTap: () => _open(t),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// The full-screen terminal: always dark, with the extra key row. Watching
/// needs no lease; typing and resizing carry it in every message.
class TerminalPage extends ConsumerStatefulWidget {
  const TerminalPage({
    super.key,
    required this.sessionId,
    required this.terminalId,
    required this.title,
  });

  final String sessionId;
  final String terminalId;
  final String title;

  @override
  ConsumerState<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalPageState extends ConsumerState<TerminalPage>
    with PanelStreamState {
  late Terminal terminal = _newTerminal();

  /// The terminal already shows the replay of an earlier connection.
  bool _replayed = false;
  int? _exitCode;
  bool _exited = false;
  ShownError? _error;
  bool _ctrl = false;

  @override
  void initState() {
    super.initState();
    unawaited(connectStream());
  }

  Terminal _newTerminal([Terminal? before]) {
    final next = Terminal(maxLines: 5000);
    // The replay is written at the size it is shown in.
    if (before != null) next.resize(before.viewWidth, before.viewHeight);
    next.onOutput = _input;
    next.onResize = (cols, rows, _, _) =>
        _send({'type': 'resize', 'cols': cols, 'rows': rows});
    return next;
  }

  /// The size on screen, for a shell that has not heard it: it starts at
  /// 80x24, and a resize before the stream or the lease went nowhere.
  void _sendSize() => _send({
    'type': 'resize',
    'cols': terminal.viewWidth,
    'rows': terminal.viewHeight,
  });

  @override
  String get streamPath => sessionPath(
    widget.sessionId,
    'terminals/${Uri.encodeComponent(widget.terminalId)}/stream',
  );

  @override
  void onFrame(Object? frame) {
    if (frame is! Map) return;
    switch (frame['type']) {
      case 'ready':
        // A new replay holds everything the last one did.
        if (_replayed) {
          setState(() {
            terminal = _newTerminal(terminal);
            _error = null;
          });
        }
        _replayed = true;
        streamLive();
        terminal.write('${frame['replay'] ?? ''}');
        _sendSize();
      case 'output':
        terminal.write('${frame['data'] ?? ''}');
      case 'exit':
        stopStream();
        setState(() {
          _exited = true;
          _exitCode = (frame['exitCode'] as num?)?.toInt();
        });
      case 'error':
        setState(() => _error = ShownError('${frame['message'] ?? ''}'));
        // The lease this page typed under is gone: offer to take it again.
        if (frame['code'] == 'lost_control') {
          ref
              .read(sessionControllerProvider(widget.sessionId).notifier)
              .lostControl();
        }
    }
  }

  void _send(Map<String, Object?> message) {
    final body = leaseBody(ref, widget.sessionId);
    if (body == null || _exited) return;
    sendFrame({...message, ...body});
  }

  Future<void> _takeControl() async {
    try {
      await ref
          .read(sessionControllerProvider(widget.sessionId).notifier)
          .takeControl(force: true);
    } on PircException catch (error) {
      if (mounted) setState(() => _error = ShownError.of(error));
    }
  }

  void _input(String data) {
    if (_ctrl && data.length == 1) {
      final code = data.toLowerCase().codeUnitAt(0);
      if (code >= 97 && code <= 122) data = String.fromCharCode(code - 96);
      setState(() => _ctrl = false);
    }
    _send({'type': 'input', 'data': data});
  }

  Future<void> _close() async {
    final body = leaseBody(ref, widget.sessionId);
    final api = ref.read(apiProvider);
    if (body != null && api != null) {
      try {
        await api.post(
          sessionPath(
            widget.sessionId,
            'terminals/${Uri.encodeComponent(widget.terminalId)}/close',
          ),
          body,
        );
      } on PircException {
        // Closed or gone already.
      }
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final control = ref.watch(
      sessionControllerProvider(
        widget.sessionId,
      ).select((view) => view.control == ControlState.mine),
    );
    ref.listen(
      sessionControllerProvider(widget.sessionId).select((v) => v.control),
      (_, next) {
        if (next == ControlState.mine) _sendSize();
      },
    );
    final live = !_exited && !cut && refused == null;
    final background = colors['terminal.bg'];
    Widget key(String label, String data) => TextButton(
      style: TextButton.styleFrom(foregroundColor: colors['terminal.text']),
      onPressed: control && live ? () => _input(data) : null,
      child: Text(label),
    );
    return Theme(
      data: PircTheme.of(Brightness.dark),
      child: Scaffold(
        backgroundColor: background,
        appBar: PircTopBar.appBar(
          backgroundColor: background,
          title: widget.title,
          actions: [
            if (!_exited)
              TextButton(
                onPressed: control ? _close : null,
                child: Text(l10n.terminalClose),
              ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              if (!control)
                ListTile(
                  dense: true,
                  title: Text(l10n.terminalReadOnly),
                  trailing: TextButton(
                    onPressed: _takeControl,
                    child: Text(l10n.takeControl),
                  ),
                ),
              if (cut && !_exited) disconnectedNotice(context),
              if (_error ?? (cut ? null : connectFailure) case final error?)
                ListTile(
                  dense: true,
                  title: Text(error.text),
                  subtitle: error.requestId == null
                      ? null
                      : RequestIdText(error.requestId),
                ),
              Expanded(
                child: TerminalView(
                  terminal,
                  key: ObjectKey(terminal),
                  readOnly: !control || !live,
                  backgroundOpacity: 1,
                  theme: TerminalThemes.defaultTheme,
                ),
              ),
              if (_exited || refused != null)
                ListTile(
                  title: Text(switch (refused) {
                    4404 => l10n.terminalGone,
                    4403 || 4401 => l10n.terminalRefused,
                    _ => l10n.terminalExited('${_exitCode ?? '?'}'),
                  }),
                  trailing: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(l10n.close),
                  ),
                )
              else
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      key('Esc', '\x1b'),
                      key('Tab', '\t'),
                      TextButton(
                        onPressed: control && live
                            ? () => setState(() => _ctrl = !_ctrl)
                            : null,
                        child: Text(_ctrl ? 'Ctrl ●' : 'Ctrl'),
                      ),
                      key('↑', '\x1b[A'),
                      key('↓', '\x1b[B'),
                      key('←', '\x1b[D'),
                      key('→', '\x1b[C'),
                      key('|', '|'),
                      key('~', '~'),
                      key('/', '/'),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
