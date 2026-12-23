import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../format.dart';
import '../notifications/web_push_controller.dart';
import '../platform/web_push.dart';

/// Settings → Notifications on the Web, in place of the UnifiedPush group:
/// this browser's Web Push, where it stands and why it is off.
class WebPushGroup extends ConsumerWidget {
  const WebPushGroup({
    super.key,
    required this.status,
    required this.publicKey,
    required this.lastDelivered,
  });

  final WebPushStatus status;

  /// The Gateway's VAPID key; null until `GET /api/push` has answered, and
  /// push cannot be turned on before it has: the browser must be asked
  /// inside the tap, with nothing left to fetch.
  final String? publicKey;

  /// When the Gateway last delivered to this browser (milliseconds).
  final int? lastDelivered;

  static String failureText(AppLocalizations l10n, WebPushFailure failure) =>
      switch (failure) {
        WebPushFailure.dismissed => l10n.pushWebDismissed,
        WebPushFailure.unanswered => l10n.pushWebUnanswered,
        WebPushFailure.noWorker => l10n.pushWebNoWorker,
        WebPushFailure.subscribeFailed => l10n.pushWebSubscribeFailed,
        WebPushFailure.gatewayRefused => l10n.pushWebGatewayRefused,
        WebPushFailure.gatewayUnknown => l10n.pushWebGatewayUnknown,
        WebPushFailure.turnOffFailed => l10n.pushWebTurnOffFailed,
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(webPushProvider);
    final controller = ref.read(webPushProvider.notifier);
    final busy = state.busy;
    final key = publicKey;
    final on = status == WebPushStatus.on;
    // Both are called straight from the tap, with nothing awaited before.
    final VoidCallback? turnOn = busy == null && key != null
        ? () => unawaited(controller.enable(key))
        : null;
    final VoidCallback? turnOff = busy == null
        ? () => unawaited(controller.disable())
        : null;
    final canSwitch = switch (status) {
      WebPushStatus.on => turnOff != null,
      WebPushStatus.loading ||
      WebPushStatus.unsupported ||
      WebPushStatus.shared ||
      WebPushStatus.blocked => false,
      _ => turnOn != null,
    };
    final last = lastDelivered;
    final line = switch ((busy, status)) {
      (WebPushBusy.asking, _) => l10n.pushWebAsking,
      (WebPushBusy.turningOn, _) => l10n.pushWebTurningOn,
      (WebPushBusy.turningOff, _) => l10n.pushWebTurningOff,
      (null, WebPushStatus.loading) => null,
      (null, WebPushStatus.on) => [
        l10n.pushWebOn,
        if (last != null && last > 0)
          l10n.pushLastDelivered(
            clockTime(context, last, now: ref.read(clockProvider)()),
          ),
      ].join(' · '),
      (null, _) => l10n.pushWebOff,
    };
    Widget notice(
      String key,
      String text, {
      PircInlineNoticeTone tone = PircInlineNoticeTone.info,
      String? action,
      VoidCallback? onAction,
    }) => Padding(
      key: ValueKey(key),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: PircInlineNotice(
        text: text,
        tone: tone,
        actionLabel: action,
        actionKey: ValueKey('$key-action'),
        onAction: onAction,
      ),
    );
    Widget again(String text) => notice(
      'web-push-again',
      text,
      tone: PircInlineNoticeTone.warning,
      action: l10n.pushWebTurnOnAgain,
      onAction: turnOn,
    );
    final failure = state.failure;
    final problem = switch (status) {
      WebPushStatus.shared => notice('web-push-shared', l10n.pushWebShared),
      WebPushStatus.unsupported => notice(
        'web-push-unsupported',
        switch (state.support) {
          WebPushSupport.insecure => l10n.pushWebInsecure,
          WebPushSupport.needsHomeScreen => l10n.pushWebHomeScreen,
          _ => l10n.pushWebUnsupported,
        },
      ),
      // The browser's settings are the only way back; this only reads again,
      // for a browser that does not say when they changed.
      WebPushStatus.blocked => notice(
        'web-push-blocked',
        l10n.pushWebBlocked,
        tone: PircInlineNoticeTone.danger,
        action: l10n.checkStatus,
        onAction: () => unawaited(controller.sync()),
      ),
      _ when busy != null => null,
      _ when failure != null => notice(
        'web-push-failure',
        failureText(l10n, failure),
        tone: failure == WebPushFailure.gatewayUnknown
            ? PircInlineNoticeTone.warning
            : PircInlineNoticeTone.danger,
        action: l10n.retry,
        onAction: failure == WebPushFailure.turnOffFailed ? turnOff : turnOn,
      ),
      WebPushStatus.dropped => again(l10n.pushWebDropped),
      WebPushStatus.keyChanged => again(l10n.pushWebKeyChanged),
      WebPushStatus.gone => again(l10n.pushWebGone),
      WebPushStatus.unconfirmed => again(l10n.pushWebUnconfirmed),
      _ => null,
    };
    return Column(
      key: const ValueKey('web-push'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupLabel(l10n.pushThisBrowser),
        GroupedList(
          children: [
            GroupedSwitchRow(
              key: const Key('web-push-switch'),
              title: l10n.pushOn,
              subtitle: line,
              wrapSubtitle: true,
              value: on,
              onChanged: canSwitch
                  ? (value) => value ? turnOn?.call() : turnOff?.call()
                  : null,
            ),
          ],
        ),
        ?problem,
        if (state.stillListed)
          notice(
            'web-push-still-listed',
            l10n.pushWebStillListed,
            tone: PircInlineNoticeTone.warning,
          ),
      ],
    );
  }
}
