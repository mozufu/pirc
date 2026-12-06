import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/src/public_address.dart';
import 'package:pirc_render/src/public_image_fetch.dart';

/// Safety regression (default suite): a remote image a message names is
/// fetched from public addresses only, redirects included.
void main() {
  group('the address check', () {
    bool public(String text) => isPublicAddress(InternetAddress(text));

    test('accepts public IPv4 and IPv6 addresses', () {
      for (final text in [
        '8.8.8.8',
        '1.1.1.1',
        '93.184.216.34',
        '100.63.255.255',
        '100.128.0.1',
        '172.15.255.255',
        '172.32.0.1',
        '223.255.255.254',
        '2606:4700:4700::1111',
        '2001:4860:4860::8888',
        '2a00:1450:4001:81b::200e',
        '::ffff:8.8.8.8',
        '64:ff9b::808:808',
        '2002:808:808::1',
      ]) {
        expect(public(text), isTrue, reason: text);
      }
    });

    test('refuses unspecified, loopback, private and link-local IPv4', () {
      for (final text in [
        '0.0.0.0',
        '0.1.2.3',
        '127.0.0.1',
        '127.255.255.254',
        '10.0.0.1',
        '10.255.255.255',
        '172.16.0.1',
        '172.31.255.255',
        '192.168.0.1',
        '192.168.255.255',
        '169.254.169.254',
        '169.254.0.1',
      ]) {
        expect(public(text), isFalse, reason: text);
      }
    });

    test('refuses CGNAT, multicast, broadcast and reserved IPv4', () {
      for (final text in [
        '100.64.0.1',
        '100.100.100.100',
        '100.127.255.255',
        '224.0.0.1',
        '239.255.255.250',
        '240.0.0.1',
        '255.255.255.255',
        '192.0.0.1',
        '192.0.2.1',
        '198.18.0.1',
        '198.19.255.255',
        '198.51.100.7',
        '203.0.113.9',
      ]) {
        expect(public(text), isFalse, reason: text);
      }
    });

    test('refuses unspecified, loopback, link-local, unique-local and '
        'multicast IPv6', () {
      for (final text in [
        '::',
        '::1',
        'fe80::1',
        'febf::1',
        'fc00::1',
        'fd12:3456:789a::1',
        'ff02::1',
        'ff05::2',
        'fec0::1',
        '2001:db8::1',
        '2001::1',
        '3fff::1',
      ]) {
        expect(public(text), isFalse, reason: text);
      }
    });

    test('judges an IPv6 address that carries an IPv4 one by that address', () {
      for (final text in [
        '::ffff:127.0.0.1',
        '::ffff:10.1.2.3',
        '::ffff:192.168.1.1',
        '::ffff:169.254.169.254',
        '::ffff:100.64.0.1',
        '::ffff:0.0.0.0',
        '::ffff:7f00:1',
        '::127.0.0.1',
        '64:ff9b::7f00:1',
        '64:ff9b::a00:1',
        '2002:7f00:1::1',
        '2002:a00:1::1',
      ]) {
        expect(public(text), isFalse, reason: text);
      }
    });
  });

  group('the fetcher', () {
    late HttpServer origin;
    late List<String> hosts;
    late List<String> paths;
    late Future<void> Function(HttpRequest request) handler;

    setUp(() async {
      origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      hosts = [];
      paths = [];
      handler = (request) async {
        request.response.statusCode = 404;
        await request.response.close();
      };
      origin.listen((request) async {
        hosts.add(request.headers.value(HttpHeaders.hostHeader) ?? '');
        paths.add(request.uri.path);
        await handler(request);
      });
    });

    tearDown(() => origin.close(force: true));

    final loopback = InternetAddress.loopbackIPv4;

    /// Names this test resolves: `public.test` to the local origin (which a
    /// test policy lets through, the one address the real check refuses
    /// that the test needs), `internal.test` to a private address.
    Future<List<InternetAddress>> lookup(String host) async => switch (host) {
      'public.test' || 'pinned.test' || 'localhost' => [loopback],
      'internal.test' => [InternetAddress('10.9.9.9')],
      'mixed.test' => [loopback, InternetAddress('192.168.1.2')],
      'rebind.test' => [InternetAddress('169.254.169.254')],
      _ => throw SocketException('no such host: $host'),
    };

    PublicImageFetcher fetcher({int maxRedirects = 3}) => PublicImageFetcher(
      lookup: lookup,
      allowed: (address) => address == loopback || isPublicAddress(address),
      maxRedirects: maxRedirects,
      timeout: const Duration(seconds: 5),
    );

    Uri at(String host, [String path = '/img.png']) =>
        Uri.parse('http://$host:${origin.port}$path');

    Future<Object?> failure(Future<Object?> run) async {
      try {
        await run;
      } on Object catch (error) {
        return error;
      }
      return null;
    }

    test('fetches an image from the address it checked, not a second '
        'resolution of the name', () async {
      handler = (request) async {
        request.response.add(_png);
        await request.response.close();
      };
      // `pinned.test` resolves only through the injected lookup: the
      // connection reached the origin, so it went to the checked address.
      final bytes = await fetcher().fetch(at('pinned.test'));
      expect(bytes, _png);
      expect(hosts, ['pinned.test:${origin.port}']);
    });

    test(
      'follows a redirect to a public address and checks it again',
      () async {
        handler = (request) async {
          if (request.uri.path == '/start') {
            request.response
              ..statusCode = 302
              ..headers.set(HttpHeaders.locationHeader, '/final.png');
          } else {
            request.response.add(_png);
          }
          await request.response.close();
        };
        expect(await fetcher().fetch(at('public.test', '/start')), _png);
        expect(paths, ['/start', '/final.png']);
      },
    );

    test('refuses a redirect to a private literal address, and never '
        'connects to it', () async {
      handler = (request) async {
        request.response
          ..statusCode = 302
          ..headers.set(HttpHeaders.locationHeader, 'http://192.168.0.1/x.png');
        await request.response.close();
      };
      final error = await failure(fetcher().fetch(at('public.test')));
      expect(error, isA<PublicImageRefused>());
      expect(paths, ['/img.png']);
    });

    test('refuses a loopback address under the real policy', () async {
      handler = (request) async {
        request.response
          ..statusCode = 307
          ..headers.set(HttpHeaders.locationHeader, 'http://127.0.0.1:1/');
        await request.response.close();
      };
      // The strict policy: loopback is not allowed, not even for this test.
      final strict = PublicImageFetcher(lookup: lookup);
      final error = await failure(strict.fetch(at('127.0.0.1')));
      expect(error, isA<PublicImageRefused>());
      expect(paths, isEmpty, reason: 'not even the first hop is reached');
    });

    test(
      'refuses a name that resolves to loopback, such as localhost',
      () async {
        final strict = PublicImageFetcher(lookup: lookup);
        expect(
          await failure(strict.fetch(at('localhost'))),
          isA<PublicImageRefused>(),
        );
        expect(paths, isEmpty);
      },
    );

    test('refuses literal IPv6 addresses that are not public', () async {
      final strict = PublicImageFetcher(lookup: lookup);
      for (final host in [
        '[::1]',
        '[fd00::1]',
        '[fe80::1]',
        '[::ffff:10.0.0.1]',
      ]) {
        expect(
          await failure(
            strict.fetch(Uri.parse('http://$host:${origin.port}/')),
          ),
          isA<PublicImageRefused>(),
          reason: host,
        );
      }
      expect(paths, isEmpty);
    });

    test('refuses a redirect to a name that resolves to a private address '
        'or the metadata address', () async {
      for (final target in ['internal.test', 'rebind.test', 'mixed.test']) {
        paths.clear();
        handler = (request) async {
          request.response
            ..statusCode = 301
            ..headers.set(
              HttpHeaders.locationHeader,
              'http://$target:${origin.port}/secret',
            );
          await request.response.close();
        };
        final error = await failure(fetcher().fetch(at('public.test')));
        expect(error, isA<PublicImageRefused>(), reason: target);
        expect(paths, ['/img.png'], reason: target);
      }
    });

    test('refuses a first hop that resolves to a private address', () async {
      final error = await failure(fetcher().fetch(at('internal.test')));
      expect(error, isA<PublicImageRefused>());
      expect(paths, isEmpty);
    });

    test('refuses a redirect to another scheme', () async {
      handler = (request) async {
        request.response
          ..statusCode = 302
          ..headers.set(HttpHeaders.locationHeader, 'file:///etc/passwd');
        await request.response.close();
      };
      final error = await failure(fetcher().fetch(at('public.test')));
      expect(error, isA<PublicImageRefused>());
    });

    test('follows at most a few redirects', () async {
      handler = (request) async {
        request.response
          ..statusCode = 302
          ..headers.set(HttpHeaders.locationHeader, '/again');
        await request.response.close();
      };
      final error = await failure(
        fetcher(maxRedirects: 2).fetch(at('public.test')),
      );
      expect(error, isA<PublicImageRefused>());
      expect(paths, hasLength(3), reason: 'the first request and two hops');
    });

    test('refuses credentials in the address and non-http schemes', () async {
      for (final uri in [
        Uri.parse('http://user:pw@public.test:${origin.port}/x'),
        Uri.parse('ftp://public.test/x'),
        Uri.parse('file:///etc/passwd'),
        Uri.parse('/relative/path.png'),
      ]) {
        expect(
          await failure(fetcher().fetch(uri)),
          isA<PublicImageRefused>(),
          reason: '$uri',
        );
      }
      expect(paths, isEmpty);
    });

    test('refuses an image past the size limit', () async {
      handler = (request) async {
        request.response.add(Uint8List(2048));
        await request.response.close();
      };
      final small = PublicImageFetcher(
        lookup: lookup,
        allowed: (address) => true,
        maxBytes: 1024,
      );
      expect(
        await failure(small.fetch(at('public.test'))),
        isA<PublicImageRefused>(),
      );
    });

    test('an error status is a refusal, not an image', () async {
      expect(
        await failure(fetcher().fetch(at('public.test'))),
        isA<PublicImageRefused>(),
      );
    });
  });
}

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);
