import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../cache/snapshot_reads.dart';
import '../first_run/onboarding_avatar.dart';
import '../first_run/pairing_help.dart';
import '../format.dart';
import '../platform/network_hint.dart';
import '../platform/scanner.dart';
import '../platform/web_page.dart';
import '../settings/settings_widgets.dart';
import '../settings/shared_computer.dart';
import '../updates/updates.dart';
import '../updates/web_reload.dart';
import 'connection.dart';
import 'hints.dart';
import 'pairing.dart';
import 'pairing_v2.dart';
import 'pairing_wait.dart';
import 'pairing_widgets.dart';
import 'rotation.dart';
import 'storage.dart';

const double _pairingAvatarDiameter = 64;

/// How much below the cursor of a pairing v2 field is scrolled into view with
/// it, above the keyboard: the rest of the form up to Continue, at 1.3x text.
const double _addressScrollMargin = 272;
const double _nameScrollMargin = 160;

/// The same below the code field: its counter, its card and Pair.
const double _codeScrollMargin = 160;

/// The pairing page (M6 step 2, M8 step 2, M11 step 8). Pairing v2 comes
/// first: the user scans the QR code of the Gateway address (Android) or types
/// the address, approves this device in a browser and types the code that
/// browser shows. Pairing v1 is a secondary mode until M11 step 17: the user
/// scans or pastes the Gateway's one-time link, or opens it as a `pirc://pair`
/// link. An opened or scanned link shows only its Gateway host and waits for
/// the user to confirm with Pair; the token stays in this page's private state
/// or input and is never shown in a notice, error or semantics. The Web build
/// has no page.
class PairingScreen extends ConsumerStatefulWidget {
  const PairingScreen({super.key});

  @override
  ConsumerState<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends ConsumerState<PairingScreen> {
  final _link = TextEditingController();
  final _address = TextEditingController();
  final _name = TextEditingController();
  final _linkFocus = FocusNode(debugLabel: 'pairing-link');
  final _addressFocus = FocusNode(debugLabel: 'pairing-address');
  bool _named = false;

  /// The link field of pairing v1 is shown.
  bool _linkOpen = false;

  /// The address and device name fields of pairing v2 are shown.
  bool _addressOpen = false;
  bool _scanning = false;
  bool _v2Mode = true;
  String? _scanProblem;

  /// Invalidates a delayed scanner result whenever a newer link, input or
  /// action arrives.
  int _changeGeneration = 0;

  /// A link that opened the app or was scanned. It contains a token, so it
  /// stays only here until the user confirms with Pair; the confirmation text
  /// names only [_opened], the Gateway host.
  String? _pendingLink;
  String? _opened;
  bool _scanned = false;

  @override
  void initState() {
    super.initState();
    // Pairing again keeps the Gateway address that was used.
    _address.text =
        ref.read(sharedPreferencesProvider).getString(PrefKeys.gatewayUrl) ??
        '';
    final scanner = ref.read(scannerProvider);
    _addressOpen = scanner == null || _address.text.isNotEmpty;
    // The page is built again while a saved pairing connects: it stays in the
    // mode that pairing used.
    _v2Mode =
        ref.read(pairingV2Provider).phase != PairingV2Phase.address ||
        ref.read(pairingProvider).phase == PairingPhase.idle;
    _linkOpen = scanner == null || !_v2Mode;
    final link = ref.read(pairLinkInboxProvider);
    if (link != null) _fill(link);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_named) {
      _named = true;
      final l10n = AppLocalizations.of(context);
      _name.text = ref.read(pairingPlatformProvider) == 'macos'
          ? l10n.pairV2DefaultNameMac
          : l10n.pairV2DefaultName;
    }
  }

  @override
  void dispose() {
    _link.dispose();
    _address.dispose();
    _name.dispose();
    _linkFocus.dispose();
    _addressFocus.dispose();
    super.dispose();
  }

  bool _isBusy() {
    final phase = ref.read(pairingProvider).phase;
    return phase == PairingPhase.checking || phase == PairingPhase.paired;
  }

  void _resetRequests() {
    ref.read(pairingProvider.notifier).reset();
    ref.read(pairingV2Provider.notifier).restart();
  }

  bool _blocksIncomingLink() {
    if (_isBusy()) return true;
    final phase = ref.read(pairingV2Provider).phase;
    return phase == PairingV2Phase.creating ||
        phase == PairingV2Phase.claiming ||
        phase == PairingV2Phase.paired;
  }

  /// Takes a link that opened the app or was scanned. Nothing is sent or
  /// saved until the user taps Pair.
  void _fill(String link) {
    final parsed = PairingLink.parse(link);
    if (parsed == null || _blocksIncomingLink()) {
      // Consume an invalid or busy-time link without resetting or replacing
      // the request that is currently being paired.
      scheduleMicrotask(() {
        if (mounted) ref.read(pairLinkInboxProvider.notifier).take();
      });
      return;
    }
    // Providers do not change while the page builds.
    scheduleMicrotask(() {
      if (!mounted) return;
      ref.read(pairLinkInboxProvider.notifier).take();
      _resetRequests();
    });
    _changeGeneration++;
    _linkFocus.unfocus();
    _pendingLink = link;
    _opened = parsed.gateway.host;
    _scanned = false;
    _scanProblem = null;
    _v2Mode = false;
  }

  void _submit() {
    _changeGeneration++;
    if (_scanProblem != null) setState(() => _scanProblem = null);
    ref.read(pairingProvider.notifier).submit(_pendingLink ?? _link.text);
  }

