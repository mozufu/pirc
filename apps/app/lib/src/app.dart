import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../l10n/app_localizations.dart';
import 'connection/connection.dart';
import 'connection/connection_screens.dart';
import 'connection/hints.dart';
import 'connection/pairing.dart';
import 'connection/rotation.dart';
import 'diagnostics/startup_timings.dart';
import 'document_host.dart' if (dart.library.io) 'document_host_io.dart';
import 'first_run/first_run.dart';
import 'first_run/onboarding_avatar.dart';
import 'notifications/notification_open.dart';
import 'platform/app_icon.dart';
import 'preferences.dart';
import 'render_bridge.dart';
import 'router.dart';
import 'shell/hosts.dart';
import 'web_cjk_fonts.dart';

/// The app's locales: the generated catalogs (`en`, and `zh` in Traditional
/// Chinese) plus `zh_TW`. `zh_TW` has no catalog of its own; the app's strings
/// come from `zh`, while Flutter's Material and Cupertino strings resolve to
/// their Traditional Chinese set, which plain `zh` (Simplified) would not.
const supportedLocales = <Locale>[
  ...AppLocalizations.supportedLocales,
  Locale('zh', 'TW'),
];

/// Resolves the system's preferred [locales] to one of [supported]. The app
/// has Traditional Chinese only, so every Chinese locale (`zh`, `zh-CN`,
/// `zh-Hans`, `zh-SG`, `zh-HK`, `zh-TW`, ...) becomes [traditionalChinese];
/// without it a plain `zh` (Simplified in Flutter's own strings and in
/// `intl`) would be picked for `zh-CN` or `zh-Hans`. Hong Kong and Macau use
/// the Taiwan set too. Everything else follows Flutter's own matching.
Locale resolveLocale(List<Locale>? locales, Iterable<Locale> supported) {
  for (final locale in locales ?? const <Locale>[]) {
    if (locale.languageCode == 'zh') return traditionalChinese;
    // A language the app has ends the search, as in Flutter's own matching.
    if (supported.any((s) => s.languageCode == locale.languageCode)) break;
  }
  return basicLocaleListResolution(locales, supported);
}

