import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the app may show notifications (Android 13+ asks for it).
@immutable
class NotificationPermission {
  const NotificationPermission({required this.granted, required this.canAsk});

  static NotificationPermission fromMap(Object? value) {
    final map = value is Map ? value : const {};
    return NotificationPermission(
      granted: map['granted'] == true,
      canAsk: map['canAsk'] == true,
    );
  }

  final bool granted;

  /// Asking can help; when false and not [granted], only the system
  /// settings can turn notifications on.
  final bool canAsk;
}

/// The quick-reply overlay switch (step 4). [on] only when the user [wanted]
/// it and "Display over other apps" is [allowed].
@immutable
class OverlaySetting {
  const OverlaySetting({
    required this.on,
    required this.wanted,
    required this.allowed,
  });

  static OverlaySetting fromMap(Object? value) {
    final map = value is Map ? value : const {};
    return OverlaySetting(
      on: map['on'] == true,
      wanted: map['wanted'] == true,
      allowed: map['allowed'] == true,
    );
  }

  final bool on;
  final bool wanted;
  final bool allowed;
}

/// A notification the app shows itself. [target] is the JSON
/// `NotificationOpen` reads when it is clicked; a later [show] with the same
/// [id] replaces it.
@immutable
class LocalNotification {
  const LocalNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.target,
  });

  final String id;
  final String title;
  final String body;
  final String target;
}

/// Notification taps into the app and the permissions of Settings →
/// Notifications, through the `org.mozufu.pirc/notifications` channel
/// (plans/roadmap.md M8 step 3; Android and macOS). A tap is a JSON target
/// that names IDs and the tapped choice, never an answer: the app checks the
/// state first.
abstract interface class NotificationsPlatform {
  /// The tap that opened the app, or one that arrived before Dart listened;
  /// given once.
  Future<String?> initialOpen();

  /// Taps while the app runs.
  Stream<String> get opens;

  /// The app came back to the foreground (a permission may have changed in
  /// the system settings meanwhile).
  Stream<void> get resumed;

  Future<NotificationPermission> permission();

  /// Asks for the permission (Android 13+, macOS); only Settings →
  /// Notifications calls this.
  Future<NotificationPermission> requestPermission();

  /// Opens the system notification settings of the app.
  Future<void> openSettings();

  Future<OverlaySetting> overlay();

  /// Stores the switch; turning it on without the permission opens the
  /// system page for "Display over other apps".
  Future<OverlaySetting> setOverlay(bool on);
}

/// A platform with no push, where the app shows notifications itself while it
/// runs (macOS, plans/roadmap.md M11 step 12). It has no quick-reply overlay.
abstract interface class LocalNotifications implements NotificationsPlatform {
  Future<void> show(LocalNotification notification);

  /// Takes back delivered notifications.
  Future<void> remove(List<String> ids);

  Future<void> removeAll();
}

class ChannelNotifications implements NotificationsPlatform {
  ChannelNotifications();

  static const channel = MethodChannel('org.mozufu.pirc/notifications');

  StreamController<(String, Object?)>? _events;

  Stream<(String, Object?)> get _calls {
    final events = _events ??= StreamController<(String, Object?)>.broadcast(
      onListen: () => channel.setMethodCallHandler((call) async {
        _events?.add((call.method, call.arguments));
      }),
      onCancel: () => channel.setMethodCallHandler(null),
    );
    return events.stream;
  }

  @override
  Future<String?> initialOpen() => channel.invokeMethod<String>('initialOpen');

  @override
  Stream<String> get opens => _calls
      .where((call) => call.$1 == 'open' && call.$2 is String)
      .map((call) => call.$2! as String);

  @override
  Stream<void> get resumed => _calls.where((call) => call.$1 == 'resumed');

  @override
  Future<NotificationPermission> permission() async =>
      NotificationPermission.fromMap(
        await channel.invokeMethod<Object?>('permission'),
      );