  /// Focuses an expanded field and scrolls it above the keyboard.
  void _focusField(FocusNode node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      node.requestFocus();
      final fieldContext = node.context;
      if (fieldContext == null) return;
      final policy = PircMotionPolicy.of(context);
      unawaited(
        Scrollable.ensureVisible(
          fieldContext,
          alignment: 0.5,
          duration: policy.isFull ? PircMotion.standard : Duration.zero,
          curve: policy.isFull ? PircMotion.ease : Curves.linear,
          alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
        ),
      );
    });
  }

  void _toggleLink() {
    if (_isBusy()) return;
    _changeGeneration++;
    if (_pendingLink != null) {
      // Choosing manual entry discards the pending host confirmation.
      ref.read(pairingProvider.notifier).reset();
      setState(() {
        _pendingLink = null;
        _opened = null;
        _scanned = false;
        _scanProblem = null;
        _linkOpen = true;
      });
      _focusField(_linkFocus);
      return;
    }
    final next = !_linkOpen;
    setState(() => _linkOpen = next);
    if (next) {
      _focusField(_linkFocus);
    } else {
      _linkFocus.unfocus();
    }
  }

  void _toggleAddress() {
    _changeGeneration++;
    final next = !_addressOpen;
    setState(() => _addressOpen = next);
    if (next) {
      // The framework scrolls the focused field, with its margin below it,
      // above the keyboard.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _addressFocus.requestFocus();
      });
    } else {
      _addressFocus.unfocus();
    }
  }

  void _useBrowserMode() {
    if (_isBusy()) return;
    _changeGeneration++;
    ref.read(pairingProvider.notifier).reset();
    _linkFocus.unfocus();
    setState(() {
      _pendingLink = null;
      _opened = null;
      _scanned = false;
      _scanProblem = null;
      _v2Mode = true;
    });
  }

  void _useLinkMode() {
    _changeGeneration++;
    ref.read(pairingV2Provider.notifier).restart();
    _addressFocus.unfocus();
    setState(() {
      _v2Mode = false;
      _linkOpen = true;
      _scanProblem = null;
    });
  }

  Future<void> _scan() async {
    final scanner = ref.read(scannerProvider);
    if (scanner == null || _isBusy() || _scanning) return;
    final l10n = AppLocalizations.of(context);
    final generation = ++_changeGeneration;
    setState(() {
      _scanning = true;
      _scanProblem = null;
    });
    final String? text;
    try {
      text = await scanner.scan();
    } on ScanFailure catch (failure) {
      if (!mounted || generation != _changeGeneration) return;
      setState(
        () => _scanProblem = switch (failure.code) {
          'SCAN_DOWNLOADING' => l10n.pairScanDownloading,
          'SCAN_UNSUPPORTED' => l10n.pairScanUnsupported,
          _ => l10n.pairScanFailed,
        },
      );
      return;
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
    if (!mounted ||
        text == null ||
        generation != _changeGeneration ||
        _isBusy()) {
      return;
    }
    final scanned = text;
    final link = PairingLink.parse(scanned);
    if (link != null) {
      // As an opened link: show only the Gateway host and wait for Pair.
      _resetRequests();
      _linkFocus.unfocus();
      setState(() {
        _changeGeneration++;
        _pendingLink = scanned;
        _opened = link.gateway.host;
        _scanned = true;
        _scanProblem = null;
        _v2Mode = false;
      });
    } else if (gatewayOrigin(scanned) != null) {
      // A QR code that holds only the Gateway address (pairing v2).
      _resetRequests();
      _linkFocus.unfocus();
      setState(() {
        _changeGeneration++;
        _pendingLink = null;
        _opened = null;
        _scanned = false;
        _address.text = scanned.trim();
        _addressOpen = true;
        _v2Mode = true;
        _scanProblem = null;
      });
    } else {
      setState(() => _scanProblem = l10n.pairNotACodeV2);
    }
  }

  List<Widget> _linkModeChildren(
    BuildContext context,
    AppLocalizations l10n,
    TextTheme text,
    PairingState pairing,
    Scanner? scanner,
    bool expired,
    bool checking,
    String? problem,
  ) {
    final manualVisible =
        _pendingLink == null && (_linkOpen || scanner == null);
    final primaryIsPair = _pendingLink != null || manualVisible;
    final primary = primaryIsPair
        ? FilledButton(
            key: const Key('pairing-submit'),
            onPressed: checking ? null : _submit,
            child: Text(checking ? l10n.pairChecking : l10n.pairAction),
          )
        : FilledButton.icon(
            key: const Key('pairing-scan'),
            onPressed: checking || _scanning ? null : _scan,
            icon: const Icon(LucideIcons.scanQrCode),
            label: Text(l10n.pairScan),
          );
    final secondary = scanner != null && primaryIsPair
        ? OutlinedButton.icon(
            key: const Key('pairing-scan'),
            onPressed: checking || _scanning ? null : _scan,
            icon: const Icon(LucideIcons.scanQrCode),
            label: Text(l10n.pairScan),
          )
        : null;
    final secondaryActions = <Widget>[
      if (scanner != null)
        Semantics(
          expanded: manualVisible,
          child: TextButton.icon(
            key: const Key('pairing-manual-toggle'),
            onPressed: checking ? null : _toggleLink,
            icon: Icon(
              _pendingLink == null && _linkOpen
                  ? LucideIcons.chevronUp
                  : LucideIcons.chevronDown,
            ),
            label: Text(l10n.pairingManual),
          ),
        ),
      TextButton.icon(
        key: const Key('pairing-help'),
        onPressed: () => unawaited(showPairingHelp(context)),
        icon: const Icon(LucideIcons.circleHelp),
        label: Text(l10n.pairingHelp),
      ),
      TextButton.icon(
        key: const Key('pairing-mode-toggle'),
        onPressed: checking ? null : _useBrowserMode,
        icon: const Icon(LucideIcons.globe),
        label: Text(l10n.pairingUseBrowser),
      ),
    ];
    return [
      Semantics(
        header: true,
        child: Text(l10n.pairTitle, style: text.headlineSmall),
      ),
      if (expired) ...[
        const SizedBox(height: PircSpacing.stackMd),
        PairingFeedback(
          key: const Key('pairing-expired'),
          tone: PairingFeedbackTone.warning,
          icon: LucideIcons.clock,
          text: l10n.pairExpired,
        ),
      ],
      if (manualVisible) ...[
        const SizedBox(height: PircSpacing.stackSm),
        Text(
          l10n.pairBody,
          key: const Key('pairing-body'),
          style: text.bodySmall,
        ),
        const SizedBox(height: PircSpacing.stackLg),
      ],
      if (_pendingLink != null) ...[
        const SizedBox(height: PircSpacing.stackLg),
        PairingCard(
          key: const ValueKey('pairing-link-confirm'),
          child: PairingFeedback(
            tone: PairingFeedbackTone.info,
            icon: LucideIcons.link,
            text: _scanned
                ? l10n.pairLinkScanned(_opened!)
                : l10n.pairLinkOpened(_opened!),
          ),
        ),
      ],
      PairingReveal(
        key: const ValueKey('pairing-manual-reveal'),
        expanded: manualVisible,
        child: PairingCard(
          child: TextField(
            key: const Key('pairing-link'),
            controller: _link,
            focusNode: _linkFocus,
            enabled: !checking,
            // A pasted or typed link holds a device token: keep the value
            // obscured from the screen and from accessibility semantics while
            // retaining IME composition, selection, paste and keyboard input.
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: l10n.pairLinkLabel,
              hintText: 'pirc://pair?url=…&token=…',
            ),
            onChanged: (_) {
              _changeGeneration++;
              if (_scanProblem != null ||
                  pairing.phase == PairingPhase.invalid) {
                setState(() {
                  _scanProblem = null;
                });
                if (pairing.phase == PairingPhase.invalid) {
                  ref.read(pairingProvider.notifier).reset();
                }
              }
            },
            onSubmitted: (_) {
              if (!checking) _submit();
            },
          ),
        ),
      ),
      if (problem != null) ...[
        const SizedBox(height: PircSpacing.stackMd),
        PairingFeedback(
          tone: PairingFeedbackTone.danger,
          icon: LucideIcons.circleX,
          text: problem,
        ),
      ],
      const SizedBox(height: PircSpacing.stackLg),
      PairingActions(primary: primary, secondary: secondary),
      if (secondaryActions.isNotEmpty) ...[
        const SizedBox(height: PircSpacing.stackSm),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: PircSpacing.stackSm,
          runSpacing: PircSpacing.stackXs,
          children: secondaryActions,
        ),
      ],
    ];
  }

  void _startRequest() {
    if (_scanProblem != null) setState(() => _scanProblem = null);
    ref.read(pairingV2Provider.notifier).start(_address.text, _name.text);
  }

  List<Widget> _v2AddressChildren(
    BuildContext context,
    AppLocalizations l10n,
    TextTheme text,
    PairingV2State flow,
    Scanner? scanner,
    bool expired,
  ) {
    final problem =
        _scanProblem ??
        (flow.problem == null
            ? null
            : pairingV2ProblemText(l10n, flow.problem!));
    final manualVisible = _addressOpen || scanner == null;
    final scanButton = scanner == null || !manualVisible
        ? null
        : OutlinedButton.icon(
            key: const Key('pairing-scan'),
            onPressed: _scanning ? null : _scan,
            icon: const Icon(LucideIcons.scanQrCode),
            label: Text(l10n.pairScan),
          );
    final primary = manualVisible
        ? FilledButton(
            key: const Key('pairing-v2-start'),
            onPressed: _startRequest,
            child: Text(l10n.pairV2Start),
          )
        : FilledButton.icon(
            key: const Key('pairing-scan'),
            onPressed: _scanning ? null : _scan,
            icon: const Icon(LucideIcons.scanQrCode),
            label: Text(l10n.pairScan),
          );
    return [
      Semantics(
        header: true,
        child: Text(l10n.pairTitle, style: text.headlineSmall),
      ),
      if (expired) ...[
        const SizedBox(height: PircSpacing.stackMd),
        PairingFeedback(
          key: const Key('pairing-expired'),
          tone: PairingFeedbackTone.warning,
          icon: LucideIcons.clock,
          text: l10n.pairExpired,
        ),
      ],
      if (manualVisible) const _PairingIntro(),
      PairingReveal(
        key: const ValueKey('pairing-address-reveal'),
        expanded: manualVisible,
        child: PairingCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: PircSpacing.stackMd,
            children: [
              TextField(
                key: const Key('pairing-v2-address'),
                controller: _address,
                focusNode: _addressFocus,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.next,
                scrollPadding: const EdgeInsets.only(
                  bottom: _addressScrollMargin,
                ),
                decoration: InputDecoration(
                  labelText: l10n.pairV2AddressLabel,
                  hintText: 'https://pirc.example',
                ),
                onChanged: (_) {
                  if (_scanProblem != null) {
                    setState(() => _scanProblem = null);
                  }
                },
              ),
              TextField(
                key: const Key('pairing-v2-name'),
                controller: _name,
                maxLength: 100,
                textInputAction: TextInputAction.done,
                scrollPadding: const EdgeInsets.only(bottom: _nameScrollMargin),
                decoration: InputDecoration(labelText: l10n.deviceName),
                onSubmitted: (_) => _startRequest(),
              ),
            ],
          ),
        ),
      ),
      if (problem != null) ...[
        const SizedBox(height: PircSpacing.stackMd),
        PairingFeedback(
          tone: PairingFeedbackTone.danger,
          icon: LucideIcons.circleX,
          text: problem,
        ),
      ],
      const SizedBox(height: PircSpacing.stackLg),
      PairingActions(primary: primary, secondary: scanButton),
      const SizedBox(height: PircSpacing.stackSm),
      Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: PircSpacing.stackSm,
        runSpacing: PircSpacing.stackXs,
        children: [
          if (scanner != null)
            Semantics(
              expanded: manualVisible,
              child: TextButton.icon(
                key: const Key('pairing-manual-toggle'),
                onPressed: _toggleAddress,
                icon: Icon(
                  _addressOpen
                      ? LucideIcons.chevronUp
                      : LucideIcons.chevronDown,
                ),
                label: Text(l10n.pairingAddressManual),
              ),
            ),
          TextButton.icon(
            key: const Key('pairing-help'),
            onPressed: () => unawaited(showPairingHelp(context)),
            icon: const Icon(LucideIcons.circleHelp),
            label: Text(l10n.pairingHelp),
          ),
          TextButton.icon(
            key: const Key('pairing-mode-toggle'),
            onPressed: _useLinkMode,
            icon: const Icon(LucideIcons.link),
            label: Text(l10n.pairingUseLink),
          ),
        ],
      ),
    ];
  }

  List<Widget> _savedChildren(
    AppLocalizations l10n,
    TextTheme text,
    bool expired,
  ) => [
    Semantics(
      header: true,
      child: Text(l10n.pairTitle, style: text.headlineSmall),
    ),
    if (expired) ...[
      const SizedBox(height: PircSpacing.stackMd),
      PairingFeedback(
        key: const Key('pairing-expired'),
        tone: PairingFeedbackTone.warning,
        icon: LucideIcons.clock,
        text: l10n.pairExpired,
      ),
    ],
    const SizedBox(height: PircSpacing.stackLg),
    PairingCard(
      child: PairingSavedConnection(
        statusKey: const Key('pairing-status'),
        retryKey: const Key('pairing-retry'),
      ),
    ),
  ];

  /// The single semantic mood shown by the pairing avatar, resolved from the
  /// real pairing and connection state. Active work wins over a stale
  /// expired notice; a pending link confirmation is awaiting; saved
  /// credentials are thinking while connecting, failed offline and successful
  /// only once the connection is really online.
  OnboardingMood _avatarMood({
    required PairingState pairing,
    required PairingV2State flow,
    required ConnectionPhase connection,
    required bool expired,
  }) {
    if (_v2Mode) {
      if (flow.phase != PairingV2Phase.address &&
          flow.phase != PairingV2Phase.paired &&
          flow.problem != null) {
        return OnboardingMood.failed;
      }
      return switch (flow.phase) {
        PairingV2Phase.address =>
          _scanProblem != null || flow.problem != null || expired
              ? OnboardingMood.failed
              : OnboardingMood.idle,
        PairingV2Phase.creating ||
        PairingV2Phase.claiming => OnboardingMood.thinking,
        PairingV2Phase.waiting ||
        PairingV2Phase.approved => OnboardingMood.awaiting,
        PairingV2Phase.wrongCode ||
        PairingV2Phase.denied ||
        PairingV2Phase.expired ||
        PairingV2Phase.failed => OnboardingMood.failed,
        PairingV2Phase.paired => _savedAvatarMood(connection),
      };
    }
    if (pairing.phase == PairingPhase.paired) {
      return _savedAvatarMood(connection);
    }
    if (pairing.phase == PairingPhase.checking) return OnboardingMood.thinking;
    if (pairing.phase == PairingPhase.invalid ||
        pairing.problem != null ||
        _scanProblem != null) {
      return OnboardingMood.failed;
    }
    if (_pendingLink != null) return OnboardingMood.awaiting;
    if (expired) return OnboardingMood.failed;
    return OnboardingMood.idle;
  }

  static OnboardingMood _savedAvatarMood(ConnectionPhase phase) =>
      switch (phase) {
        ConnectionPhase.online => OnboardingMood.success,
        ConnectionPhase.offline => OnboardingMood.failed,
        _ => OnboardingMood.thinking,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final pairing = ref.watch(pairingProvider);
    final flow = ref.watch(pairingV2Provider);
    final scanner = ref.watch(scannerProvider);
    final (expired, connectionPhase) = ref.watch(
      connectionProvider.select(
        (status) => (status.pairingExpired, status.phase),
      ),
    );
    ref.listen(pairLinkInboxProvider, (_, link) {
      if (link != null) setState(() => _fill(link));
    });
    final checking = pairing.phase == PairingPhase.checking;
    final problem = switch (pairing.problem) {
      PairingProblem.notALink => l10n.pairNotALink,
      PairingProblem.tokenRefused => l10n.pairTokenRefused,
      PairingProblem.appTooOld => l10n.pairAppTooOld,
      PairingProblem.unreachable => l10n.pairUnreachable,
      PairingProblem.failed => l10n.pairFailed,
      null => _scanProblem,
    };
    final List<Widget> children;
    if (_v2Mode) {
      if (flow.phase != PairingV2Phase.address) {
        children = [
          PairingV2Flow(
            state: flow,
            onHelp: () => unawaited(showPairingHelp(context)),
            onUseLink: _useLinkMode,
          ),
        ];
      } else {
        children = _v2AddressChildren(
          context,
          l10n,
          text,
          flow,
          scanner,
          expired,
        );
      }
    } else if (pairing.phase == PairingPhase.paired) {
      children = _savedChildren(l10n, text, expired);
    } else {
      children = _linkModeChildren(
        context,
        l10n,
        text,
        pairing,
        scanner,
        expired,
        checking,
        problem,
      );
    }
    final mood = _avatarMood(
      pairing: pairing,
      flow: flow,
      connection: connectionPhase,
      expired: expired,
    );
    return PairingPage(
      children: [
        _PairingIllustration(mood: mood),
        ...children,
      ],
    );
  }
}

