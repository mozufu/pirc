import 'dart:async';

import '../api_client.dart';
import '../errors.dart';
import '../json.dart';
import '../models/control_lease.dart';
import '../observer.dart';
import '../models/preparation.dart';
import '../transfers/transfers.dart';
import '../transport/transport.dart';
import 'control.dart';
import 'ids.dart';

/// The result of [FirstSendClient.send].
sealed class FirstSendOutcome {
  const FirstSendOutcome(this.operationId);
  final String operationId;
}

/// The first message was handed to the node; [preparation] says how it was
/// admitted (`messageAdmission`).
class FirstSendDispatched extends FirstSendOutcome {
  FirstSendDispatched(this.preparation, this.lease)
    : super(preparation.operationId);
  final Preparation preparation;
  final ControlLease lease;
}

/// The dispatch request may or may not have run. Read
/// [FirstSendClient.receipt]; never dispatch it again through another route.
class FirstSendUncertain extends FirstSendOutcome {
  const FirstSendUncertain(super.operationId, {this.sessionId, this.cause});
  final String? sessionId;
  final Object? cause;
}

/// `/api/conversation-submissions`: the only way a conversation is created.
class FirstSendClient {
  FirstSendClient(
    this.api, {
    ControlLeaseClient? control,
    this.dispatchTimeout = const Duration(seconds: 30),
  }) : control = control ?? ControlLeaseClient(api);

  final ApiClient api;
  final ControlLeaseClient control;
  final Duration dispatchTimeout;

  static const _base = '/api/conversation-submissions';
  static String _path(String operationId, [String action = '']) =>
      '$_base/${Uri.encodeComponent(operationId)}'
      '${action.isEmpty ? '' : '/$action'}';

  static Preparation _preparation(Object? reply) =>
      Preparation.fromJson(field(reply, 'preparation'));

  /// A fresh client operation ID (`[A-Za-z0-9_-]{1,100}`).
  static String newOperationId() => randomId();

  Future<Preparation> prepare({
    required String operationId,
    required Submission submission,
    String? expectedOwner,
  }) async => _preparation(
    await api.post('$_base/prepare', {
      'operationId': operationId,
      'expectedOwner': ?expectedOwner,
      'submission': submission.toJson(),
    }),
  );

  Future<void> uploadAttachment(
    String operationId,
    String attachmentId,
    List<int> bytes, {
    UploadProgress? onProgress,
  }) => api.json(
    ApiRequest.putBytes(
      _path(operationId, 'attachments/${Uri.encodeComponent(attachmentId)}'),
      bytes,
      contentType: 'application/octet-stream',
      onProgress: onProgress,
    ),
  );

  /// The same a piece at a time, going on after a break. Only for a Gateway
  /// with [Capabilities.takesLargeFiles].
  Future<void> sendAttachment(
    String operationId,
    String attachmentId,
    SendSource source, {
    required int pieceBytes,
    UploadProgress? onProgress,
    TransferCancel? cancel,
  }) => sendPieces<bool>(
    source: source,
    pieceBytes: pieceBytes,
    onProgress: onProgress,
    cancel: cancel,
    put: (offset, bytes, onProgress) async {
      final answer = await api.json(
        ApiRequest(
          'PUT',
          _path(
            operationId,
            'attachments/${Uri.encodeComponent(attachmentId)}',
          ),
          query: {'offset': '$offset'},
          bytes: bytes,
          contentType: 'application/octet-stream',
          onProgress: onProgress,
        ),
      );
      return (
        number(field(answer, 'received')) ?? 0,
        field(answer, 'preparation') == null ? null : true,
      );
    },
  );

  Future<Preparation> accept(String operationId) async =>
      _preparation(await api.post(_path(operationId, 'accept')));

  Future<Preparation> materialize(String operationId) async =>
      _preparation(await api.post(_path(operationId, 'materialize')));

  /// Sends the first message under [lease] (held on the new session).
  Future<Preparation> dispatch(String operationId, ControlLease lease) async =>
      _preparation(
        await api.json(
          ApiRequest.post(
            _path(operationId, 'dispatch'),
            json: {'clientId': lease.clientId, 'generation': lease.generation},
          ),
          timeout: dispatchTimeout,
        ),
      );

  /// The admission receipt: how an uncertain dispatch is resolved.
  Future<Preparation> receipt(String operationId) async =>
      _preparation(await api.get(_path(operationId, 'receipt')));

  Future<Preparation> get(String operationId) async =>
      _preparation(await api.get(_path(operationId)));

  /// "Send again" after a refused first message: a separate action with its
  /// own [retryId], never an automatic resend.
  Future<Preparation> retry(
    String operationId, {
    required String retryId,
    required String previousCommandId,
    required ControlLease lease,
  }) async => _preparation(
    await api.json(
      ApiRequest.post(
        _path(operationId, 'retry'),
        json: {
          'retryId': retryId,
          'previousCommandId': previousCommandId,
          'clientId': lease.clientId,
          'generation': lease.generation,
        },
      ),
      timeout: dispatchTimeout,
    ),
  );

