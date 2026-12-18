import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../connection/connection.dart';
import '../connection/pairing.dart';
import '../connection/storage.dart';
import 'welcome_screen.dart';

/// The native first-run welcome route. Web never goes here.
const welcomeLocation = '/welcome';

/// Whether this device has finished the native first-run welcome: the user
/// tapped Get started, an incoming pairing link skipped it, or this install
/// already had data. The local marker is kept across unpairing; Web has no
/// native gate and is always done.
final firstRunSeenProvider = NotifierProvider<FirstRunMarker, bool>(
  FirstRunMarker.new,
);

class FirstRunMarker extends Notifier<bool> {
  @override
  bool build() {
    if (ref.read(isWebProvider)) return true;
    final prefs = ref.read(sharedPreferencesProvider);
    if (prefs.getBool(PrefKeys.firstRunSeen) == true) return true;
    if (_hasExistingData(prefs)) {
      // An install with earlier local data skips the intro and keeps the
      // marker so a later unpair still goes directly to pairing.
      unawaited(_writeSeen(prefs));
      _listen();
      return true;
    }
    _listen();
    return false;
  }

  void _listen() {
    // A pairing link that opens the app skips the intro even on first
    // launch; the token still waits for an explicit Pair.
    ref.listen(pairLinkInboxProvider, (_, link) {
      if (link != null) completeWelcome();
    });
    // A saved pairing that connects belongs to an existing install too.
    ref.listen(connectionProvider.select((status) => status.phase), (_, next) {
      if (next != ConnectionPhase.starting &&
          next != ConnectionPhase.unpaired) {
        completeWelcome();
      }
    });
  }

  /// Records the intro as seen. Repeated calls are no-ops.
  void completeWelcome() {
    if (state) return;
    state = true;
    unawaited(_writeSeen(ref.read(sharedPreferencesProvider)));
  }

  static bool _hasExistingData(SharedPreferences prefs) =>
      prefs.getKeys().any((key) => key != PrefKeys.firstRunSeen);

  static Future<void> _writeSeen(SharedPreferences prefs) async {
    if (prefs.getBool(PrefKeys.firstRunSeen) != true) {
      await prefs.setBool(PrefKeys.firstRunSeen, true);
    }
  }
}

/// The welcome route as the native gate shows it. While the platform has not
/// finished offering its initial pairing link, it stays blank instead of
/// showing the intro; a delayed first link still bypasses welcome.
class FirstRunWelcome extends ConsumerWidget {
  const FirstRunWelcome({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final checked = ref.watch(pairLinkCheckedProvider);
    if (!checked) {
      final colors = PircColorTokens.of(context);
      return Scaffold(
        backgroundColor: colors['surface.grouped'],
        body: const SizedBox.expand(),
      );
    }
    return WelcomeScreen(
      onStart: () {
        ref.read(firstRunSeenProvider.notifier).completeWelcome();
      },
    );
  }
}

/// True when this native launch should show the welcome instead of pairing.
bool firstRunNeedsWelcome({
  required bool isWeb,
  required bool seen,
  required bool pendingPairLink,
  required ConnectionStatus status,
}) =>
    !isWeb &&
    !seen &&
    !pendingPairLink &&
    status.phase == ConnectionPhase.unpaired &&
    !status.pairingExpired;
