import 'package:flutter/foundation.dart';

// The events of the diagnostic record. The record is an allowlist: an event is
// built only from the typed fields below, every string is checked against the
// shape it must have, and reading a stored event applies the same checks. No
// message text, file name, query, token, address or exception message has a
// field to go in.

/// What happened.
enum DiagnosticType {
  appStarted('app_started'),
  appBackgrounded('app_backgrounded'),
  appResumed('app_resumed'),
  connection('connection'),
  requestFailed('request_failed'),
  requestSlow('request_slow'),
  commandSent('command_sent'),
  commandEnded('command_ended'),
  streamLost('stream_lost'),
  streamRestored('stream_restored'),
  streamGap('stream_gap'),
  streamStopped('stream_stopped'),
  uncaughtError('uncaught_error');

  const DiagnosticType(this.wire);

  /// The name in the file.
  final String wire;
}

/// The connection states that are recorded. Connecting is not one of them: it
/// is a step between two of these.
enum DiagnosticState {
  online,
  offline,
  unpaired,
  upgradeRequired,
  signedOut,
  tokenUnreadable,
}

/// Why a connection left the online state.
enum DiagnosticReason {
  timeout,
  network,
  http,
  unauthorized,
  upgrade,
  credentials,
  other,
}

enum DiagnosticStream { events, hints }

/// Why the event stream could not deliver everything.
enum DiagnosticGap {
  backpressure,
  cursorExpiredOrEpochChanged,
  cursorExpired,
  other,
}

enum DiagnosticSource { flutter, platform }

/// Where an error was thrown.
///
/// A debug, profile or macOS build names a library and a line. A Web build has
/// only its script and a position. An Android release is built without debug
/// symbols, so a frame there is an offset into the compiled code, which
/// `flutter symbolize` turns into names with the release's symbol files and the
/// [DiagnosticEvent.buildId].
@immutable
class DiagnosticFrame {
  const DiagnosticFrame._({
    this.file,
    this.line,
    this.column,
    this.member,
    this.snapshot,
    this.virt,
    this.offset,
  });

  /// Null when [file] is not one of the shapes a frame may name (a path on
  /// this device, an address).
  static DiagnosticFrame? source(
    Object? file,
    Object? line,
    Object? column,
    Object? member,
  ) {
    if (file is! String || !_file.hasMatch(file)) return null;
    if (line is! int || line < 0) return null;
    return DiagnosticFrame._(
      file: file,
      line: line,
      column: column is int && column >= 0 ? column : null,
      member: member is String && _member.hasMatch(member) ? member : null,
    );
  }

  /// A frame of compiled code: the [snapshot] (`isolate` or `vm`), the offset
  /// into it and the address in the library, both hexadecimal.
  static DiagnosticFrame? compiled(
    Object? snapshot,
    Object? virt,
    Object? offset,
  ) {
    if (snapshot != 'isolate' && snapshot != 'vm') return null;
    if (offset is! String || !_hex.hasMatch(offset)) return null;
    return DiagnosticFrame._(
      snapshot: snapshot! as String,
      virt: virt is String && _hex.hasMatch(virt) ? virt : null,
      offset: offset,
    );
  }

  static final _file = RegExp(
    r'^(package:[a-z0-9_]+/[A-Za-z0-9_./-]{1,160}\.dart'
    r'|dart:[a-z_-]+(/[a-z0-9_]+\.dart)?'
    r'|main\.dart\.js(_\d+\.part\.js)?)$',
  );
  static final _member = RegExp(r'^(new )?[A-Za-z0-9_$.<>]{1,120}$');
  static final _hex = RegExp(r'^[0-9a-f]{1,16}$');

  final String? file;
  final int? line;
  final int? column;
  final String? member;
  final String? snapshot;
  final String? virt;
  final String? offset;

  Map<String, Object?> toJson() => {
    'file': ?file,
    'line': ?line,
    'column': ?column,
    'member': ?member,
    'snapshot': ?snapshot,
    'virt': ?virt,
    'offset': ?offset,
  };

