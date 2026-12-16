// P70: the app downloads its own update. The downloader refuses what the
// release file does not vouch for: another host, more bytes, a wrong hash.
import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pirc_app/src/updates/apk_download.dart';

import 'support/apk_fixture.dart';

Uint8List _apk(int length) => testApk(length);

String _hash(List<int> bytes) => sha256.convert(bytes).toString();

const _direct = 'https://github.com/mozufu/pirc/releases/download/v0.12.2/';
const _assets = 'https://release-assets.githubusercontent.com/github/abc';

http.StreamedResponse _ok(
  List<List<int>> chunks, {
  int status = 200,
  int? contentLength,
  Map<String, String> headers = const {},
}) => http.StreamedResponse(
  Stream.fromIterable(chunks),
  status,
  contentLength: contentLength,
  headers: headers,
);

http.StreamedResponse _redirect(String to, [int status = 302]) =>
    _ok(const [], status: status, headers: {'location': to});

/// A client that answers each request from [answer] and records it.
class _Server {
  _Server(this.answer);

  final http.StreamedResponse Function(http.BaseRequest request, int index)
  answer;
  final requests = <http.BaseRequest>[];
  var clients = 0;
  var closed = 0;

  http.Client client() {
    clients++;
    return _Closing(
      MockClient.streaming((request, body) async {
        requests.add(request);
        return answer(request, requests.length - 1);
      }),
      () => closed++,
    );
  }
}

class _Closing extends http.BaseClient {
  _Closing(this._inner, this._onClose);

  final http.Client _inner;
  final void Function() _onClose;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _inner.send(request);

  @override
  void close() {
    _onClose();
    _inner.close();
  }
}

Future<ApkFailure?> _run(
  _Server server,
  MemorySink sink,
  Uint8List apk, {
  String? hash,
  int? size,
  String tag = 'v0.12.2',
  String name = 'pirc-0.12.2-beta.apk',
  ApkCancel? cancel,
  Duration stall = apkStallTimeout,
  void Function(int)? onProgress,
}) async {
  try {
    await ApkDownloader(server.client, stall: stall).download(
      tag: tag,
      name: name,
      size: size ?? apk.length,
      sha256: hash ?? _hash(apk),
      sink: sink,
      cancel: cancel,
      onProgress: onProgress,
    );
    return null;
  } on ApkDownloadException catch (error) {
    return error.failure;
  }
}

