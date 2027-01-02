import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

Map<String, Object?> _message(Map<String, Object?> more) => {
  'id': 'm1',
  'threadId': 't1',
  'seq': 1,
  'authorKind': 'user',
  'body': 'plan.pdf, sea.png',
  ...more,
};

void main() {
  test('the files of a message, and what its author wrote', () {
    final message = ThreadMessage.fromJson(
      _message({
        'onlyFiles': true,
        'files': [
          {
            'id': 'f1',
            'name': 'plan.pdf',
            'mimeType': 'application/pdf',
            'byteSize': 9,
          },
          {'id': 'f2', 'name': 'sea.png', 'width': 30, 'height': 20},
          {
            'id': 'f3',
            'name': 'old.png',
            'width': 3,
            'height': 2,
            'deleted': true,
          },
          {'name': 'no ID'},
          'x',
        ],
      }),
    );
    expect(
      [for (final f in message.files) (f.id, f.isPicture, f.deleted)],
      [('f1', false, false), ('f2', true, false), ('f3', false, true)],
    );
    expect(message.files.first.byteSize, 9);
    expect(message.words, '');
    expect(ThreadMessage.fromJson(_message({})).words, 'plan.pdf, sea.png');
  });

  test('a message names its files, and a plain one does not', () async {
    final bodies = <Object?>[];
    final api = ThreadsApi(
      ApiClient(
        FakeTransport(
          onSend: (request) async {
            bodies.add(request.json);
            return reply(200, {'message': _message({})});
          },
        ),
      ),
    );
    await api.post('t1', '', fileIds: const ['f1', 'f2']);
    await api.post('t1', 'Hello');
    expect(bodies, [
      {
        'body': '',
        'fileIds': ['f1', 'f2'],
      },
      {'body': 'Hello'},
    ]);
  });

  test('a Gateway takes files in Chat when it says so', () {
    Capabilities of(Object? feature) => Capabilities.fromJson({
      'apiVersion': apiVersion,
      'features': {'chatFiles': ?feature},
    });
    final on = of({
      'supported': true,
      'enabled': true,
      'version': 1,
      'maxBytes': 500,
      'maxFiles': 16,
    });
    expect(on.takesChatFiles, isTrue);
    expect(on.maxChatFileBytes, 500);
    expect(on.maxChatFiles, 16);
    expect(of(null).takesChatFiles, isFalse);
    expect(
      of({'supported': true, 'enabled': false, 'version': 1}).takesChatFiles,
      isFalse,
    );
  });
}
