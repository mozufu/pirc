import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'web_page_stub.dart' if (dart.library.js_interop) 'web_page_web.dart';

/// The browser page the Web build runs in: opens a release page in a new tab
/// and reloads to get the bundle the Gateway serves (plans/updates.md step
/// 2). Null outside the Web build.
abstract interface class WebPage {
  void open(Uri address);
  void reload();

  /// Has the browser save what [address] answers, under [name].
  void download(Uri address, String name);

  /// Gives the page behind the app this colour (`#rrggbb`).
  void paint(String color);

  /// Whether the browser asks before it closes or reloads the page. The words
  /// are the browser's own.
  void askBeforeClosing(bool ask);
}

final webPageProvider = Provider<WebPage?>((ref) => browserPage());

/// For tests: what was opened, and how often the page reloaded.
class FakeWebPage implements WebPage {
  final opened = <Uri>[];
  final downloads = <(Uri address, String name)>[];
  var reloads = 0;

  @override
  void open(Uri address) => opened.add(address);

  @override
  void download(Uri address, String name) => downloads.add((address, name));

  @override
  void reload() => reloads++;

  /// The colour last given to the page.
  String? color;

  @override
  void paint(String color) => this.color = color;

  /// Whether closing the page would ask first.
  var asksBeforeClosing = false;

  @override
  void askBeforeClosing(bool ask) => asksBeforeClosing = ask;
}