  static DiagnosticFrame? fromJson(Object? json) {
    if (json is! Map) return null;
    return json['snapshot'] != null
        ? compiled(json['snapshot'], json['virt'], json['offset'])
        : source(json['file'], json['line'], json['column'], json['member']);
  }
}

/// The most frames an error keeps.
const diagnosticFrameLimit = 8;

final _vmFrame = RegExp(
  r'^#\d+\s+(.+?) \(((?:package|dart):[^\s)]+?):(\d+)(?::(\d+))?\)$',
);
final _scriptFrame = RegExp(
  r'(?:^\s*at |@)(?:.*[(/])?(main\.dart\.js(?:_\d+\.part\.js)?):(\d+):(\d+)\)?$',
);
final _compiledFrame = RegExp(
  r'^\s*#\d+ abs [0-9a-f]+(?: virt ([0-9a-f]+))? '
  r'_kDart(Isolate|Vm)SnapshotInstructions\+0x([0-9a-f]+)$',
);
final _buildIdLine = RegExp(r"^build_id: '([0-9a-f]{8,64})'$");

/// The top frames of [stack] that have one of the allowed shapes. Any other
/// line, a message among them, is skipped.
List<DiagnosticFrame> diagnosticFrames(StackTrace? stack) {
  if (stack == null) return const [];
  final frames = <DiagnosticFrame>[];
  for (final line in stack.toString().split('\n')) {
    if (frames.length == diagnosticFrameLimit) break;
    DiagnosticFrame? frame;
    if (_compiledFrame.firstMatch(line.trimRight()) case final match?) {
      frame = DiagnosticFrame.compiled(
        match[2]!.toLowerCase(),
        match[1],
        match[3],
      );
    } else if (_vmFrame.firstMatch(line) case final match?) {
      frame = DiagnosticFrame.source(
        match[2],
        int.tryParse(match[3]!),
        match[4] == null ? null : int.tryParse(match[4]!),
        match[1]!.replaceAll('<anonymous closure>', '<closure>'),
      );
    } else if (_scriptFrame.firstMatch(line.trimRight()) case final match?) {
      frame = DiagnosticFrame.source(
        match[1],
        int.tryParse(match[2]!),
        int.tryParse(match[3]!),
        // A release build's names are minified: the position says where.
        null,
      );
    }
    if (frame != null) frames.add(frame);
  }
  return frames;
}

/// The build a compiled stack trace came from; null in a symbolic one.
String? diagnosticBuildId(StackTrace? stack) {
  if (stack == null) return null;
  for (final line in stack.toString().split('\n')) {
    if (_buildIdLine.firstMatch(line.trimRight()) case final match?) {
      return match[1];
    }
  }
  return null;
}

final _errorType = RegExp(r'^[A-Za-z_$<>][A-Za-z0-9_$<>, .?:]{0,80}$');

/// The type of [error], never its message.
String diagnosticErrorType(Object error) =>
    _checkedType(error.runtimeType.toString());

String _checkedType(String type) =>
    _errorType.hasMatch(type) ? type : 'unknown';

