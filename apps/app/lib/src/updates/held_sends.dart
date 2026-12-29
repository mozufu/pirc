import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../composer/composer_drafts.dart';
import '../connection/data.dart';
import 'update_plan.dart';

/// Messages the Gateway refused because it is updating, each to be sent once
/// when the update is over. Held in memory only: after a restart of the app
/// the draft is there and nothing sends it. The state holds their keys.
final heldSendsProvider = NotifierProvider<HeldSends, Set<String>>(
  HeldSends.new,
);

class _Held {
  _Held({
    required this.valid,
    required this.send,
    required this.release,
    required this.waitForUpdate,
  });

  /// The draft and the account are still the ones that were refused.
  final bool Function() valid;
  final Future<void> Function(ApiClient api) send;
  final void Function()? release;

  /// Set for a message refused again when it was sent for the user: an
  /// update has to be seen before it is sent once more.
  bool waitForUpdate;
}

class HeldSends extends Notifier<Set<String>> {
  final _held = <String, _Held>{};
  final _sending = <String>{};
  Timer? _poll;
  bool _reading = false;

  late ComposerDrafts _drafts;

  @override
  Set<String> build() {
    _drafts = ref.watch(composerDraftsProvider);
    _drafts.addListener(_checkAll);
    ref.onDispose(() {
      _drafts.removeListener(_checkAll);
      _poll?.cancel();
    });
    return const {};
  }

  /// Holds the refused send of [key]. [valid] says whether it may still be
  /// sent; [release] is called once it no longer is held.
  void hold(
    String key, {
    required bool Function() valid,
    required Future<void> Function(ApiClient api) send,
    void Function()? release,
  }) {
    _held.remove(key)?.release?.call();
    _held[key] = _Held(
      valid: valid,
      send: send,
      release: release,
      waitForUpdate: _sending.contains(key),
    );
    _publish();
    _poll ??= Timer.periodic(
      ref.read(updatePlanPollProvider),
      (_) => unawaited(_look()),
    );
    unawaited(_look());
  }

  /// Drops [key]'s held send: the draft stays and nothing sends it.
  void cancel(String key) {
    final held = _held.remove(key);
    if (held == null) return;
    held.release?.call();
    _publish();
  }

  /// Drops [key]'s held send when its draft or account is another one now.
  void check(String key) {
    if (_held[key] case final held? when !held.valid()) cancel(key);
  }

  void _checkAll() {
    for (final key in [..._held.keys]) {
      check(key);
    }
  }

  void _publish() {
    if (_held.isEmpty) {
      _poll?.cancel();
      _poll = null;
    }
    state = Set.unmodifiable(_held.keys);
  }

  Future<void> _look() async {
    final api = ref.read(apiProvider);
    if (_reading || api == null || _held.isEmpty) return;
    _reading = true;
    try {
      final status = await UpdatePlanApi(api).read();
      if (!ref.mounted) return;
      if (updateUnderWay(status)) {
        for (final held in _held.values) {
          held.waitForUpdate = false;
        }
        return;
      }
      for (final key in [..._held.keys]) {
        check(key);
        final held = _held[key];
        if (held == null || held.waitForUpdate) continue;
        // Taken off first: whatever happens next, it is sent once.
        _held.remove(key);
        _publish();
        _sending.add(key);
        unawaited(
          held.send(api).whenComplete(() {
            _sending.remove(key);
            held.release?.call();
          }),
        );
      }
    } on PircException {
      // The Gateway is restarting, or not reachable: asked again next time.
    } finally {
      _reading = false;
    }
  }
}

/// Under a composer: the message goes out after the update, unless cancelled.
class HeldSendNote extends StatelessWidget {
  const HeldSendNote({super.key, required this.onCancel});

  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: PircInlineNotice(
        key: const ValueKey('held-send'),
        tone: PircInlineNoticeTone.info,
        text: l10n.composerHeldForUpdate,
        actionLabel: l10n.cancel,
        actionKey: const ValueKey('held-send-cancel'),
        onAction: onCancel,
      ),
    );
  }
}
