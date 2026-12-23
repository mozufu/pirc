import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:pirc_render/src/public_image_fetch.dart';

import 'support/render_theme.dart';

/// Safety regressions (default suite, never tagged): which addresses of
/// content a tap may reach (plans/client.md, Rendering). The Web build's own
/// address parsing is tested in public_image_web_test.dart.
void main() {
  setUp(() {
    PublicImageFetcher.debugShared = PublicImageFetcher(
      lookup: (_) async => [InternetAddress('93.184.216.34')],
    );
  });
  tearDown(() => PublicImageFetcher.debugShared = null);

  testWidgets('the checked provider takes no relative address', (t) async {
    final requests = await _recording(() async {
      await _pump(
        t,
        const RenderHost(),
        '![relative](/api/x)\n\n'
        '![protocol](//img.example.test/x.png)\n\n'
        '![gateway](https://pirc.example.test/x.png)\n\n'
        '![remote](https://img.example.test/r.png)\n\n'
        '![inline](data:image/png;base64,${base64Encode(_png)})\n\n'
        '<img srcset="/api/one.png 1x, /api/two.png 2x" alt="set">\n\n'
        '<picture><source srcset="/api/source.png">'
        '<img src="/api/fallback.png" alt="source"></picture>',
      );
      // The inline image shows without a tap.
      expect(find.byType(Image), findsOneWidget);
      for (final alt in [
        'relative',
        'protocol',
        'gateway',
        'remote',
        'set',
        'source',
      ]) {
        await t.tap(find.text(alt));
        await t.pumpAndSettle();
      }
    });
    // Without a tab to open, a whole address of another host loads after the
    // tap, without credentials; a relative one has nowhere to go.
    expect(requests, [
      'https://pirc.example.test/x.png',
      'https://img.example.test/r.png',
    ]);
  });

  testWidgets('with a tab, nothing of content is ever requested', (t) async {
    final opened = <String>[];
    final requests = await _recording(() async {
      await _pump(t, _tabHost(opened), _everyWay);
      for (final element
          in find
              .byKey(const ValueKey('remote-content-placeholder'))
              .evaluate()
              .toList()) {
        await t.ensureVisible(find.byWidget(element.widget));
        await t.pumpAndSettle();
        await t.tap(find.byWidget(element.widget), warnIfMissed: false);
        await t.pumpAndSettle();
      }
      // Only the inline image is an image; no tap turned a placeholder into one.
      expect(find.byType(Image), findsOneWidget);
    });
    expect(requests, isEmpty);
    expect(opened.toSet(), {
      for (final name in [
        'md',
        'html',
        'set1',
        'pic',
        'cell',
        'video',
        'source',
      ])
        'https://img.example.test/$name',
    });
  });

  testWidgets('a held image says which host opens and what a tap does', (
    t,
  ) async {
    final semantics = t.ensureSemantics();
    final opened = <String>[];
    await _pump(
      t,
      _tabHost(opened),
      '![a chart](https://img.example.test/a.png)\n\n![here](/api/x)',
    );
    expect(find.text('Remote image from img.example.test'), findsOneWidget);
    expect(find.text('Tap to open in a new tab'), findsOneWidget);
    expect(find.text('This address cannot be opened here'), findsOneWidget);
    expect(find.text('Tap to load'), findsNothing);
    expect(
      t.getSemantics(find.text('a chart')),
      isSemantics(
        label: 'a chart. Remote image from img.example.test',
        hint: 'Tap to open in a new tab',
        isButton: true,
        hasTapAction: true,
      ),
    );
    expect(
      t.getSemantics(find.text('here')),
      isSemantics(
        label: 'here. This address cannot be opened here',
        isButton: false,
        hasTapAction: false,
      ),
    );
    await t.tap(find.text('here'));
    await t.tap(find.text('a chart'));
    await t.pump();
    expect(opened, ['https://img.example.test/a.png']);
    // The placeholder stays: the image never loads in the app's page.
    expect(find.text('Tap to open in a new tab'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('media with no player is a link with a tab, else a note', (
    t,
  ) async {
    const media =
        '<video controls poster="https://img.example.test/poster">'
        '<source src="/api/first"><source src="https://img.example.test/clip">'
        '</video>\n\n'
        '<audio controls src="data:audio/mpeg;base64,AAAA"></audio>';
    final opened = <String>[];
    final requests = await _recording(() async {
      await _pump(
        t,
        RenderHost(
          mediaBuilder: nativeLinkedMedia,
          remoteTab: _tabHost(opened).remoteTab,
        ),
        media,
      );
      expect(find.text('Remote media from img.example.test'), findsOneWidget);
      // Inline data has no address to open.
      expect(find.text('This media cannot be played here.'), findsOneWidget);
      await t.tap(find.text('Remote media from img.example.test'));
      await t.pump();
      expect(opened, ['https://img.example.test/clip']);

      // macOS: no tab to open either.
      await _pump(t, const RenderHost(mediaBuilder: nativeLinkedMedia), media);
      expect(find.text('This media cannot be played here.'), findsNWidgets(2));
      expect(find.text('Tap to open in a new tab'), findsNothing);
      await t.tap(find.text('Remote media from this server'));
      await t.pump();
      expect(opened, hasLength(1));
    });
    expect(requests, isEmpty);
  });
}

/// A tab opener that takes whole `http(s)` addresses of a host other than the
/// page's, `pirc.example.test`.
RenderHost _tabHost(List<String> opened) => RenderHost(
  mediaBuilder: nativeLinkedMedia,
  remoteTab: RenderRemoteTab(
    address: (reference) {
      final uri = Uri.tryParse(reference);
      return uri != null &&
              const {'http', 'https'}.contains(uri.scheme) &&
              uri.host != 'pirc.example.test'
          ? uri
          : null;
    },
    open: (address) => opened.add('$address'),
  ),
);

/// Every way content can name an image or media, each with an address a tab may
/// open and one it may not.
final _everyWay =
    '''
![md](https://img.example.test/md) ![md own](/api/md)

<img src="https://img.example.test/html" alt="html"> <img src="//img.example.test/x" alt="protocol">

<img srcset="https://img.example.test/set1 1x, https://img.example.test/set2 3x" alt="set">

<picture><source srcset="https://img.example.test/pic"><img src="/api/fallback" alt="pic"></picture>

| t |
|---|
| ![cell](https://img.example.test/cell) ![cell own](https://pirc.example.test/api/cell) |

<video controls src="https://img.example.test/video" poster="/api/poster"></video>

<audio controls><source src="https://img.example.test/source"></audio>

<div style="background:url(/api/bg);height:20px">bg</div>
<div style="background-image:url(https://img.example.test/bg);height:20px">bg</div>

<svg width="40" height="40" xmlns="http://www.w3.org/2000/svg"><image href="/api/svg" width="40" height="40"/><image href="https://img.example.test/svg" width="40" height="40"/></svg>

<form><input type="image" src="/api/submit" alt="go"></form>

<table background="/api/table"><tr><td>c</td></tr></table>

![inline](data:image/png;base64,${base64Encode(_png)})
''';

Future<void> _pump(WidgetTester t, RenderHost host, String source) async {
  t.view.physicalSize = const Size(800, 2400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: renderTestTheme(),
      home: RenderHostScope(
        host: host,
        child: Scaffold(
          body: SingleChildScrollView(child: NativeMarkdown(source: source)),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

/// The addresses [body] made the app ask for; each is refused.
Future<List<String>> _recording(Future<void> Function() body) async {
  final requests = <String>[];
  await HttpOverrides.runZoned(
    body,
    createHttpClient: (_) => _CountingHttp(requests),
  );
  return requests;
}

class _CountingHttp implements HttpClient {
  _CountingHttp(this.urls);
  final List<String> urls;
  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString();
    if (name.contains('getUrl') ||
        name.contains('openUrl') ||
        name.contains('postUrl')) {
      urls.add('${invocation.positionalArguments.last}');
      throw const SocketException('blocked by test');
    }
    return null;
  }
}

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);
