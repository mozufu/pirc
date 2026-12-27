import 'package:pirc_client/src/timeline/pi_messages.dart';
import 'package:pirc_client/src/timeline/types.dart';
import 'package:test/test.dart';

/// What a running command's card shows after [updates].
String? shown(List<Map<String, Object?>> updates) {
  ToolCall? tool;
  for (final update in updates) {
    tool = mergeTool(tool, toolResultFields(update, 't'));
  }
  return tool?.output;
}

Map<String, Object?> appended(int from, String text) => {
  'appended': {'from': from, 'text': text},
};

void main() {
  test('appended output joins what is shown, once', () {
    expect(
      shown([
        appended(0, 'one\n'),
        appended(4, 'two\n'),
        // A replayed update, and one that overlaps.
        appended(4, 'two\n'),
        appended(6, 'o\nthree\n'),
      ]),
      'one\ntwo\nthree\n',
    );
  });

  test('output that was missed shows as a gap', () {
    expect(
      shown([appended(0, 'one\n'), appended(40, 'nine\n')]),
      'one\n\n\u2026\nnine\n',
    );
  });

  test('an update that carries the end of the output replaces it', () {
    expect(
      shown([
        {
          'content': [
            {'type': 'text', 'text': 'one\n'},
          ],
        },
        {
          'content': [
            {'type': 'text', 'text': 'one\ntwo\n'},
          ],
        },
      ]),
      'one\ntwo\n',
    );
  });

  test('what is kept is bounded', () {
    final output = shown([
      appended(0, 'a' * 200000),
      appended(200000, 'b' * 10000),
    ]);
    expect(output!.length, 204800);
    expect(output.endsWith('b' * 10000), isTrue);
  });
}
