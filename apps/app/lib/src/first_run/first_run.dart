import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../connection/pairing.dart';
import '../connection/storage.dart';
import 'welcome_screen.dart';

/// The native first-run welcome route. Web never goes here.
const welcomeLocation = '/welcome';

/// Whether this session's native first-run gate is done: the user tapped Get
/// started, an incoming pairing link skipped it, or this install already had
/// data. This is separate from the durable [PrefKeys.firstRunSeen] marker,
/// which is written when welcome is shown so an interrupted first launch
/// skips it next time without leaving the current welcome screen. Web has no
/// native gate and is always done.
final firstRunSeenProvider = NotifierProvider<FirstRunMarker, bool>(
  FirstRunMarker.new,
);

class FirstRunMarker extends Notifier<bool> {
  bool _welcomeShown = false;

  @override
  bool build() {
    _welcomeShown = false;
    if (ref.read(isWebProvider)) return true;
    final prefs = ref.read(sharedPreferencesProvider);
    if (prefs.get(PrefKeys.firstRunSeen) == true) return true;
    if (_hasExistingData(prefs)) {
      // An install with earlier local data skips the intro and keeps the
      // marker so a later unpair still goes directly to pairing.
      unawaited(persistFirstRunSeen(prefs));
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

  /// The welcome was actually rendered. Persist the durable marker now so a
  /// force quit skips the intro next launch, while this session stays on the
  /// welcome until Get started or a pairing link.
  void markWelcomeShown() {
    if (_welcomeShown) return;
    _welcomeShown = true;
    unawaited(persistFirstRunSeen(ref.read(sharedPreferencesProvider)));
  }

  /// Records this session's intro as finished. Repeated calls are no-ops.
  void completeWelcome() {
    if (state) return;
    state = true;
    unawaited(persistFirstRunSeen(ref.read(sharedPreferencesProvider)));
  }

  static bool _hasExistingData(SharedPreferences prefs) =>
      prefs.getKeys().any((key) => key != PrefKeys.firstRunSeen);
}

/// Writes the durable first-run marker, ignoring storage failures so they
/// never escape as unhandled errors or block the onboarding flow.
Future<void> persistFirstRunSeen(SharedPreferences prefs) async {
  try {
    if (prefs.get(PrefKeys.firstRunSeen) == true) return;
    await prefs.setBool(PrefKeys.firstRunSeen, true);
  } catch (_) {
    // A failed local write leaves this session working; a later launch may
    // show welcome once more.
  }
}

/// The welcome route as the native gate shows it. While the platform is
/// still offering its initial pairing link, it shows the shared progress
/// state instead of the intro; the check is bounded and a late initial link
/// still bypasses welcome when it arrives.
class FirstRunWelcome extends ConsumerStatefulWidget {
  const FirstRunWelcome({super.key});

  @override
  ConsumerState<FirstRunWelcome> createState() => _FirstRunWelcomeState();
}

class _FirstRunWelcomeState extends ConsumerState<FirstRunWelcome> {
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final checked = ref.watch(pairLinkCheckedProvider);
    if (!checked) {
      return LoadingOverlay(title: l10n.loadingTitle);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(firstRunSeenProvider.notifier).markWelcomeShown();
    });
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