/// Whether the keyboard leaves too little height for more than the form: on
/// short viewports the input, its status and the primary action take priority.
bool _keyboardCrowds(BuildContext context) {
  final keyboard = MediaQuery.viewInsetsOf(context).bottom;
  return keyboard > 0 &&
      MediaQuery.sizeOf(context).height - keyboard < PircBreakpoints.portrait;
}

/// What pairing v2 asks for, above its fields.
class _PairingIntro extends StatelessWidget {
  const _PairingIntro();

  @override
  Widget build(BuildContext context) {
    if (_keyboardCrowds(context)) {
      return const SizedBox(height: PircSpacing.stackLg);
    }
    return Padding(
      padding: const EdgeInsets.only(
        top: PircSpacing.stackSm,
        bottom: PircSpacing.stackLg,
      ),
      child: Text(
        AppLocalizations.of(context).pairV2Body,
        key: const Key('pairing-body'),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}

/// Keep keyboard metrics local to the illustration, not the form.
class _PairingIllustration extends StatelessWidget {
  const _PairingIllustration({required this.mood});

  final OnboardingMood mood;

  @override
  Widget build(BuildContext context) {
    if (_keyboardCrowds(context)) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: PircSpacing.stackLg),
      child: Center(
        child: OnboardingAvatar(
          key: const Key('pairing-avatar'),
          mood: mood,
          diameter: _pairingAvatarDiameter,
        ),
      ),
    );
  }
}

String pairingV2ProblemText(AppLocalizations l10n, PairingV2Problem problem) =>
    switch (problem) {
      PairingV2Problem.notAnAddress => l10n.pairV2NotAnAddress,
      PairingV2Problem.badName => l10n.pairV2BadName,
      PairingV2Problem.unreachable => l10n.pairUnreachable,
      PairingV2Problem.appTooOld => l10n.pairAppTooOld,
      PairingV2Problem.tooManyRequests => l10n.pairV2TooManyRequests,
      PairingV2Problem.tooManyPhones => l10n.pairV2TooManyPhones,
      PairingV2Problem.replaced => l10n.pairV2Replaced,
      PairingV2Problem.failed => l10n.pairV2Failed,
    };

/// A pairing v2 request after it was created: the device name, where to
/// approve it, the code, and each state with its own text.
class PairingV2Flow extends ConsumerStatefulWidget {
  const PairingV2Flow({
    super.key,
    required this.state,
    this.onHelp,
    this.onUseLink,
  });

