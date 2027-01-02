import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'web_page.dart';

WebPage? browserPage() => _BrowserPage();

class _BrowserPage implements WebPage {
  @override
  void open(Uri address) =>
      web.window.open(address.toString(), '_blank', 'noopener,noreferrer');

  @override
  void download(Uri address, String name) {
    final link = web.HTMLAnchorElement()
      ..href = address.toString()
      ..download = name
      ..style.display = 'none';
    web.document.body!.append(link);
    link
      ..click()
      ..remove();
  }

  @override
  void reload() => web.window.location.reload();

  @override
  void paint(String color) {
    final root = web.document.documentElement as web.HTMLElement?;
    root?.style.backgroundColor = color;
    web.document.body?.style.backgroundColor = color;
  }

  static final _ask = ((web.Event event) => event.preventDefault()).toJS;

  @override
  void askBeforeClosing(bool ask) => ask
      ? web.window.addEventListener('beforeunload', _ask)
      : web.window.removeEventListener('beforeunload', _ask);
}
