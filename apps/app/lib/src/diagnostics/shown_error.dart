import 'package:flutter/widgets.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';

/// The request ID to show beside the words of a failure, or null when the
/// words name a normal state the ID would not help with: the server cannot be
/// reached, the device is not paired, or the server refused with a clear
/// reason.
String? shownRequestId(Object? error) => switch (error) {
  // It may have reached the server, which then has a line about it.
  RequestTimeout() => error.requestId,
  EventSocketRefused(:final status?) when status >= 500 => error.requestId,
  // A proxy that answered for the Gateway may have a line about it.
  GatewayUnanswered() => error.requestId,
  TransportException() => null,
  ApiError(status: 401 || 403 || 409 || 413 || 422 || 426 || 429) => null,
  ApiError(code: 'node_offline') => null,
  ApiError() => error.requestId,
  _ => null,
};

/// A failure as a screen shows it: the words, and the request's ID when it
/// helps.
@immutable
class ShownError {
  const ShownError(this.text, {this.requestId});

  /// [error] as a screen shows it: [text], or the error's own message.
  ShownError.of(Object? error, [String? text])
    : text = text ?? (error is PircException ? error.message : '$error'),
      requestId = shownRequestId(error);

  final String text;
  final String? requestId;

  @override
  bool operator ==(Object other) =>
      other is ShownError && other.text == text && other.requestId == requestId;

  @override
  int get hashCode => Object.hash(text, requestId);
}

/// "ID k3f9x2m7q1ab" in the app's language, or null without an ID.
String? requestReference(BuildContext context, String? requestId) =>
    requestId == null
    ? null
    : AppLocalizations.of(context).requestIdLabel(requestId);

/// [RequestIdText] as the children it adds to a list: none without an ID, so
/// that a list with `spacing` keeps its size.
List<Widget> requestIdLines(
  String? requestId, {
  EdgeInsetsGeometry padding = EdgeInsets.zero,
  TextAlign? textAlign,
}) => [
  if (requestId != null)
    RequestIdText(requestId, padding: padding, textAlign: textAlign),
];

/// The ID line for an error that no shared error widget draws. It takes no
/// room without an ID.
class RequestIdText extends StatelessWidget {
  const RequestIdText(
    this.requestId, {
    super.key,
    this.padding = EdgeInsets.zero,
    this.textAlign,
  });

  final String? requestId;
  final EdgeInsetsGeometry padding;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    final reference = requestReference(context, requestId);
    if (reference == null) return const SizedBox.shrink();
    return Padding(
      padding: padding,
      child: PircReferenceText(reference, textAlign: textAlign),
    );
  }
}