/// The literal segments of the Gateway's routes. A segment that is not one of
/// these names a record (or a file, an account, a model) and is replaced.
const _routeWords = {
  'access', 'acknowledge', 'acquire', 'activity', 'advance', //
  'agent-preferences', 'answer', 'api', 'approval', 'approvals', 'approve',
  'attachments', 'background', 'browser', 'browser-consent', 'budget-requests',
  'calendar', 'cancel', 'capabilities', 'causal-roots', 'check', 'checkpoints',
  'checks', 'claim', 'claude-code', 'clients', 'close', 'command-domains',
  'commands', 'commits', 'confirm', 'consent', 'content', 'context', 'control',
  'conversation-submissions', 'default-model', 'deny', 'device', 'devices',
  'diff', 'discover', 'dismiss', 'dispatch', 'effect-approvals', 'entries',
  'environment', 'environment-transitions', 'events', 'files', 'forget', 'git',
  'grants', 'handovers', 'health', 'heartbeat', 'held', 'hints', 'history',
  'images', 'input', 'interactions', 'log', 'materialize', 'me', 'memory',
  'messages', 'model-approvals', 'models', 'modes', 'native-management',
  'nodes', 'observation-notifications', 'operations', 'pairing', 'panel',
  'pending-proposals', 'permissions', 'plan', 'pot-works', 'pots', 'prepare',
  'presets', 'preview', 'previews', 'project-config', 'project-trust',
  'promote', 'proposals', 'provider-auth', 'providers', 'push', 'read',
  'reader-model', 'reauthorize', 'receipt', 'receipts', 'recording',
  'recoveries', 'reject', 'release', 'renew', 'replies', 'requests',
  'reset-trust', 'restore', 'resume', 'retire', 'retry', 'revoke', 'rotate',
  'run', 'runs', 'schedules', 'search', 'sessions', 'settings', 'snapshot',
  'state', 'status', 'stop', 'stream', 'subscriptions', 'take-over',
  'terminals', 'test', 'thread', 'threads', 'updates', 'uploads', 'usage',
  'view', 'workspaces',
};

/// The route of [path] with every name replaced by `:id`; no query.
String diagnosticRoute(String path) {
  final cut = path.indexOf(RegExp('[?#]'));
  final segments = (cut < 0 ? path : path.substring(0, cut))
      .split('/')
      .where((segment) => segment.isNotEmpty)
      .toList();
  final kept = [
    for (final segment in segments.take(10))
      _routeWords.contains(segment) ? segment : ':id',
    if (segments.length > 10) '...',
  ];
  return '/${kept.join('/')}';
}

const _methods = {'GET', 'POST', 'PUT', 'PATCH', 'DELETE'};
final _requestId = RegExp(r'^[a-z0-9]{12}$');
final _recordId = RegExp(r'^[A-Za-z0-9_:-]{1,100}$');
final _code = RegExp(r'^[a-z0-9_]{1,64}$');
final _kind = RegExp(r'^[a-z_]{1,32}$');
final _hexId = RegExp(r'^[0-9a-f]{8,64}$');

String? _checkedMethod(String? value) => value == null
    ? null
    : _methods.contains(value.toUpperCase())
    ? value.toUpperCase()
    : 'OTHER';
String? _checked(RegExp shape, String? value) =>
    value != null && shape.hasMatch(value) ? value : null;

/// A server's error code; one that is not a plain identifier becomes `other`.
String? _checkedCode(String? value) => value == null || value.isEmpty
    ? null
    : _code.hasMatch(value)
    ? value
    : 'other';

const _results = {
  'accepted',
  'duplicate',
  'rejected',
  'uncertain',
  'notReceived',
  'refused',
};
const _failures = {'timeout', 'network', 'other'};

int? _count(Object? value) => value is int && value >= 0 ? value : null;
String? _text(Object? value) => value is String ? value : null;

T? _named<T extends Enum>(List<T> values, Object? name) {
  for (final value in values) {
    if (value.name == name) return value;
  }
  return null;
}

/// One event, ready to be kept and exported.
@immutable
class DiagnosticEvent {
  DiagnosticEvent(
    this.type, {
    required this.time,
    this.state,
    this.reason,
    String? method,
    String? route,
    int? status,
    String? code,
    String? failure,
    String? requestId,
    int? durationMs,
    int? awayMs,
    String? commandId,
    String? sessionId,
    String? command,
    String? result,
    this.stream,
    int? closeCode,
    int? attempts,
    this.gap,
    this.source,
    String? error,
    String? buildId,
    List<DiagnosticFrame> frames = const [],
    int? repeats,
  }) : method = _checkedMethod(method),
       route = route == null ? null : diagnosticRoute(route),
       status = _count(status),
       code = _checkedCode(code),
       failure = _failures.contains(failure) ? failure : null,
       requestId = _checked(_requestId, requestId),
       durationMs = _count(durationMs),
       awayMs = _count(awayMs),
       commandId = _checked(_recordId, commandId),
       sessionId = _checked(_recordId, sessionId),
       command = command == null ? null : _checked(_kind, command) ?? 'other',
       result = _results.contains(result) ? result : null,
       closeCode = _count(closeCode),
       attempts = _count(attempts),
       error = error == null ? null : _checkedType(error),
       buildId = _checked(_hexId, buildId),
       frames = List.unmodifiable(frames.take(diagnosticFrameLimit)),
       repeats = _count(repeats);

