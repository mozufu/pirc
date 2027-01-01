import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/app.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Hosts a first-run widget with the same localization, theme mode, text size
/// and motion scope wiring as [PircApp], so preference changes in the sheet
/// apply immediately in tests.
class FirstRunTestHost extends ConsumerWidget {
  const FirstRunTestHost({super.key, required this.toast, required this.home});

  final PircToastController toast;
  final Widget home;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textScale = ref.watch(textScaleProvider);
    final motion = ref.watch(motionPreferenceProvider);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: appTheme(Brightness.light),
      darkTheme: appTheme(Brightness.dark),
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
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            textScaler: textScale == 1.0
                ? media.textScaler
                : TextScaler.linear(media.textScaler.scale(1) * textScale),
          ),
          child: PircMotionScope(
            preference: motion,
            child: PircToastHost(controller: toast, child: child!),
          ),
        );
      },
      home: home,
    );
  }
}

Future<ProviderContainer> pumpFirstRunApp(
  WidgetTester tester,
  Widget home, {
  Size size = const Size(375, 812),
  Map<String, Object>? prefs,
  List overrides = const [],
  bool settle = true,
  bool disableAnimations = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  if (disableAnimations) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  SharedPreferences.setMockInitialValues(prefs ?? {});
  final shared = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    retry: noRetry,
    overrides: [
      sharedPreferencesProvider.overrideWithValue(shared),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  final toast = PircToastController();
  addTearDown(toast.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: FirstRunTestHost(toast: toast, home: home),
    ),
  );
  if (settle) await tester.pumpAndSettle();
  return container;
}