void main() {
  group('the address', () {
    test('is the release download on github.com, for plain names only', () {
      expect(
        releaseAssetUri('v0.12.2', 'pirc-0.12.2-beta.apk').toString(),
        '${_direct}pirc-0.12.2-beta.apk',
      );
      expect(releaseAssetUri('v0.12.2', '../x.apk'), isNull);
      expect(releaseAssetUri('v0.12.2', 'a/b.apk'), isNull);
      expect(releaseAssetUri('v0.12.2', 'pirc.tar.gz'), isNull);
      expect(releaseAssetUri('0.12.2', 'pirc.apk'), isNull);
      expect(releaseAssetUri('v1/../../x', 'pirc.apk'), isNull);
      expect(releaseAssetUri('v1?x=y', 'pirc.apk'), isNull);
    });

    test('a redirect may lead to the hosts pirc-release-fetch follows', () {
      for (final host in releaseAssetHosts) {
        expect(
          isAllowedRedirect(Uri.parse('https://$host/x')),
          isTrue,
          reason: host,
        );
      }
      expect(releaseAssetHosts, hasLength(5));
      for (final url in [
        'http://github.com/x',
        'https://github.com:8443/x',
        'https://user@github.com/x',
        'https://evil.example/x',
        'https://objects.githubusercontent.com.evil.example/x',
        'https://githubusercontent.com/x',
        'https://notgithub.com/x',
        'ftp://github.com/x',
      ]) {
        expect(isAllowedRedirect(Uri.parse(url)), isFalse, reason: url);
      }
    });
  });

  group('downloading', () {
    test(
      'writes the file, reports progress and keeps it when it checks',
      () async {
        final apk = _apk(10000);
        final server = _Server(
          (_, _) => _ok([
            apk.sublist(0, 4000),
            apk.sublist(4000, 9000),
            apk.sublist(9000),
          ], contentLength: apk.length),
        );
        final sink = MemorySink();
        final progress = <int>[];
        expect(await _run(server, sink, apk, onProgress: progress.add), isNull);
        expect(sink.bytes.takeBytes(), apk);
        expect(sink.closed, isTrue);
        expect(sink.discarded, isFalse);
        expect(progress, [4000, 9000, 10000]);
        expect(
          server.requests.single.url.toString(),
          '${_direct}pirc-0.12.2-beta.apk',
        );
        // Its own client, closed after the download.
        expect(server.clients, 1);
        expect(server.closed, 1);
      },
    );

    test('follows GitHub to its asset host, sending no credentials', () async {
      final apk = _apk(5000);
      final server = _Server(
        (_, index) => index == 0 ? _redirect(_assets) : _ok([apk]),
      );
      final sink = MemorySink();
      expect(await _run(server, sink, apk), isNull);
      expect(server.requests.map((r) => r.url.toString()), [
        '${_direct}pirc-0.12.2-beta.apk',
        _assets,
      ]);
      for (final request in server.requests) {
        expect(
          request.headers.keys.map((k) => k.toLowerCase()),
          isNot(contains('authorization')),
        );
        expect(
          request.headers.keys.map((k) => k.toLowerCase()),
          isNot(contains('cookie')),
        );
        expect((request as http.Request).followRedirects, isFalse);
      }
      expect(sink.closed, isTrue);
    });

    test('follows a relative redirect and up to three of them', () async {
      final apk = _apk(100);
      final server = _Server(
        (_, index) => switch (index) {
          0 => _redirect('/mozufu/pirc/releases/download/v0.12.2/other.apk'),
          1 => _redirect('https://objects.githubusercontent.com/x', 307),
          2 => _redirect(_assets, 301),
          _ => _ok([apk]),
        },
      );
      expect(await _run(server, MemorySink(), apk), isNull);
      expect(server.requests, hasLength(4));
    });

    test('a fourth redirect stops it', () async {
      final apk = _apk(100);
      final server = _Server((_, _) => _redirect(_assets));
      final sink = MemorySink();
      expect(await _run(server, sink, apk), ApkFailure.tooManyRedirects);
      expect(server.requests, hasLength(4));
      expect(sink.discarded, isTrue);
    });

    test('refuses a redirect to a host that is not GitHub\'s', () async {
      final apk = _apk(100);
      for (final target in [
        'https://evil.example/pirc.apk',
        'http://github.com/mozufu/pirc/releases/download/v0.12.2/pirc.apk',
        'https://github.com:8443/pirc.apk',
        'https://objects.githubusercontent.com.evil.example/pirc.apk',
      ]) {
        final server = _Server(
          (_, index) => index == 0 ? _redirect(target) : _ok([apk]),
        );
        final sink = MemorySink();
        expect(
          await _run(server, sink, apk),
          ApkFailure.foreignHost,
          reason: target,
        );
        // Never asked.
        expect(server.requests, hasLength(1), reason: target);
        expect(sink.bytes.length, 0);
        expect(sink.discarded, isTrue);
      }
    });

    test('a redirect without a place to go is an error', () async {
      final apk = _apk(100);
      final server = _Server((_, _) => _ok(const [], status: 302));
      expect(await _run(server, MemorySink(), apk), ApkFailure.http);
    });

    test('refuses a file whose SHA-256 differs, and deletes it', () async {
      final apk = _apk(3000);
      final other = Uint8List.fromList(apk)..[10] ^= 1;
      final server = _Server((_, _) => _ok([other]));
      final sink = MemorySink();
      expect(await _run(server, sink, apk), ApkFailure.mismatch);
      expect(sink.discarded, isTrue);
      expect(sink.closed, isFalse);
    });

    test('refuses a file that is shorter than the release says', () async {
      final apk = _apk(3000);
      final server = _Server((_, _) => _ok([apk.sublist(0, 2999)]));
      final sink = MemorySink();
      expect(await _run(server, sink, apk), ApkFailure.mismatch);
      expect(sink.discarded, isTrue);
    });

    test('stops at the size and never writes past it', () async {
      final apk = _apk(3000);
      final longer = Uint8List.fromList([...apk, ...apk]);
      final server = _Server(
        (_, _) => _ok([longer.sublist(0, 2000), longer.sublist(2000)]),
      );
      final sink = MemorySink();
      expect(await _run(server, sink, apk), ApkFailure.tooLarge);
      expect(sink.bytes.length, lessThanOrEqualTo(2000));
      expect(sink.discarded, isTrue);
    });

    test(
      'refuses at once when the length it announces is over the size',
      () async {
        final apk = _apk(3000);
        final server = _Server((_, _) => _ok([apk], contentLength: 3001));
        final sink = MemorySink();
        expect(await _run(server, sink, apk), ApkFailure.tooLarge);
        expect(sink.bytes.length, 0);
        expect(sink.discarded, isTrue);
      },
    );

    test('an error status is refused', () async {
      final apk = _apk(100);
      for (final status in [404, 403, 500]) {
        final server = _Server((_, _) => _ok(const [], status: status));
        final sink = MemorySink();
        expect(
          await _run(server, sink, apk),
          ApkFailure.http,
          reason: '$status',
        );
        expect(sink.discarded, isTrue);
      }
    });

    test(
      'a size or a name the app does not accept never reaches the network',
      () async {
        final apk = _apk(100);
        for (final run in <Future<ApkFailure?> Function(_Server, MemorySink)>[
          (server, sink) => _run(server, sink, apk, size: 0),
          (server, sink) => _run(server, sink, apk, size: maxApkBytes + 1),
          (server, sink) => _run(server, sink, apk, name: '../pirc.apk'),
          (server, sink) => _run(server, sink, apk, name: 'pirc.zip'),
          (server, sink) => _run(server, sink, apk, tag: 'main'),
        ]) {
          final server = _Server((_, _) => _ok([apk]));
          final sink = MemorySink();
          expect(await run(server, sink), ApkFailure.invalid);
          expect(server.requests, isEmpty);
          expect(sink.discarded, isTrue);
        }
      },
    );

    test('a broken connection is a network failure', () async {
      final apk = _apk(100);
      final server = _Server((_, _) => throw http.ClientException('reset'));
      final sink = MemorySink();
      expect(await _run(server, sink, apk), ApkFailure.network);
      expect(sink.discarded, isTrue);
      expect(server.closed, 1);
    });

    test('a connection that stalls is a network failure', () async {
      final apk = _apk(100);
      final body = StreamController<List<int>>();
      addTearDown(body.close);
      final server = _Server((_, _) => http.StreamedResponse(body.stream, 200));
      final sink = MemorySink();
      body.add(apk.sublist(0, 10));
      expect(
        await _run(server, sink, apk, stall: const Duration(milliseconds: 50)),
        ApkFailure.network,
      );
      expect(sink.discarded, isTrue);
    });

    test('cancelling stops the download and deletes the file', () async {
      final apk = _apk(1000);
      final body = StreamController<List<int>>();
      addTearDown(body.close);
      final server = _Server((_, _) => http.StreamedResponse(body.stream, 200));
      final sink = MemorySink();
      final cancel = ApkCancel();
      final done = _run(server, sink, apk, cancel: cancel);
      body.add(apk.sublist(0, 100));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(sink.bytes.length, 100);
      cancel.cancel();
      expect(await done, ApkFailure.cancelled);
      expect(sink.discarded, isTrue);
      expect(sink.closed, isFalse);
      expect(server.closed, 1);
    });

    test('cancelling before the answer comes stops it too', () async {
      final apk = _apk(100);
      final answer = Completer<http.StreamedResponse>();
      final client = _Closing(
        MockClient.streaming((request, body) => answer.future),
        () {},
      );
      final sink = MemorySink();
      final cancel = ApkCancel();
      final done = ApkDownloader(() => client).download(
        tag: 'v0.12.2',
        name: 'pirc.apk',
        size: apk.length,
        sha256: _hash(apk),
        sink: sink,
        cancel: cancel,
      );
      await Future<void>.delayed(Duration.zero);
      cancel.cancel();
      await expectLater(
        done,
        throwsA(
          isA<ApkDownloadException>().having(
            (e) => e.failure,
            'failure',
            ApkFailure.cancelled,
          ),
        ),
      );
      expect(sink.discarded, isTrue);
    });
  });
}
