import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/chat/thread_data.dart';
import 'package:pirc_app/src/connection/data.dart';
import 'package:pirc_app/src/message_search.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

typedef _Handler = FutureOr<ApiResponse> Function(ApiRequest request);

ApiResponse _json(Object? body, {int status = 200}) =>
    ApiResponse(status, utf8.encode(jsonEncode(body)));

ApiResponse _apiError(int status, String code) => _json({
  'error': {'code': code, 'message': code},
}, status: status);

Map<String, Object?> _threadJson({int lastSeq = 120}) => {
  'id': 't1',
  'kind': 'direct',
  'name': '',
  'pots': ['p1'],
  'lastSeq': lastSeq,
  'updatedAt': 1,
  'revision': 1,
  'unread': 0,
};

Map<String, Object?> _messageJson(int seq, String body) => {
  'id': 'm$seq',
  'threadId': 't1',
  'seq': seq,
  'authorKind': seq.isEven ? 'pot' : 'user',
  'authorId': seq.isEven ? 'p1' : null,
  'body': body,
  'createdAt': 1000 + seq,
};

List<Map<String, Object?>> _page(
  int first,
  int last, {
  String prefix = 'Message',
}) => [
  for (var seq = first; seq <= last; seq++) _messageJson(seq, '$prefix $seq'),
];

class _Transport implements Transport {
  _Transport(this.onSend);

  _Handler onSend;
  final requests = <ApiRequest>[];

  @override
  final TransportConfig config = TransportConfig(
    baseUri: Uri.parse('https://gateway.test/'),
  );

  @override
  Future<ApiResponse> send(ApiRequest request) async {
    requests.add(request);
    return onSend(request);
  }

  @override
  Future<EventSocket> connectEvents(Uri target) =>
      throw UnimplementedError('no sockets in this test');

  @override
  void close() {}
}

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 200; i++) {
    if (condition()) return;
    await Future<void>.delayed(Duration.zero);
  }
  fail('condition was not reached');
}

final _apiState = NotifierProvider<_ApiState, ApiClient?>(_ApiState.new);

class _ApiState extends Notifier<ApiClient?> {
  @override
  ApiClient? build() => null;

  void set(ApiClient? api) => state = api;
}

ProviderContainer _containerWithApi(ApiClient api) {
  final container = ProviderContainer(
    overrides: [apiProvider.overrideWithValue(api)],
  );
  addTearDown(container.dispose);
  final subscription = container.listen<ThreadView>(
    threadControllerProvider('pot:p1'),
    (_, _) {},
    fireImmediately: true,
  );
  addTearDown(subscription.close);
  return container;
}

