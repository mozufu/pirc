import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/pirc_render.dart';

import 'support/render_theme.dart';

const _box =
    '<svg xmlns="http://www.w3.org/2000/svg" width="120" height="60">'
    '<title>A box</title><rect width="120" height="60" fill="#36c"/>'
    '<text x="4" y="20">Gateway</text></svg>';

final _picture = find.byKey(const ValueKey('native-svg-picture'));

Future<void> _pump(
  WidgetTester tester,
  String source, {
  bool chat = false,
  bool streaming = false,
  double width = 400,
  void Function(BuildContext, NativePicture)? onOpen,
}) async {
  Widget body = NativeMarkdown(
    source: source,
    chat: chat,
    streaming: streaming,
  );
  if (onOpen != null) {
    body = NativePictureScope(onOpen: onOpen, small: chat, child: body);
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: renderTestTheme(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(width: width, child: body),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('what runs or leads outside is not in the drawn document', () {
    final svg = NativeSvg.of('''
<?xml version="1.0"?>
<!DOCTYPE svg [<!ENTITY a "aaaa">]>
<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink"
  viewBox="0 0 10 10" onload="alert(1)">
  <script>alert(1)</script>
  <style>@import url(https://evil.example/a.css); .b { fill: red }
    .c { fill: url(https://evil.example/p.svg#x) }</style>
  <defs><linearGradient id="g"/></defs>
  <foreignObject><iframe src="https://evil.example/f"/></foreignObject>
  <image href="https://evil.example/i.png"/>
  <image xlink:href="data:image/png;base64,AAAA"/>
  <a href="https://evil.example/l"><circle r="2" fill="url(#g)" onclick="x()"/></a>
  <use xlink:href="https://evil.example/u.svg#x"/><use href="#g"/>
  <rect class="b c" filter="url( 'https://evil.example/f.svg#x')"/>
</svg>''')!;
    final source = svg.source;
    expect(source.replaceAll('http://www.w3.org', ''), isNot(contains('http')));
    for (final gone in [
      'evil',
      'alert',
      'onload',
      'onclick',
      '<image',
      'foreignObject',
      'ENTITY',
      'data:',
    ]) {
      expect(source, isNot(contains(gone)), reason: gone);
    }
    expect(source, contains('url(#g)'));
    expect(source, contains('href="#g"'));
    expect(source, contains('style="fill: red"'));
  });

  test('simple style rules are written into the elements', () {
    final source = NativeSvg.of(
      '<svg viewBox="0 0 9 9"><style>/* c */ rect, .a { fill: #111; }\n'
      '.a { stroke: red !important } #i { fill: blue }\n'
      'g > rect { fill: green }</style>'
      '<rect id="i" class="x a" style="opacity: 1"/></svg>',
    )!.source;
    expect(
      source,
      contains(
        'style="fill: #111;fill: #111;stroke: red;fill: blue;opacity: 1"',
      ),
    );
  });

  test('what is no picture is refused', () {
    for (final source in [
      '<svg viewBox="0 0 10 10"><rect></svg>',
      '<div><svg/></div>',
      '<svg width="0" height="10"/>',
      '<svg viewBox="0 0 100000 1"/>',
      '<svg viewBox="0 0 10 10"/> and more',
      '<svg viewBox="0 0 9 9">${'<g/>' * (NativeSvg.maxLength ~/ 4)}</svg>',
    ]) {
      expect(NativeSvg.of(source), isNull, reason: source.split('>').first);
    }
  });

  for (final chat in [false, true]) {
    group(chat ? 'in a chat' : 'in Work', () {
      testWidgets('a fence and an svg on its own lines are pictures', (
        tester,
      ) async {
        for (final source in [
          '```svg\n$_box\n```',
          _box,
          'Here it is:\n${_box.replaceAll('><', '>\n\n<')}\nafter',
        ]) {
          await _pump(tester, source, chat: chat);
          expect(tester.takeException(), isNull);
          expect(_picture, findsOneWidget, reason: source);
          expect(tester.getSize(find.byType(SvgPicture)), const Size(120, 60));
          // Nothing but the picture: no header, no frame, no source.
          expect(find.byType(NativeCodeBlock), findsNothing);
          expect(find.textContaining('svg'), findsNothing);
          await tester.pumpWidget(const SizedBox());
        }
      });

      testWidgets('one that is unfinished or broken is code', (tester) async {
        for (final body in [
          '<svg viewBox="0 0 10 10"><rect',
          '<svg viewBox="0 0 10 10"><rect></svg>',
        ]) {
          await _pump(tester, '```svg\n$body\n```', chat: chat);
          expect(_picture, findsNothing);
          expect(find.byType(NativeCodeBlock), findsOneWidget);
        }
        await _pump(tester, '```svg\n$_box\n```', chat: chat, streaming: true);
        expect(_picture, findsNothing);
      });

      testWidgets('drawing one sends no request', (tester) async {
        final requests = <Uri>[];
        await HttpOverrides.runZoned(() async {
          await _pump(
            tester,
            '```svg\n<svg xmlns:xlink="x" viewBox="0 0 10 10">'
            '<image xlink:href="https://evil.example/i.png" width="5" '
            'height="5"/><use href="https://evil.example/u.svg#a"/>'
            '<script href="https://evil.example/s.js"/></svg>\n```',
            chat: chat,
          );
        }, createHttpClient: (_) => _NoHttp(requests));
        expect(_picture, findsOneWidget);
        expect(requests, isEmpty);
      });
    });
  }

  test('a picture lies on paper only where it could not be read', () {
    Color? paper(String inside, Brightness brightness, {String root = ''}) =>
        NativeSvg.of(
          '<svg viewBox="0 0 100 50" $root>$inside</svg>',
        )!.paper(brightness);
    const white = Color(0xffffffff);
    for (final (inside, root, dark, light) in [
      // No colour of its own is black.
      ('<path d="M0 0h9v9z"/>', '', true, false),
      ('<text>a</text>', 'fill="#eee"', false, true),
      ('<circle r="4" fill="#3b6fd4"/>', '', false, false),
      ('<circle r="4" fill="currentColor"/>', '', false, false),
      ('<circle r="4" fill="none" stroke="#222"/>', '', true, false),
      (
        '<g style="fill:#111"><rect width="5" height="5"/></g>',
        '',
        true,
        false,
      ),
      // A ground under all of it, and one under a part.
      (
        '<rect width="100%" height="100%" fill="#201c37"/><text>a</text>',
        '',
        false,
        false,
      ),
      ('<rect width="50" height="50" fill="#201c37"/>', '', true, false),
      ('<rect width="100" height="50" opacity=".1"/>', '', true, false),
      (
        '<defs><rect width="100" height="50" fill="#fff"/>'
            '<linearGradient id="g"><stop stop-color="#101010"/>'
            '</linearGradient></defs><circle r="9" fill="url(#g)"/>',
        '',
        true,
        false,
      ),
    ]) {
      expect(
        paper(inside, Brightness.dark, root: root),
        dark ? white : null,
        reason: 'dark: $inside',
      );
      expect(
        paper(inside, Brightness.light, root: root) != null,
        light,
        reason: 'light: $inside',
      );
    }
    for (final brightness in Brightness.values) {
      expect(
        paper('<path d="M0 0"/>', brightness, root: 'style="background:#fed"'),
        const Color(0xffffeedd),
      );
    }
  });

  testWidgets('a picture fits its place, wide or tall', (tester) async {
    for (final (source, small, size) in [
      ('<svg width="4000" height="2000"></svg>', false, const Size(400, 200)),
      ('<svg viewBox="0 0 10 20"></svg>', false, const Size(240, 480)),
      ('<svg viewBox="0 0 10 20"></svg>', true, const Size(100, 200)),
      ('<svg viewBox="0 0 20 10"></svg>', false, const Size(400, 200)),
    ]) {
      await _pump(tester, source, chat: small, onOpen: (_, _) {});
      expect(tester.getSize(find.byType(SvgPicture)), size, reason: source);
    }
  });

  testWidgets('a tap opens the picture by its name', (tester) async {
    NativePicture? opened;
    await _pump(tester, _box, onOpen: (_, picture) => opened = picture);
    await tester.tap(find.byType(SvgPicture));
    expect(opened!.name, 'A box');
    expect(opened!.source, contains('fill="#36c"'));
    await tester.pumpWidget(
      MaterialApp(
        theme: renderTestTheme(),
        home: Center(child: Builder(builder: opened!.builder)),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // As large as the screen, not as in the message.
    expect(tester.getSize(find.byType(SvgPicture)).width, 800);
  });

  testWidgets('a diagram in a chat is a small picture that opens large', (
    tester,
  ) async {
    const wide =
        '```mermaid\nflowchart LR\n'
        'A[Phone]-->B[Gateway]-->C[Node]-->D[Agent]-->E[Tool]-->F[File]\n```';
    NativePicture? opened;
    await _pump(
      tester,
      wide,
      chat: true,
      width: 256,
      onOpen: (_, picture) => opened = picture,
    );
    expect(tester.takeException(), isNull);
    final block = find.byKey(const ValueKey('native-mermaid-block'));
    expect(tester.getSize(block).width, 256);
    expect(tester.getSize(block).height, lessThan(240));
    await tester.tap(block);
    expect(opened!.name, 'Diagram');
    await tester.pumpWidget(
      MaterialApp(
        theme: renderTestTheme(Brightness.dark),
        home: Scaffold(body: Builder(builder: opened!.builder)),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(NativeMermaid), findsOneWidget);

    // One that cannot be drawn keeps its source, at its own size.
    await _pump(
      tester,
      '```mermaid\nnothing known\n```',
      chat: true,
      onOpen: (_, _) {},
    );
    expect(find.textContaining('nothing known'), findsOneWidget);
    expect(find.byType(FittedBox), findsNothing);
  });

  test('search looks through the words of a picture, not its source', () {
    expect(NativeMarkdown.visibleText('one\n\n$_box'), 'one\nGateway');
    expect(NativeMarkdown.visibleText('```svg\n<svg>\n```'), '<svg>');
  });
}

class _NoHttp extends Fake implements HttpClient {
  _NoHttp(this.requests);

  final List<Uri> requests;

  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    requests.add(url);
    throw const SocketException('no network here');
  }
}
