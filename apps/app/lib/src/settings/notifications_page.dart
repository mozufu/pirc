import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../reason_words.dart';
import '../../l10n/app_localizations.dart';
import '../cache/snapshot_reads.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../diagnostics/shown_error.dart';
import '../format.dart';
import '../notifications/web_push_controller.dart';
import '../platform/notifications.dart';
import '../platform/push.dart';
import '../platform/web_push.dart';
import 'local_notifications_group.dart';
import 'settings_widgets.dart';
import 'web_push_group.dart';

/// `GET /api/push`: the push targets the Gateway knows.
final pushTargetsProvider = FutureProvider.autoDispose<Map<String, Object?>>(
  (ref) => PushApi(requireApi(ref)).status(),
);

/// The D20 categories in the order the page lists them.
const pushCategories = ['needs_you', 'done', 'progress', 'calendar'];

/// What a category is set to when the Gateway does not say (its defaults).
const _defaultLevels = {
  'needs_you': 'immediate',
  'done': 'digest',
  'progress': 'off',
  'calendar': 'immediate',
};

/// Settings → Notifications (C screenshots 11 and 30, D20): on Android this
/// phone's push (on or off, the UnifiedPush distributor, "Send test"), its
/// preferences at the Gateway (the four levels, the summary time, quiet
/// hours, the lock screen), the notification permission and the quick-reply
/// overlay switch. On the Web this browser's Web Push takes the place of the
/// UnifiedPush group, with the same preferences but no lock screen setting.
/// On macOS, which has no push, the notification permission and the app's own
/// notifications take that place ([LocalNotificationsGroup]).
/// Every platform lists where notifications go.
///
/// Preferences are saved one change at a time with the target's revision; a
/// change made elsewhere meanwhile shows the current values and says so.
class NotificationsPage extends ConsumerStatefulWidget {
  const NotificationsPage({super.key});

