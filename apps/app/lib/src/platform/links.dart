import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Addresses the app opens in the browser, through the
/// `org.mozufu.pirc/links` channel (Android and macOS): the pairing approval
/// page, releases and documents. The app registers no link of its own.
abstract interface class AppLinks {
  /// Opens an http(s) [address] in the browser. Throws [PlatformException]
  /// (`NO_BROWSER`) when no app can open it.
  Future<void> openBrowser(Uri address);
}

class ChannelAppLinks implements AppLinks {
  ChannelAppLinks();

  static const channel = MethodChannel('org.mozufu.pirc/links');

  @override
  Future<void> openBrowser(Uri address) =>
      channel.invokeMethod<void>('openBrowser', {'url': address.toString()});
}

/// For tests: keeps the opened addresses in [opened].
class FakeAppLinks implements AppLinks {
  FakeAppLinks({this.browserFails = false});

  bool browserFails;
  final opened = <Uri>[];

  @override
  Future<void> openBrowser(Uri address) async {
    if (browserFails) throw PlatformException(code: 'NO_BROWSER');
    opened.add(address);
  }
}

/// The browser of this platform: Android and macOS. Elsewhere an address is
/// shown to open by hand.
final appLinksProvider = Provider<AppLinks?>(
  (ref) =>
      !kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.macOS)
      ? ChannelAppLinks()
      : null,
);
