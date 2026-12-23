@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/document_frame.dart';
import 'package:pirc_app/src/web_document_frame.dart';
import 'package:web/web.dart' as web;

/// Safety regression of the Web build, run with
/// `flutter test --platform chrome`: what the app's window hears of a frame,
/// and what it gives one. A small page stands in for web/sandbox.html, which
/// scripts/e2e/web-bundle.mjs tests with its own headers; the host's sizing is
/// tested on the VM (document_frame_test.dart).
void main() {
  /// Says `ready` twice, and for each document it gets sends back, on the port,
  /// things that are no height and then the document's length and the number
  /// of documents so far as heights.
  const standIn = '''
<script>
  let count = 0;
  addEventListener('message', (event) => {
    const port = event.ports[0];
    if (event.data?.type !== 'pirc:document' || !port) return;
    count++;
    port.postMessage('12');
    port.postMessage({ height: '12' });
    port.postMessage(null);
    port.postMessage({ height: event.data.html.length });
    port.postMessage({ height: count * 1000 });
  });
  parent.postMessage('ready', '*');
  parent.postMessage({ type: 'pirc:frame', state: 'ready' }, '*');
  parent.postMessage({ type: 'pirc:frame', state: 'ready' }, '*');
</script>''';

  String dataPage(String html) =>
      Uri.dataFromString(html, mimeType: 'text/html').toString();

  Future<void> pause() =>
      Future<void>.delayed(const Duration(milliseconds: 500));

  (WebDocumentFrame, _Heard) frame([String page = standIn]) {
    final heard = _Heard();
    final frame = WebDocumentFrames(
      page: dataPage(page),
    ).create(label: 'A document', listener: heard);
    web.document.body!.append(frame.element);
    addTearDown(frame.dispose);
    return (frame, heard);
  }

  test('the frame runs scripts and nothing else', () {
    final (made, _) = frame();
    final element = made.element;
    expect(element.getAttribute('sandbox'), 'allow-scripts');
    expect(element.getAttribute('allow'), '');
    expect(element.getAttribute('referrerpolicy'), 'no-referrer');
    expect(element.title, 'A document');
    expect(element.style.visibility, 'hidden');
  });

  test('the app names sandbox.html unless a test names another page', () {
    expect(const WebDocumentFrames().page, 'sandbox.html');
  });

  test('one document goes to the frame, and only heights come back', () async {
    final (made, heard) = frame();
    await heard.firstReady;
    expect(heard.loads, lessThanOrEqualTo(1));
    made.send('<p>hello</p>');
    made.send('<p>again</p>');
    await pause();
    expect(heard.heights, [12, 1000]);
    expect(heard.readies, 2);
    expect(made.element.style.visibility, 'visible');
  });

  test('only the frame\'s own window is heard', () async {
    final (_, heard) = frame('<p>says nothing</p>');
    // The app's own window, and another frame, say what a frame would.
    final (_, other) = frame();
    web.window.postMessage(
      <String, String>{'type': 'pirc:frame', 'state': 'ready'}.jsify(),
      '*'.toJS,
    );
    web.window.postMessage(
      <String, String>{'type': 'pirc:frame', 'state': 'refused'}.jsify(),
      '*'.toJS,
    );
    await other.firstReady;
    await pause();
    expect(heard.readies, 0);
    expect(heard.refusals, 0);
    expect(other.readies, 2);
  });

  test('a frame with an origin is not heard', () async {
    final (made, heard) = frame('<p>first</p>');
    // Were the page ever framed without the sandbox, it would share the app's
    // origin: nothing it said would count.
    made.element.removeAttribute('sandbox');
    made.element.srcdoc =
        "<script>parent.postMessage({ type: 'pirc:frame', state: 'ready' }, '*')</script>"
            .toJS;
    await pause();
    expect(heard.readies, 0);
  });

  test('the keyboard can be taken back from the frame', () async {
    final (made, heard) = frame();
    await heard.firstReady;
    made.send('<input autofocus>');
    made.element.focus();
    expect(web.document.activeElement, made.element);
    made.releaseFocus();
    expect(web.document.activeElement, isNot(made.element));
    made.element.focus();
    made.setCovered(true);
    expect(web.document.activeElement, isNot(made.element));
  });

  test('what is beside the frame gives the keyboard back', () async {
    final (made, heard) = frame();
    final [before, element, after] = made.elements;
    expect(element, made.element);
    final box = web.HTMLDivElement();
    for (final part in made.elements) {
      box.append(part);
    }
    web.document.body!.append(box);
    addTearDown(() => box.remove());
    for (final edge in [before, after]) {
      expect(edge.getAttribute('tabindex'), '0');
      edge.focus();
      // It keeps the focus no longer than it takes to hand it on.
      expect(web.document.activeElement, isNot(edge));
    }
    expect(heard.lefts, [false, true]);
  });

  test('a covered frame is inert, and a disposed one is gone', () async {
    final (made, heard) = frame();
    await heard.firstReady;
    made.setCovered(true);
    expect(made.element.inert, isTrue);
    expect(made.element.style.pointerEvents, 'none');
    made.setCovered(false);
    expect(made.element.inert, isFalse);
    made.send('<p>x</p>');
    made.dispose();
    await pause();
    expect(made.element.isConnected, isFalse);
    expect(heard.heights, isEmpty);
  });
}

class _Heard implements DocumentFrameListener {
  var loads = 0;
  var readies = 0;
  var refusals = 0;
  final heights = <double>[];
  final lefts = <bool>[];
  final _ready = Completer<void>();

  Future<void> get firstReady => _ready.future.timeout(
    const Duration(seconds: 10),
    onTimeout: () => fail('the stand-in page said nothing'),
  );

  @override
  void loaded() => loads++;

  @override
  void ready() {
    readies++;
    if (!_ready.isCompleted) _ready.complete();
  }

  @override
  void refused() => refusals++;

  @override
  void height(double height) => heights.add(height);

  @override
  void left({required bool forward}) => lefts.add(forward);
}
