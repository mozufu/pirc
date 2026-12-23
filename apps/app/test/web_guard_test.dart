import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Safety regression (default suite, never tagged): on the Web the app shares
/// its origin with the Gateway, so no code of the app may put a document, or
/// markup as a string, into the page (plans/client.md, Web build). The one
/// exception is the file that shows agent HTML in a sandboxed frame.
void main() {
  const frame = 'apps/app/lib/src/web_document_frame.dart';

  test('no code but the document frame puts a document into the page', () {
    final sources = _sources();
    final browser = [
      for (final MapEntry(key: path, value: code) in sources.entries)
        if (_usesBrowser(code)) path,
    ];
    // The walk found the Web code it is about.
    expect(
      browser,
      containsAll([
        'apps/app/lib/src/platform/web_page_web.dart',
        'packages/pirc_client/lib/src/transport/web_transport.dart',
        'packages/pirc_render/lib/src/public_image_web.dart',
      ]),
    );
    expect(sources.length, greaterThan(300));

    final found = {
      for (final MapEntry(key: path, value: code) in sources.entries)
        if (path != frame && _injections(code).isNotEmpty)
          path: _injections(code),
    };
    expect(found, isEmpty);
  });

  test('the check finds each way of doing it', () {
    const web = "import 'package:web/web.dart' as web;\n";
    for (final line in [
      "web.document.createElement('iframe');",
      'final frame = web.HTMLIFrameElement();',
      "frame.srcdoc = page.toJS;",
      'web.document.write(page.toJS);',
      'web.document\n      .writeln(page.toJS);',
      'target.write(page.toJS);',
      'element.innerHTML = page.toJS;',
      "element.setProperty('innerHTML'.toJS, page.toJS);",
      'element.outerHTML = page.toJS;',
      "element.insertAdjacentHTML('beforeend', page.toJS);",
      'element.setHTMLUnsafe(page.toJS);',
      'range.createContextualFragment(page.toJS);',
      "web.DOMParser().parseFromString(page.toJS, 'text/html');",
      'final view = web.HTMLObjectElement();',
      'final view = web.HTMLEmbedElement();',
    ]) {
      expect(_injections('$web$line'), isNotEmpty, reason: line);
      expect(
        _injections("import 'dart:js_interop';\n$line"),
        isNotEmpty,
        reason: line,
      );
    }
    // A platform view needs no browser import.
    for (final line in [
      "return const HtmlElementView(viewType: 'x');",
      "ui_web.platformViewRegistry.registerViewFactory('x', make);",
    ]) {
      expect(_injections(line), isNotEmpty, reason: line);
    }
  });

  test('names in comments and in code without a browser are no finding', () {
    // The renderer's tables of HTML names, and prose.
    expect(_injections("const tags = {'iframe', 'innerHTML'};"), isEmpty);
    expect(
      _injections(
        "import 'dart:js_interop';\n"
        '/// Never an iframe.\n'
        '  // nor innerHTML\n'
        'void f() {}\n',
      ),
      isEmpty,
    );
  });
}

/// Every Dart file the app and its packages build from, by its path in the
/// repository.
Map<String, String> _sources() {
  final libs = [
    Directory('lib'),
    for (final package in Directory('../../packages').listSync())
      if (package is Directory) Directory('${package.path}/lib'),
  ];
  return {
    for (final lib in libs.where((lib) => lib.existsSync()))
      for (final file in lib.listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.dart'))
          file.path.startsWith('lib/')
              ? 'apps/app/${file.path}'
              : file.path.substring('../../'.length): file
              .readAsStringSync(),
  };
}

/// Whether [code] can reach the browser's own objects.
bool _usesBrowser(String code) => RegExp(
  r'''^\s*(?:import|export)\s+['"](?:package:web/|dart:(?:js|js_interop|js_interop_unsafe|js_util|html|ui_web)['"])''',
  multiLine: true,
).hasMatch(code);

/// What [code] does that would run or show a document in the app's page.
List<String> _injections(String code) {
  final text = code.replaceAll(RegExp(r'^\s*//.*$', multiLine: true), '');
  final patterns = [
    r'\bHtmlElementView\b',
    r'\bplatformViewRegistry\b',
    r'\bregisterViewFactory\b',
    if (_usesBrowser(code)) ...[
      'iframe',
      'srcdoc',
      r'document\s*[?!]?\s*\.\s*write(?:ln)?\b',
      // Document.write on an object held under another name.
      r'\.\s*write(?:ln)?\s*\([^;]*\.toJS\b',
      'innerHTML',
      'outerHTML',
      'insertAdjacentHTML',
      'HTMLUnsafe',
      'createContextualFragment',
      'DOMParser',
      'HTMLObjectElement',
      'HTMLEmbedElement',
    ],
  ];
  return [
    for (final pattern in patterns)
      if (RegExp(pattern, caseSensitive: false).hasMatch(text)) pattern,
  ];
}
