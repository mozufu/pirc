import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

/// A client whose every request is answered with [json] and [status].
(ApiClient, FakeTransport) _answering(Object? json, {int status = 200}) {
  final transport = FakeTransport(onSend: (_) async => reply(status, json));
  return (ApiClient(transport), transport);
}

void main() {
  group('reader model', () {
    test('reads the chosen model, the one in use and the revision', () async {
      final (api, transport) = _answering({
        'readerModel': {'provider': 'anthropic', 'model': 'claude-haiku'},
        'effective': {'provider': 'anthropic', 'model': 'claude-haiku'},
        'revision': 3,
      });
      final setting = await ReaderModelApi(api).get();
      final request = transport.requests.single;
      expect(request.method, 'GET');
      expect(request.path, '/api/pots/settings/reader-model');
      expect(setting.readerModel?.provider, 'anthropic');
      expect(setting.readerModel?.model, 'claude-haiku');
      expect(setting.effective?.model, 'claude-haiku');
      expect(setting.revision, 3);
    });

    test('unset is the default; no usable model has no effective one', () {
      final unset = ReaderModelSetting.fromJson({
        'readerModel': null,
        'effective': {'provider': 'openai', 'model': 'gpt-5-mini'},
        'revision': 0,
      });
      expect(unset.readerModel, isNull);
      expect(unset.effective?.provider, 'openai');
      expect(unset.effective?.model, 'gpt-5-mini');
      final none = ReaderModelSetting.fromJson({
        'readerModel': null,
        'effective': null,
        'revision': 2,
      });
      expect(none.readerModel, isNull);
      expect(none.effective, isNull);
      expect(none.revision, 2);
    });

    test('choosing a model puts it with the revision', () async {
      final (api, transport) = _answering({
        'readerModel': {'provider': 'openai', 'model': 'gpt-5'},
        'effective': {'provider': 'openai', 'model': 'gpt-5'},
        'revision': 4,
      });
      final setting = await ReaderModelApi(api).set(
        const PotModelChoice(provider: 'openai', model: 'gpt-5'),
        revision: 3,
      );
      final request = transport.requests.single;
      expect(request.method, 'PUT');
      expect(request.path, '/api/pots/settings/reader-model');
      expect(
        request.json,
        equals({
          'readerModel': {'provider': 'openai', 'model': 'gpt-5'},
          'revision': 3,
        }),
      );
      expect(setting.revision, 4);
    });

    test('the default is put as an explicit null', () async {
      final (api, transport) = _answering({
        'readerModel': null,
        'effective': {'provider': 'anthropic', 'model': 'claude-haiku'},
        'revision': 5,
      });
      final setting = await ReaderModelApi(api).set(null, revision: 4);
      final body = transport.requests.single.json! as Map;
      expect(body, equals({'readerModel': null, 'revision': 4}));
      expect(body.containsKey('readerModel'), isTrue);
      expect(setting.readerModel, isNull);
      expect(setting.effective?.model, 'claude-haiku');
    });

    test('a stale revision and an unknown model are API errors', () async {
      final (stale, _) = _answering({
        'error': {'code': 'revision_conflict', 'message': 'changed'},
      }, status: 409);
      await expectLater(
        ReaderModelApi(stale).set(null, revision: 1),
        throwsA(
          isA<ApiError>()
              .having((e) => e.status, 'status', 409)
              .having((e) => e.code, 'code', 'revision_conflict'),
        ),
      );
      final (unknown, _) = _answering({
        'error': {'code': 'unknown_model', 'message': 'not configured'},
      }, status: 400);
      await expectLater(
        ReaderModelApi(
          unknown,
        ).set(const PotModelChoice(provider: 'x', model: 'y'), revision: 1),
        throwsA(
          isA<ApiError>()
              .having((e) => e.status, 'status', 400)
              .having((e) => e.code, 'code', 'unknown_model'),
        ),
      );
    });
  });
}
