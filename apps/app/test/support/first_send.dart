import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_client/pirc_client.dart';

import 'harness.dart';

/// One conversation submission as the Gateway keeps it.
class FakeSubmission {
  FakeSubmission(this.spec, this.sessionId);
  final Map<String, Object?> spec;
  final String sessionId;

  /// preparing, accepted, ready, admitted or cancelled.
  String state = 'preparing';
  bool accepted = false;

  /// Set once the message was handed to the node.
  Map<String, Object?>? admission;
}

/// `/api/conversation-submissions` with the Gateway's rules: an operation ID
/// belongs to one content, attachments are staged only before acceptance, an
/// accepted submission cannot be discarded (only its conversation deleted),
/// and a message is dispatched at most once.
class FakeSubmissions {
  FakeSubmissions(this.gateway) {
    gateway.json['GET /api/nodes'] = (_) => {
      'nodes': [
        {'id': 'laptop', 'workspaces': <Object?>[]},
      ],
    };
    gateway.json['GET /api/workspaces'] = (_) => {
      'workspaces': [
        {'id': 'laptop:pirc', 'hostId': 'h', 'displayName': 'pirc'},
      ],
    };
    gateway.json['GET /api/models'] = (_) => {
      'models': [
        {'provider': 'openai', 'id': 'gpt', 'name': 'GPT'},
      ],
    };
    gateway.routes.add(_route);
  }

  final FakeGateway gateway;
  final operations = <String, FakeSubmission>{};

  /// Messages handed to a node, in order.
  final delivered = <String>[];

  /// Sessions whose conversations were deleted.
  final deleted = <String>[];

  /// What a step (`prepare`, `upload`, `accept`, `materialize`, `acquire`,
  /// `dispatch`, `receipt`, `discard`, `delete`) does instead. It returns a
  /// reply, throws, or returns null to carry on.
  final faults = <String, Object? Function(FakeSubmission? submission)>{};

  int _sessions = 0;

  Map<String, Object?> _preparation(String op, FakeSubmission s) => {
    'preparation': {
      'operationId': op,
      'sessionId': s.sessionId,
      'workspaceId': s.spec['workspaceId'],
      'state': s.state,
      'accepted': s.accepted,
      'messageAdmission': ?s.admission,
    },
  };

  static ApiResponse _conflict(String code) => apiError(409, code, code);

  ApiResponse? _route(ApiRequest request) {
    final parts = request.path.split('/').skip(2).toList();
    if (parts case ['sessions', _, 'control', 'acquire']) {
      return _faulty('acquire', null) ??
          reply(200, {
            'lease': {'clientId': 'me', 'generation': 1},
          });
    }
    if (parts case [
      'sessions',
      final session,
    ] when request.method == 'DELETE') {
      final fault = _faulty('delete', null);
      if (fault != null) return fault;
      for (final s in operations.values) {
        if (s.sessionId == session) s.state = 'cancelled';
      }
      deleted.add(session);
      return reply(204);
    }
    if (parts.first != 'conversation-submissions') return null;
    if (parts[1] == 'prepare') return _prepare(request);
    final op = parts[1];
    final s = operations[op];
    final step = switch (parts) {
      [_, _] => 'discard',
      [_, _, 'attachments', _] => 'upload',
      [_, _, final step] => step,
      _ => '',
    };
    final fault = _faulty(step, s);
    if (fault != null) return fault;
    if (s == null) return apiError(404, 'not_found', 'Submission not found');
    switch (step) {
      case 'upload':
        if (s.state != 'preparing') return _conflict('submission_cancelled');
      case 'accept':
        if (s.state == 'cancelled') return _conflict('submission_unavailable');
        if (!s.accepted) {
          s.accepted = true;
          s.state = 'accepted';
        }
      case 'materialize':
        if (!s.accepted) return _conflict('submission_not_accepted');
        if (s.state == 'accepted') s.state = 'ready';
      case 'dispatch':
        if (s.state == 'ready') deliver(s);
      case 'receipt':
        break;
      case 'discard':
        if (s.accepted) return _conflict('submission_accepted');
        s.state = 'cancelled';
      default:
        return null;
    }
    return reply(200, _preparation(op, s));
  }

  /// Hands [submission]'s message to the node.
  void deliver(FakeSubmission submission) {
    delivered.add(submission.spec['message']! as String);
    submission.state = 'admitted';
    submission.admission = {'commandId': 'c-${delivered.length}'};
  }

  ApiResponse _prepare(ApiRequest request) {
    final body = request.json! as Map;
    final op = body['operationId']! as String;
    final spec = (body['submission']! as Map).cast<String, Object?>();
    final known = operations[op];
    final fault = _faulty('prepare', known);
    if (fault != null) return fault;
    if (known != null && '${known.spec}' != '$spec') {
      return _conflict('submission_conflict');
    }
    final s = operations[op] ??= FakeSubmission(spec, 'new-${++_sessions}');
    return reply(200, _preparation(op, s));
  }

  ApiResponse? _faulty(String step, FakeSubmission? submission) =>
      faults[step]?.call(submission) as ApiResponse?;

  /// The operation IDs in the order they were prepared.
  List<String> get preparedIds => [
    for (final request in gateway.sent(
      'POST',
      '/api/conversation-submissions/prepare',
    ))
      (request.json! as Map)['operationId']! as String,
  ];
}

final newConversationField = find.byKey(const Key('new-conversation-field'));

/// Picks the folder of a new conversation draft.
Future<void> pickWorkspace(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('workspace-row')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('pirc').last);
  await tester.pumpAndSettle();
}

Future<void> sendDraft(WidgetTester tester, [String? message]) async {
  if (message != null) {
    await tester.enterText(newConversationField, message);
    await tester.pumpAndSettle();
  }
  await tester.tap(find.byTooltip('Send'));
  await tester.pumpAndSettle();
}
