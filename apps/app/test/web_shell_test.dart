import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The Web bundle's page and bootstrap (web/index.html, web/flutter_bootstrap.js)
/// must keep working under the page's own Content-Security-Policy: no inline
/// script, no third-party host, no service worker. tool/build_web.sh and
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

  test('the bootstrap is external, self-hosts fonts and has no worker', () {
    expect(index, contains('src="flutter_bootstrap.js"'));
    expect(bootstrap, contains('{{flutter_js}}'));
    expect(bootstrap, contains('{{flutter_build_config}}'));
    expect(bootstrap, contains('fontFallbackBaseUrl'));
    expect(bootstrap, isNot(contains('gstatic')));
    expect(bootstrap, isNot(contains('serviceWorkerSettings:')));
    expect(File('web/sw.js').existsSync(), isFalse);
  });

  test('mirrored fallback fonts carry their licence', () {
    expect(File('web/fonts/LICENSE.txt').existsSync(), isTrue);
    expect(File('web/fonts/SHA256SUMS').existsSync(), isTrue);
  });
}
