@Tags(['golden'])
library;

import 'dart:async';
import 'dart:io' as io;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/platform/links.dart';
import 'package:pirc_app/src/platform/scanner.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/chat_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

/// Stage 2b first-run onboarding, direct pairing and the first usable Chat
/// state. The English copy is the current catalog copy; these tests avoid
/// generated l10n getters so the scaffold can be reviewed before the
/// integrated commit adds the stage 2b implementation.
const _welcomeTitle = 'Welcome to pirc';
const _welcomeStart = 'Get started';
const _welcomePreferences = 'Language & appearance';
const _pairingManual = 'Enter the address manually';
const _pairingScan = 'Scan QR code';
const _pairingSuccess = 'Paired and connected';
const _pairingHelpIntro =
    'In a browser signed in to the Gateway, open Settings → Devices → Pair a '
    'phone: it shows the Gateway address as a QR code and as text. This '
    'device needs to reach that address on your private network.';
const _pairingHelpDeviceTokens = 'Device tokens and the reverse proxy';
const _pairingHelpTroubleshooting = 'Troubleshooting';
const _pairingHelpQuickstart = 'Quick start: pairing and first pot';
const _pairingErrorInvalid = 'This is not a pairing link.';
const _pairingErrorScan =
    'The scanner could not be opened. Try again, or type it in instead.';
const _firstPotTitle = 'Your first pot';
const _firstPotCreate = 'Create first pot';

const _pairLink = 'pirc://pair?url=https%3A%2F%2Fgateway.test&token=new-token';
const _wrongLink = 'https://gateway.test/pair';
const _address = 'https://gateway.test';

/// Optional external directory for the full size/theme matrix. When set, all
/// captured states are written there and no repository golden is compared, so
/// the wider review never adds screenshots to git.
const _reviewDirKey = 'PIRC_GOLDEN_REVIEW_DIR';
final _reviewDir = io.Platform.environment[_reviewDirKey];

/// The small permanent golden set for stage 2b. Other widths and states still
/// run their layout and behavior assertions, and can be reviewed through the
/// external directory above.
const _permanentGoldens = <String>{
  'welcome_375_light.png',
  'welcome_375_dark.png',
  'welcome_preferences_375_light.png',
  'welcome_preferences_375_dark.png',
  'welcome_preferences_tail_375_light.png',
  'welcome_preferences_tail_375_dark.png',
  'pairing_help_375_light.png',
  'pairing_help_375_dark.png',
  'pairing_help_fallback_375_light.png',
  'pairing_help_fallback_375_dark.png',
  'chat_first_pot_375_light.png',
  'chat_first_pot_375_dark.png',
  'pairing_scanner_375_light.png',
  'pairing_scanner_375_dark.png',
  'pairing_scanned_address_375_light.png',
  'pairing_scanned_address_375_dark.png',
  'pairing_link_375_light.png',
  'pairing_link_375_dark.png',
  'pairing_keyboard_large_375_light.png',
  'pairing_keyboard_large_375_dark.png',
  'pairing_success_375_light.png',
  'pairing_success_375_dark.png',
};

class _RefusingGateway extends FakeGateway {
  _RefusingGateway(this.status, this.code);

  final int status;
  final String code;

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    requests.add(request);
    return apiError(status, code);
  }
}