class PircApp extends ConsumerWidget {
  const PircApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Keeps the hint socket open while the app runs.
    ref.watch(hintsProvider);
    // Times the first content of each list (Settings → About).
    ref.watch(startupTimingsProvider);
    // Remembers which machine each node ran on, so the drawer can still name
    // one that has gone offline, for a Gateway that does not list them (P77).
    ref.listen(seenNodesProvider, (_, _) {});
    // Keeps the native first-run marker and its deep-link bypass active.
    ref.watch(firstRunSeenProvider);
    // Takes pairing links (Android) and rotates the device token when the
    // app comes to the foreground.
    ref.listen(pairLinkInboxProvider, (_, _) {});
    ref.listen(deviceLifetimeProvider, (_, _) {});
    // Follows notification taps, and tells the Kotlin background client
    // where the Gateway is (Android).
    ref.listen(notificationTapsProvider, (_, _) {});
    ref.listen(backgroundTargetProvider, (_, _) {});
    final textScale = ref.watch(textScaleProvider);
    final motionPreference = ref.watch(motionPreferenceProvider);
    final haptics = ref.watch(hapticsProvider);
    final fontFamilyFallback = ref.watch(
      webCjkFontsProvider.select((state) => state.families),
    );
    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
      routerConfig: ref.watch(routerProvider),
      theme: appTheme(Brightness.light, fontFamilyFallback: fontFamilyFallback),
      darkTheme: appTheme(
        Brightness.dark,
        fontFamilyFallback: fontFamilyFallback,
      ),
      themeMode: ref.watch(themeModeProvider),
      locale: localeFor(ref.watch(languageProvider)),
      supportedLocales: supportedLocales,
      localeListResolutionCallback: resolveLocale,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) {
        // The renderer's own strings follow the resolved locale.
        RenderL10n.language = languageOf(Localizations.localeOf(context));
        final width = MediaQuery.widthOf(context);
        return _TextScaleMediaQuery(
          textScale: textScale,
          child: PircMotionScope(
            preference: motionPreference,
            child: PircHapticsScope(
              enabled: haptics,
              child: Theme(
                data: withResponsiveAppBar(Theme.of(context), width),
                child: WebCjkFontsScope(
                  child: AppIconSync(
                    child: PairingSuccessFeedback(
                      child: ConnectionFrame(child: child!),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Applies the app's text-scale setting while keeping the rest of the
/// [MediaQuery] live. The child stays the same widget instance, so unrelated
/// metric changes (such as the IME inset animating) update only this
/// forwarding layer instead of rebuilding the shell and its pages.
class _TextScaleMediaQuery extends StatelessWidget {
  const _TextScaleMediaQuery({required this.textScale, required this.child});

  final double textScale;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final scaler = media.textScaler;
    return MediaQuery(
      data: media.copyWith(
        textScaler: textScale == 1.0
            ? scaler
            : TextScaler.linear(scaler.scale(1) * textScale),
      ),
      child: child,
    );
  }
}

/// Shows a one-shot, non-blocking `pairingSuccess` toast after a saved pairing
/// really connects. It is layered above the main shell, never absorbs input,
/// and follows the shared motion policy: full motion fades and slides in,
/// reduced motion fades only over [PircMotion.fast], and off switches
/// instantly. It appears once per pairing success and does not replay when the
/// tree rebuilds for a preference or route change.
class PairingSuccessFeedback extends ConsumerStatefulWidget {
  const PairingSuccessFeedback({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<PairingSuccessFeedback> createState() =>
      _PairingSuccessFeedbackState();
}

class _PairingSuccessFeedbackState extends ConsumerState<PairingSuccessFeedback>
    with SingleTickerProviderStateMixin {
  static const _visibleFor = Duration(seconds: 4);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: PircMotion.enter,
    // The policy already supplies the 150 ms linear reduced fade; preserve it
    // under the system's disableAnimations flag instead of letting the
    // framework shorten it to 5%.
    animationBehavior: AnimationBehavior.preserve,
  );
  Timer? _timer;
  bool _visible = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final policy = PircMotionPolicy.of(context);
    if (policy.isOff) {
      final target = _visible ? 1.0 : 0.0;
      if (_controller.value != target || _controller.isAnimating) {
        _controller.stop();
        _controller.value = target;
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _show() {
    if (!mounted) return;
    _timer?.cancel();
    final policy = PircMotionPolicy.of(context);
    setState(() => _visible = true);
    _controller.stop();
    if (policy.isOff) {
      _controller.value = 1;
    } else {
      _controller.animateTo(
        1,
        duration: policy.moves ? PircMotion.enter : policy.fadeDuration,
        curve: policy.moves ? PircMotion.enterCurve : Curves.linear,
      );
    }
    _timer = Timer(_visibleFor, _hide);
  }

  void _hide() {
    if (!mounted) return;
    final policy = PircMotionPolicy.of(context);
    setState(() => _visible = false);
    _controller.stop();
    if (policy.isOff) {
      _controller.value = 0;
      return;
    }
    _controller.animateTo(
      0,
      duration: policy.moves ? PircMotion.exit : policy.fadeDuration,
      curve: policy.moves ? PircMotion.exitCurve : Curves.linear,
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(connectionProvider, (previous, next) {
      if (!(previous?.pairingSucceeded ?? false) && next.pairingSucceeded) {
        _show();
      }
    });
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final value = _controller.value.clamp(0.0, 1.0);
                if (!_visible && value == 0) return const SizedBox.shrink();
                final policy = PircMotionPolicy.of(context);
                final media = MediaQuery.of(context);
                final offset = policy.moves ? (1 - value) * 8 : 0.0;
                // Compact layouts have a bottom NavigationBar (56) above the
                // bottom safe area; wider layouts use only the rail and must
                // not reserve a nonexistent tab bar.
                final bottomTabs =
                    PircLayout.forWidth(media.size.width) == PircLayout.compact
                    ? PircSize.tabBarHeight
                    : 0.0;
                return Padding(
                  padding: EdgeInsets.fromLTRB(
                    PircSpacing.gutterPhone,
                    0,
                    PircSpacing.gutterPhone,
                    media.padding.bottom +
                        bottomTabs +
                        media.viewInsets.bottom +
                        PircSpacing.stackLg,
                  ),
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Opacity(
                      opacity: value,
                      child: Transform.translate(
                        key: const Key('pairing-success-motion'),
                        offset: Offset(0, offset),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            maxWidth: PircSize.snackbarWidth,
                          ),
                          child: const _PairingSuccessToast(),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// The inverted pirc toast surface used by the shared snackbar theme.
class _PairingSuccessToast extends StatelessWidget {
  const _PairingSuccessToast();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final elevation = Theme.of(context).extension<PircElevationTokens>();
    final style = text.bodyMedium?.copyWith(
      fontSize: PircType.snackbar.size,
      height: PircType.snackbar.lineHeight! / PircType.snackbar.size,
      fontWeight: pircFontWeight(PircType.snackbar.weight),
      letterSpacing: PircType.snackbar.letterSpacing,
      color: colors['surface.page'],
    );
    return Semantics(
      liveRegion: true,
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(PircRadius.pill),
          boxShadow: elevation?.overlayFloat,
        ),
        child: Material(
          key: const Key('pairing-success'),
          color: colors['text.primary'],
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: PircSpacing.stackLg,
              vertical: PircSpacing.stackSm,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const OnboardingAvatar(
                  key: Key('pairing-success-avatar'),
                  mood: OnboardingMood.success,
                  diameter: 24,
                ),
                const SizedBox(width: PircSpacing.stackSm),
                Flexible(
                  child: Text(
                    l10n.pairingSuccess,
                    key: const Key('pairing-success-text'),
                    style: style,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Connects the renderer before the first frame. On Android the host also
/// plays message media after a tap; the document runtime (tier 3) is never
/// installed here, only around fetched-document views.
void installRenderer() {
  RenderL10n.delegate = const AppRenderLocalizations();
  RenderHost.fallback = documentRenderHost();
  registerNativeRendererLicenses();
}
