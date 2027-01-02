import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

void main() {
  test('a page of files of Chat and of Work', () {
    final page = ListedFiles.fromJson({
      'files': [
        {
          'id': 'f1',
          'name': 'plan.pdf',
          'byteSize': 9,
          'createdAt': 5,
          'threadId': 't1',
          'messageId': 'm1',
        },
        {'id': 'u1', 'name': 'a.csv', 'sessionId': 's1', 'sessionName': 'Sums'},
        {'id': 'f2', 'name': 'nowhere.txt'},
        'x',
      ],
      'next': '5.f1',
      'chats': [
        {'threadId': 't1', 'files': 2, 'bytes': 30},
        {'files': 1},
      ],
    });
    expect(page.files, hasLength(2));
    expect(page.files.first.messageId, 'm1');
    expect(page.files.last.sessionName, 'Sums');
    expect(page.next, '5.f1');
    expect(page.chats.single.bytes, 30);
    expect(ListedFiles.fromJson(null).files, isEmpty);
  });

  test('how much the files of Chat take', () {
    final space = FileSpace.fromJson({
      'usedBytes': 80,
      'maxBytes': 100,
      'trashBytes': 10,
      'level': 80,
    });
    expect((space.usedBytes, space.maxBytes), (80, 100));
    expect((space.trashBytes, space.level), (10, 80));
  });
}
