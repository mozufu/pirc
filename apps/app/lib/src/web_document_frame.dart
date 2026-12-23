import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import 'document_frame.dart';

/// The one file of the app that may put a frame into its page
/// (test/web_guard_test.dart). The frame is the sandboxed page web/sandbox.html,
/// which the server sends with its own headers; no document is ever written
/// into the app's page.
DocumentFrames? browserDocumentFrames() => const WebDocumentFrames();

class WebDocumentFrames implements DocumentFrames {
  const WebDocumentFrames({this.page = 'sandbox.html'});

  /// The frame's page, resolved against the app's base address. The page's
  /// Content-Security-Policy lets the app frame no other
  /// (web/flutter_bootstrap.js). Tests name another.
  final String page;

  @override
  WebDocumentFrame create({
    required String label,
    required DocumentFrameListener listener,
  }) => WebDocumentFrame._(page, label, listener);
}

/// One frame in the browser.
class WebDocumentFrame implements DocumentFrame {
  WebDocumentFrame._(String page, String label, this._listener) {
    // Scripts and nothing else: without allow-same-origin the document has an
    // origin of its own that matches nothing, and it gets no form, window,
    // dialog, download or navigation of the app. No feature is delegated.
    element
      ..setAttribute('sandbox', 'allow-scripts')
      ..setAttribute('allow', '')
      ..setAttribute('referrerpolicy', 'no-referrer')
      ..title = label;
    // The document keeps its own colours, on the white a browser gives a page
    // that names none, in the dark theme too.
    element.style
      ..border = '0'
      ..display = 'block'
      ..width = '100%'
      ..height = '100%'
      ..background = 'white'
      ..visibility = 'hidden';
    _onLoad = ((web.Event _) => _listener.loaded()).toJS;
    _onMessage = _received.toJS;
    element.addEventListener('load', _onLoad);
    web.window.addEventListener('message', _onMessage);
    element.src = page;
  }

  final DocumentFrameListener _listener;

  /// The frame's element, for [build] and for tests.
  final element = web.HTMLIFrameElement();
  late final JSFunction _onLoad;
  late final JSFunction _onMessage;

  /// The frame and, on both sides of it, what Shift+Tab before the document's
  /// first element and Tab past its last land on. Without them the browser
  /// goes on from the frame straight back into the document, and the keyboard
  /// never returns to the app.
  late final List<web.HTMLElement> elements = [
    _edge(forward: false),
    element,
    _edge(forward: true),
  ];

  web.HTMLElement _edge({required bool forward}) {
    final edge = web.HTMLSpanElement()
      ..tabIndex = 0
      ..setAttribute('aria-hidden', 'true');
    edge.style
      ..position = 'absolute'
      ..width = '1px'
      ..height = '1px'
      ..overflow = 'hidden'
      ..opacity = '0'
      ..pointerEvents = 'none';
    edge.addEventListener(
      'focus',
      ((web.Event _) {
        final view = element.closest('flutter-view') as web.HTMLElement?;
        view == null ? edge.blur() : view.focus();
        _listener.left(forward: forward);
      }).toJS,
    );
    return edge;
  }

  web.MessagePort? _port;

  /// A message to the app's window. Only the frame's own window is heard, and
  /// only while it has no origin, as the sandboxed page has.
  void _received(web.MessageEvent event) {
    final window = element.contentWindow;
    final source = event.source;
    if (window == null || source == null) return;
    if (!source.strictEquals(window).toDart || event.origin != 'null') return;
    final data = event.data;
    if (data == null || !data.typeofEquals('object')) return;
    final message = data as JSObject;
    if (_text(message, 'type') != 'pirc:frame') return;
    switch (_text(message, 'state')) {
      case 'ready':
        _listener.ready();
      case 'refused':
        _listener.refused();
    }
  }

  /// A message on the port the document was sent with: the height, and nothing
  /// else is read.
  void _sized(web.MessageEvent event) {
    final data = event.data;
    if (data == null || !data.typeofEquals('object')) return;
    final height = (data as JSObject)['height'];
    if (height != null && height.typeofEquals('number')) {
      _listener.height((height as JSNumber).toDartDouble);
    }
  }

  static String? _text(JSObject message, String name) {
    final value = message[name];
    return value != null && value.typeofEquals('string')
        ? (value as JSString).toDart
        : null;
  }

  @override
  void send(String html) {
    final target = element.contentWindow;
    if (target == null || _port != null) return;
    final channel = web.MessageChannel();
    _port = channel.port1..onmessage = _sized.toJS;
    // The frame's page has no origin that could be named here, so this goes to
    // whatever is in the frame. It carries the document that is to be shown and
    // a port for its height: no token, cookie or address of the app.
    target.postMessage(
      <String, String>{'type': 'pirc:document', 'html': html}.jsify(),
      '*'.toJS,
      [channel.port2].toJS,
    );
    element.style.visibility = 'visible';
  }

  @override
  void setCovered(bool covered) {
    element.inert = covered;
    element.style.pointerEvents = covered ? 'none' : 'auto';
    if (covered) releaseFocus();
  }

  @override
  void focus() => element.focus();

  @override
  void releaseFocus() {
    final active = web.document.activeElement;
    if (active != null && active.strictEquals(element).toDart) element.blur();
  }

  @override
  Widget build() => HtmlElementView.fromTagName(
    key: ObjectKey(this),
    tagName: 'div',
    onElementCreated: (created) {
      final box = created as web.HTMLElement;
      box.style
        ..position = 'relative'
        ..width = '100%'
        ..height = '100%';
      for (final part in elements) {
        box.append(part);
      }
    },
  );

  @override
  void dispose() {
    web.window.removeEventListener('message', _onMessage);
    element.removeEventListener('load', _onLoad);
    _port?.close();
    _port = null;
    // Ends the document's browsing context. A script that never yields is
    // stopped by the browser some seconds after no frame is left with it.
    for (final part in elements) {
      part.remove();
    }
  }
}
