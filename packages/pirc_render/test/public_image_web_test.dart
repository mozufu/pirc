@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/src/public_image_web.dart';

/// Safety regression of the Web build (plans/client.md, Rendering), run with
/// `flutter test --platform chrome`: the address of content is decided by the
/// browser's own URL parser, and one of the page's own server never passes.
/// What a tap does with the answer is tested on the VM
/// (remote_content_rules_test.dart) and in scripts/e2e/web-bundle.mjs.
///
/// Import public_image_web.dart only. Flutter's Chrome test server answers any
/// module whose path holds `host.dart.js` with its own script, so a test that
/// reaches render_host.dart never loads and hangs.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The page of the test run, such as http://localhost:1234/.
  final page = Uri.base;
  final own = page.authority;

  test('an address of another server is the one the browser resolves', () {
    String? address(String reference) =>
        publicContentAddress(reference)?.toString();
    expect(address('https://img.example.test/a.png'), isNotNull);
    expect(
      address('HTTPS://IMG.Example.TEST/a.png'),
      startsWith('https://img.'),
    );
    expect(
      address('https://img.example.test:443/a.png'),
      'https://img.example.test/a.png',
    );
    expect(address('  https://img.example.test/a.png\n'), isNotNull);
    expect(
      address('https://img.exa\tmple.test/a.png'),
      'https://img.example.test/a.png',
    );
    // A backslash is a slash to a browser: the host is the part before it.
    expect(
      publicContentAddress(r'https://good.example.test\@evil.test/x')?.host,
      'good.example.test',
    );
    // An internationalised name opens, and shows, in its ASCII form.
    expect(
      publicContentAddress('https://пример.test/x')?.host,
      startsWith('xn--'),
    );
    // The same name on another port is another server.
    expect(
      address('http://${page.host}:${page.port == 1 ? 2 : 1}/x'),
      isNotNull,
    );
  });

  test('nothing relative and nothing of the page\'s own server passes', () {
    final refused = [
      // Relative in every form.
      '', 'x.png', './x.png', '../x.png', '/api/x', '?a=1', '#f',
      '//img.example.test/x.png', '//$own/x.png',
      r'\\img.example.test\x.png', r'/\img.example.test/x.png',
      '  /api/x', '\t//img.example.test/x', '/\n/img.example.test/x',
      // The same scheme without slashes resolves against the page.
      '${page.scheme}:api/x', '${page.scheme}:/api/x',
      // The page's own server, however it is written.
      '${page.scheme}://$own/api/x',
      '${page.scheme.toUpperCase()}://${own.toUpperCase()}/api/x',
      'http://$own/api/x',
      'https://$own/api/x',
      ' ${page.scheme}://$own/api/x ',
      '${page.scheme}:\\\\$own\\api\\x',
      '${page.scheme}://${page.host}.:${page.port}/api/x',
      '${page.scheme}://evil.test@$own/api/x',
      // Credentials in an address.
      'https://user@img.example.test/x',
      'https://user:secret@img.example.test/x',
      // Other schemes.
      'data:image/png;base64,AAAA', 'data:image/svg+xml,<svg/>',
      'blob:${page.origin}/6a2b', 'blob:https://img.example.test/6a2b',
      'filesystem:${page.origin}/temporary/x',
      'javascript:alert(1)', ' JavaScript:alert(1)', 'java\nscript:alert(1)',
      'file:///etc/passwd', 'ftp://img.example.test/x', 'ws://$own/api/x',
      'mailto:a@example.test', 'intent://x', 'https://', 'https://[',
      'ht tp://img.example.test/x',
    ];
    final passed = {
      for (final reference in refused)
        if (publicContentAddress(reference) != null)
          reference: publicContentAddress(reference),
    };
    expect(passed, isEmpty);
    // The page's own server under its address in another form, where the
    // browser takes the two as one host (127.1 is 127.0.0.1).
    if (page.host == '127.0.0.1') {
      expect(publicContentAddress('http://127.1:${page.port}/x'), isNull);
    }
  });

  test('the image provider takes data: and accepted addresses only', () {
    expect(
      publicNetworkImage('data:image/png;base64,AAAA'),
      isA<MemoryImage>(),
    );
    final remote = publicNetworkImage('https://img.example.test/a.png');
    expect(remote, isA<NetworkImage>());
    expect((remote as NetworkImage).url, 'https://img.example.test/a.png');
    for (final reference in [
      '/api/x',
      '//img.example.test/x',
      '${page.origin}/api/x',
      'data:broken',
      'blob:${page.origin}/6a2b',
    ]) {
      expect(
        publicNetworkImage(reference),
        allOf(isNot(isA<NetworkImage>()), isNot(isA<MemoryImage>())),
        reason: reference,
      );
    }
  });

  test('a refused address fails without loading', () async {
    final failed = Completer<Object>();
    publicNetworkImage('/api/x')
        .resolve(ImageConfiguration.empty)
        .addListener(
          ImageStreamListener(
            (_, _) {},
            onError: (error, _) => failed.complete(error),
          ),
        );
    expect('${await failed.future}', contains('may not load'));
  });
}
