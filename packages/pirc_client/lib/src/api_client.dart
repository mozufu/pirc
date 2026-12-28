import 'dart:async';

import '../pirc_client.dart' show apiVersion;
import 'commands/ids.dart';
import 'errors.dart';
import 'models/api_error.dart';
import 'models/capabilities.dart';
import 'models/snapshot.dart';
import 'observer.dart';
import 'transport/policy.dart';
import 'transport/transport.dart';

/// JSON calls over a [Transport]: a time limit per request and typed errors.
class ApiClient {
  ApiClient(
    this.transport, {
    this.timeout = const Duration(seconds: 30),
    this.onFatal,
  });

  final Transport transport;

  /// How long one request may take before it fails with [RequestTimeout].
  final Duration timeout;

  /// Called for every reply that means the whole connection is over: a 401
  /// ([PairingRequired]) or a 426 ([ClientUpgradeRequired]), whatever the
  /// route. The caller still gets the reply (or the thrown error).
  final void Function(PircException error)? onFatal;

  /// Sends [request] and returns the reply whatever its status. Each call
  /// gets its own request ID, which the reply and any error carry.
  Future<ApiResponse> send(ApiRequest request, {Duration? timeout}) async {
    final limit = timeout ?? this.timeout;
    final id = newRequestId();
    final watch = Stopwatch()..start();
    // The grant this request goes out with, if it needs one.
    final grant = isManagementRoute(request.method, request.path)
        ? transport.config.managementGrant?.call()
        : null;
    final ApiResponse response;
    try {
      final reply = await _limited(request.withRequestId(id), limit);
      response = reply.withRequestId(id);
    } on TransportException catch (error, stack) {
      _report(
        request,
        id,
        watch.elapsed,
        failure: error is RequestTimeout
            ? RequestFailure.timeout
            : RequestFailure.network,
      );
      if (error.requestId == null && error.runtimeType == TransportException) {
        Error.throwWithStackTrace(
          TransportException(error.message, cause: error.cause, requestId: id),
          stack,
        );
      }
      rethrow;
    } catch (_) {
      _report(request, id, watch.elapsed, failure: RequestFailure.other);
      rethrow;
    }
    _report(request, id, watch.elapsed, response: response);
    if (grant != null &&
        grant.isNotEmpty &&
        response.status == 403 &&
        ErrorBody.fromJson(response.json())?.code == 'forbidden') {
      transport.config.managementGrantRefused?.call(grant, id);
    }
    // A write answered 504, by a proxy or by the Gateway waiting for a node,
    // may have happened all the same: it is not a refusal.
    if (_fromProxy(response) ||
        (response.status == 504 && request.method != 'GET')) {
      throw GatewayUnanswered(
        response.status,
        'The Gateway did not answer (${response.status})',
        requestId: id,
      );
    }
    if (onFatal != null && !response.ok) {
      final error = errorFor(response);
      if (error is PairingRequired || error is ClientUpgradeRequired) {
        onFatal!(error!);
      }
    }
    return response;
  }

  /// A gateway-error status without a body of the Gateway's own, which is
  /// JSON with an `error`, a `code` or a command receipt.
  static bool _fromProxy(ApiResponse response) {
    if (response.status < 502 || response.status > 504) return false;
    final body = response.json();
    return body is! Map ||
        !(body.containsKey('error') ||
            body.containsKey('code') ||
            body.containsKey('command'));
  }

  /// A page in place of an answer: what a sign-in page or a captive portal
  /// sends with `200`.
  static bool _isPage(ApiResponse response) {
    if (!response.ok || response.body.isEmpty) return false;
    if ((response.headers['content-type'] ?? '').contains('text/html')) {
      return true;
    }
    final first = response.body.firstWhere(
      (byte) => byte > 0x20 && byte != 0xef && byte != 0xbb && byte != 0xbf,
      orElse: () => 0,
    );
    return first == 0x3c; // '<'
  }