  @override
  Future<NotificationPermission> requestPermission() async =>
      NotificationPermission.fromMap(
        await channel.invokeMethod<Object?>('requestPermission'),
      );

  @override
  Future<void> openSettings() => channel.invokeMethod<void>('openSettings');

  @override
  Future<OverlaySetting> overlay() async =>
      OverlaySetting.fromMap(await channel.invokeMethod<Object?>('overlay'));

  @override
  Future<OverlaySetting> setOverlay(bool on) async => OverlaySetting.fromMap(
    await channel.invokeMethod<Object?>('setOverlay', {'on': on}),
  );
}

class MacNotifications extends ChannelNotifications
    implements LocalNotifications {
  static const _channel = ChannelNotifications.channel;

  @override
  Future<void> show(LocalNotification notification) =>
      _channel.invokeMethod<void>('show', {
        'id': notification.id,
        'title': notification.title,
        'body': notification.body,
        'target': notification.target,
      });

  @override
  Future<void> remove(List<String> ids) =>
      _channel.invokeMethod<void>('remove', {'ids': ids});

  @override
  Future<void> removeAll() => _channel.invokeMethod<void>('removeAll');
}

/// For tests: taps pushed with [tap], permissions and the overlay switch in
/// memory.
class FakeNotifications implements NotificationsPlatform {
  FakeNotifications({
    this.initial,
    this.granted = false,
    this.canAsk = true,
    this.grantOnAsk = true,
    this.overlayAllowed = false,
  });

  String? initial;
  bool granted;
  bool canAsk;
  bool grantOnAsk;
  bool overlayAllowed;
  bool overlayWanted = false;
  int asked = 0;
  int overlayPages = 0;
  int settingsOpened = 0;
  final _opens = StreamController<String>.broadcast();
  final _resumed = StreamController<void>.broadcast();

  void tap(String target) => _opens.add(target);

  void resume() => _resumed.add(null);

  @override
  Future<String?> initialOpen() async {
    final target = initial;
    initial = null;
    return target;
  }

  @override
  Stream<String> get opens => _opens.stream;

  @override
  Stream<void> get resumed => _resumed.stream;

  @override
  Future<NotificationPermission> permission() async =>
      NotificationPermission(granted: granted, canAsk: canAsk && !granted);

  @override
  Future<NotificationPermission> requestPermission() async {
    asked++;
    if (grantOnAsk) granted = true;
    return permission();
  }

  @override
  Future<void> openSettings() async => settingsOpened++;

  OverlaySetting get _overlay => OverlaySetting(
    on: overlayWanted && overlayAllowed,
    wanted: overlayWanted,
    allowed: overlayAllowed,
  );

  @override
  Future<OverlaySetting> overlay() async => _overlay;

  @override
  Future<OverlaySetting> setOverlay(bool on) async {
    overlayWanted = on;
    if (on && !overlayAllowed) overlayPages++;
    return _overlay;
  }
}

/// A [FakeNotifications] for macOS: keeps what was shown and taken back.
class FakeLocalNotifications extends FakeNotifications
    implements LocalNotifications {
  FakeLocalNotifications({
    super.initial,
    super.granted,
    super.canAsk,
    super.grantOnAsk,
  });

  /// Every notification shown, in order.
  final shown = <LocalNotification>[];

  /// Every ID taken back.
  final removed = <String>[];
  int removedAll = 0;

  @override
  Future<void> show(LocalNotification notification) async =>
      shown.add(notification);

  @override
  Future<void> remove(List<String> ids) async => removed.addAll(ids);

  @override
  Future<void> removeAll() async => removedAll++;
}

/// Notifications of this platform: Android and macOS. The Web build has Web
/// Push instead.
final notificationsPlatformProvider = Provider<NotificationsPlatform?>((ref) {
  if (kIsWeb) return null;
  return switch (defaultTargetPlatform) {
    TargetPlatform.android => ChannelNotifications(),
    TargetPlatform.macOS => MacNotifications(),
    _ => null,
  };
});
