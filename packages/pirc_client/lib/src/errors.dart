import 'api/pots_api.dart';
import 'api/threads_api.dart';
import 'models/binding.dart';

/// Base of every failure this package reports.
sealed class PircException implements Exception {
  const PircException(this.message, {this.requestId});
  final String message;

  /// The ID of the request that failed (`X-Pirc-Request-Id`), also when no
  /// answer came; null for a failure that was not one request.
  final String? requestId;
}

/// Puts a refusal's words in the reader's language. The app sets it; without
/// it a refusal keeps the server's English sentence.
String Function(String code, String message)? refusalWords;

/// The gateway answered with an error status.
class ApiError extends PircException {
  const ApiError(
    this.status,
    this.code,
    String message, {
    this.details,
    this._serverMessage,
    super.requestId,
  }) : super(message);

  final int status;
  final String code;
  final Object? details;
  final String? _serverMessage;

  /// The server's own sentence; [message] may hold it in another language.
  String get serverMessage => _serverMessage ?? message;

  @override
  String toString() => 'ApiError($status, $code): $message';
}

/// A refusal the client makes itself, in the reader's language.
ApiError localRefusal(String code, String message) =>
    ApiError(409, code, refusalWords?.call(code, message) ?? message);

/// 426 `client_upgrade_required`: this build is too old for the gateway.
class ClientUpgradeRequired extends ApiError {
  const ClientUpgradeRequired(
    String message, {
    Object? details,
    super.requestId,
  }) : super(426, 'client_upgrade_required', message, details: details);
}

/// 415 `request_shape_required`: a state-changing request lacked
/// `X-Pirc-Request: 1` (a client bug, never retried).
class RequestShapeRequired extends ApiError {
  const RequestShapeRequired(String message, {Object? details, super.requestId})
    : super(415, 'request_shape_required', message, details: details);
}

/// 401 (or event socket close 4401): the device must pair again.
class PairingRequired extends ApiError {
  const PairingRequired(
    String message, {
    String code = 'unauthenticated',
    super.requestId,
  }) : super(401, code, message);
}

/// 409 `stale_environment`: the session's binding moved on; [binding] is the
/// current one from `details.binding`.
class StaleEnvironment extends ApiError {
  const StaleEnvironment(
    String message, {
    this.binding,
    Object? details,
    super.requestId,
  }) : super(409, 'stale_environment', message, details: details);
  final ExpectedBinding? binding;
}

/// 409 `lost_control`: another client holds the control lease now.
class LostControl extends ApiError {
  const LostControl(String message, {Object? details, super.requestId})
    : super(409, 'lost_control', message, details: details);
}

/// 409 `account_changed`: `x-pirc-account` no longer matches the signed-in user.
class AccountChanged extends ApiError {
  const AccountChanged(String message, {Object? details, super.requestId})
    : super(409, 'account_changed', message, details: details);
}

/// 409 `environment_required`: a command other than Stop did not name the
/// environment it expects (a client bug; the draft stays).
class EnvironmentRequired extends ApiError {
  const EnvironmentRequired(String message, {Object? details, super.requestId})
    : super(409, 'environment_required', message, details: details);
}

/// 409 `stale_reply`: the reply changed since the version the stop named;
/// [reply] is its current state from `details.reply`.
class StaleReply extends ApiError {
  const StaleReply(
    String message, {
    this.reply,
    Object? details,
    super.requestId,
  }) : super(409, 'stale_reply', message, details: details);
  final ThreadReply? reply;
}

/// 409 `taken_over`: the user took the pot work over; for a take-over that
/// another device already made, this is success.
class TakenOver extends ApiError {
  const TakenOver(String message, {Object? details, super.requestId})
    : super(409, 'taken_over', message, details: details);
}

/// 409 `combination_unconfirmed`: the pot's configuration holds all three
/// legs of the Rule of Two and acts unattended, and the request did not
/// confirm it (plans/security.md, Step 5). Nothing was saved; send it again
/// with `confirmCombination` once the user confirmed [combination].
class CombinationUnconfirmed extends ApiError {
  const CombinationUnconfirmed(
    String message, {
    this.combination,
    Object? details,
    super.requestId,
  }) : super(409, 'combination_unconfirmed', message, details: details);

  /// The combination from `details.combination`.
  final PotCombination? combination;
}

/// 409 `limits_unconfirmed`: the save turns off both of a pot's limits and
/// did not confirm it. Nothing was saved; send it again with
/// `confirmNoLimits` once the user confirmed.
class LimitsUnconfirmed extends ApiError {
  const LimitsUnconfirmed(String message, {Object? details, super.requestId})
    : super(409, 'limits_unconfirmed', message, details: details);
}

/// The request did not complete: no connection, a dropped connection or a
/// timeout. Whether the gateway acted on it is unknown.
class TransportException extends PircException {
  const TransportException(super.message, {this.cause, super.requestId});
  final Object? cause;

  @override
  String toString() => 'TransportException: $message';
}

/// Something other than the Gateway answered in its place: a proxy's error
/// page, a sign-in page or a captive portal. Nothing it says is about the
/// account's content, and whether the Gateway saw the request is unknown.
class GatewayUnanswered extends TransportException {
  const GatewayUnanswered(this.status, String message, {super.requestId})
    : super(message);
  final int status;
}

/// No reply within the request's time limit.
class RequestTimeout extends TransportException {
  const RequestTimeout(super.message, {super.requestId});
}

/// The event socket upgrade was answered with an HTTP status instead of 101.
class EventSocketRefused extends TransportException {
  const EventSocketRefused(this.status, String message, {super.requestId})
    : super(message);
  final int? status;
}
