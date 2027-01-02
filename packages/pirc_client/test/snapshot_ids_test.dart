import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

Message _reply(String id, String content, {bool partial = false}) => Message(
  id: id,
  role: 'assistant',
  content: content,
  createdAt: 1,
  isPartial: partial,
);

SessionState _snapshot(List<(String, int)> replies, {Object? partial}) =>
    snapshotState({
      'session': {'id': 's', 'workspaceId': 'w', 'name': 's'},
      'history': [
        for (final (text, at) in replies)
          {
            'role': 'assistant',
            'timestamp': at,
            'content': [
              {'type': 'text', 'text': text},
            ],
          },
      ],
      'partialMessage': partial,
    });

List<String> _ids(SessionState state) => [
  for (final message in state.messages) message.id,
];

void main() {
  test('a reply shown while it was written keeps its ID in a new snapshot', () {
    final next = _snapshot([('First', 1000), ('Hello there', 2000)]);
    expect(_ids(next), ['assistant-1000', 'assistant-2000']);
    for (final partial in [true, false]) {
      final shown = [
        _reply('assistant-1000', 'First'),
        _reply(
          'assistant-live',
          partial ? 'Hello' : 'Hello there',
          partial: partial,
        ),
      ];
      expect(_ids(keepShownIds(shown, next)), [
        'assistant-1000',
        'assistant-live',
      ]);
    }
  });

  test('another reply, an empty one and one still written keep the new ID', () {
    final next = _snapshot([('Other words', 2000)]);
    for (final content in ['Hello', '']) {
      final shown = [_reply('assistant-live', content, partial: true)];
      expect(_ids(keepShownIds(shown, next)), ['assistant-2000']);
    }
    final writing = _snapshot(
      [('Hello there', 2000)],
      partial: {
        'base': null,
        'content': {
          '0': {'type': 'text', 'text': 'Next'},
        },
      },
    );
    // The reply being written has the ID already: events look for it by that.
    expect(
      _ids(
        keepShownIds([
          _reply('assistant-live', 'Hello', partial: true),
        ], writing),
      ),
      ['assistant-2000', 'assistant-live'],
    );
  });
}
