import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../platform/links.dart';
import '../diagnostics/diagnostics.dart';
import 'connection.dart';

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

/// Kept across the connection frame's loading page while a saved pairing
/// connects, so an offline retry still resumes the pairing wait state rather
/// than showing a second pairing form. The controller resets to idle when
/// the connection ends in a state that needs a new pairing.
final pairingProvider = NotifierProvider<PairingController, PairingState>(
  PairingController.new,
);

/// Checks a pasted link with `ApiClient.connect()` before saving the token.
/// A second Pair press while a check or save is running is ignored; a failed
/// save stays on the page with an error so the same input can be retried.
/// With a saved token the page leaves for the router, which shows success
/// only once the real connection is online.
class PairingController extends Notifier<PairingState> {
  bool _submitting = false;
  int _generation = 0;

  @override
  PairingState build() {
    ref.listen(connectionProvider.select((status) => status.phase), (_, phase) {
      if (state.phase == PairingPhase.checking &&
          (phase == ConnectionPhase.connecting ||
              phase == ConnectionPhase.offline)) {
        // savePairing has written the token and started the connection:
        // show the saved-pairing wait state instead of leaving the form
        // interactive while the first connection is still in flight.
        state = const PairingState(PairingPhase.paired);
        return;
      }
      if (state.phase != PairingPhase.paired) return;
      if (phase == ConnectionPhase.unpaired ||
          phase == ConnectionPhase.upgradeRequired ||
          phase == ConnectionPhase.signedOut ||
          phase == ConnectionPhase.tokenUnreadable) {
        state = const PairingState(PairingPhase.idle);
      }
    });
    return const PairingState(PairingPhase.idle);
  }

  Future<void> submit(String text) async {
    if (_submitting ||
        state.phase == PairingPhase.checking ||
        state.phase == PairingPhase.paired) {
      return;
    }
    final link = PairingLink.parse(text);
    if (link == null) {
      state = const PairingState(
        PairingPhase.invalid,
        problem: PairingProblem.notALink,
      );
      return;
    }
    final generation = ++_generation;
    _submitting = true;
    state = const PairingState(PairingPhase.checking);
    final transport = ref.read(transportFactoryProvider)(
      TransportConfig(
        baseUri: link.gateway,
        observer: ref.read(diagnosticsProvider),
      ),
      StaticTokenStore(link.token),
    );
    try {
      try {
        await ApiClient(transport).connect();
      } on PircException catch (error) {
        if (!ref.mounted || generation != _generation) return;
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
      } on Exception {
        if (!ref.mounted || generation != _generation) return;
        state = const PairingState(
          PairingPhase.invalid,
          problem: PairingProblem.failed,
        );
        return;
      } finally {
        transport.close();
      }
      if (!ref.mounted || generation != _generation) return;
      try {
        await ref
            .read(connectionProvider.notifier)
            .savePairing(link.gateway, link.token);
      } on Exception {
        if (!ref.mounted || generation != _generation) return;
        state = const PairingState(
          PairingPhase.invalid,
          problem: PairingProblem.failed,
        );
        return;
      }
      if (!ref.mounted || generation != _generation) return;
      final connection = ref.read(connectionProvider);
      state = switch (connection.phase) {
        // The token is saved. Stay on the pairing page while the connection
        // starts or retries; the router shows success only once online.
        ConnectionPhase.online ||
        ConnectionPhase.connecting ||
        ConnectionPhase.offline ||
        ConnectionPhase.starting ||
        // Saved; the app's own page asks to read it again.
        ConnectionPhase.tokenUnreadable => const PairingState(
          PairingPhase.paired,
        ),
        ConnectionPhase.upgradeRequired => const PairingState(
          PairingPhase.invalid,
          problem: PairingProblem.appTooOld,
        ),
        ConnectionPhase.unpaired => const PairingState(
          PairingPhase.invalid,
          problem: PairingProblem.tokenRefused,
        ),
        ConnectionPhase.signedOut => const PairingState(
          PairingPhase.invalid,
          problem: PairingProblem.failed,
        ),
      };
    } finally {
      if (generation == _generation) _submitting = false;
    }
  }

  void reset() {
    _generation++;
    _submitting = false;
    state = const PairingState(PairingPhase.idle);
  }
}
