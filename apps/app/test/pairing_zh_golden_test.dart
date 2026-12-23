@Tags(['golden'])
library;

import 'dart:io' as io;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/platform/links.dart';
import 'package:pirc_app/src/platform/scanner.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/fonts.dart';
import 'support/harness.dart';

const _address = 'https://gateway.test';
const _welcomeTitleZh = '歡迎使用 pirc';
const _welcomeStartZh = '開始使用';
const _welcomePreferencesZh = '語言與外觀';
const _pairingTitleZh = '配對這台裝置';
const _pairingScanZh = '掃描 QR 碼';
const _pairingManualZh = '手動輸入網址';
const _pairingHelpDeviceTokensZh = '裝置權杖與反向代理';
const _pairingHelpTroubleshootingZh = '疑難排解';
const _pairingHelpQuickstartZh = '快速開始：配對與第一個 pot';

/// Optional external directory for the full size/theme matrix; see
/// `first_run_golden_test.dart`. No repository golden is written there.
const _reviewDirKey = 'PIRC_GOLDEN_REVIEW_DIR';
final _reviewDir = io.Platform.environment[_reviewDirKey];

/// The localized permanent golden subset. The existing keyboard golden keeps
/// its original filename and matrix entry below.
const _permanentZhGoldens = <String>{
  'welcome_zh_375_light.png',
  'welcome_zh_375_dark.png',
  'welcome_preferences_zh_375_light.png',
  'welcome_preferences_zh_375_dark.png',
  'welcome_preferences_zh_tail_375_light.png',
  'welcome_preferences_zh_tail_375_dark.png',
  'pairing_zh_scanner_375_light.png',
  'pairing_zh_scanner_375_dark.png',
};

Future<ProviderContainer> _pumpZh(
  WidgetTester tester, {
  required Saved saved,
  required ThemeMode mode,
  required double width,
  double? height,
  FakeGateway? gateway,
  Scanner? scanner,
  AppLinks? links,
  double? textScale,
}) async {
  await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
  final container = await pumpApp(
    tester,
    gateway: gateway ?? FakeGateway(),
    saved: saved,
    width: width,
    height: height ?? goldenHeight(width),
    scanner: scanner,
    links: links,
    reduceMotion: true,
  );
  container.read(languageProvider.notifier).select('zh-TW');
  container.read(themeModeProvider.notifier).select(mode);
  if (textScale != null) {
    container.read(textScaleProvider.notifier).select(textScale);
  }
  await tester.pumpAndSettle();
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
  ThemeMode mode, {
  bool existing = false,
}) async {
  final legacy = name == 'pairing_zh_keyboard_large';
  final file = legacy
      ? '${name}_${mode.name}.png'
      : '${name}_${width.toInt()}_${mode.name}.png';
  final reviewDir = _reviewDir;
  if (reviewDir != null && reviewDir.isNotEmpty) {
    await _writeReviewPng(tester, io.File('$reviewDir/$file'));
    return;
  }
  if (!existing && !_permanentZhGoldens.contains(file)) return;
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$file'),
  );
}

Future<void> _scrollSheetTo(WidgetTester tester, String label) async {
  await tester.scrollUntilVisible(
    find.text(label),
    180,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final width in goldenWidths) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      final size = width.toInt();

      appTest('welcome zh $size ${mode.name}', (tester) async {
        await _pumpZh(tester, saved: Saved.fresh(), width: width, mode: mode);
        expect(find.text(_welcomeTitleZh), findsOneWidget);
        expect(find.text(_welcomeStartZh), findsOneWidget);
        expect(find.text(_welcomePreferencesZh), findsOneWidget);
        expect(
          find.byKey(const Key('welcome-start')).hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await _capture(tester, 'welcome_zh', width, mode);
      });

      appTest('welcome preferences zh $size ${mode.name}', (tester) async {
        await _pumpZh(tester, saved: Saved.fresh(), width: width, mode: mode);
        await tester.tap(find.byKey(const Key('welcome-preferences')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('welcome-preferences-sheet')),
          findsOneWidget,
        );
        expect(find.text('語言'), findsOneWidget);
        expect(find.text('外觀'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _capture(tester, 'welcome_preferences_zh', width, mode);
      });

      appTest('welcome preferences zh tail $size ${mode.name}', (tester) async {
        await _pumpZh(tester, saved: Saved.fresh(), width: width, mode: mode);
        await tester.tap(find.byKey(const Key('welcome-preferences')));
        await tester.pumpAndSettle();
        await _scrollSheetTo(tester, '關閉');
        expect(find.text('動態效果'), findsOneWidget);
        expect(find.text('減少'), findsOneWidget);
        expect(find.text('關閉').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _capture(tester, 'welcome_preferences_zh_tail', width, mode);
      });
    }
  }

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    appTest('pairing zh scanner 375 ${mode.name}', (tester) async {
      await _pumpZh(
        tester,
        saved: Saved.unpaired(),
        width: 375,
        mode: mode,
        scanner: FakeScanner(),
        links: FakeAppLinks(),
      );
      expect(find.text(_pairingTitleZh), findsOneWidget);
      expect(find.text(_pairingScanZh), findsOneWidget);
      expect(find.text(_pairingManualZh), findsOneWidget);
      expect(find.byKey(const Key('pairing-scan')), findsOneWidget);
      expect(find.byKey(const Key('pairing-manual-toggle')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _capture(tester, 'pairing_zh_scanner', 375, mode);
    });

    appTest('pairing zh help 375 ${mode.name}', (tester) async {
      await _pumpZh(
        tester,
        saved: Saved.unpaired(),
        width: 375,
        mode: mode,
        links: FakeAppLinks(),
      );
      await tester.tap(find.byKey(const Key('pairing-help')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pairing-help-sheet')), findsOneWidget);
      expect(find.text(_pairingHelpDeviceTokensZh), findsOneWidget);
      expect(find.text(_pairingHelpTroubleshootingZh), findsOneWidget);
      expect(find.text(_pairingHelpQuickstartZh), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _capture(tester, 'pairing_zh_help', 375, mode);
    });

    appTest('pairing zh keyboard large ${mode.name}', (tester) async {
      await _pumpZh(
        tester,
        saved: Saved.unpaired(),
        width: 375,
        height: 667,
        mode: mode,
        scanner: FakeScanner(),
        links: FakeAppLinks(),
        textScale: 1.3,
      );

      final field = find.byKey(const Key('pairing-v2-address'));
      if (field.hitTestable().evaluate().isEmpty) {
        final manual = find.byKey(const Key('pairing-manual-toggle'));
        if (manual.hitTestable().evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            manual,
            180,
            scrollable: find.byType(Scrollable).last,
          );
          await tester.pumpAndSettle();
        }
        await tester.tap(manual);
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

      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      addTearDown(tester.view.resetViewInsets);
      await tester.tap(field);
      await tester.enterText(field, _address);
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, _address);
      expect(find.text(_pairingTitleZh), findsOneWidget);
      final submit = find.byKey(const Key('pairing-v2-start'));
      expect(submit.hitTestable(), findsOneWidget);
      expect(tester.getRect(submit).bottom, lessThanOrEqualTo(667 - 280 + 1));
      expect(tester.takeException(), isNull);
      await _capture(
        tester,
        'pairing_zh_keyboard_large',
        375,
        mode,
        existing: true,
      );
    });
  }
}
