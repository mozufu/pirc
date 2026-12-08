import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'web_page_stub.dart' if (dart.library.js_interop) 'web_page_web.dart';

/// The browser page the Web build runs in: opens a release page in a new tab
/// and reloads to get the bundle the Gateway serves (plans/updates.md step
/// 2). Null outside the Web build.
abstract interface class WebPage {
  void open(Uri address);
  void reload();
}

final webPageProvider = Provider<WebPage?>((ref) => browserPage());

/// For tests: what was opened, and how often the page reloaded.
class FakeWebPage implements WebPage {
  final opened = <Uri>[];
  var reloads = 0;

  @override
  void open(Uri address) => opened.add(address);

  @override
  void reload() => reloads++;
}