/// Holds the capabilities read after the pairing token is saved, so the
/// screen can be checked before the connection is actually online.
class _HoldConnectGateway extends FakeGateway {
  int capabilityReads = 0;
  final _release = Completer<void>();

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (request.method == 'GET' && request.path == '/api/capabilities') {
      requests.add(request);
      capabilityReads++;
      if (capabilityReads >= 2) await _release.future;
      return reply(200, capabilities);
    }
    return super.answer(request);
  }

  void release() => _release.complete();
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  required Saved saved,
  double width = 375,
  double? height,
  ThemeMode? mode,
  FakeGateway? gateway,
  Scanner? scanner,
  AppLinks? links,
  bool web = false,
  double textScale = 1.0,
  String? location,
  List overrides = const [],
}) async {
  // The Preferences sheet always shows the native name 繁體中文, so this
  // golden file uses the CJK font, like settings_general_golden_test.dart.
  await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
  final container = await pumpApp(
    tester,
    gateway: gateway ?? FakeGateway(),
    saved: saved,
    width: width,
    height: height ?? goldenHeight(width),
    location: location,
    scanner: scanner,
    links: links,
    web: web,
    reduceMotion: true,
    overrides: overrides,
  );
  if (mode != null) {
    container.read(themeModeProvider.notifier).select(mode);
  }
  if (textScale != 1.0) {
    container.read(textScaleProvider.notifier).select(textScale);
  }
  if (mode != null || textScale != 1.0) {
    await tester.pumpAndSettle();
  }
  return container;
}

Future<void> _writeReviewPng(WidgetTester tester, io.File file) async {
  final element = tester.element(find.byType(MaterialApp));
  final bytes = await tester.runAsync(() async {
    final image = await captureImage(element);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (data == null) throw StateError('Could not encode ${file.path}');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
    return data.lengthInBytes;
  });
  expect(bytes, greaterThan(0));
}

Future<void> _capture(
  WidgetTester tester,
  String name,
  double width,
  ThemeMode mode,
) async {
  final file = '${name}_${width.toInt()}_${mode.name}.png';
  final reviewDir = _reviewDir;
  if (reviewDir != null && reviewDir.isNotEmpty) {
    await _writeReviewPng(tester, io.File('$reviewDir/$file'));
    return;
  }
  if (!_permanentGoldens.contains(file)) return;
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$file'),
  );
}

void _goldens(
  String name,
  Future<void> Function(WidgetTester tester, double width, ThemeMode mode)
  body, {
  List<double> widths = goldenWidths,
}) {
  for (final width in widths) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      appTest('$name ${width.toInt()} ${mode.name}', (tester) async {
        await body(tester, width, mode);
      });
    }
  }
}

Future<void> _expandManualEntry(
  WidgetTester tester, {
  String label = _pairingManual,
}) async {
  final field = find.byKey(const Key('pairing-v2-address'));
  if (field.hitTestable().evaluate().isEmpty) {
    final controls = find.text(label);
    expect(controls, findsWidgets);
    final control = controls.last;
    if (control.hitTestable().evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        control,
        180,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
    }
    await tester.tap(control);
    await tester.pumpAndSettle();
  }
  if (field.hitTestable().evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      field,
      180,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
  }
  expect(field.hitTestable(), findsOneWidget);
}

Future<void> _tapSheetChoice(WidgetTester tester, String label) async {
  final choice = find.text(label);
  if (choice.hitTestable().evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      choice,
      180,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
  }
  await tester.tap(choice);
  await tester.pumpAndSettle();
}

