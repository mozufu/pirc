import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../platform/links.dart';
import 'connection.dart';

/// Whether the app offers pairing v2 (plans/roadmap.md M8 default A): off
/// until the Web build serves the approval page (M11). Tests override it.
final pairingV2EnabledProvider = Provider<bool>(
  (ref) => const bool.fromEnvironment('PIRC_PAIRING_V2'),
);

/// A Gateway origin: http(s), a host, no user, path, query or fragment.
/// Null for anything else.
Uri? gatewayOrigin(String text) {
  final url = Uri.tryParse(text.trim());
  if (url == null ||
      !(url.scheme == 'https' || url.scheme == 'http') ||
      url.host.isEmpty ||
      url.hasQuery ||
      url.hasFragment ||
      url.userInfo.isNotEmpty ||
      !(url.path.isEmpty || url.path == '/')) {
    return null;
  }
  return url.replace(path: '/');
}

/// A parsed `pirc://pair?url=<origin>&token=<token>` link (pairing v1).
@immutable
class PairingLink {
  const PairingLink(this.gateway, this.token);

  final Uri gateway;
  final String token;

  /// Null when [text] is not a pairing link with an http(s) origin and a
  /// token.
  static PairingLink? parse(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null || uri.scheme != 'pirc' || uri.host != 'pair') {
      return null;
    }
    final url = gatewayOrigin(uri.queryParameters['url'] ?? '');
    final token = uri.queryParameters['token'] ?? '';
    if (url == null || token.isEmpty) return null;
    return PairingLink(url, token);
  }
}

/// How long the first-run gate waits for the links channel's initial link
/// before showing welcome; a late link is still accepted.
final pairLinkInitialTimeoutProvider = Provider<Duration>(
  (ref) => const Duration(milliseconds: 500),
);

/// Whether the links channel has finished offering its initial link (or the
/// bounded wait ended). Without a links platform there is nothing to wait
/// for. The first-run gate waits for this so a delayed initial `pirc://pair`
/// link never flashes welcome.
final pairLinkCheckedProvider = NotifierProvider<PairLinkChecked, bool>(
  PairLinkChecked.new,
);

class PairLinkChecked extends Notifier<bool> {
  @override
  bool build() => ref.read(appLinksProvider) == null;

  void mark() {
    if (!state) state = true;
  }
}

/// A `pirc://pair` link that opened the app (the links channel), waiting for
/// the pairing page to fill it in. The user still taps Pair: a link from any
/// web page must not pair the phone with another Gateway by itself. A
/// paired app drops it (any phase but starting and unpaired), so it never
/// pairs again from a link.
final pairLinkInboxProvider = NotifierProvider<PairLinkInbox, String?>(
  PairLinkInbox.new,
);

class PairLinkInbox extends Notifier<String?> {
  Timer? _initialTimer;
  bool _runtimeLinkSeen = false;

  @override
  String? build() {
    _initialTimer?.cancel();
    _runtimeLinkSeen = false;
    ref.listen(connectionProvider.select((s) => s.phase), (_, phase) {
      if (!_open(phase)) state = null;
    });
    final links = ref.watch(appLinksProvider);
    if (links != null) {
      final subscription = links.links.listen(_runtimeArrived);
      ref.onDispose(subscription.cancel);
      final timeout = ref.read(pairLinkInitialTimeoutProvider);
      _initialTimer = Timer(timeout, _markChecked);
      ref.onDispose(() => _initialTimer?.cancel());
      Future<String?> initial;
      try {
        initial = links.initialLink();
      } catch (_) {
        _initialTimer?.cancel();
        _markChecked();
        initial = Future<String?>.value();
      }
      unawaited(
        initial
            .then<void>(
              (link) {
                if (!ref.mounted) return;
                // A runtime link is newer: a stale initial link must not
                // overwrite it or refill the page after the user took it.
                if (!_runtimeLinkSeen && link != null) _arrived(link);
              },
              // The engine has no channel (tests, other platforms).
              onError: (Object _) {},
            )
            .whenComplete(() {
              if (!ref.mounted) return;
              _initialTimer?.cancel();
              _markChecked();
            }),
      );
    }
    return null;
  }

  void _markChecked() {
    if (!ref.mounted) return;
    ref.read(pairLinkCheckedProvider.notifier).mark();
  }

  static bool _open(ConnectionPhase phase) =>
      phase == ConnectionPhase.starting || phase == ConnectionPhase.unpaired;

  void _runtimeArrived(String link) {
    _runtimeLinkSeen = true;
    _arrived(link);
  }

  void _arrived(String link) {
    if (_open(ref.read(connectionProvider).phase)) state = link;
    _markChecked();
  }

  /// The pairing page took it.
  void take() => state = null;
}

enum PairingPhase { idle, checking, invalid, paired }

/// Why a link was not accepted.
enum PairingProblem { notALink, tokenRefused, appTooOld, unreachable, failed }

@immutable
class PairingState {
  const PairingState(this.phase, {this.problem});
  final PairingPhase phase;
  final PairingProblem? problem;
}

/// Lives only while the pairing page shows it, so a page shown again after
/// the pairing ended starts idle, not "Paired".
final pairingProvider =
    NotifierProvider.autoDispose<PairingController, PairingState>(
      PairingController.new,
    );

/// Checks a pasted link with `ApiClient.connect()` before saving the token.
class PairingController extends Notifier<PairingState> {
  @override
  PairingState build() => const PairingState(PairingPhase.idle);

  Future<void> submit(String text) async {
    if (state.phase == PairingPhase.checking) return;
    final link = PairingLink.parse(text);
    if (link == null) {
      state = const PairingState(
        PairingPhase.invalid,
        problem: PairingProblem.notALink,
      );
      return;
    }
    state = const PairingState(PairingPhase.checking);
    final transport = ref.read(transportFactoryProvider)(
      TransportConfig(baseUri: link.gateway),
      StaticTokenStore(link.token),
    );
    try {
      await ApiClient(transport).connect();
    } on PircException catch (error) {
      if (!ref.mounted) return;
      state = PairingState(
        PairingPhase.invalid,
        problem: switch (error) {
          PairingRequired() => PairingProblem.tokenRefused,
          ClientUpgradeRequired() => PairingProblem.appTooOld,
          TransportException() => PairingProblem.unreachable,
          _ => PairingProblem.failed,
        },
      );
      return;
    } finally {
      transport.close();
    }
    if (!ref.mounted) return;
    state = const PairingState(PairingPhase.paired);
    await ref
        .read(connectionProvider.notifier)
        .savePairing(link.gateway, link.token);
  }

  void reset() => state = const PairingState(PairingPhase.idle);
}