  final PairingV2State state;
  final VoidCallback? onHelp;
  final VoidCallback? onUseLink;

  @override
  ConsumerState<PairingV2Flow> createState() => _PairingV2FlowState();
}

class _PairingV2FlowState extends ConsumerState<PairingV2Flow> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _claim() => ref.read(pairingV2Provider.notifier).claim(_code.text);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final flow = widget.state;
    final controller = ref.read(pairingV2Provider.notifier);
    if (flow.phase == PairingV2Phase.paired) {
      return Column(
        key: ValueKey('pairing-v2-${flow.phase.name}'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(l10n.pairTitle, style: text.headlineSmall),
          ),
          if (flow.deviceName.isNotEmpty) ...[
            const SizedBox(height: PircSpacing.stackSm),
            Text(l10n.pairV2Device(flow.deviceName), style: text.bodySmall),
          ],
          const SizedBox(height: PircSpacing.stackLg),
          PairingCard(
            child: PairingSavedConnection(
              statusKey: const Key('pairing-v2-status'),
              retryKey: const Key('pairing-v2-retry'),
            ),
          ),
        ],
      );
    }
    final status = switch (flow.phase) {
      PairingV2Phase.creating => l10n.pairV2Creating,
      PairingV2Phase.waiting => l10n.pairV2Waiting,
      PairingV2Phase.approved => l10n.pairV2Approved,
      PairingV2Phase.claiming || PairingV2Phase.paired => l10n.pairV2Claiming,
      PairingV2Phase.wrongCode when (flow.attemptsLeft ?? 0) > 0 =>
        l10n.pairV2WrongCode(flow.attemptsLeft!),
      PairingV2Phase.wrongCode => l10n.pairV2TooManyCodes,
      PairingV2Phase.denied => l10n.pairV2Denied,
      PairingV2Phase.expired => l10n.pairV2Expired,
      PairingV2Phase.failed => pairingV2ProblemText(
        l10n,
        flow.problem ?? PairingV2Problem.failed,
      ),
      PairingV2Phase.address => '',
    };
    final ended = switch (flow.phase) {
      PairingV2Phase.denied ||
      PairingV2Phase.expired ||
      PairingV2Phase.failed => true,
      PairingV2Phase.wrongCode => !flow.open,
      _ => false,
    };
    final address = flow.approveAddress;
    final colors = PircColorTokens.of(context);
    final statusIsProblem = ended || flow.phase == PairingV2Phase.wrongCode;
    final statusIcon = switch (flow.phase) {
      PairingV2Phase.approved => LucideIcons.circleCheck,
      PairingV2Phase.creating ||
      PairingV2Phase.claiming ||
      PairingV2Phase.paired => LucideIcons.loader,
      _ => LucideIcons.clock,
    };
    return Column(
      key: ValueKey('pairing-v2-${flow.phase.name}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(l10n.pairTitle, style: text.headlineSmall),
        ),
        if (flow.deviceName.isNotEmpty) ...[
          const SizedBox(height: PircSpacing.stackSm),
          Text(l10n.pairV2Device(flow.deviceName), style: text.bodySmall),
        ],
        if (address != null && !ended) ...[
          const SizedBox(height: PircSpacing.stackLg),
          PairingCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(l10n.pairV2OpenInBrowser, style: text.titleMedium),
                if (flow.browserFailed) ...[
                  const SizedBox(height: PircSpacing.stackSm),
                  PairingFeedback(
                    tone: PairingFeedbackTone.warning,
                    icon: LucideIcons.triangleAlert,
                    text: l10n.pairV2BrowserFailed,
                  ),
                ],
                const SizedBox(height: PircSpacing.stackMd),
                Container(
                  padding: const EdgeInsets.all(PircSpacing.stackMd),
                  decoration: BoxDecoration(
                    color: colors['surface.subtle'],
                    borderRadius: BorderRadius.circular(PircRadius.md),
                  ),
                  child: SelectableText(
                    address.toString(),
                    key: const Key('pairing-v2-approve-address'),
                    style: text.bodyMedium,
                  ),
                ),
                if (flow.expiresAt != null) ...[
                  const SizedBox(height: PircSpacing.stackSm),
                  Text(
                    l10n.pairV2Expires(
                      clockTime(
                        context,
                        flow.expiresAt!.millisecondsSinceEpoch,
                        now: ref.read(clockProvider)(),
                      ),
                    ),
                    style: text.bodySmall,
                  ),
                ],
                const SizedBox(height: PircSpacing.stackMd),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: OutlinedButton.icon(
                    key: const Key('pairing-v2-open'),
                    onPressed: controller.openBrowser,
                    icon: const Icon(LucideIcons.externalLink),
                    label: Text(l10n.pairV2OpenBrowser),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: PircSpacing.stackLg),
        PairingFeedback(
          key: const Key('pairing-v2-status'),
          tone: statusIsProblem
              ? PairingFeedbackTone.danger
              : PairingFeedbackTone.info,
          icon: statusIsProblem ? LucideIcons.circleX : statusIcon,
          text: status,
        ),
        if (flow.open && flow.problem != null) ...[
          const SizedBox(height: PircSpacing.stackMd),
          PairingFeedback(
            tone: PairingFeedbackTone.danger,
            icon: LucideIcons.circleX,
            text: pairingV2ProblemText(l10n, flow.problem!),
          ),
        ],
        if (flow.open) ...[
          const SizedBox(height: PircSpacing.stackLg),
          PairingCard(
            child: TextField(
              key: const Key('pairing-v2-code'),
              controller: _code,
              enabled: flow.phase != PairingV2Phase.claiming,
              keyboardType: TextInputType.number,
              maxLength: 6,
              autocorrect: false,
              enableSuggestions: false,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              scrollPadding: const EdgeInsets.only(bottom: _codeScrollMargin),
              decoration: InputDecoration(labelText: l10n.pairV2CodeLabel),
              onSubmitted: (_) => _claim(),
            ),
          ),
          const SizedBox(height: PircSpacing.stackLg),
          FilledButton(
            key: const Key('pairing-v2-claim'),
            onPressed: flow.phase == PairingV2Phase.claiming ? null : _claim,
            child: Text(l10n.pairV2Claim),
          ),
        ],
        if (flow.phase != PairingV2Phase.paired) ...[
          const SizedBox(height: PircSpacing.stackSm),
          if (ended)
            FilledButton(
              key: const Key('pairing-v2-restart'),
              onPressed: controller.restart,
              child: Text(l10n.pairV2StartAgain),
            )
          else
            TextButton(
              key: const Key('pairing-v2-restart'),
              onPressed: controller.restart,
              child: Text(l10n.pairV2StartAgain),
            ),
        ],
        if (widget.onHelp != null || widget.onUseLink != null) ...[
          const SizedBox(height: PircSpacing.stackSm),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: PircSpacing.stackSm,
            runSpacing: PircSpacing.stackXs,
            children: [
              if (widget.onUseLink != null)
                TextButton.icon(
                  key: const Key('pairing-mode-toggle'),
                  onPressed: widget.onUseLink,
                  icon: const Icon(LucideIcons.link),
                  label: Text(l10n.pairingUseLink),
                ),
              if (widget.onHelp != null)
                TextButton.icon(
                  key: const Key('pairing-help'),
                  onPressed: widget.onHelp,
                  icon: const Icon(LucideIcons.circleHelp),
                  label: Text(l10n.pairingHelp),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// What the Gateway that refused this build runs (426): its capabilities and,
/// when it has one, its update report. Both routes are exempt from the
/// version check.
final upgradeDetailsProvider =
    FutureProvider.autoDispose<(Capabilities, UpdatesReport?)?>((ref) async {
      ref.watch(connectionProvider.select((status) => status.phase));
      return ref.read(connectionProvider.notifier).readWhileRefused((
        api,
      ) async {
        final capabilities = await api.capabilities();
        UpdatesReport? report;
        try {
          report = await UpdatesApi(api).read();
        } on PircException {
          report = null;
        }
        return (capabilities, report);
      });
    });

/// The Gateway refused this build (426). For a newer Gateway it names the
/// release of the Gateway's version (whose API version is the Gateway's)
/// with its link; for an older one it asks to update the Gateway to this
/// app's version. The Web build reloads to get the bundle the Gateway
/// serves.
class UpgradeScreen extends ConsumerWidget {
  const UpgradeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final page = ref.watch(isWebProvider) ? ref.watch(webPageProvider) : null;
    if (page != null) {
      final failure = ref.watch(webReloadProvider).failure;
      return BlockingPage(
        icon: LucideIcons.circleArrowUp,
        title: l10n.upgradeTitle,
        body: l10n.upgradeWebBody,
        action: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: PircSpacing.stackMd,
          children: [
            ReloadButton(
              key: const Key('upgrade-reload'),
              builder: (onPressed, child) =>
                  FilledButton(onPressed: onPressed, child: child),
            ),
            if (failure != null)
              PircInlineNotice(text: reloadFailureText(l10n, failure)),
          ],
        ),
      );
    }
    final details = ref.watch(upgradeDetailsProvider).value;
    final (capabilities, report) = details ?? (null, null);
    final version = report?.gateway.host.version;
    // An older Gateway: the release of this app's version updates it (an
    // older app often cannot be installed over a newer one). A newer one:
    // the release of its own version has the app that speaks its API.
    // Either version is already installed, so a pre-release is linked even
    // while pre-releases are not offered.
    final older = capabilities != null && capabilities.apiVersion < apiVersion;
    final url = releaseUrl(
      report,
      older ? appReleaseVersion : version,
      ownVersion: true,
    );
    if (capabilities == null || version == null || (!older && url == null)) {
      return BlockingPage(
        icon: LucideIcons.circleArrowUp,
        title: l10n.upgradeTitle,
        body: l10n.upgradeBody,
      );
    }
    return BlockingPage(
      icon: LucideIcons.circleArrowUp,
      title: l10n.upgradeTitle,
      body: older
          ? l10n.upgradeServerOlder(version.text, appVersion)
          : l10n.upgradeServerNamed(version.text),
      action: url == null
          ? null
          : FilledButton(
              key: const Key('upgrade-view-release'),
              onPressed: () => openRelease(context, ref, url),
              child: Text(l10n.updatesViewRelease),
            ),
    );
  }
}

/// The Web build's sign-in ended.
class SignedOutScreen extends StatelessWidget {
  const SignedOutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return BlockingPage(
      icon: LucideIcons.logIn,
      title: l10n.signedOutTitle,
      body: l10n.signedOutBody,
      // Chosen before signing in again, so a shared computer keeps nothing.
      action: const SharedComputerTile(),
    );
  }
}

/// The saved sign-in could not be read: a macOS keychain prompt was refused,
/// or the credential store failed. Nothing is deleted or paired again by
/// itself; only the button reads again.
class TokenUnreadableScreen extends ConsumerStatefulWidget {
  const TokenUnreadableScreen({super.key});

  @override
  ConsumerState<TokenUnreadableScreen> createState() =>
      _TokenUnreadableScreenState();
}

class _TokenUnreadableScreenState extends ConsumerState<TokenUnreadableScreen> {
  bool _reading = false;

  /// A read asked for here failed too: the page says so, as it looks the
  /// same as before otherwise.
  bool _failedAgain = false;

  Future<void> _tryAgain() async {
    if (_reading) return;
    setState(() {
      _reading = true;
      _failedAgain = false;
    });
    await ref.read(connectionProvider.notifier).start();
    // A read that works leaves this page.
    if (!mounted) return;
    setState(() {
      _reading = false;
      _failedAgain =
          ref.read(connectionProvider).phase == ConnectionPhase.tokenUnreadable;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final mac = defaultTargetPlatform == TargetPlatform.macOS;
    return BlockingPage(
      icon: LucideIcons.keyRound,
      title: l10n.tokenUnreadableTitle,
      body: mac ? l10n.tokenUnreadableBodyMac : l10n.tokenUnreadableBody,
      action: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: PircSpacing.stackMd,
        children: [
          FilledButton(
            key: const Key('token-unreadable-retry'),
            onPressed: _reading ? null : _tryAgain,
            child: Text(l10n.retry),
          ),
          if (_failedAgain)
            PircInlineNotice(
              text: l10n.tokenUnreadableAgain,
              tone: PircInlineNoticeTone.warning,
            ),
        ],
      ),
    );
  }
}

/// One hint shown in the frame's always-present slot.
@immutable
class _HintText {
  const _HintText(this.text, {this.reconnecting = false});
  final String text;
  final bool reconnecting;
}

/// Wraps every page: the offline or reconnecting bar in an always-present
/// slot on top, and the loading page (no buttons) for first loading or an
/// account switch.
///
/// In the normal connection states the structure stays `Column -> hint slot +
/// Expanded -> router`, so a banner opening or closing never remounts the open
/// page, draft, scroll, sheet or transport-backed state. A retry with an
/// existing session keeps the router tree and blocks interaction instead of
/// replacing it with the loading page.
class ConnectionFrame extends ConsumerStatefulWidget {
  const ConnectionFrame({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ConnectionFrame> createState() => _ConnectionFrameState();
}

class _ConnectionFrameState extends ConsumerState<ConnectionFrame>
    with SingleTickerProviderStateMixin {
  late final AnimationController _hint = AnimationController(
    vsync: this,
    duration: PircMotion.standard,
    // The policy already supplies the 150 ms linear reduced fade. Preserve
    // it under the system's disableAnimations flag instead of letting the
    // framework shorten it to 5%.
    animationBehavior: AnimationBehavior.preserve,
  );

  _HintText? _lastHint;

  double? _appliedTarget;
  PircMotionLevel? _appliedLevel;

  AppConnectionState? _lastState;
  FocusNode? _focusBeforeOutage;
  ({Uri gateway, String? account})? _routerIdentity;
  bool _resettingRouter = false;

  @override
  void dispose() {
    _hint.dispose();
    super.dispose();
  }

  /// Starts or retargets the hint transition during build, because the
  /// ticker then takes this frame's timestamp as its start. An immediate or
  /// off reset is applied after the frame; the builder already shows that end
  /// state in the meantime.
  void _applyHintSync(
    double target,
    PircMotionPolicy policy, {
    required bool immediate,
  }) {
    if (immediate || policy.isOff) {
      final reset = immediate ? 0.0 : target;
      if (_hint.value == reset && !_hint.isAnimating) {
        _appliedTarget = reset;
        _appliedLevel = policy.level;
        return;
      }
      _appliedTarget = reset;
      _appliedLevel = policy.level;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _hint.stop();
        if (_hint.value != reset) _hint.value = reset;
      });
      return;
    }
    if (_appliedTarget == target &&
        _appliedLevel == policy.level &&
        (_hint.isAnimating || _hint.value == target)) {
      return;
    }
    if (_hint.value == target && !_hint.isAnimating) {
      _appliedTarget = target;
      _appliedLevel = policy.level;
      return;
    }
    _appliedTarget = target;
    _appliedLevel = policy.level;
    final duration = policy.moves
        ? PircMotion.standard
        : policy.transition(PircMotion.standard);
    final curve = policy.moves
        ? PircMotion.standardCurve
        : policy.transitionCurve(PircMotion.standardCurve);
    _hint.animateTo(target, duration: duration, curve: curve);
  }

  void _cancelFocusRestore(PointerDownEvent event) {
    if (_lastState != AppConnectionState.online) {
      _focusBeforeOutage = null;
    }
  }

  void _rememberFocus(AppConnectionState state) {
    final previous = _lastState;
    if (state == AppConnectionState.unpaired ||
        state == AppConnectionState.upgradeRequired ||
        state == AppConnectionState.signedOut ||
        state == AppConnectionState.tokenUnreadable) {
      _focusBeforeOutage = null;
    } else if (state == AppConnectionState.online &&
        previous != AppConnectionState.online) {
      final focus = _focusBeforeOutage;
      _focusBeforeOutage = null;
      if (focus != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final savedContext = focus.context;
          if (savedContext == null || !savedContext.mounted) return;
          final savedRoute = ModalRoute.of(savedContext);
          if (savedRoute != null && !savedRoute.isCurrent) return;
          final current = FocusManager.instance.primaryFocus;
          if (current == focus) return;
          // A button, link or field now owns focus: never pull it back.
          if (current != null && current is! FocusScopeNode) return;
          if (current is FocusScopeNode && current.context != null) {
            final currentRoute = ModalRoute.of(current.context!);
            if (savedRoute != null &&
                currentRoute != null &&
                currentRoute != savedRoute) {
              return;
            }
          }
          focus.requestFocus();
        });
      }
    } else if (previous == AppConnectionState.online &&
        state != AppConnectionState.online) {
      final focus = FocusManager.instance.primaryFocus;
      if (focus != null &&
          focus is! FocusScopeNode &&
          focus.context?.findAncestorWidgetOfExactType<EditableText>() !=
              null) {
        _focusBeforeOutage = focus;
      }
    }
    _lastState = state;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final state = ref.watch(appConnectionStateProvider);
    _rememberFocus(state);
    final connection = ref.watch(connectionProvider);
    final hadConnection = connection.connection != null;
    final restoringSession =
        connection.restoringSession &&
        connection.phase == ConnectionPhase.connecting;
    final policy = PircMotionPolicy.of(context);

    final fatal = switch (state) {
      AppConnectionState.unpaired ||
      AppConnectionState.upgradeRequired ||
      AppConnectionState.signedOut ||
      AppConnectionState.tokenUnreadable => true,
      _ => false,
    };
    final active = connection.connection;
    if (fatal) {
      _routerIdentity = null;
    } else if (active != null) {
      final identity = (gateway: active.gateway, account: active.account);
      if (_routerIdentity == null) {
        _routerIdentity = identity;
      } else if (_routerIdentity != identity) {
        // A new account or Gateway must not keep transient routes (sheets,
        // dialogs), snapshot or focus from the previous one. Unmount the
        // router for one frame so the new identity starts from a clean tree.
        _routerIdentity = identity;
        _resettingRouter = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _resettingRouter) {
            setState(() => _resettingRouter = false);
          }
        });
      }
    }
    if (_resettingRouter) {
      return LoadingOverlay(title: l10n.loadingTitle, note: l10n.loadingNote);
    }

    // No connection and no existing session: first loading or an account
    // switch. It shows the blocking page, never an ordinary banner.
    // A start that has saved answers of the last session shows them (marked,
    // and with their actions off) instead of waiting for the connection.
    final savedFor = ref.watch(snapshotIdentityProvider)?.gateway;
    final configured = ref.watch(isWebProvider)
        ? ref.watch(webOriginProvider).toString()
        : ref.watch(sharedPreferencesProvider).getString(PrefKeys.gatewayUrl);
    final showsSaved =
        savedFor != null &&
        savedFor == configured &&
        !connection.pairingInProgress;
    final freshConnecting =
        state == AppConnectionState.connecting &&
        !hadConnection &&
        !restoringSession &&
        !showsSaved;
    if (freshConnecting) {
      // This blocking page replaces the pairing route while a newly saved
      // token connects. Keep thinking until the connection is really online.
      return LoadingOverlay(
        title: l10n.loadingTitle,
        note: l10n.loadingNote,
        indicator: connection.pairingInProgress && !ref.watch(isWebProvider)
            ? const OnboardingAvatar(
                mood: OnboardingMood.thinking,
                diameter: _pairingAvatarDiameter,
              )
            : null,
      );
    }

    // A retry after a real session exists may pass through connecting with
    // no connection. Keep the original router tree and block interaction
    // instead of replacing it with the loading page.
    final retryWithSession =
        state == AppConnectionState.connecting &&
        !hadConnection &&
        restoringSession;

    _HintText? desired;
    if (!fatal) {
      final savedAt = ref.watch(savedContentTimeProvider);
      // The first connection of a start that shows saved answers says
      // "Updating…": nothing was lost, the lists are being read again.
      final progress = _HintText(
        savedAt != null &&
                state == AppConnectionState.connecting &&
                !hadConnection &&
                !restoringSession
            ? l10n.cacheUpdating
            : l10n.reconnecting,
        reconnecting: true,
      );
      desired = switch (state) {
        AppConnectionState.offline => _HintText(
          offlineText(
            l10n,
            ref.watch(offlineReasonProvider),
            savedAt == null
                ? null
                : clockTime(
                    context,
                    savedAt.millisecondsSinceEpoch,
                    now: ref.watch(clockProvider)(),
                  ),
          ),
        ),
        AppConnectionState.reconnecting ||
        AppConnectionState.connecting => progress,
        _ => null,
      };
    }
    if (desired != null) _lastHint = desired;
    final immediate = fatal;
    final target = desired != null ? 1.0 : 0.0;
    _applyHintSync(target, policy, immediate: immediate);

    final topInset = MediaQuery.paddingOf(context).top;
    final blockRouter = retryWithSession;

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _cancelFocusRestore,
      child: AnimatedBuilder(
        animation: _hint,
        child: AbsorbPointer(
          absorbing: blockRouter,
          child: ExcludeFocus(
            excluding: blockRouter,
            child: ExcludeSemantics(
              excluding: blockRouter,
              child: widget.child,
            ),
          ),
        ),
        builder: (context, child) {
          final rawProgress = immediate
              ? target
              : (policy.isOff ? target : _hint.value);
          final showing = desired != null || (rawProgress > 0 && !fatal);
          final hint = showing ? (desired ?? _lastHint) : null;

          double factor;
          final double opacity;
          if (policy.moves) {
            factor = rawProgress.clamp(0.0, 1.0);
            opacity = 1;
          } else if (policy.isOff) {
            factor = target;
            opacity = 1;
          } else {
            // Reduced motion: change the layout directly and keep only the
            // 150 ms linear fade. On exit the slot stays measured while the
            // last text fades, then closes.
            factor = target == 1 ? 1 : (rawProgress > 0 ? 1 : 0);
            opacity = rawProgress.clamp(0.0, 1.0);
            if (!showing) factor = 0;
          }

          // The banner's warning fill is translucent in the dark theme. The
          // hint slot sits above the router with no page behind it, so paint
          // the page ground under the banner to blend against the real theme
          // surface instead of the window's transparent backdrop.
          final slot = ClipRect(
            key: const Key('connection-hint-slot'),
            child: ColoredBox(
              color: colors['surface.page'],
              child: Align(
                alignment: Alignment.topCenter,
                heightFactor: factor,
                child: hint == null
                    ? const SizedBox(width: double.infinity, height: 0)
                    : Opacity(
                        opacity: opacity,
                        child: ConnectionBanner(
                          text: hint.text,
                          reconnecting: hint.reconnecting,
                          topInset: topInset,
                        ),
                      ),
              ),
            ),
          );

          final media = MediaQuery.of(context);
          final router = MediaQuery(
            data: media.copyWith(
              padding: media.padding.copyWith(top: topInset * (1 - factor)),
            ),
            child: child!,
          );
          return Column(
            children: [
              slot,
              Expanded(child: router),
            ],
          );
        },
      ),
    );
  }
}

