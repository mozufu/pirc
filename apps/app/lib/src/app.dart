import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../l10n/app_localizations.dart';
import 'connection/connection_screens.dart';
import 'connection/hints.dart';
import 'connection/pairing.dart';
import 'connection/rotation.dart';
import 'document_host.dart' if (dart.library.io) 'document_host_io.dart';
import 'first_run/first_run.dart';
import 'notifications/notification_open.dart';
import 'platform/app_icon.dart';
import 'preferences.dart';
import 'render_bridge.dart';
import 'router.dart';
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
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            textScaler: textScale == 1.0
                ? media.textScaler
                : TextScaler.linear(media.textScaler.scale(1) * textScale),
          ),
          child: PircMotionScope(
            preference: motionPreference,
            child: Theme(
              data: withResponsiveAppBar(Theme.of(context), media.size.width),
              child: WebCjkFontsScope(
                child: AppIconSync(child: ConnectionFrame(child: child!)),
              ),
            ),
          ),
        );
      },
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
