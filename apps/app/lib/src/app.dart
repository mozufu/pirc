import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../l10n/app_localizations.dart';
import 'cache/other_tabs.dart';
import 'composer/draft_storage.dart';
import 'composer/ime_keys.dart';
import 'error_words.dart';
import 'connection/connection.dart';
import 'connection/connection_screens.dart';
import 'connection/draft_keeper.dart';
import 'connection/hints.dart';
import 'connection/rotation.dart';
import 'diagnostics/diagnostics_recorder.dart';
import 'diagnostics/startup_timings.dart';
import 'document_host.dart' if (dart.library.io) 'document_host_io.dart';
import 'first_run/first_run.dart';
import 'first_run/onboarding_avatar.dart';
import 'licenses.dart';
import 'notifications/local_notifications.dart';
import 'notifications/notification_open.dart';
import 'notifications/web_push_controller.dart';
import 'platform/app_icon.dart';
import 'platform/refresh_rate.dart';
import 'platform/shell_worker.dart';
import 'platform/web_page.dart';
import 'preferences.dart';
import 'render_bridge.dart';
import 'router.dart';
import 'settings/app_language_report.dart';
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
    // What runs for as long as the app does is listened to, not watched: a
    // change of its state rebuilds only what shows it.
    // Records what happens for "Export diagnostics" (Settings → About).
    ref.listen(diagnosticsRecorderProvider, (_, _) {});
    // Keeps the hint socket open while the app runs.
    ref.listen(hintsProvider, (_, _) {});
    // Times the first content of each list (Settings → About).
    ref.listen(startupTimingsProvider, (_, _) {});
    // Remembers which machine each node ran on, so the drawer can still name
    // one that has gone offline, for a Gateway that does not list them (P77).
    ref.listen(seenNodesProvider, (_, _) {});
    // Keeps the native first-run marker active.
    ref.listen(firstRunSeenProvider, (_, _) {});
    // Rotates the device token when the app comes to the foreground.
    ref.listen(deviceLifetimeProvider, (_, _) {});
    // Follows notification taps, and tells the Kotlin background client
    // where the Gateway is (Android).
    ref.listen(notificationTapsProvider, (_, _) {});
    ref.listen(backgroundTargetProvider, (_, _) {});
    // Notifies what waits for the user while the window is not in front
    // (macOS).
    ref.listen(localNotificationsProvider, (_, _) {});
    // Keeps this browser's Web Push in step with the sign-in, the account and
    // "This is a shared computer" (the Web build).
    ref.listen(webPushProvider, (_, _) {});
    // Removes persisted Work drafts and the first-send journal at launch when
    // this browser is a shared computer.
    ref.listen(draftStorageProvider, (_, _) {});
    // What another tab of this browser chose about keeping data.
    ref.listen(otherTabsProvider, (_, _) {});
    final textScale = ref.watch(textScaleProvider);
    final motionPreference = ref.watch(motionPreferenceProvider);
    final haptics = ref.watch(hapticsProvider);
    final fontFamilyFallback = ref.watch(
      webCjkFontsProvider.select((state) => state.families),
    );
    return DraftKeeper(
      child: MaterialApp.router(
        debugShowCheckedModeBanner: false,
        onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
        routerConfig: ref.watch(routerProvider),
        theme: appTheme(
          Brightness.light,
          fontFamilyFallback: fontFamilyFallback,
        ),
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
          final language = languageOf(Localizations.localeOf(context));
          RenderL10n.language = language;
          final words = AppLocalizations.of(context);
          refusalWords = (code, message) => errorWords(words, code, message);
          final width = MediaQuery.widthOf(context);
          return ImeKeyGuard(
            child: _TextScaleMediaQuery(
              textScale: textScale,
              child: PircMotionScope(
                preference: motionPreference,
                child: PircHapticsScope(
                  enabled: haptics,
                  child: Theme(
                    data: withResponsiveAppBar(Theme.of(context), width),
                    child: _PageColour(
                      child: WebCjkFontsScope(
                        child: AppIconSync(
                          child: RefreshRateSync(
                            child: _WorkerLanguage(
                              language: language,
                              child: AppLanguageReport(
                                child: PairingSuccessFeedback(
                                  child: ConnectionFrame(child: child!),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Keeps the browser around the Web app in the theme's page colour: the page
/// behind it, and through [Title] the `theme-color` the browser's bars take.
class _PageColour extends ConsumerWidget {
  const _PageColour({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(webPageProvider);
    if (page == null) return child;
    final color = Theme.of(context).scaffoldBackgroundColor.withAlpha(255);
    final rgb = color.toARGB32() & 0xffffff;
    page.paint('#${rgb.toRadixString(16).padLeft(6, '0')}');
    return Title(
      title: AppLocalizations.of(context).appTitle,
      color: color,
      child: child,
    );
  }
}

/// Tells the Web build's service worker the language the app shows, for the
/// words of notifications, at start and when it changes.
class _WorkerLanguage extends ConsumerStatefulWidget {
  const _WorkerLanguage({required this.language, required this.child});

  final String language;
  final Widget child;

  @override
  ConsumerState<_WorkerLanguage> createState() => _WorkerLanguageState();
}

class _WorkerLanguageState extends ConsumerState<_WorkerLanguage> {
  @override
  void initState() {
    super.initState();
    _tell();
  }

  @override
  void didUpdateWidget(_WorkerLanguage old) {
    super.didUpdateWidget(old);
    if (old.language != widget.language) _tell();
  }

  void _tell() {
    final worker = ref.read(shellWorkerProvider);
    if (worker == null) return;
    // Without it the notifications stay in English.
    unawaited(worker.tellLanguage(widget.language).catchError((Object _) {}));
  }

  @override
  Widget build(BuildContext context) => widget.child;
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

class _PairingSuccessFeedbackState
    extends ConsumerState<PairingSuccessFeedback> {
  final _toast = PircToastController();

  @override
  void dispose() {
    _toast.dispose();
    super.dispose();
  }

  void _showPairingSuccess(String message) {
    if (!mounted) return;
    _toast.show(
      PircToastData(
        message: message,
        leading: const OnboardingAvatar(
          key: Key('pairing-success-avatar'),
          mood: OnboardingMood.success,
          diameter: 24,
        ),
        surfaceKey: const Key('pairing-success'),
        motionKey: const Key('pairing-success-motion'),
        messageKey: const Key('pairing-success-text'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    ref.listen(connectionProvider, (previous, next) {
      if (!(previous?.pairingSucceeded ?? false) && next.pairingSucceeded) {
        _showPairingSuccess(l10n.pairingSuccess);
      }
    });
    return PircToastHost(
      controller: _toast,
      copied: l10n.copied,
      child: widget.child,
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
  registerIconLicenses();
  registerPortedCodeNotices();
}
