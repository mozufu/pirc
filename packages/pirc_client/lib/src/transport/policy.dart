/// Request rules both adapters follow, and the mapping of error replies to
/// typed exceptions.
library;

import '../../pirc_client.dart' show clientApp, apiVersion, clientHeaderValue;
import '../api/pots_api.dart' show PotCombination;
import '../api/threads_api.dart' show ThreadReply;
import '../errors.dart';
import '../models/api_error.dart';
import '../models/binding.dart';
import 'transport.dart';

const clientHeader = 'X-Pirc-Client';
const requestHeader = 'X-Pirc-Request';
const accountHeader = 'x-pirc-account';
const managementHeader = 'x-pirc-management';
const requestIdHeader = 'X-Pirc-Request-Id';

/// Whether [method] on [path] needs the management grant: the same rule as
/// the Gateway's (`device_denied`), raw or percent-decoded.
/// `/api/devices`, `/api/providers` and `/api/provider-auth` need it for
/// everything, exactly or followed by `/`; `/api/claude-code` and
/// `/api/antigravity` only to change them. The test compares this with the
/// Gateway's list (`test/device_refused_routes.json`).
bool isManagementRoute(String method, String path) {
  String decoded;
  try {
    decoded = Uri.decodeComponent(path);
  } on ArgumentError {
    decoded = path;
  }
  final reads = const ['GET', 'HEAD'].contains(method.toUpperCase());
  return [path, decoded].any(
    (candidate) =>
        (!reads &&
            const [
              '/api/claude-code',
              '/api/antigravity',
            ].contains(candidate)) ||
        const ['/api/devices', '/api/providers', '/api/provider-auth'].any((
          prefix,
        ) {
          if (!candidate.startsWith(prefix)) return false;
          final rest = candidate.substring(prefix.length);
          return rest.isEmpty || rest.startsWith('/');
        }),
  );
}

/// Headers every request carries (no credentials; adapters add those).
Map<String, String> policyHeaders(ApiRequest request, TransportConfig config) {
  final account = config.account?.call();
  // The grant goes only to the routes that need it, never anywhere else.
  final grant = isManagementRoute(request.method, request.path)
      ? config.managementGrant?.call()
      : null;
  return {
    clientHeader: clientHeaderValue(),
    if (request.isStateChanging) requestHeader: '1',
    requestIdHeader: ?request.requestId,
    if (grant != null && grant.isNotEmpty) managementHeader: grant,
    if (account != null && account.isNotEmpty)
      accountHeader: Uri.encodeComponent(account),
    if (request.json != null) 'Content-Type': 'application/json',
    if (request.bytes != null)
      'Content-Type': request.contentType ?? 'application/octet-stream',
    'Accept': 'application/json',
    ...request.headers,
  };
}

/// Headers for the event socket upgrade (where the platform allows headers).
Map<String, String> socketHeaders(TransportConfig config) {
  final account = config.account?.call();
  return {
    clientHeader: clientHeaderValue(),
    if (account != null && account.isNotEmpty)
      accountHeader: Uri.encodeComponent(account),
  };
}

/// The request URL: [ApiRequest.path] and [ApiRequest.query] on [base].
Uri requestUri(Uri base, ApiRequest request) {
  final resolved = base.resolve(request.path);
  return request.query.isEmpty
      ? resolved
      : resolved.replace(
          queryParameters: {...resolved.queryParameters, ...request.query},
        );
}

/// The event socket URL for [target] on [base]: `ws`/`wss`. Browsers cannot
/// set headers on a WebSocket, so [clientQuery] adds `client=pirc-app%2F2`.
Uri eventSocketUri(Uri base, Uri target, {bool clientQuery = false}) {
  final resolved = base.resolveUri(target);
  final scheme = switch (resolved.scheme) {
    'https' || 'wss' => 'wss',
    _ => 'ws',
  };
  return resolved.replace(
    scheme: scheme,
    queryParameters: {
      ...resolved.queryParameters,
      if (clientQuery) 'client': '$clientApp/$apiVersion',
    },
  );
}

/// The typed error for a non-2xx [response]; null for 2xx.
ApiError? errorFor(ApiResponse response) {
  final status = response.status;
  final id = response.requestId;
  if (status >= 200 && status < 300) return null;
  final body = ErrorBody.fromJson(response.json());
  final code = body?.code ?? '';
  final sent = body?.message ?? 'Request failed ($status)';
  final message = refusalWords?.call(code, sent) ?? sent;
  final details = body?.details;
  if (status >= 300 && status < 400) {
    const redirected =
        'The gateway answered with a redirect; it was not followed.';
    return ApiError(
      status,
      'redirect_refused',
      refusalWords?.call('redirect_refused', redirected) ?? redirected,
      serverMessage: redirected,
      requestId: id,
    );
  }
  if (status == 426 || code == 'client_upgrade_required') {
    return ClientUpgradeRequired(message, details: details, requestId: id);
  }
  if (status == 415 || code == 'request_shape_required') {
    return RequestShapeRequired(message, details: details, requestId: id);
  }
  if (status == 401) {
    return PairingRequired(
      message,
      code: code.isEmpty ? 'unauthenticated' : code,
      requestId: id,
    );
  }
  if (status == 409) {
    switch (code) {
      case 'stale_environment':
        final binding = details is Map ? details['binding'] : null;
        return StaleEnvironment(
          message,
          binding: ExpectedBinding.maybe(binding),
          details: details,
          requestId: id,
        );
      case 'lost_control':
        return LostControl(message, details: details, requestId: id);
      case 'account_changed':
        return AccountChanged(message, details: details, requestId: id);
      case 'environment_required':
        return EnvironmentRequired(message, details: details, requestId: id);
      case 'taken_over':
        return TakenOver(message, details: details, requestId: id);
      case 'stale_reply':
        final reply = details is Map ? details['reply'] : null;
        return StaleReply(
          message,
          reply: reply is Map ? ThreadReply.fromJson(reply) : null,
          details: details,
          requestId: id,
        );
      case 'combination_unconfirmed':
        return CombinationUnconfirmed(
          message,
          combination: PotCombination.fromJson(
            details is Map ? details['combination'] : null,
          ),
          details: details,
          requestId: id,
        );
      case 'limits_unconfirmed':
        return LimitsUnconfirmed(message, details: details, requestId: id);
    }
  }
  return ApiError(
    status,
    code.isEmpty ? 'http_$status' : code,
    message,
    details: details,
    serverMessage: sent,
    requestId: id,
  );
}

/// Throws [errorFor] of [response], if any.
ApiResponse checked(ApiResponse response) {
  final error = errorFor(response);
  if (error != null) throw error;
  return response;
}
