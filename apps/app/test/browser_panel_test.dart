// The browser panel while this device has control: scrolling, tabs, a
// separate Enter and an address field that keeps what was typed.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';

const _stream = '/api/sessions/s2/browser/stream';

/// A small grey PNG: the picture only has to decode.
const _pixel =
    'iVBORw0KGgoAAAANSUhEUgAAABAAAAAKCAIAAAAy3EnLAAAAFElEQVR4nGO4+/gVSYhhVMPQ1AAAAPKqUGD0acIAAAAASUVORK5CYII=';

Map<String, Object?> _state(String url, {int active = 0}) => {
  'type': 'state',
  'state': {
    'active': true,
    'url': url,
    'mode': 'user',
    'tabs': [
      {
        'index': 0,
        'url': 'https://one.test/',
        'title': 'One',
        'active': active == 0,
      },
      {
        'index': 1,
        'url': 'https://two.test/a-rather-long-address',
        'title': '',
        'active': active == 1,
      },
    ],
  },
};

Future<FakeEventSocket> _open(WidgetTester tester) async {
  final gateway = FixtureSession('joined-mid-stream.json').install();
  await pumpApp(
    tester,
    gateway: gateway,
    location: '/work?open=s2&side=panel:browser',
    reduceMotion: true,
  );
  await tester.pump(const Duration(seconds: 1));
  final stream = gateway.socket(_stream)!;
  stream
    ..push(_state('https://one.test/'))
    ..push({'type': 'frame', 'data': _pixel, 'width': 1280, 'height': 800});
  await tester.pumpAndSettle();
  return stream;
}

List<Map<Object?, Object?>> _sent(FakeEventSocket stream, String type) => [
  for (final message in stream.sent)
    if ((message! as Map)['type'] == type) message as Map,
];

String _address(WidgetTester tester) => tester
    .widget<TextField>(find.byKey(const Key('browser-url')))
    .controller!
    .text;

void main() {
  appTest('browser: a drag and a wheel turn scroll the page', (tester) async {
    final stream = await _open(tester);
    final page = find.byKey(const Key('browser-page'));
    final at = tester.getTopLeft(page) + const Offset(40, 40);
    final finger = await tester.startGesture(at);
    await finger.moveBy(const Offset(0, -30));
    await finger.moveBy(const Offset(0, -30));
    await finger.up();
    await tester.pump(const Duration(milliseconds: 100));
    final dragged = _sent(stream, 'wheel');
    expect(dragged, isNotEmpty);
    expect(dragged.last['dy']! as num, greaterThan(0));
    expect(dragged.last['generation'], 1);
    // A scroll is not a tap.
    expect(_sent(stream, 'mouse'), isEmpty);

    stream.sent.clear();
    final mouse = TestPointer(9, PointerDeviceKind.mouse)..hover(at);
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -20)));
    await tester.pump(const Duration(milliseconds: 100));
    expect(_sent(stream, 'wheel').single['dy']! as num, lessThan(0));
  });

  appTest('browser: the tabs are listed and can be chosen', (tester) async {
    final stream = await _open(tester);
    expect(find.text('One'), findsOneWidget);
    await tester.tap(find.textContaining('https://two.test/'));
    await tester.pump();
    expect(_sent(stream, 'tab').single['index'], 1);
  });

  appTest('browser: sending text and pressing Enter are separate', (
    tester,
  ) async {
    final stream = await _open(tester);
    await tester.enterText(find.byKey(const Key('browser-text')), 'hello');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(_sent(stream, 'text').single['text'], 'hello');
    expect(_sent(stream, 'key'), isEmpty);
    await tester.tap(find.byKey(const Key('browser-enter')));
    expect(_sent(stream, 'key').single['key'], 'Enter');
  });

  appTest('browser: a page update leaves a typed address alone', (
    tester,
  ) async {
    final stream = await _open(tester);
    expect(_address(tester), 'https://one.test/');
    await tester.enterText(find.byKey(const Key('browser-url')), 'exampl');
    stream.push(_state('https://one.test/next'));
    await tester.pumpAndSettle();
    expect(_address(tester), 'exampl');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(_sent(stream, 'navigate').single['url'], 'exampl');
    stream.push(_state('https://example.test/'));
    await tester.pumpAndSettle();
    expect(_address(tester), 'https://example.test/');
  });

  appTest('browser: a recording that ended by itself says until when', (
    tester,
  ) async {
    final stream = await _open(tester);
    void ended(String? path) => stream.push({
      'type': 'state',
      'state': {
        'url': 'https://one.test/',
        'mode': 'user',
        'recording': null,
        'recordingEnded': {
          'at': DateTime(2026, 9, 30, 10, 42).millisecondsSinceEpoch,
          'path': path,
        },
      },
    });
    ended('.pirc/recordings/a.webm');
    await tester.pumpAndSettle();
    expect(find.textContaining('10:42 and was saved.'), findsOneWidget);
    ended(null);
    await tester.pumpAndSettle();
    expect(find.textContaining('10:42. Nothing was saved.'), findsOneWidget);
  });
}
