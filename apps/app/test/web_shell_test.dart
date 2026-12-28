import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Web bundle's page and bootstrap (web/index.html, web/flutter_bootstrap.js)
/// must keep working under the page's own Content-Security-Policy: no inline
/// script, no third-party host, and a service worker that touches nothing but
/// the app's own static files. tool/build_web.sh and
/// docs/deploy/reverse-proxy.md describe the same rules.
void main() {
  final index = File('web/index.html').readAsStringSync();
  // The bootstrap's code, without its comments (which name what it avoids).
  final bootstrap = File(
    'web/flutter_bootstrap.js',
  ).readAsStringSync().replaceAll(RegExp(r'//.*'), '');

  Map<String, List<String>> policy() {
    final match = RegExp(
      r'<meta\s+http-equiv="Content-Security-Policy"\s+content="([^"]*)"',
    ).firstMatch(index);
    expect(match, isNotNull, reason: 'index.html carries the policy');
    final directives = <String, List<String>>{};
    for (final part in match!.group(1)!.split(';')) {
      final words = part.trim().split(RegExp(r'\s+'));
      directives[words.first] = words.skip(1).toList();
    }
    return directives;
  }

  test('index.html shows the page colour of each theme before the app', () {
    expect(index, contains('background: #ffffff'));
    expect(index, contains('prefers-color-scheme: dark'));
    expect(index, contains('background: #151517'));
  });

  test('index.html has exactly one policy and no inline script', () {
    expect(
      RegExp('http-equiv="Content-Security-Policy"').allMatches(index),
      hasLength(1),
    );
    final scripts = RegExp(r'<script\b[^>]*>').allMatches(index).toList();
    expect(scripts, isNotEmpty);
    for (final script in scripts) {
      expect(script.group(0), contains('src='), reason: 'inline script');
    }
    expect(RegExp(r'<script\b[^>]*>\s*[^<\s]').hasMatch(index), isFalse);
    // Inline event handlers are inline script too.
    expect(RegExp(r'\son[a-z]+\s*=').hasMatch(index), isFalse);
  });

  test('script-src allows WebAssembly and nothing inline or eval', () {
    final scripts = policy()['script-src']!;
    expect(scripts, containsAll(["'self'", "'wasm-unsafe-eval'"]));
    expect(scripts, isNot(contains("'unsafe-eval'")));
    expect(scripts, isNot(contains("'unsafe-inline'")));
  });

  test('the policy names no other host', () {
    final directives = policy();
    expect(directives['default-src'], ["'self'"]);
    expect(directives['object-src'], ["'none'"]);
    expect(directives['base-uri'], ["'self'"]);
    for (final entry in directives.entries) {
      for (final source in entry.value) {
        expect(
          source,
          isNot(matches(RegExp(r'^(https?|wss?):|\*|\.'))),
          reason: '${entry.key} names a host: $source',
        );
      }
    }
    // Remote images are never loaded by the page itself.
    expect(directives['img-src'], ["'self'", 'data:', 'blob:']);
    expect(directives['connect-src'], ["'self'"]);
  });

  test('the bootstrap is external, self-hosts fonts, registers only sw.js', () {
    expect(index, contains('src="flutter_bootstrap.js"'));
    expect(bootstrap, contains('{{flutter_js}}'));
    expect(bootstrap, contains('{{flutter_build_config}}'));
    expect(bootstrap, contains('fontFallbackBaseUrl'));
    expect(bootstrap, isNot(contains('gstatic')));
    // Flutter's own worker stays off; the app's is registered after the first
    // frame, from the root, with no other script.
    expect(bootstrap, isNot(contains('serviceWorkerSettings:')));
    expect(bootstrap, contains("register('sw.js'"));
    expect(bootstrap, contains('flutter-first-frame'));
    expect(RegExp(r'\.register\(').allMatches(bootstrap), hasLength(1));
    expect(index, contains("worker-src 'self'"));
  });

  test('the app may frame sandbox.html and no other page', () {
    // A source cannot name a path without the host, so the bootstrap adds the
    // directive.
    expect(
      bootstrap,
      contains(
        r"`frame-src ${new URL('sandbox.html', document.baseURI).href}`",
      ),
    );
    expect(bootstrap, contains("httpEquiv = 'Content-Security-Policy'"));
    expect(
      bootstrap.indexOf('document.head.append(framePolicy)'),
      lessThan(bootstrap.indexOf('_flutter.loader.load(')),
    );
    expect(policy(), isNot(contains('frame-src')));
  });

  test('the sandboxed page takes a document only when cut off', () {
    final page = File('web/sandbox.html').readAsStringSync();
    final markup = page.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
    final meta = RegExp(
      r'<meta\s+http-equiv="Content-Security-Policy"\s+content="([^"]*)"',
    ).allMatches(markup).toList();
    expect(meta, hasLength(1));
    // One script, ahead of the policy: the fetch it asks first must be the
    // Connection-Allowlist header's to refuse.
    expect(RegExp(r'<script\b').allMatches(markup), hasLength(1));
    expect(markup.indexOf('<script>'), lessThan(meta.single.start));
    final directives = {
      for (final part in meta.single.group(1)!.split(';'))
        part.trim().split(' ').first: part.trim().split(' ').skip(1).toList(),
    };
    expect(directives['default-src'], ["'none'"]);
    for (final name in [
      'connect-src',
      'child-src',
      'frame-src',
      'worker-src',
      'object-src',
      'manifest-src',
      'form-action',
      'base-uri',
    ]) {
      expect(directives[name], ["'none'"], reason: name);
    }
    for (final entry in directives.entries) {
      for (final source in entry.value) {
        expect(
          source,
          isIn(["'none'", "'unsafe-inline'", 'data:', 'blob:']),
          reason: entry.key,
        );
      }
    }
    expect(
      markup,
      contains("if (parent === window || window.origin !== 'null') return;"),
    );
    expect(markup, contains("if (!offline || !silent) return say('refused');"));
    expect(
      markup,
      contains(
        'if (event.source !== parent || event.origin !== location.origin) '
        'return;',
      ),
    );
  });

  test('the manifest installs a window of its own, held to no orientation', () {
    final manifest =
        jsonDecode(File('web/manifest.json').readAsStringSync())
            as Map<String, Object?>;
    expect(manifest['display'], 'standalone');
    expect(manifest['start_url'], '.');
    expect(manifest['name'], 'pirc');
    expect(manifest, isNot(contains('orientation')));
    final icons = (manifest['icons']! as List).cast<Map<String, Object?>>();
    expect(
      icons.map((icon) => icon['sizes']),
      containsAll(['192x192', '512x512']),
    );
    for (final icon in icons) {
      expect(File('web/${icon['src']}').existsSync(), isTrue);
    }
  });

  test('the worker template never answers the Gateway or the proxy', () {
    final worker = File('web/sw.js').readAsStringSync();
    // Filled in by tool/generate_web_sw.py, once each.
    expect("'__PIRC_BUILD__'".allMatches(worker), hasLength(1));
    expect('/* PIRC_MANIFEST */ null'.allMatches(worker), hasLength(1));
    // Only a GET of this origin reaches a handler, and the Gateway's and the
    // proxy's paths are left to the network.
    expect(worker, contains("request.method !== 'GET'"));
    expect(worker, contains('url.origin !== self.location.origin'));
    expect(worker, contains("'api/', 'node/', '_pirc_auth', 'sandbox.html'"));
    // A new build never takes over by itself: only the message Reload sends
    // makes the waiting worker do it, and no page is claimed.
    final code = worker.replaceAll(RegExp(r'//.*'), '');
    expect('skipWaiting'.allMatches(code), hasLength(1));
    expect(
      code,
      matches(
        RegExp(
          r"addEventListener\('message', \(event\) => \{\s*"
          r"if \(configured && event\.data\?\.type === 'pirc:take-over'\) "
          r'event\.waitUntil\(self\.skipWaiting\(\)\);',
        ),
      ),
    );
    expect(code, isNot(contains('clients.claim')));
    // The page sends exactly that message.
    expect(
      File('lib/src/platform/shell_worker_web.dart').readAsStringSync(),
      contains("{'type': 'pirc:take-over'}"),
    );
    // A cached answer is never an API answer or a redirect.
    expect(code, contains('response.redirected'));
  });

  test('ending push forgets what the worker remembers, where it keeps it', () {
    final worker = File('web/sw.js').readAsStringSync();
    final page = File('lib/src/platform/web_push_web.dart').readAsStringSync();
    for (final (inWorker, inPage) in [
      ("const MEMORY = 'pirc-push-v1';", "const _memory = 'pirc-push-v1';"),
      (
        "const ANSWERED_KEY = '__pirc_push__/answered/';",
        "const _answered = '__pirc_push__/answered/';",
      ),
    ]) {
      expect(worker, contains(inWorker));
      expect(page, contains(inPage));
    }
  });

  test('mirrored fallback fonts carry their licence', () {
    final fonts = Directory('web/fonts');
    final license = File('web/fonts/LICENSE.txt').readAsStringSync();
    final sums = <String, String>{};
    for (final line in File('web/fonts/SHA256SUMS').readAsLinesSync()) {
      final split = line.indexOf('  ');
      expect(split, greaterThan(0), reason: line);
      sums[line.substring(split + 2)] = line.substring(0, split);
    }
    final mirrored = fonts
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.woff2'))
        .map(
          (file) => file.path
              .substring(fonts.path.length + 1)
              .replaceAll(Platform.pathSeparator, '/'),
        )
        .toSet();
    expect(sums.keys.toSet(), mirrored);
    for (final entry in sums.entries) {
      final bytes = File('web/fonts/${entry.key}').readAsBytesSync();
      expect(bytes.length, greaterThan(4), reason: entry.key);
      expect(bytes.sublist(0, 4), [
        0x77,
        0x4f,
        0x46,
        0x32,
      ], reason: '${entry.key} is not WOFF2');
      expect(
        sha256.convert(bytes).toString(),
        entry.value,
        reason: 'SHA256SUMS differs: ${entry.key}',
      );
    }
    for (final family in sums.keys.map((path) => path.split('/').first)) {
      expect(
        license,
        contains('$family/'),
        reason: 'LICENSE.txt credits $family/',
      );
    }
  });
}