  Future<Preparation> cancel(String operationId) async =>
      _preparation(await api.json(ApiRequest.delete(_path(operationId))));

  /// prepare → upload → accept → materialize → acquire lease → dispatch.
  /// A dispatch whose reply never arrived comes back as [FirstSendUncertain].
  ///
  /// Sending an operation again resumes it: one the Gateway already accepted
  /// takes no more uploads. One whose conversation was deleted throws the
  /// `submission_cancelled` [ApiError]. [onAccept] is called before the
  /// Gateway can have accepted the message, after which [cancel] may refuse.
  /// [onSession] names the conversation once it exists. With [pieceBytes] a
  /// larger attachment goes in pieces of that size. [cancel] ends the sending
  /// of the files; once they are there it changes nothing.
  Future<FirstSendOutcome> send({
    required String operationId,
    required Submission submission,
    required String clientId,
    Map<String, SendSource> attachments = const {},
    int? pieceBytes,
    TransferCancel? cancel,
    String? expectedOwner,
    String? clientName,
    void Function()? onAccept,
    void Function(String sessionId)? onSession,
    void Function(String attachmentId, int sent, int total)? onProgress,
  }) async {
    final prepared = await prepare(
      operationId: operationId,
      submission: submission,
      expectedOwner: expectedOwner,
    );
    if (prepared.state == 'cancelled') {
      throw const ApiError(
        409,
        'submission_cancelled',
        'This submission was cancelled',
      );
    }
    if (prepared.accepted) {
      onAccept?.call();
    } else {
      for (final attachment in submission.attachments) {
        // Stored by an earlier attempt of this operation.
        if (prepared.stagedAttachmentIds.contains(attachment.id)) continue;
        final source = attachments[attachment.id];
        if (source == null) {
          throw ArgumentError('No bytes for attachment ${attachment.id}');
        }
        cancel?.check();
        void report(int sent, int total) =>
            onProgress?.call(attachment.id, sent, total);
        if (pieceBytes != null && source.length > pieceBytes) {
          await sendAttachment(
            operationId,
            attachment.id,
            source,
            pieceBytes: pieceBytes,
            onProgress: report,
            cancel: cancel,
          );
          continue;
        }
        // Staging always takes raw bytes; the prepared manifest owns the MIME
        // type, and the Gateway refuses any other content type.
        await uploadAttachment(
          operationId,
          attachment.id,
          await source.read(0, source.length),
          onProgress: report,
        );
      }
      cancel?.check();
      onAccept?.call();
      await accept(operationId);
    }
    final ready = await materialize(operationId);
    final sessionId = ready.sessionId;
    if (sessionId == null) {
      throw const ApiError(502, 'invalid_preparation', 'No session created');
    }
    onSession?.call(sessionId);
    final lease = await control.acquire(
      sessionId,
      clientId: clientId,
      clientName: clientName,
    );
    // The first message is a command of the new session; its receipt is the
    // submission's, so the operation ID names it.
    _report(operationId, sessionId);
    final watch = Stopwatch()..start();
    try {
      final dispatched = await dispatch(operationId, lease);
      _report(
        operationId,
        sessionId,
        result: CommandResult.accepted,
        duration: watch.elapsed,
      );
      return FirstSendDispatched(dispatched, lease);
    } on ApiError catch (error) {
      // A proxy's 5xx without a gateway body: the dispatch may have run.
      final ran = error.status >= 500 && error.code == 'http_${error.status}';
      _report(
        operationId,
        sessionId,
        result: ran ? CommandResult.uncertain : CommandResult.refused,
        code: error.code,
        requestId: error.requestId,
        duration: watch.elapsed,
      );
      if (!ran) rethrow;
      return FirstSendUncertain(
        operationId,
        sessionId: sessionId,
        cause: error,
      );
    } on TransportException catch (error) {
      _report(
        operationId,
        sessionId,
        result: CommandResult.uncertain,
        requestId: error.requestId,
        duration: watch.elapsed,
      );
      return FirstSendUncertain(
        operationId,
        sessionId: sessionId,
        cause: error,
      );
    }
  }

  void _report(
    String operationId,
    String sessionId, {
    CommandResult? result,
    String? code,
    String? requestId,
    Duration? duration,
  }) {
    try {
      api.transport.config.observer?.command(
        CommandReport(
          commandId: operationId,
          kind: 'first_send',
          sessionId: sessionId,
          result: result,
          code: code,
          requestId: requestId,
          duration: duration,
        ),
      );
    } on Object {
      // A record that cannot be written never changes a command.
    }
  }
}