void main() {
  test(
    'loadAllHistory pages before the oldest seq until a short page',
    () async {
      final transport = _Transport((request) {
        if (request.path == '/api/pots/p1/thread') {
          return _json({'thread': _threadJson()});
        }
        if (request.path == '/api/threads/t1/messages') {
          final before = int.tryParse(request.query['before'] ?? '');
          final messages = switch (before) {
            null => _page(71, 120),
            71 => _page(21, 70),
            21 => _page(1, 20),
            _ => <Map<String, Object?>>[],
          };
          return _json({'messages': messages});
        }
        return _apiError(404, 'not_found');
      });
      final container = _containerWithApi(ApiClient(transport));
      final provider = threadControllerProvider('pot:p1');
      await _until(() => container.read(provider).loaded);
      final controller = container.read(provider.notifier);

      expect(await controller.loadAllHistory(), isTrue);
      final view = container.read(provider);
      expect(
        [for (final m in view.messages) m.seq],
        [for (var i = 1; i <= 120; i++) i],
      );
      expect(view.hasOlder, isFalse);
      expect(controller.loadingAllHistory, isFalse);
      expect(
        [
          for (final r in transport.requests)
            if (r.path == '/api/threads/t1/messages') r.query['before'],
        ],
        [null, '71', '21'],
      );
    },
  );

  test('cancelHistoryLoad drops the late page and stops paging', () async {
    final secondPage = Completer<ApiResponse>();
    final transport = _Transport((request) {
      if (request.path == '/api/pots/p1/thread') {
        return _json({'thread': _threadJson()});
      }
      if (request.path == '/api/threads/t1/messages') {
        final before = request.query['before'];
        if (before == null) return _json({'messages': _page(71, 120)});
        if (before == '71') return secondPage.future;
        return _json({'messages': <Object?>[]});
      }
      return _apiError(404, 'not_found');
    });
    final container = _containerWithApi(ApiClient(transport));
    final provider = threadControllerProvider('pot:p1');
    await _until(() => container.read(provider).loaded);
    final controller = container.read(provider.notifier);

    final pending = controller.loadAllHistory();
    await _until(
      () => transport.requests.any(
        (r) =>
            r.path == '/api/threads/t1/messages' && r.query['before'] == '71',
      ),
    );
    expect(controller.loadingAllHistory, isTrue);
    controller.cancelHistoryLoad();
    expect(controller.loadingAllHistory, isFalse);
    secondPage.complete(_json({'messages': _page(21, 70)}));
    expect(await pending, isFalse);

    final view = container.read(provider);
    expect(view.messages.length, 50);
    expect(view.messages.first.seq, 71);
    expect(view.hasOlder, isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(
      [
        for (final r in transport.requests)
          if (r.path == '/api/threads/t1/messages') r.query['before'],
      ],
      [null, '71'],
    );
  });

  test('a failed page throws, keeps loaded pages and can be retried', () async {
    var fail = true;
    final transport = _Transport((request) {
      if (request.path == '/api/pots/p1/thread') {
        return _json({'thread': _threadJson()});
      }
      if (request.path == '/api/threads/t1/messages') {
        final before = request.query['before'];
        if (before == null) return _json({'messages': _page(71, 120)});
        if (fail) {
          fail = false;
          return _apiError(500, 'internal');
        }
        if (before == '71') return _json({'messages': _page(21, 70)});
        if (before == '21') return _json({'messages': _page(1, 20)});
        return _json({'messages': <Object?>[]});
      }
      return _apiError(404, 'not_found');
    });
    final container = _containerWithApi(ApiClient(transport));
    final provider = threadControllerProvider('pot:p1');
    await _until(() => container.read(provider).loaded);
    final controller = container.read(provider.notifier);

    await expectLater(
      controller.loadAllHistory(),
      throwsA(isA<PircException>()),
    );
    var view = container.read(provider);
    expect(view.messages.length, 50);
    expect(view.hasOlder, isTrue);
    expect(controller.loadingAllHistory, isFalse);

    expect(await controller.loadAllHistory(), isTrue);
    view = container.read(provider);
    expect(view.messages.length, 120);
    expect(view.messages.first.seq, 1);
    expect(view.hasOlder, isFalse);
    expect(
      [
        for (final r in transport.requests)
          if (r.path == '/api/threads/t1/messages') r.query['before'],
      ],
      [null, '71', '71', '21'],
    );
  });

  test(
    'an account switch ignores the old page and stops without error',
    () async {
      final oldPage = Completer<ApiResponse>();
      final oldTransport = _Transport((request) {
        if (request.path == '/api/pots/p1/thread') {
          return _json({'thread': _threadJson()});
        }
        if (request.path == '/api/threads/t1/messages') {
          final before = request.query['before'];
          if (before == null) return _json({'messages': _page(71, 120)});
          return oldPage.future;
        }
        return _apiError(404, 'not_found');
      });
      final newTransport = _Transport(
        (request) => _apiError(500, 'unexpected'),
      );
      final container = ProviderContainer(
        overrides: [apiProvider.overrideWith((ref) => ref.watch(_apiState))],
      );
      addTearDown(container.dispose);
      final subscription = container.listen<ThreadView>(
        threadControllerProvider('pot:p1'),
        (_, _) {},
        fireImmediately: true,
      );
      addTearDown(subscription.close);
      container.read(_apiState.notifier).set(ApiClient(oldTransport));
      final provider = threadControllerProvider('pot:p1');
      await _until(() => container.read(provider).loaded);
      final controller = container.read(provider.notifier);

      final pending = controller.loadAllHistory();
      await _until(
        () => oldTransport.requests.any(
          (r) =>
              r.path == '/api/threads/t1/messages' && r.query['before'] == '71',
        ),
      );
      container.read(_apiState.notifier).set(ApiClient(newTransport));
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      oldPage.complete(_json({'messages': _page(21, 70)}));
      expect(await pending, isFalse);
      final view = container.read(provider);
      expect(view.messages.length, 50);
      expect(view.messages.first.seq, 71);
      expect(controller.loadingAllHistory, isFalse);
      expect(newTransport.requests, isEmpty);
    },
  );

  testWidgets(
    'chat search pages all history, shows loading and finds the oldest hit',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 640);
      addTearDown(tester.view.reset);
      final oldestPage = Completer<ApiResponse>();
      final transport = _Transport((request) {
        if (request.path == '/api/pots/p1/thread') {
          return _json({'thread': _threadJson()});
        }
        if (request.path == '/api/threads/t1/messages') {
          final before = request.query['before'];
          if (before == null) return _json({'messages': _page(71, 120)});
          if (before == '71') return _json({'messages': _page(21, 70)});
          if (before == '21') return oldestPage.future;
          return _json({'messages': <Object?>[]});
        }
        return _apiError(404, 'not_found');
      });
      final controller = MessageSearchController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [apiProvider.overrideWithValue(ApiClient(transport))],
          child: MaterialApp(
            theme: PircTheme.of(Brightness.light),
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: Scaffold(body: _HistoryScope(controller: controller)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      controller.open();
      controller.setQuery('oldest search needle');
      await tester.pump();
      await tester.pump();
      expect(find.text('Searching older messages…'), findsOneWidget);
      expect(find.text('No matches'), findsNothing);

      oldestPage.complete(
        _json({
          'messages': [
            for (var seq = 2; seq <= 20; seq++)
              _messageJson(seq, 'Message $seq'),
            _messageJson(1, 'oldest search needle'),
          ],
        }),
      );
      await tester.pumpAndSettle();
      expect(find.text('1 of 1'), findsOneWidget);
      final timeline = tester.getRect(
        find.byKey(const ValueKey('history-timeline')),
      );
      final row = tester.getRect(find.byKey(const ValueKey('history-row-m1')));
      expect(
        timeline.contains(row.center),
        isTrue,
        reason: '$row in $timeline',
      );
      expect(
        [
          for (final r in transport.requests)
            if (r.path == '/api/threads/t1/messages') r.query['before'],
        ],
        [null, '71', '21'],
      );
    },
  );

  testWidgets(
    'a failed older page shows the error and retry finishes the search',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 640);
      addTearDown(tester.view.reset);
      var fail = true;
      final transport = _Transport((request) {
        if (request.path == '/api/pots/p1/thread') {
          return _json({'thread': _threadJson()});
        }
        if (request.path == '/api/threads/t1/messages') {
          final before = request.query['before'];
          if (before == null) return _json({'messages': _page(71, 120)});
          if (fail) {
            fail = false;
            return _apiError(500, 'internal');
          }
          if (before == '71') return _json({'messages': _page(21, 70)});
          if (before == '21') {
            return _json({
              'messages': [
                for (var seq = 2; seq <= 20; seq++)
                  _messageJson(seq, 'Message $seq'),
                _messageJson(1, 'oldest search needle'),
              ],
            });
          }
          return _json({'messages': <Object?>[]});
        }
        return _apiError(404, 'not_found');
      });
      final controller = MessageSearchController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [apiProvider.overrideWithValue(ApiClient(transport))],
          child: MaterialApp(
            theme: PircTheme.of(Brightness.light),
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: Scaffold(body: _HistoryScope(controller: controller)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      controller.open();
      controller.setQuery('oldest search needle');
      await tester.pumpAndSettle();
      expect(find.text('Could not search all messages.'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('message-search-retry')));
      await tester.pumpAndSettle();
      expect(find.text('1 of 1'), findsOneWidget);
      expect(find.text('Could not search all messages.'), findsNothing);
      final timeline = tester.getRect(
        find.byKey(const ValueKey('history-timeline')),
      );
      final row = tester.getRect(find.byKey(const ValueKey('history-row-m1')));
      expect(
        timeline.contains(row.center),
        isTrue,
        reason: '$row in $timeline',
      );
    },
  );
}

class _HistoryScope extends ConsumerWidget {
  const _HistoryScope({required this.controller});

  final MessageSearchController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(threadControllerProvider('pot:p1'));
    final messages = [
      for (final message in view.messages) (id: message.id, text: message.body),
    ];
    return MessageSearchScope(
      controller: controller,
      chatKey: 'pot:p1',
      messages: messages,
      child: ListView.builder(
        key: const ValueKey('history-timeline'),
        reverse: true,
        padding: EdgeInsets.zero,
        itemCount: messages.length,
        itemBuilder: (context, index) {
          final message = messages[messages.length - 1 - index];
          return KeyedSubtree(
            key: ValueKey('history-row-${message.id}'),
            child: MessageSearchRow(
              id: message.id,
              child: SizedBox(
                height: 64,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(message.text),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
