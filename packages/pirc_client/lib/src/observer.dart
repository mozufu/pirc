/// What the client reports about itself to whoever keeps a diagnostic record.
///
/// Only facts with a fixed shape: methods, paths, IDs, codes, durations. No
/// request or response body, query, header, token or server message is ever
/// given to an observer.
library;

/// The observer a [TransportConfig] carries. An observer must not throw; the
/// client ignores what it throws.
abstract interface class ClientObserver {
  /// One request was answered, or failed without an answer.
  void request(RequestReport report);

  /// A command was sent, or how it ended became known.
  void command(CommandReport report);

  /// An event or hint socket was lost, came back, or missed events.
  void stream(StreamReport report);
}

/// Why a request got no answer.
enum RequestFailure {
  /// No answer within the time limit.
  timeout,

  /// The connection could not be made or dropped.
  network,

  /// Something else on this device (the credential store, for one).
  other,
}

class RequestReport {
  const RequestReport({
    required this.method,
    required this.path,
    required this.requestId,
    required this.duration,
    this.status,
    this.code,
    this.failure,
  });

  final String method;

  /// The path without its query. It may name records; an observer keeps a
  /// route pattern, not this.
  final String path;
  final String requestId;
  final Duration duration;

  /// The HTTP status of the answer; null when none came.
  final int? status;

  /// The Gateway's error code of a non-2xx answer.
  final String? code;
  final RequestFailure? failure;

  bool get failed => status == null || status! < 200 || status! >= 300;
}

/// How a command ended.
enum CommandResult {
  accepted,
  duplicate,
  rejected,

  /// Nobody knows whether it ran.
  uncertain,

  /// The Gateway never received it.
  notReceived,

  /// The Gateway refused the request with an error.
  refused,
}

class CommandReport {
  const CommandReport({
    required this.commandId,
    required this.kind,
    this.sessionId,
    this.result,
    this.code,
    this.requestId,
    this.duration,
  });

  final String commandId;

  /// The payload type, such as `prompt` or `stop`.
  final String kind;
  final String? sessionId;

  /// Null when the command was just sent.
  final CommandResult? result;
  final String? code;
  final String? requestId;
  final Duration? duration;
}

/// Which of the two sockets a [StreamReport] is about.
enum StreamKind { events, hints }

enum StreamChange {
  /// The socket closed, or could not be opened.
  lost,

  /// Open again after being lost.
  restored,

  /// Events could not all be delivered; a new snapshot is needed.
  gap,

  /// It will not be tried again.
  stopped,
}

class StreamReport {
  const StreamReport(
    this.stream,
    this.change, {
    this.sessionId,
    this.closeCode,
    this.status,
    this.requestId,
    this.away,
    this.attempts,
    this.reason,
  });

  final StreamKind stream;
  final StreamChange change;
  final String? sessionId;
  final int? closeCode;

  /// The HTTP status that refused the upgrade.
  final int? status;

  /// The ID of a failed upgrade request (native only: a browser's WebSocket
  /// takes no headers).
  final String? requestId;

  /// How long it was lost, on [StreamChange.restored].
  final Duration? away;
  final int? attempts;

  /// The Gateway's reason for a gap.
  final String? reason;
}
