import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

Map<String, Object?> _custom(String content, {String? entryId}) => {
  'role': 'custom',
  'customType': 'note',
  'content': content,
  'display': true,
  'timestamp': 5000,
  'entryId': ?entryId,
};

SessionState _snapshot(List<Object?> history) => snapshotState({
  'session': {'id': 's', 'runnerEpoch': 1},
  'history': history,
  'watermark': {'epoch': 1, 'sequence': 0},
});

SessionState _completed(SessionState state, int sequence, Object message) =>
    reduceEvent(
      state,
      normalizeEvent({
        'sessionId': 's',
        'epoch': 1,
        'sequence': sequence,
        'type': 'pi_event',
        'data': {'type': 'message_end', 'message': message},
      }),
    );

List<String> _texts(SessionState state) => [
  for (final message in state.messages) message.content,
];

void main() {
  test('two custom messages of one millisecond stay two, in record order', () {
    final first = _custom('first', entryId: 'aaaaaaaa');
    final second = _custom('second', entryId: 'bbbbbbbb');
    var live = _completed(_snapshot(const []), 1, first);
    live = _completed(live, 2, second);
    expect(_texts(live), ['first', 'second']);
    final reloaded = _snapshot([first, second]);
    expect(
      [for (final message in reloaded.messages) message.id],
      [for (final message in live.messages) message.id],
    );
    // A replayed event of one the snapshot holds adds nothing.
    expect(_texts(_completed(reloaded, 1, first)), ['first', 'second']);
  });

  test('an older Node\'s event adds nothing to what the history holds', () {
    final state = _snapshot([_custom('only', entryId: 'aaaaaaaa')]);
    expect(_texts(_completed(state, 1, _custom('only'))), ['only']);
  });
}
