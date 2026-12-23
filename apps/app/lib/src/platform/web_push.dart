import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'web_push_stub.dart' if (dart.library.js_interop) 'web_push_web.dart';

/// Whether this browser can receive Web Push, and if not, why.
enum WebPushSupport {
  supported,

  /// Not a secure context (plain http): browsers offer no push there.
  insecure,

  /// An iPhone or iPad outside an app added to the Home Screen: Web Push works
  /// only there (iOS 16.4 and later).
  needsHomeScreen,

  /// No service worker, push manager or notifications (some private windows).
  unsupported,
}

/// `Notification.permission`; [undecided] is `default`.
enum WebPushPermission { undecided, granted, denied }

/// The browser's push subscription, as the Gateway takes it.
@immutable
class WebPushSubscription {
  const WebPushSubscription({
    required this.endpoint,
    required this.p256dh,
    required this.auth,
    this.serverKey,
  });

  final String endpoint;
  final String p256dh;
  final String auth;

  /// The VAPID public key it was made with (base64url, no padding); null when
  /// the browser does not say.
  final String? serverKey;

  /// Whether it was made with [publicKey]; true when the browser does not say
  /// which key it used.
  bool madeWith(String publicKey) =>
      serverKey == null || serverKey == publicKey.replaceAll('=', '');

  @override
  bool operator ==(Object other) =>
      other is WebPushSubscription &&
      other.endpoint == endpoint &&
      other.p256dh == p256dh &&
      other.auth == auth &&
      other.serverKey == serverKey;

  @override
  int get hashCode => Object.hash(endpoint, p256dh, auth, serverKey);
}

/// The Web build's browser side of Web Push: the permission, the subscription
/// of the app's service worker and what that worker has shown. Null outside
/// the Web build. Time limits and the Gateway are the caller's business
/// (`notifications/web_push_controller.dart`).
abstract interface class WebPushPlatform {
  WebPushSupport get support;

  /// The permission now, read without waiting.
  WebPushPermission get permission;

  /// Asks for the permission. A browser shows its question only when this is
  /// called straight from the user's tap, so nothing may be awaited between
  /// the tap and this call.
  Future<WebPushPermission> requestPermission();

  /// Completes once the app's service worker is active; never without one.
  Future<void> workerReady();

  /// The subscription the browser holds now.
  Future<WebPushSubscription?> subscription();

  /// Subscribes with [publicKey]; a subscription made with another key is
  /// dropped first. Needs the permission and an active worker.
  Future<WebPushSubscription> subscribe(String publicKey);

  /// Ends the browser's subscription. False when one is still there.
  Future<bool> unsubscribe();

  /// Closes every notification shown for this app and forgets the answered
  /// questions its worker remembers.
  Future<void> clearShown();

  /// A name a person recognises this browser by ("Firefox · Windows").
  String get deviceName;

  /// The browser's IANA time zone, when it tells.
  String? get timeZone;
}

final webPushPlatformProvider = Provider<WebPushPlatform?>(
  (ref) => browserWebPush(),
);

/// [WebPushSupport] from what a browser says about itself.
WebPushSupport webPushSupportOf({
  required bool secure,
  required bool hasApis,
  required String userAgent,
  required int maxTouchPoints,
  required bool standalone,
}) {
  if (!secure) return WebPushSupport.insecure;
  if (hasApis) return WebPushSupport.supported;
  return isAppleMobile(userAgent, maxTouchPoints) && !standalone
      ? WebPushSupport.needsHomeScreen
      : WebPushSupport.unsupported;
}

/// An iPhone or iPad. iPadOS asks for desktop pages as a Mac with touch.
bool isAppleMobile(String userAgent, int maxTouchPoints) =>
    RegExp('iPhone|iPad|iPod').hasMatch(userAgent) ||
    (userAgent.contains('Macintosh') && maxTouchPoints > 1);

/// The browser and system of [userAgent], for the list of places that get
/// notifications; never the whole user agent.
String browserDeviceName(String userAgent, int maxTouchPoints) {
  String? first(List<(String, String)> names) {
    for (final (pattern, name) in names) {
      if (RegExp(pattern).hasMatch(userAgent)) return name;
    }
    return null;
  }

  // Every browser also names the ones it is built on: the most specific first.
  final browser = first(const [
    (r'Edg(e|A|iOS)?/', 'Edge'),
    (r'OPR/|OPiOS/', 'Opera'),
    (r'SamsungBrowser/', 'Samsung Internet'),
    (r'Firefox/|FxiOS/', 'Firefox'),
    (r'Chrome/|CriOS/|Chromium/', 'Chrome'),
    (r'Safari/|AppleWebKit/', 'Safari'),
  ]);
  final system = userAgent.contains('Macintosh') && maxTouchPoints > 1
      ? 'iPad'
      : first(const [
          (r'iPhone|iPod', 'iPhone'),
          (r'iPad', 'iPad'),
          (r'Android', 'Android'),
          (r'Windows', 'Windows'),
          (r'CrOS', 'ChromeOS'),
          (r'Mac OS X|Macintosh', 'macOS'),
          (r'Linux|X11', 'Linux'),
        ]);
  return [browser ?? 'Browser', ?system].join(' · ');
}

/// For tests: a browser whose permission, worker and push service do what the
/// test says.
class FakeWebPush implements WebPushPlatform {
  FakeWebPush({
    this.support = WebPushSupport.supported,
    this.permission = WebPushPermission.undecided,
    this.current,
    this.answer = WebPushPermission.granted,
    this.deviceName = 'Firefox · Linux',
    this.timeZone = 'Asia/Taipei',
  });

  @override
  WebPushSupport support;

  @override
  WebPushPermission permission;

  /// The subscription the browser holds.
  WebPushSubscription? current;

  /// What the user answers to the permission question.
  WebPushPermission answer;

  @override
  String deviceName;

  @override
  String? timeZone;

  /// Holds the permission question open until the test completes it.
  Completer<WebPushPermission>? asking;

  /// Holds [workerReady] back.
  Completer<void>? worker;

  /// Holds [subscribe] back.
  Completer<void>? subscribing;

  /// What [subscribe] throws.
  Object? refuse;

  /// Whether [unsubscribe] leaves the subscription in place.
  bool stuck = false;

  /// The endpoint the next [subscribe] makes.
  String endpoint = 'https://push.example.test/first';

  /// What was asked of the browser, in order.
  final calls = <String>[];
  var cleared = 0;

  @override
  Future<WebPushPermission> requestPermission() {
    calls.add('requestPermission');
    final held = asking;
    if (held != null) return held.future.then((value) => permission = value);
    return Future.value(permission = answer);
  }

  @override
  Future<void> workerReady() {
    calls.add('workerReady');
    return worker?.future ?? Future.value();
  }

  @override
  Future<WebPushSubscription?> subscription() async => current;

  @override
  Future<WebPushSubscription> subscribe(String publicKey) async {
    calls.add('subscribe $publicKey');
    await subscribing?.future;
    final refusal = refuse;
    if (refusal != null) throw refusal;
    final held = current;
    if (held != null && held.madeWith(publicKey)) return held;
    return current = WebPushSubscription(
      endpoint: endpoint,
      p256dh: 'p256dh',
      auth: 'auth',
      serverKey: publicKey,
    );
  }

  @override
  Future<bool> unsubscribe() async {
    if (current == null) return true;
    calls.add('unsubscribe');
    if (stuck) return false;
    current = null;
    return true;
  }

  @override
  Future<void> clearShown() async => cleared++;
}
