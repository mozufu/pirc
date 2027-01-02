import 'dart:async';
import 'dart:convert';

import 'package:meta/meta.dart';

import '../observer.dart';

/// [sent] of [total] bytes of a request body have left this app.
typedef UploadProgress = void Function(int sent, int total);

/// One HTTP request to the gateway. [path] is absolute (`/api/...`) and is
/// resolved against the transport's base URI.
@immutable
class ApiRequest {
  const ApiRequest(
    this.method,
    this.path, {
    this.query = const {},
    this.headers = const {},
    this.json,
    this.bytes,
    this.contentType,
    this.requestId,
    this.onProgress,
  }) : assert(json == null || bytes == null);

  const ApiRequest.get(String path, {Map<String, String> query = const {}})
    : this('GET', path, query: query);
  const ApiRequest.post(String path, {Object? json})
    : this('POST', path, json: json);
  const ApiRequest.delete(String path, {Map<String, String> query = const {}})
    : this('DELETE', path, query: query);
  const ApiRequest.patch(String path, {Object? json})
    : this('PATCH', path, json: json);
  const ApiRequest.put(String path, {Object? json})
    : this('PUT', path, json: json);
  const ApiRequest.putBytes(
    String path,
    List<int> bytes, {
    String contentType = 'application/octet-stream',
    UploadProgress? onProgress,
  }) : this(
         'PUT',
         path,
         bytes: bytes,
         contentType: contentType,
         onProgress: onProgress,
       );

  final String method;
  final String path;
  final Map<String, String> query;

  /// Headers of this request alone, such as `Range`.
  final Map<String, String> headers;

  /// A JSON body (encoded with `jsonEncode`).
  final Object? json;

  /// A raw body (attachments).
  final List<int>? bytes;
  final String? contentType;

  /// The ID this one send carries in `X-Pirc-Request-Id`; set by the client
  /// when it sends the request, so a retry gets its own.
  final String? requestId;

  /// Told how much of [bytes] has left, as it leaves. A request with a body
  /// of bytes is limited by the time since it last moved, not by its length.
  final UploadProgress? onProgress;

  /// This request as it is sent with [id].
  ApiRequest withRequestId(String id) => ApiRequest(
    method,
    path,
    query: query,
    headers: headers,
    json: json,
    bytes: bytes,
    contentType: contentType,
    requestId: id,
    onProgress: onProgress,
  );

  /// This request reporting to [progress].
  ApiRequest withProgress(UploadProgress progress) => ApiRequest(
    method,
    path,
    query: query,
    headers: headers,
    json: json,
    bytes: bytes,
    contentType: contentType,
    requestId: requestId,
    onProgress: progress,
  );

  /// Everything except GET is state-changing and carries `X-Pirc-Request: 1`.
  bool get isStateChanging => method.toUpperCase() != 'GET';
}

/// The gateway's reply, whatever its status.
@immutable
class ApiResponse {
  const ApiResponse(
    this.status,
    this.body, {
    this.headers = const {},
    this.requestId,
  });

  final int status;

  /// The ID of the request this answers, as the client sent it. The Gateway
  /// echoes the header; the client's own value is the one it keeps, so an
  /// older Gateway that ignores it changes nothing.
  final String? requestId;

  ApiResponse withRequestId(String id) =>
      ApiResponse(status, body, headers: headers, requestId: id);

  /// Lower-case header names.
  final Map<String, String> headers;
  final List<int> body;

  bool get ok => status >= 200 && status < 300;

  /// The body as JSON; null when empty or not JSON.
  Object? json() {
    if (body.isEmpty) return null;
    try {
      return jsonDecode(utf8.decode(body, allowMalformed: true));
    } on FormatException {
      return null;
    }
  }
}

/// Where the device token comes from (Keystore, Keychain, memory).
abstract interface class TokenStore {
  /// The bearer token, or null when the device is not paired.
  FutureOr<String?> read();
}

/// A [TokenStore] holding one fixed token.
class StaticTokenStore implements TokenStore {
  const StaticTokenStore(this.token);
  final String? token;
  @override
  String? read() => token;
}

/// What both adapters share.
@immutable
class TransportConfig {
  const TransportConfig({
    required this.baseUri,
    this.account,
    this.managementGrant,
    this.managementGrantRefused,
    this.observer,
  });

  /// The gateway origin (`https://pirc.example`); on the web, the page origin.
  final Uri baseUri;

  /// Told what the client sends and what became of it: the facts of a
  /// diagnostic record, never bodies.
  final ClientObserver? observer;

  /// This configuration without its [observer], for answers that are replayed
  /// from storage rather than asked of the Gateway.
  TransportConfig get unobserved => TransportConfig(
    baseUri: baseUri,
    account: account,
    managementGrant: managementGrant,
    managementGrantRefused: managementGrantRefused,
  );

  /// The signed-in account, sent as `x-pirc-account` when known.
  final String? Function()? account;

  /// The management grant, held in memory only. It is sent as
  /// `x-pirc-management` to the routes that need it (`isManagementRoute`)
  /// and never to another.
  final String? Function()? managementGrant;

  /// Told that the Gateway answered 403 to a request that carried [grant]:
  /// it has run out, or the Gateway was restarted. [requestId] is that
  /// request's.
  final void Function(String grant, String? requestId)? managementGrantRefused;
}

/// An open `/api/events` socket.
abstract interface class EventSocket {
  /// Decoded JSON frames; done when the socket closes.
  Stream<Object?> get messages;

  /// Set once [messages] is done.
  int? get closeCode;
  String? get closeReason;

  Future<void> close([int? code, String? reason]);

  /// Sends one JSON frame (terminal and browser streams).
  void send(Object? message);
}

/// HTTP and the event socket, one implementation per platform.
abstract interface class Transport {
  TransportConfig get config;

  /// Sends one request and returns the reply whatever its status. Throws
  /// [TransportException] when no reply arrived.
  Future<ApiResponse> send(ApiRequest request);

  /// Opens the event socket at [target] (path and query, e.g.
  /// `/api/events?sessionId=…`). Throws [EventSocketRefused] when the
  /// upgrade is answered with an HTTP status.
  Future<EventSocket> connectEvents(Uri target);

  void close();
}