  /// [request]'s reply within [limit]. An upload may take as long as it
  /// keeps moving: its [limit] counts from the last bytes that left.
  Future<ApiResponse> _limited(ApiRequest request, Duration limit) {
    RequestTimeout late() => RequestTimeout(
      '${request.method} ${request.path} took over $limit',
      requestId: request.requestId,
    );
    if (request.bytes == null) {
      return transport
          .send(request)
          .timeout(limit, onTimeout: () => throw late());
    }
    final result = Completer<ApiResponse>();
    Timer? idle;
    void arm() {
      idle?.cancel();
      if (result.isCompleted) return;
      idle = Timer(limit, () => result.completeError(late()));
    }

    final watched = request.withProgress((sent, total) {
      arm();
      if (!result.isCompleted) request.onProgress?.call(sent, total);
    });
    arm();
    transport
        .send(watched)
        .then(
          (reply) {
            if (!result.isCompleted) result.complete(reply);
          },
          onError: (Object error, StackTrace stack) {
            if (!result.isCompleted) result.completeError(error, stack);
          },
        )
        .whenComplete(() => idle?.cancel());
    return result.future.whenComplete(() => idle?.cancel());
  }

  void _report(
    ApiRequest request,
    String id,
    Duration duration, {
    ApiResponse? response,
    RequestFailure? failure,
  }) {
    final observer = transport.config.observer;
    if (observer == null) return;
    try {
      observer.request(
        RequestReport(
          method: request.method,
          path: request.path,
          requestId: id,
          duration: duration,
          status: response?.status,
          code: response == null || response.ok
              ? null
              : ErrorBody.fromJson(response.json())?.code,
          failure: failure,
        ),
      );
    } on Object {
      // A record that cannot be written never changes a request.
    }
  }

  /// Sends [request]; throws the typed [ApiError] for a non-2xx reply.
  Future<Object?> json(ApiRequest request, {Duration? timeout}) async {
    final response = checked(await send(request, timeout: timeout));
    if (_isPage(response)) {
      throw GatewayUnanswered(
        response.status,
        'A page answered instead of the Gateway',
        requestId: response.requestId,
      );
    }
    return response.json();
  }

  Future<Object?> get(String path, {Map<String, String> query = const {}}) =>
      json(ApiRequest.get(path, query: query));

  Future<Object?> post(String path, [Object? body]) =>
      json(ApiRequest.post(path, json: body ?? const <String, Object?>{}));

  Future<Object?> patch(String path, [Object? body]) =>
      json(ApiRequest.patch(path, json: body ?? const <String, Object?>{}));

  Future<Object?> put(String path, [Object? body]) =>
      json(ApiRequest.put(path, json: body ?? const <String, Object?>{}));

  Future<Object?> delete(String path, {Map<String, String> query = const {}}) =>
      json(ApiRequest.delete(path, query: query));

  /// `GET /api/capabilities`.
  Future<Capabilities> capabilities() async {
    final json = await get('/api/capabilities');
    // An answer without a version is not an old Gateway's: every one has it.
    if (json is! Map || json['apiVersion'] is! num) {
      throw const GatewayUnanswered(200, 'The answer is not the Gateway\'s');
    }
    return Capabilities.fromJson(json);
  }

  /// The first call after connecting: reads the capability document and
  /// refuses a Gateway that speaks another API version. The Gateway answers
  /// an old client with 426 itself; this catches a client newer than it.
  Future<Capabilities> connect() async {
    final capabilities = await this.capabilities();
    if (capabilities.apiVersion != apiVersion) {
      throw ClientUpgradeRequired(
        'The Gateway speaks API version ${capabilities.apiVersion}; '
        'this app needs version $apiVersion.',
      );
    }
    return capabilities;
  }

  /// `GET /api/sessions/{id}/snapshot`.
  Future<SessionSnapshot> snapshot(String sessionId) async =>
      SessionSnapshot.fromJson(
        await get('/api/sessions/${Uri.encodeComponent(sessionId)}/snapshot'),
      );
}