Future<void> _scrollSheetTo(WidgetTester tester, String label) async {
  await tester.scrollUntilVisible(
    find.text(label),
    180,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.pumpAndSettle();
}

String _path(ProviderContainer container) =>
    container.read(routerProvider).state.uri.path;

void main() {
  _goldens('welcome', (tester, width, mode) async {
    await _pump(tester, saved: Saved.fresh(), width: width, mode: mode);
    expect(find.text(_welcomeTitle), findsOneWidget);
    expect(find.text(_welcomeStart), findsOneWidget);
    expect(find.text(_welcomePreferences), findsOneWidget);
    expect(
      find.byKey(const Key('welcome-start')).hitTestable(),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('welcome-preferences')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await _capture(tester, 'welcome', width, mode);
  });

  _goldens('welcome_preferences', (tester, width, mode) async {
    await _pump(tester, saved: Saved.fresh(), width: width, mode: mode);
    await tester.tap(find.text(_welcomePreferences));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('welcome-preferences-sheet')), findsOneWidget);
    expect(find.text('Language'), findsOneWidget);
    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('Text size'), findsOneWidget);
    expect(find.text('Motion effects'), findsOneWidget);
    expect(find.text('Default'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'welcome_preferences', width, mode);
  });

  _goldens('welcome_preferences_tail', (tester, width, mode) async {
    await _pump(tester, saved: Saved.fresh(), width: width, mode: mode);
    await tester.tap(find.text(_welcomePreferences));
    await tester.pumpAndSettle();
    await _scrollSheetTo(tester, 'Off');
    expect(find.text('Motion effects'), findsOneWidget);
    expect(find.text('Reduced'), findsOneWidget);
    expect(find.text('Off').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'welcome_preferences_tail', width, mode);
  });

  appTest('preferences apply immediately, persist and close before Back', (
    tester,
  ) async {
    final container = await _pump(
      tester,
      saved: Saved.fresh(),
      width: 375,
      height: 812,
    );
    await tester.tap(find.text(_welcomePreferences));
    await tester.pumpAndSettle();

    // Switch language first, then choose the translated labels from top to
    // bottom so the sheet only needs to scroll downward.
    await _tapSheetChoice(tester, '繁體中文');
    await _tapSheetChoice(tester, '深色');
    await _tapSheetChoice(tester, '更大');
    await _tapSheetChoice(tester, '減少');

    expect(container.read(themeModeProvider), ThemeMode.dark);
    expect(container.read(textScaleProvider), 1.3);
    expect(
      container.read(motionPreferenceProvider),
      PircMotionPreference.reduced,
    );
    expect(container.read(languageProvider), 'zh-TW');

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(PrefKeys.appearance), 'dark');
    expect(prefs.getDouble(PrefKeys.textScale), 1.3);
    expect(prefs.getString(PrefKeys.motion), 'reduced');
    expect(prefs.getString(PrefKeys.language), 'zh-TW');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    // Back closes the sheet first; the translated welcome remains.
    expect(find.text('歡迎使用 pirc'), findsOneWidget);
    expect(find.text('開始使用'), findsOneWidget);
    expect(find.text('配對這台裝置'), findsNothing);
  });

  _goldens('pairing_scanner', (tester, width, mode) async {
    await _pump(
      tester,
      saved: Saved.unpaired(),
      width: width,
      mode: mode,
      scanner: FakeScanner(),
      links: FakeAppLinks(),
    );
    expect(find.text('Pair this device'), findsOneWidget);
    expect(find.text(_pairingScan), findsOneWidget);
    expect(find.text(_pairingManual), findsOneWidget);
    expect(
      find.byKey(const Key('pairing-v2-address')).hitTestable(),
      findsNothing,
    );
    expect(find.byKey(const Key('pairing-body')), findsNothing);
    expect(find.byKey(const Key('pairing-scan')), findsOneWidget);
    expect(find.byKey(const Key('pairing-help')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'pairing_scanner', width, mode);
  });

  _goldens('pairing_manual', (tester, width, mode) async {
    await _pump(
      tester,
      saved: Saved.unpaired(),
      width: width,
      mode: mode,
      links: FakeAppLinks(),
    );
    expect(
      find.byKey(const Key('pairing-v2-address')).hitTestable(),
      findsOneWidget,
    );
    expect(find.byKey(const Key('pairing-body')), findsOneWidget);
    expect(find.text(_pairingScan), findsNothing);
    expect(find.byKey(const Key('pairing-v2-start')), findsOneWidget);
    expect(find.byKey(const Key('pairing-help')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'pairing_manual', width, mode);
  });

  _goldens('pairing_link', (tester, width, mode) async {
    await _pump(
      tester,
      saved: Saved.unpaired(),
      width: width,
      mode: mode,
      scanner: FakeScanner(),
      links: FakeAppLinks(),
    );
    await openPairingLink(tester);
    expect(find.byKey(const Key('pairing-link')).hitTestable(), findsOneWidget);
    expect(find.byKey(const Key('pairing-submit')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'pairing_link', width, mode);
  });

  _goldens('pairing_scanned_address', (tester, width, mode) async {
    final gateway = FakeGateway();
    await _pump(
      tester,
      gateway: gateway,
      saved: Saved.unpaired(),
      width: width,
      mode: mode,
      scanner: FakeScanner(['https://gateway.test']),
      links: FakeAppLinks(),
    );
    await tester.tap(find.byKey(const Key('pairing-scan')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('pairing-v2-address')).hitTestable(),
      findsOneWidget,
    );
    expect(find.byKey(const Key('pairing-v2-start')), findsOneWidget);
    expect(gateway.requests, isEmpty);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'pairing_scanned_address', width, mode);
  });

  _goldens('pairing_help', (tester, width, mode) async {
    await _pump(
      tester,
      saved: Saved.unpaired(),
      width: width,
      mode: mode,
      links: FakeAppLinks(),
    );
    await tester.tap(find.byKey(const Key('pairing-help')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pairing-help-sheet')), findsOneWidget);
    expect(find.text(_pairingHelpIntro), findsOneWidget);
    expect(find.text(_pairingHelpDeviceTokens), findsOneWidget);
    expect(find.text(_pairingHelpTroubleshooting), findsOneWidget);
    expect(find.text(_pairingHelpQuickstart), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'pairing_help', width, mode);
  });

  _goldens('pairing_help_fallback', (tester, width, mode) async {
    await _pump(
      tester,
      saved: Saved.unpaired(),
      width: width,
      mode: mode,
      links: FakeAppLinks(browserFails: true),
    );
    await tester.tap(find.byKey(const Key('pairing-help')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pairing-help-troubleshooting')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pairing-help-copy-sheet')), findsOneWidget);
    expect(
      tester
          .widget<SelectableText>(find.byKey(const Key('pairing-help-address')))
          .data,
      'https://github.com/mozufu/pirc/blob/main/docs/deploy/'
      'troubleshooting.md',
    );
    expect(find.byKey(const Key('pairing-help-copy')), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'pairing_help_fallback', width, mode);
  }, widths: [375]);

  _goldens('pairing_error_invalid', (tester, width, mode) async {
    final gateway = FakeGateway();
    final saved = Saved.unpaired();
    await _pump(
      tester,
      gateway: gateway,
      saved: saved,
      width: width,
      mode: mode,
      links: FakeAppLinks(),
    );
    await openPairingLink(tester);
    final field = find.byKey(const Key('pairing-link'));
    await tester.enterText(field, _wrongLink);
    await tester.pump();
    await tester.tap(find.byKey(const Key('pairing-submit')));
    await tester.pumpAndSettle();
    expect(find.text(_pairingErrorInvalid), findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, _wrongLink);
    expect(saved.secrets.values, isEmpty);
    expect(gateway.requests, isEmpty);
    await _capture(tester, 'pairing_error_invalid', width, mode);
  }, widths: [375]);

  _goldens('pairing_error_refused', (tester, width, mode) async {
    final saved = Saved.unpaired();
    await _pump(
      tester,
      gateway: _RefusingGateway(401, 'unauthenticated'),
      saved: saved,
      width: width,
      mode: mode,
      links: FakeAppLinks(),
    );
    await openPairingLink(tester);
    final field = find.byKey(const Key('pairing-link'));
    await tester.enterText(field, _pairLink);
    await tester.pump();
    await tester.tap(find.byKey(const Key('pairing-submit')));
    await tester.pumpAndSettle();
    expect(
      find.text('The Gateway did not accept this link. Create a new one.'),
      findsOneWidget,
    );
    expect(tester.widget<TextField>(field).controller!.text, _pairLink);
    expect(saved.secrets.values, isEmpty);
    await _capture(tester, 'pairing_error_refused', width, mode);
  }, widths: [375]);

  _goldens('pairing_error_scan', (tester, width, mode) async {
    final scanner = FakeScanner([const ScanFailure('SCAN')]);
    await _pump(
      tester,
      saved: Saved.unpaired(),
      width: width,
      mode: mode,
      scanner: scanner,
      links: FakeAppLinks(),
    );
    await tester.tap(find.byKey(const Key('pairing-scan')));
    await tester.pumpAndSettle();
    expect(scanner.scans, 1);
    expect(find.text(_pairingErrorScan), findsOneWidget);
    expect(find.byKey(const Key('pairing-scan')).hitTestable(), findsOneWidget);
    expect(
      find.byKey(const Key('pairing-v2-start')).hitTestable(),
      findsNothing,
    );
    expect(
      find.byKey(const Key('pairing-manual-toggle')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await _capture(tester, 'pairing_error_scan', width, mode);
  }, widths: [375]);

  _goldens('pairing_scanned', (tester, width, mode) async {
    final gateway = FakeGateway();
    final saved = Saved.unpaired();
    final scanner = FakeScanner([_pairLink]);
    await _pump(
      tester,
      gateway: gateway,
      saved: saved,
      width: width,
      mode: mode,
      scanner: scanner,
      links: FakeAppLinks(),
    );
    await tester.tap(find.byKey(const Key('pairing-scan')));
    await tester.pumpAndSettle();
    expect(scanner.scans, 1);
    expect(find.textContaining('was scanned'), findsOneWidget);
    expect(find.byKey(const Key('pairing-submit')), findsOneWidget);
    expect(find.byKey(const Key('pairing-link')).hitTestable(), findsNothing);
    expect(saved.secrets.values, isEmpty);
    expect(gateway.requests, isEmpty);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'pairing_scanned', width, mode);
  }, widths: [375]);

  _goldens('pairing_keyboard_large', (tester, width, mode) async {
    await _pump(
      tester,
      saved: Saved.unpaired(),
      width: width,
      height: 667,
      mode: mode,
      scanner: FakeScanner(),
      links: FakeAppLinks(),
      textScale: 1.3,
    );
    await _expandManualEntry(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.resetViewInsets);
    final field = find.byKey(const Key('pairing-v2-address'));
    await tester.tap(field);
    await tester.enterText(field, _address);
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    final textField = tester.widget<TextField>(field);
    expect(textField.controller!.text, _address);
    expect(field.hitTestable(), findsOneWidget);
    final rect = tester.getRect(field);
    expect(rect.bottom, lessThanOrEqualTo(667 - 280 + 1));
    final submit = find.byKey(const Key('pairing-v2-start'));
    expect(submit.hitTestable(), findsOneWidget);
    expect(tester.getRect(submit).bottom, lessThanOrEqualTo(667 - 280 + 1));
    expect(tester.takeException(), isNull);
    await _capture(tester, 'pairing_keyboard_large', width, mode);
  }, widths: [375]);

  _goldens('pairing_narrow', (tester, width, mode) async {
    await _pump(
      tester,
      saved: Saved.unpaired(),
      width: width,
      height: 568,
      mode: mode,
      scanner: FakeScanner(),
      links: FakeAppLinks(),
      textScale: 1.3,
    );
    expect(find.text('Pair this device'), findsOneWidget);
    expect(find.text(_pairingScan), findsOneWidget);
    expect(find.text(_pairingManual), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'pairing_narrow', width, mode);
  }, widths: [320]);

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    appTest('pairing resize 700 ${mode.name}', (tester) async {
      await _pump(
        tester,
        saved: Saved.unpaired(),
        width: 375,
        height: 667,
        mode: mode,
        scanner: FakeScanner(),
        links: FakeAppLinks(),
      );
      await _expandManualEntry(tester);
      final field = find.byKey(const Key('pairing-v2-address'));
      await tester.enterText(field, _address);
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();

      tester.view.physicalSize = const Size(700, 900);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, _address);
      expect(field.hitTestable(), findsOneWidget);

      tester.view.physicalSize = const Size(320, 568);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, _address);

      tester.view.physicalSize = const Size(700, 900);
      await tester.pumpAndSettle();
      await _capture(tester, 'pairing_resize', 700, mode);
    });
  }

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    appTest('pairing success ${mode.name}', (tester) async {
      final gateway = _HoldConnectGateway();
      WorkFixture().install(gateway);
      final saved = Saved.unpaired();
      final container = await _pump(
        tester,
        gateway: gateway,
        saved: saved,
        width: 375,
        height: 812,
        mode: mode,
        links: FakeAppLinks(),
      );
      container.read(startTabProvider.notifier).select('/work');
      await tester.pumpAndSettle();

      await openPairingLink(tester);
      final field = find.byKey(const Key('pairing-link'));
      await tester.enterText(field, _pairLink);
      await tester.pump();
      await tester.tap(find.byKey(const Key('pairing-submit')));
      for (var i = 0; i < 20; i++) {
        if (container.read(connectionProvider).phase ==
            ConnectionPhase.connecting) {
          break;
        }
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(saved.secrets.values[deviceTokenKey], 'new-token');
      expect(
        container.read(connectionProvider).phase,
        ConnectionPhase.connecting,
      );
      expect(container.read(pairingSuccessProvider), isFalse);
      expect(find.text(_pairingSuccess), findsNothing);
      expect(_path(container), '/pair');
      // Saving credentials alone must not produce the success crescent.
      await tester.pumpAndSettle();
      expect(find.byType(PircPotAvatar), findsOneWidget);
      expect(
        tester
            .widget<PircPotAvatar>(find.byType(PircPotAvatar))
            .presentation
            .mood,
        PotMood.thinking,
      );
      await _capture(tester, 'pairing_connecting', 375, mode);

      gateway.release();
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      expect(container.read(pairingSuccessProvider), isTrue);
      expect(find.text('Pair this device'), findsNothing);
      // Success returns to the configured tab rather than forcing Chat.
      expect(_path(container), '/work');
      expect(find.text('Work'), findsWidgets);
      expect(find.byKey(const Key('pairing-success')), findsOneWidget);
      expect(find.text(_pairingSuccess), findsOneWidget);
      final successFace = find.descendant(
        of: find.byKey(const Key('pairing-success')),
        matching: find.byType(PircPotAvatar),
      );
      expect(successFace, findsOneWidget);
      expect(
        tester.widget<PircPotAvatar>(successFace).presentation.mood,
        PotMood.done,
      );
      // The compact bottom tabs stay clear of the toast.
      expect(
        tester.getRect(find.byKey(const Key('pairing-success'))).bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(NavigationBar)).top),
      );
      await _capture(tester, 'pairing_success', 375, mode);

      // The success feedback is one-shot.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pairing-success')), findsNothing);
      expect(find.text(_pairingSuccess), findsNothing);
    });
  }

  _goldens('chat_first_pot', (tester, width, mode) async {
    final fixture = ChatFixture()
      ..pots.clear()
      ..threads.clear();
    await _pump(
      tester,
      gateway: fixture.install(),
      saved: Saved(),
      width: width,
      mode: mode,
      location: '/chat',
    );
    expect(find.text(_firstPotTitle), findsOneWidget);
    expect(find.text(_firstPotCreate), findsOneWidget);
    expect(find.text('No pots or groups yet'), findsNothing);
    expect(find.byKey(const ValueKey('first-pot-empty')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('first-pot-create')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await _capture(tester, 'chat_first_pot', width, mode);

    await tester.tap(find.text(_firstPotCreate));
    await tester.pumpAndSettle();
    expect(find.textContaining('Look and personality'), findsOneWidget);
  });
}