/// What the connection status says while offline: the real situation (no
/// network on the device, or the Gateway not answering) and, when the screens
/// show saved answers, the time they are from. A message that was not sent
/// uses the same reasons.
String offlineText(AppLocalizations l10n, OfflineReason reason, String? time) {
  final why = reasonText(l10n, reason);
  return time == null
      ? l10n.offlineBannerReason(why)
      : l10n.offlineSavedBanner(why, time);
}

String reasonText(AppLocalizations l10n, OfflineReason reason) =>
    switch (reason) {
      OfflineReason.noInternet => l10n.connNoInternet,
      OfflineReason.gatewayUnreachable => l10n.connGatewayUnreachable,
    };

/// "Pairing ends on (date)…" once token rotation failed and less than three
/// days of the effective expiry are left (Settings → This device and the
/// drawer's user row); nothing otherwise.
class PairingEndWarning extends ConsumerWidget {
  const PairingEndWarning({super.key, this.compact = false});

  /// One line of small text, for the drawer.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ends = ref.watch(pairingEndWarningProvider);
    if (ends == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final date = DateFormat.yMMMd(
      Localizations.localeOf(context).toLanguageTag(),
    ).format(ends);
    final message = l10n.pairingEndsWarning(date);
    if (compact) {
      return Text(
        message,
        key: const Key('pairing-end-warning'),
        style: TextStyle(
          fontSize: PircType.secondary.size,
          height: 18 / PircType.secondary.size,
          color: colors['status.warning'],
        ),
      );
    }
    return GroupedRow(
      key: const Key('pairing-end-warning'),
      leading: Icon(
        LucideIcons.clock,
        size: PircSize.iconRow,
        color: colors['status.warning'],
      ),
      title: message,
      wrapTitle: true,
    );
  }
}