  /// Milliseconds since 1970 in UTC, the unit of the server's logs.
  final int time;
  final DiagnosticType type;
  final DiagnosticState? state;
  final DiagnosticReason? reason;
  final String? method;
  final String? route;
  final int? status;
  final String? code;

  /// Why no answer came: `timeout`, `network` or `other`.
  final String? failure;
  final String? requestId;
  final int? durationMs;

  /// How long the app, the connection or a stream was away.
  final int? awayMs;
  final String? commandId;
  final String? sessionId;
  final String? command;
  final String? result;
  final DiagnosticStream? stream;
  final int? closeCode;
  final int? attempts;
  final DiagnosticGap? gap;
  final DiagnosticSource? source;

  /// The type of an uncaught error.
  final String? error;

  /// The build of compiled frames ([DiagnosticFrame.offset]).
  final String? buildId;
  final List<DiagnosticFrame> frames;

  /// How many alike events were left out since the last one kept.
  final int? repeats;

  DiagnosticEvent withRepeats(int count) =>
      fromJson({...toJson(), 'repeats': count})!;

  Map<String, Object?> toJson() => {
    'time': time,
    'type': type.wire,
    'state': ?state?.name,
    'reason': ?reason?.name,
    'method': ?method,
    'route': ?route,
    'status': ?status,
    'code': ?code,
    'failure': ?failure,
    'requestId': ?requestId,
    'durationMs': ?durationMs,
    'awayMs': ?awayMs,
    'commandId': ?commandId,
    'sessionId': ?sessionId,
    'command': ?command,
    'result': ?result,
    'stream': ?stream?.name,
    'closeCode': ?closeCode,
    'attempts': ?attempts,
    'gap': ?gap?.name,
    'source': ?source?.name,
    'error': ?error,
    'buildId': ?buildId,
    if (frames.isNotEmpty)
      'frames': [for (final frame in frames) frame.toJson()],
    'repeats': ?repeats,
  };

  /// A stored event, checked as a new one is; null when it is not one.
  static DiagnosticEvent? fromJson(Object? json) {
    if (json is! Map) return null;
    final time = json['time'];
    final wire = json['type'];
    if (time is! int) return null;
    for (final type in DiagnosticType.values) {
      if (type.wire != wire) continue;
      final frames = json['frames'];
      return DiagnosticEvent(
        type,
        time: time,
        state: _named(DiagnosticState.values, json['state']),
        reason: _named(DiagnosticReason.values, json['reason']),
        method: _text(json['method']),
        route: _text(json['route']),
        status: _count(json['status']),
        code: _text(json['code']),
        failure: _text(json['failure']),
        requestId: _text(json['requestId']),
        durationMs: _count(json['durationMs']),
        awayMs: _count(json['awayMs']),
        commandId: _text(json['commandId']),
        sessionId: _text(json['sessionId']),
        command: _text(json['command']),
        result: _text(json['result']),
        stream: _named(DiagnosticStream.values, json['stream']),
        closeCode: _count(json['closeCode']),
        attempts: _count(json['attempts']),
        gap: _named(DiagnosticGap.values, json['gap']),
        source: _named(DiagnosticSource.values, json['source']),
        error: _text(json['error']),
        buildId: _text(json['buildId']),
        frames: [
          if (frames is List)
            for (final frame in frames) ?DiagnosticFrame.fromJson(frame),
        ],
        repeats: _count(json['repeats']),
      );
    }
    return null;
  }
}
