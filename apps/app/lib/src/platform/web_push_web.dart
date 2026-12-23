import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'web_push.dart';

WebPushPlatform? browserWebPush() => _BrowserWebPush();

/// What web/sw.js remembers between its starts; the answered questions under
/// this path are forgotten when push ends.
const _memory = 'pirc-push-v1';
const _answered = '__pirc_push__/answered/';

class _BrowserWebPush implements WebPushPlatform {
  web.Navigator get _navigator => web.window.navigator;

  bool _has(JSObject object, String name) => object.has(name);

  bool get _hasWorkers => _has(_navigator as JSObject, 'serviceWorker');

  bool get _hasNotifications => _has(web.window as JSObject, 'Notification');

  @override
  WebPushSupport get support => webPushSupportOf(
    secure: web.window.isSecureContext,
    hasApis:
        _hasWorkers &&
        _hasNotifications &&
        _has(web.window as JSObject, 'PushManager'),
    userAgent: _navigator.userAgent,
    maxTouchPoints: _navigator.maxTouchPoints,
    standalone: web.window.matchMedia('(display-mode: standalone)').matches,
  );

  static WebPushPermission _permissionOf(String value) => switch (value) {
    'granted' => WebPushPermission.granted,
    'denied' => WebPushPermission.denied,
    _ => WebPushPermission.undecided,
  };

  @override
  WebPushPermission get permission => _hasNotifications
      ? _permissionOf(web.Notification.permission)
      : WebPushPermission.undecided;

  @override
  Future<WebPushPermission> requestPermission() {
    // The call itself is made now, inside the tap; only the answer is waited
    // for.
    final asked = web.Notification.requestPermission().toDart;
    return asked.then((answer) => _permissionOf(answer.toDart));
  }

  @override
  Future<void> workerReady() => _navigator.serviceWorker.ready.toDart;

  /// The registration, active or not; null without one (`ready` would never
  /// complete then).
  Future<web.ServiceWorkerRegistration?> _registration() async => _hasWorkers
      ? await _navigator.serviceWorker.getRegistration().toDart
      : null;

  Future<web.PushSubscription?> _held() async {
    final registration = await _registration();
    if (registration == null ||
        !_has(registration as JSObject, 'pushManager')) {
      return null;
    }
    return registration.pushManager.getSubscription().toDart;
  }

  static String _encode(JSArrayBuffer? buffer) => buffer == null
      ? ''
      : base64Url.encode(buffer.toDart.asUint8List()).replaceAll('=', '');

  static WebPushSubscription _of(web.PushSubscription held) {
    final key = _encode(held.options.applicationServerKey);
    return WebPushSubscription(
      endpoint: held.endpoint,
      p256dh: _encode(held.getKey('p256dh')),
      auth: _encode(held.getKey('auth')),
      serverKey: key.isEmpty ? null : key,
    );
  }

  @override
  Future<WebPushSubscription?> subscription() async {
    final held = await _held();
    return held == null ? null : _of(held);
  }

  @override
  Future<WebPushSubscription> subscribe(String publicKey) async {
    final registration = await _navigator.serviceWorker.ready.toDart;
    final held = await registration.pushManager.getSubscription().toDart;
    // A browser refuses a second key while the first subscription is there.
    if (held != null && !_of(held).madeWith(publicKey)) {
      await held.unsubscribe().toDart;
    }
    final made = await registration.pushManager
        .subscribe(
          web.PushSubscriptionOptionsInit(
            userVisibleOnly: true,
            applicationServerKey: base64Url
                .decode(base64Url.normalize(publicKey))
                .toJS,
          ),
        )
        .toDart;
    return _of(made);
  }

  @override
  Future<bool> unsubscribe() async {
    final held = await _held();
    if (held == null) return true;
    final done = (await held.unsubscribe().toDart).toDart;
    // False also when it was gone already.
    return done || await _held() == null;
  }

  @override
  Future<void> clearShown() async {
    final registration = await _registration();
    if (registration != null &&
        _has(registration as JSObject, 'getNotifications')) {
      final shown = await registration.getNotifications().toDart;
      for (final notification in shown.toDart) {
        notification.close();
      }
    }
    if (!_has(web.window as JSObject, 'caches')) return;
    if (!(await web.window.caches.has(_memory).toDart).toDart) return;
    final memory = await web.window.caches.open(_memory).toDart;
    for (final request in (await memory.keys().toDart).toDart) {
      if (request.url.contains(_answered)) {
        await memory.delete(request).toDart;
      }
    }
  }

  @override
  String get deviceName =>
      browserDeviceName(_navigator.userAgent, _navigator.maxTouchPoints);

  @override
  String? get timeZone {
    final intl = globalContext.getProperty<JSObject?>('Intl'.toJS);
    final format = intl?.callMethod<JSObject?>('DateTimeFormat'.toJS);
    final options = format?.callMethod<JSObject?>('resolvedOptions'.toJS);
    final zone = options?.getProperty<JSString?>('timeZone'.toJS)?.toDart;
    return zone == null || zone.isEmpty ? null : zone;
  }
}