  @override
  ConsumerState<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends ConsumerState<NotificationsPage> {
  PushStatus? _push;
  List<PushDistributor>? _distributors;
  String? _chosen;
  NotificationPermission? _permission;
  OverlaySetting? _overlay;
  bool _switching = false;

  /// The last failure on this page, shown in place; [unknown] means a sent
  /// request whose result is not known yet.
  ShownError? _failure;
  bool _failureUnknown = false;
  VoidCallback? _failureRetry;
  bool _checking = false;
  bool _testing = false;
  final _removing = <String>{};

  bool get _blocked => _checking || _failureUnknown;

  /// The ID of this browser that the list read last did not have.
  String? _goneId;

  /// This phone's target as the last save or conflict gave it.
  Map<String, Object?>? _saved;
  bool _conflict = false;
  bool _saving = false;
  final _subscriptions = <StreamSubscription<Object?>>[];

  PushPlatform? get _platform => ref.read(pushPlatformProvider);
  NotificationsPlatform? get _system => ref.read(notificationsPlatformProvider);

  @override
  void initState() {
    super.initState();
    final push = _platform;
    if (push != null) {
      _subscriptions.add(
        push.changes.listen((status) {
          if (!mounted) return;
          setState(() => _push = status);
          // A new target for this phone, or one Kotlin changed (its time zone).
          ref.invalidate(pushTargetsProvider);
        }),
      );
    }
    final system = _system;
    if (system != null) {
      _subscriptions.add(system.resumed.listen((_) => _loadSystem()));
    }
    unawaited(_loadPush());
    unawaited(_loadSystem());
    // The browser's settings may have changed since it was read last.
    if (ref.read(webPushPlatformProvider) != null) {
      unawaited(
        Future.microtask(() {
          if (mounted) return ref.read(webPushProvider.notifier).sync();
        }),
      );
    }
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }

  Future<void> _refreshPushState() async {
    if (!mounted) return;
    final push = _platform;
    if (push == null) return;
    final status = await push.status();
    final distributors = await push.distributors();
    if (!mounted) return;
    setState(() {
      _push = status;
      _distributors = distributors;
      _chosen = status.distributor ?? _chosen;
    });
  }

  Future<void> _loadPush() async {
    if (_platform == null) return;
    try {
      await _refreshPushState();
    } on Exception {
      // No channel (another platform build): the page shows no push.
    }
  }

  Future<void> _loadSystem() async {
    final system = _system;
    if (system == null) return;
    try {
      final permission = await system.permission();
      // macOS has no quick-reply overlay.
      final overlay = system is LocalNotifications
          ? null
          : await system.overlay();
      if (!mounted) return;
      setState(() {
        _permission = permission;
        _overlay = overlay;
      });
    } on Exception {
      // As above.
    }
  }

  void _fail(
    Object? error,
    String message, {
    bool unknown = false,
    VoidCallback? retry,
  }) {
    if (!mounted) return;
    setState(() {
      _failure = ShownError.of(error, message);
      _failureUnknown = unknown;
      _failureRetry = retry;
    });
  }

  /// Only reads the push state again; never repeats the failed request. The
  /// warning and disabled actions stay until both reads succeed.
  Future<void> _checkPush() async {
    if (!mounted ||
        _checking ||
        _switching ||
        _saving ||
        _testing ||
        _removing.isNotEmpty) {
      return;
    }
    setState(() => _checking = true);
    ref.invalidate(pushTargetsProvider);
    try {
      await ref.read(pushTargetsProvider.future);
      if (!mounted) return;
      await _refreshPushState();
      if (!mounted) return;
      if (ref.read(webPushPlatformProvider) != null) {
        await ref.read(webPushProvider.notifier).sync();
        if (!mounted) return;
      }
      setState(() {
        _failure = null;
        _failureUnknown = false;
        _failureRetry = null;
      });
    } catch (_) {
      // Keep the unknown outcome and Check status available for another read.
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  /// The distributor push would use: the chosen one, or the only one.
  String? get _distributor {
    final installed = _distributors ?? const [];
    if (_chosen != null && installed.any((d) => d.id == _chosen)) {
      return _chosen;
    }
    return installed.length == 1 ? installed.single.id : null;
  }

  Future<void> _setPush(bool on) async {
    if (!mounted || _switching || _blocked) return;
    final push = _platform;
    if (push == null) return;
    final distributor = _distributor;
    if (on && distributor == null) return;
    setState(() {
      _switching = true;
      _failure = null;
      _failureUnknown = false;
      _failureRetry = null;
    });
    try {
      if (on) {
        // The permission is asked from this page (or at the first question).
        final system = _system;
        final permission = _permission;
        if (system != null &&
            permission != null &&
            !permission.granted &&
            permission.canAsk) {
          final answer = await system.requestPermission();
          if (!mounted) return;
          setState(() => _permission = answer);
        }
        final status = await push.enable(distributor!);
        if (!mounted) return;
        setState(() => _push = status);
      } else {
        final status = await push.disable();
        if (!mounted) return;
        setState(() => _push = status);
      }
      PircHaptics.light(context);
      ref.invalidate(pushTargetsProvider);
    } on Exception catch (error) {
      if (!mounted) return;
      if (error is PircException &&
          ref.read(connectionProvider.notifier).report(error)) {
        return;
      }
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      final unknown = error is TransportException;
      _fail(
        error,
        unknown ? l10n.pushSettingUnknown : l10n.pushSettingFailed,
        unknown: unknown,
        retry: unknown ? null : () => unawaited(_setPush(on)),
      );
      if (!unknown) PircHaptics.light(context);
      ref.invalidate(pushTargetsProvider);
      unawaited(_loadPush());
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  Future<void> _chooseDistributor(String id) async {
    if (!mounted || _blocked) return;
    setState(() => _chosen = id);
    // A running registration moves to the new distributor.
    if (_push?.state != PushState.off) await _setPush(true);
  }

  Future<void> _askPermission() async {
    final system = _system;
    if (system == null) return;
    try {
      final answer = await system.requestPermission();
      if (mounted) setState(() => _permission = answer);
    } on Exception {
      // The system could not ask.
      if (!mounted) return;
      _fail(null, AppLocalizations.of(context).pushSettingFailed);
    }
  }

  Future<void> _setOverlay(bool on) async {
    final system = _system;
    if (system == null) return;
    final overlay = await system.setOverlay(on);
    if (!mounted) return;
    setState(() => _overlay = overlay);
    PircHaptics.light(context);
  }

  Future<void> _sendTest() async {
    if (!mounted || _testing || _blocked) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _testing = true;
      _failure = null;
      _failureUnknown = false;
      _failureRetry = null;
    });
    try {
      final count = await PushApi(ref.read(apiProvider)!).sendTest();
      if (!mounted) return;
      showPircToast(context, l10n.pushSent(count));
      PircHaptics.light(context);
    } on PircException catch (error) {
      if (!mounted) return;
      if (ref.read(connectionProvider.notifier).report(error)) return;
      if (!mounted) return;
      final unknown = error is TransportException;
      // There is no receipt route for a test push; the warning asks the
      // person to look rather than claiming it arrived.
      final web = ref.read(webPushPlatformProvider) != null;
      final mac = ref.read(notificationsPlatformProvider) is LocalNotifications;
      _fail(
        error,
        unknown
            ? (web
                  ? l10n.pushWebTestUnknown
                  : mac
                  ? l10n.pushTestUnknownMac
                  : l10n.pushTestUnknown)
            : l10n.pushTestFailed,
        unknown: unknown,
        retry: unknown ? null : _sendTest,
      );
      if (!unknown) PircHaptics.light(context);
      if (unknown) ref.invalidate(pushTargetsProvider);
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  /// Saves one change of [target] at its revision.
  Future<void> _save(
    Map<String, Object?> target, {
    Map<String, String>? levels,
    bool setQuietHours = false,
    ({String start, String end})? quietHours,
    String? lockScreen,
    String? digestAt,
  }) async {
    if (!mounted || _saving || _blocked) return;
    setState(() {
      _saving = true;
      _failure = null;
      _failureUnknown = false;
      _failureRetry = null;
    });
    try {
      final saved = await PushApi(ref.read(apiProvider)!).update(
        '${target['id']}',
        revision: (target['revision'] as num?)?.toInt() ?? 0,
        levels: levels,
        setQuietHours: setQuietHours,
        quietHours: quietHours,
        lockScreen: lockScreen,
        digestAt: digestAt,
      );
      if (!mounted) return;
      setState(() {
        _saved = saved;
        _conflict = false;
      });
      PircHaptics.light(context);
    } on PircException catch (error) {
      if (!mounted) return;
      if (ref.read(connectionProvider.notifier).report(error)) return;
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      final details = error is ApiError ? error.details : null;
      final current = details is Map ? details['subscription'] : null;
      if (error is ApiError && error.status == 409 && current is Map) {
        setState(() {
          _saved = current.cast<String, Object?>();
          _conflict = true;
        });
        PircHaptics.light(context);
        return;
      }
      final unknown = error is TransportException;
      _fail(
        error,
        unknown ? l10n.pushSettingUnknown : l10n.pushSettingFailed,
        unknown: unknown,
        retry: unknown
            ? null
            : () => unawaited(
                _save(
                  target,
                  levels: levels,
                  setQuietHours: setQuietHours,
                  quietHours: quietHours,
                  lockScreen: lockScreen,
                  digestAt: digestAt,
                ),
              ),
      );
      if (!unknown) PircHaptics.light(context);
      ref.invalidate(pushTargetsProvider);
      if (unknown) unawaited(_loadPush());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Removes one target; the page reads the list again after success or
  /// failure. An unknown removal blocks the next removal until a check reads.
  /// Removing this browser turns its Web Push off, the browser's side too.
  Future<void> _removeTarget(String id) async {
    if (!mounted || _removing.contains(id) || _blocked) return;
    if (ref.read(webPushProvider).record?.id == id) {
      await ref.read(webPushProvider.notifier).disable();
      return;
    }
    final l10n = AppLocalizations.of(context);
    setState(() {
      _removing.add(id);
      _failure = null;
      _failureUnknown = false;
      _failureRetry = null;
    });
    try {
      await PushApi(ref.read(apiProvider)!).remove(id);
      if (!mounted) return;
      PircHaptics.light(context);
      ref.invalidate(pushTargetsProvider);
    } on PircException catch (error) {
      if (!mounted) return;
      if (ref.read(connectionProvider.notifier).report(error)) return;
      if (!mounted) return;
      final unknown = error is TransportException;
      _fail(
        error,
        unknown ? l10n.pushTargetRemoveUnknown : l10n.pushTargetRemoveFailed,
        unknown: unknown,
      );
      if (!unknown) PircHaptics.light(context);
      ref.invalidate(pushTargetsProvider);
    } finally {
      if (mounted) setState(() => _removing.remove(id));
    }
  }

  /// This phone's target: the newer of the listed one and the last saved.
  Map<String, Object?>? _target(
    List<Map<String, Object?>> targets,
    String? id,
  ) {
    if (id == null) return null;
    final listed = targets.where((t) => t['id'] == id).firstOrNull;
    final saved = _saved;
    if (saved == null || saved['id'] != id) return listed;
    if (listed == null) return saved;
    final a = (listed['revision'] as num?)?.toInt() ?? 0;
    final b = (saved['revision'] as num?)?.toInt() ?? 0;
    return b >= a ? saved : listed;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(pushTargetsProvider);
    final android = ref.watch(pushPlatformProvider) != null;
    final web = ref.watch(webPushPlatformProvider) != null;
    final local =
        ref.watch(notificationsPlatformProvider) is LocalNotifications;
    final browser = web ? ref.watch(webPushProvider) : const WebPushState();
    final data = value.value;
    final webStatus = browser.status(
      shared: ref.watch(sharedComputerProvider),
      publicKey: data?['publicKey'] as String?,
      targets: _listedFor(value, browser.record?.id),
    );
    // This browser's target, once it really gets notifications.
    final browserId = webStatus == WebPushStatus.on ? browser.record?.id : null;
    final List<Widget> children = [
      if (_failure != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: PircInlineNotice(
            key: const ValueKey('notifications-error'),
            tone: _failureUnknown
                ? PircInlineNoticeTone.warning
                : PircInlineNoticeTone.danger,
            text: _failure!.text,
            reference: requestReference(context, _failure!.requestId),
            actionLabel: _failureUnknown
                ? l10n.checkStatus
                : _failureRetry != null
                ? l10n.retry
                : null,
            actionKey: const ValueKey('notifications-error-action'),
            onAction: _failureUnknown
                ? (_checking ? null : _checkPush)
                : _failureRetry,
          ),
        ),
      // Outside the list's states: push can be turned off while the Gateway
      // cannot be reached.
      if (web)
        WebPushGroup(
          status: webStatus,
          publicKey: data?['publicKey'] as String?,
          lastDelivered:
              (_target(
                        data == null ? const [] : _targets(data),
                        browserId,
                      )?['lastSuccessAt']
                      as num?)
                  ?.toInt(),
        ),
      // Outside the list's states too: it is this device's own.
      if (local)
        LocalNotificationsGroup(
          permission: _permission,
          onAsk: _askPermission,
          onOpenSettings: () => _system?.openSettings(),
        ),
      ...switch (value) {
        AsyncValue(:final value?) => _page(
          context,
          value,
          android: android,
          web: web,
          local: local,
          browserId: browserId,
          recordId: browser.record?.id,
        ),
        AsyncValue(:final error?) when error is! NotConnected => [
          SettingsErrorState(
            message: l10n.listFailed,
            requestId: shownRequestId(error),
            retryLabel: l10n.retry,
            onRetry: () => ref.invalidate(pushTargetsProvider),
          ),
        ],
        _ => [const SettingsLoading()],
      },
    ];
    return SettingsPage(title: l10n.settingsNotifications, children: children);
  }

  /// The IDs to judge this browser's [id] against: only a list just read can
  /// say that the Gateway no longer has it, and it goes on saying so while
  /// the list is read again.
  Set<String>? _listedFor(AsyncValue<Map<String, Object?>> value, String? id) {
    final data = value.value;
    if (data == null) return null;
    final listed = {for (final t in _targets(data)) '${t['id']}'};
    if (!value.isLoading && !value.hasError) {
      _goneId = listed.contains(id) ? null : id;
      return listed;
    }
    return id != null && id == _goneId ? listed : null;
  }

  static List<Map<String, Object?>> _targets(Map<String, Object?> data) => [
    for (final t in (data['subscriptions'] as List? ?? const []))
      if (t is Map) t.cast<String, Object?>(),
  ];

  List<Widget> _page(
    BuildContext context,
    Map<String, Object?> data, {
    required bool android,
    required bool web,
    required bool local,
    required String? browserId,
    required String? recordId,
  }) {
    final l10n = AppLocalizations.of(context);
    final targets = _targets(data);
    final target = _target(targets, web ? browserId : _push?.subscriptionId);
    final blocked = _blocked;
    return [
      if (android) ...[
        KeyedSubtree(
          key: const ValueKey('push-status'),
          child: _StatusCard(
            push: _push,
            target: target,
            distributorName: _distributors
                ?.where((d) => d.id == _push?.distributor)
                .firstOrNull
                ?.name,
            onSendTest: targets.isEmpty || _testing || blocked
                ? null
                : _sendTest,
          ),
        ),
        KeyedSubtree(
          key: const ValueKey('push-group'),
          child: _pushGroup(context),
        ),
        if (_conflict)
          KeyedSubtree(
            key: const ValueKey('push-conflict'),
            child: SettingsNote(
              l10n.pushConflict,
              icon: LucideIcons.circleAlert,
            ),
          ),
        if (_push?.state == PushState.on && target == null)
          KeyedSubtree(
            key: const ValueKey('push-target-gone'),
            child: SettingsNote(
              l10n.pushTargetGone,
              icon: LucideIcons.circleAlert,
            ),
          ),
        if (target != null) ..._preferences(context, target, lockScreen: true),
        KeyedSubtree(
          key: const ValueKey('push-permission'),
          child: _permissionGroup(context),
        ),
        KeyedSubtree(
          key: const ValueKey('push-style'),
          child: _styleGroup(context),
        ),
      ],
      if (web) ...[
        if (_conflict)
          KeyedSubtree(
            key: const ValueKey('push-conflict'),
            child: SettingsNote(
              l10n.pushConflict,
              icon: LucideIcons.circleAlert,
            ),
          ),
        // A browser has no lock screen setting of its own.
        if (target != null) ..._preferences(context, target, lockScreen: false),
      ],
      KeyedSubtree(
        key: const ValueKey('push-targets'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // On macOS, which is none of them, these are other devices.
            GroupLabel(local ? l10n.pushTargetsElsewhere : l10n.pushTargets),
            GroupedList(
              children: [
                if (targets.isEmpty)
                  GroupedRow(
                    title: local ? l10n.pushNoneElsewhere : l10n.pushNone,
                  ),
                for (final t in targets)
                  SettingsControlRow(
                    leading: SettingsLeadingIcon(
                      t['failing'] == true
                          ? LucideIcons.bellOff
                          : LucideIcons.bell,
                    ),
                    title: '${t['name']}',
                    subtitle: t['failing'] == true
                        ? l10n.pushFailing
                        : web && t['kind'] == 'web'
                        // Its name says which browser; this says which push
                        // service it goes through.
                        ? [
                            if (t['id'] == recordId) l10n.pushThisBrowser,
                            '${t['host']}',
                          ].join(' · ')
                        : t['id'] == _push?.subscriptionId
                        ? l10n.pushThisDevice
                        : '${t['kind']}',
                    wrapSubtitle: true,
                    control: TextButton(
                      onPressed: blocked || _removing.contains('${t['id']}')
                          ? null
                          : () => _removeTarget('${t['id']}'),
                      child: Text(l10n.deviceRevoke),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      if (!android && targets.isNotEmpty)
        KeyedSubtree(
          key: const ValueKey('push-send-test'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: PircSpacing.stackLg),
              GroupedList(
                children: [
                  GroupedRow(
                    leading: const SettingsLeadingIcon(LucideIcons.send),
                    title: l10n.pushSendTest,
                    onTap: _testing || blocked ? null : _sendTest,
                  ),
                ],
              ),
            ],
          ),
        ),
    ];
  }

  Widget _pushGroup(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final installed = _distributors;
    final on = _push != null && _push!.state != PushState.off;
    final none = installed != null && installed.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: PircSpacing.stackLg),
        GroupedList(
          children: [
            GroupedSwitchRow(
              key: const Key('push-switch'),
              title: l10n.pushOn,
              value: on && !none,
              haptic: false,
              onChanged: _switching || _blocked || none || installed == null
                  ? null
                  : (value) {
                      if (value && _distributor == null) return;
                      _setPush(value);
                    },
            ),
            if (none)
              GroupedRow(
                leading: const SettingsLeadingIcon(LucideIcons.download),
                title: l10n.pushNoDistributor,
              )
            else if (installed != null && installed.length == 1)
              SettingsControlRow(
                title: l10n.pushDistributor,
                control: Text(installed.single.name),
                inlineTextValue: true,
              )
            else if (installed != null)
              SettingsControlRow(
                title: l10n.pushDistributor,
                control: PircSelectField<String?>(
                  key: const Key('push-distributor'),
                  variant: PircSelectFieldVariant.settings,
                  value: _distributor,
                  hint: l10n.pushChooseDistributor,
                  title: l10n.pushDistributor,
                  closeLabel: l10n.close,
                  enabled: !_switching && !_blocked,
                  onChanged: (id) {
                    if (id != null) _chooseDistributor(id);
                  },
                  options: [
                    for (final d in installed)
                      PircSelectOption<String?>(value: d.id, label: d.name),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }

  List<Widget> _preferences(
    BuildContext context,
    Map<String, Object?> target, {
    required bool lockScreen,
  }) {
    final l10n = AppLocalizations.of(context);
    final levels = {
      ..._defaultLevels,
      if (target['levels'] case final Map map)
        for (final MapEntry(:key, :value) in map.entries) '$key': '$value',
    };
    final quiet = target['quietHours'];
    final quietStart = quiet is Map ? '${quiet['start']}' : null;
    final quietEnd = quiet is Map ? '${quiet['end']}' : null;
    final digestAt = '${target['digestAt'] ?? '18:00'}';
    final lock = '${target['lockScreen'] ?? 'title'}';
    final enabled = !_saving && !_blocked;
    Widget time(String key, String value, ValueChanged<String> onPicked) =>
        TextButton(
          key: Key(key),
          onPressed: enabled
              ? () async {
                  final picked = await _pickTime(context, value);
                  if (picked != null && picked != value) onPicked(picked);
                }
              : null,
          child: Text(value),
        );
    return [
      KeyedSubtree(
        key: const ValueKey('pref-categories'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GroupLabel(l10n.pushCategories),
            GroupedList(
              children: [
                for (final category in pushCategories)
                  SettingsControlRow(
                    title: _categoryName(l10n, category),
                    subtitle: _categoryNote(l10n, category),
                    wrapSubtitle: true,
                    control: PircSelectField<String>(
                      key: Key('level-$category'),
                      variant: PircSelectFieldVariant.settings,
                      value: levels[category],
                      hint: l10n.pushChooseDistributor,
                      title: _categoryName(l10n, category),
                      closeLabel: l10n.close,
                      enabled: enabled,
                      onChanged: (level) {
                        if (level != levels[category]) {
                          _save(target, levels: {category: level});
                        }
                      },
                      options: [
                        for (final (level, label) in [
                          ('immediate', l10n.pushLevelImmediate),
                          ('digest', l10n.pushLevelDigest),
                          ('off', l10n.pushLevelOff),
                        ])
                          PircSelectOption<String>(value: level, label: label),
                      ],
                    ),
                  ),
                SettingsControlRow(
                  title: l10n.pushDigestAt,
                  subtitle: l10n.pushDigestAtNote,
                  wrapSubtitle: true,
                  control: time(
                    'digest-at',
                    digestAt,
                    (picked) => _save(target, digestAt: picked),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      KeyedSubtree(
        key: const ValueKey('pref-quiet'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GroupLabel(l10n.pushQuietHours),
            GroupedList(
              children: [
                GroupedSwitchRow(
                  key: const Key('quiet-hours'),
                  title: l10n.pushQuietHours,
                  subtitle: l10n.pushQuietHoursNote,
                  wrapSubtitle: true,
                  value: quiet is Map,
                  haptic: false,
                  onChanged: enabled
                      ? (on) => _save(
                          target,
                          setQuietHours: true,
                          quietHours: on
                              ? (start: '22:00', end: '07:00')
                              : null,
                        )
                      : null,
                ),
                if (quietStart != null && quietEnd != null) ...[
                  SettingsControlRow(
                    title: l10n.pushQuietStart,
                    control: time(
                      'quiet-start',
                      quietStart,
                      (picked) => picked == quietEnd
                          ? null
                          : _save(
                              target,
                              setQuietHours: true,
                              quietHours: (start: picked, end: quietEnd),
                            ),
                    ),
                  ),
                  SettingsControlRow(
                    title: l10n.pushQuietEnd,
                    control: time(
                      'quiet-end',
                      quietEnd,
                      (picked) => picked == quietStart
                          ? null
                          : _save(
                              target,
                              setQuietHours: true,
                              quietHours: (start: quietStart, end: picked),
                            ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
      if (lockScreen) ...[
        KeyedSubtree(
          key: const ValueKey('pref-lock'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GroupLabel(l10n.pushLockScreen),
              GroupedList(
                children: [
                  SettingsControlRow(
                    title: l10n.pushLockScreenShows,
                    control: PircSelectField<String>(
                      key: const Key('lock-screen'),
                      variant: PircSelectFieldVariant.settings,
                      value: lock,
                      hint: l10n.pushChooseDistributor,
                      title: l10n.pushLockScreen,
                      closeLabel: l10n.close,
                      enabled: enabled,
                      onChanged: (value) {
                        if (value != lock) _save(target, lockScreen: value);
                      },
                      options: [
                        for (final (value, label) in [
                          ('hidden', l10n.pushLockHidden),
                          ('title', l10n.pushLockTitle),
                          ('full', l10n.pushLockFull),
                        ])
                          PircSelectOption<String>(value: value, label: label),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        // Android uses the public version only while its own lock screen
        // setting hides sensitive content.
        KeyedSubtree(
          key: const ValueKey('pref-lock-note'),
          child: SettingsNote(l10n.pushLockScreenNote),
        ),
      ],
      if ('${target['timeZone'] ?? ''}'.isNotEmpty)
        KeyedSubtree(
          key: const ValueKey('pref-timezone'),
          child: SettingsNote(l10n.pushTimeZone('${target['timeZone']}')),
        ),
    ];
  }

  Widget _permissionGroup(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final permission = _permission;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (permission != null) ...[
          GroupLabel(l10n.pushPermissionTitle),
          GroupedList(
            children: [
              SettingsControlRow(
                leading: SettingsLeadingIcon(
                  permission.granted
                      ? LucideIcons.bellRing
                      : LucideIcons.bellOff,
                ),
                title: permission.granted
                    ? l10n.pushPermissionGranted
                    : l10n.pushPermissionDenied,
                control: permission.granted
                    ? null
                    : permission.canAsk
                    ? TextButton(
                        key: const Key('ask-permission'),
                        onPressed: _askPermission,
                        child: Text(l10n.pushPermissionAsk),
                      )
                    : null,
              ),
            ],
          ),
        ],
        SettingsNote(l10n.pushChannelsNote),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            PircSpacing.gutterGroupedText,
            PircSpacing.stackSm,
            PircSpacing.gutterGroupedText,
            0,
          ),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton(
              onPressed: () => _system?.openSettings(),
              child: Text(
                l10n.pushOpenSystemSettings,
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _styleGroup(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final overlay = _overlay;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupLabel(l10n.pushStyle),
        GroupedList(
          children: [
            GroupedSwitchRow(
              key: const Key('overlay-switch'),
              title: l10n.quickReplyOverlay,
              subtitle: overlay != null && overlay.wanted && !overlay.allowed
                  ? '${l10n.quickReplyOverlayNote}\n${l10n.quickReplyOverlayWaiting}'
                  : l10n.quickReplyOverlayNote,
              wrapSubtitle: true,
              // Off until "Display over other apps" is granted.
              value: overlay?.on ?? false,
              haptic: false,
              onChanged: overlay == null ? null : (on) => _setOverlay(on),
            ),
          ],
        ),
      ],
    );
  }

  static String _categoryName(AppLocalizations l10n, String category) =>
      switch (category) {
        'needs_you' => l10n.pushCategoryNeedsYou,
        'done' => l10n.pushCategoryDone,
        'progress' => l10n.pushCategoryProgress,
        _ => l10n.pushCategoryCalendar,
      };

  static String _categoryNote(AppLocalizations l10n, String category) =>
      switch (category) {
        'needs_you' => l10n.pushCategoryNeedsYouNote,
        'done' => l10n.pushCategoryDoneNote,
        'progress' => l10n.pushCategoryProgressNote,
        _ => l10n.pushCategoryCalendarNote,
      };
}

/// A 24-hour `HH:MM` from the time picker, starting at [value].
Future<String?> _pickTime(BuildContext context, String value) async {
  final parts = value.split(':');
  final initial = TimeOfDay(
    hour: int.tryParse(parts.first) ?? 0,
    minute: parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0,
  );
  final picked = await showPircTimePicker(
    context: context,
    initialTime: initial,
    alwaysUse24HourFormat: true,
  );
  if (picked == null) return null;
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(picked.hour)}:${two(picked.minute)}';
}

/// "This phone gets notifications", how, and "Send test".
class _StatusCard extends ConsumerWidget {
  const _StatusCard({
    required this.push,
    required this.target,
    required this.distributorName,
    required this.onSendTest,
  });

  final PushStatus? push;
  final Map<String, Object?>? target;
  final String? distributorName;
  final VoidCallback? onSendTest;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final state = push?.state ?? PushState.off;
    final last = (target?['lastSuccessAt'] as num?)?.toInt();
    final (Color dot, String title) = switch (state) {
      PushState.on => (colors['status.success'], l10n.pushThisPhoneOn),
      PushState.connecting => (colors['status.warning'], l10n.pushConnecting),
      PushState.failed => (colors['status.danger'], l10n.pushSetupFailed),
      PushState.off => (colors['text.faint'], l10n.pushThisPhoneOff),
    };
    final detail = [
      if (state == PushState.failed && (push?.error ?? '').isNotEmpty)
        pushSetupError(l10n, push!.error!)
      else ...[
        'UnifiedPush',
        ?distributorName,
        if (last != null && last > 0)
          l10n.pushLastDelivered(
            clockTime(context, last, now: ref.read(clockProvider)()),
          ),
      ],
    ].join(' · ');
    final dotAndText = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
        ),
        const SizedBox(width: PircSpacing.stackMd),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: text.titleMedium),
              Text(detail, style: text.bodySmall),
            ],
          ),
        ),
      ],
    );
    final action = FilledButton.tonal(
      key: const Key('send-test'),
      onPressed: onSendTest,
      child: Text(l10n.pushSendTest),
    );
    // Larger text keeps the action whole on its own line rather than
    // squeezing the status text or pushing the button out.
    final stacked = MediaQuery.textScalerOf(context).scale(1) > 1;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        PircSpacing.gutterPhone,
        PircSpacing.stackLg,
        PircSpacing.gutterPhone,
        0,
      ),
      child: Material(
        color: colors['surface.layer'],
        borderRadius: BorderRadius.circular(PircRadius.lg),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(PircSpacing.stackLg),
          child: stacked
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    dotAndText,
                    const SizedBox(height: PircSpacing.stackMd),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: action,
                    ),
                  ],
                )
              : Row(
                  children: [
                    Expanded(child: dotAndText),
                    const SizedBox(width: PircSpacing.stackSm),
                    action,
                  ],
                ),
        ),
      ),
    );
  }
}
