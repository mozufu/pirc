import 'dart:convert';

import 'harness.dart';
import 'session_fixture.dart';

/// A reply with a chart that a script would draw: its HTML is shown, its
/// script is not run.
const scriptReply =
    'I built the chart as a small page.\n\n'
    '<div>\n<p><strong>Coverage</strong>: 82%</p>\n'
    '<script>\ndrawChart(document.body);\n</script>\n</div>\n\n'
    'The numbers come from the last run.';

/// The same as a result of the conversation.
final scriptResult =
    'Here it is.\n\n```pirc-artifact\n'
    '${jsonEncode({'id': 'chart', 'version': 1, 'title': 'Coverage chart', 'type': 'markdown', 'summary': 'Coverage by package', 'status': 'complete', 'content': scriptReply})}\n```';

/// A work session whose last reply is [text].
FakeGateway replyGateway(String text) {
  final session = FixtureSession('joined-mid-stream.json');
  (session.snapshot['history']! as List).add({
    'role': 'assistant',
    'content': [
      {'type': 'text', 'text': text},
    ],
    'stopReason': 'stop',
    'timestamp': 5000,
  });
  return session.install();
}
