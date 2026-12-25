// Settings → About and updates → Diagnostics: export, its failure, clearing
// and the empty state.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/diagnostics/diagnostic_saver.dart';
import 'package:pirc_app/src/diagnostics/diagnostics.dart';
import 'package:pirc_app/src/platform/files.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';

Future<ProviderContainer> _open(
  WidgetTester tester, {
  FakeFilesPlatform? files,
  double width = 375,
  List overrides = const [],
  Saved? saved,
}) async {
  final container = await pumpApp(
    tester,
    gateway: FakeGateway(),
    width: width,
    location: '/settings/about',
    files: files,
    overrides: overrides,
    saved: saved,
  );
  await tester.scrollUntilVisible(
    find.byKey(const Key('diagnostics-clear')),
    200,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.pumpAndSettle();
  return container;
}

GroupedRow _row(WidgetTester tester, String key) =>
    tester.widget<GroupedRow>(find.byKey(Key(key)));

void main() {
  appTest('saves one file through the save picker', (tester) async {
    final files = FakeFilesPlatform();
    await _open(tester, files: files);
    await tester.tap(find.byKey(const Key('diagnostics-export')));
    await tester.pumpAndSettle();

    final (name, mimeType, bytes) = files.saved.single;
    expect(name, matches(RegExp(r'^pirc-diagnostics-\d{8}-\d{6}\.jsonl$')));
    expect(mimeType, 'application/octet-stream');
    final lines = const LineSplitter().convert(utf8.decode(bytes));
    expect((jsonDecode(lines.first) as Map)['type'], 'header');
    expect([
      for (final line in lines.skip(1)) (jsonDecode(line) as Map)['type'],
    ], contains('app_started'));
    expect(find.text('Saved $name'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    await disposeApp(tester);
  });

  appTest('a cancelled picker says nothing', (tester) async {
    final files = FakeFilesPlatform()..saves.add(null);
    await _open(tester, files: files);
    await tester.tap(find.byKey(const Key('diagnostics-export')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Saved'), findsNothing);
    expect(find.byKey(const ValueKey('diagnostics-error')), findsNothing);
    await disposeApp(tester);
  });

  appTest('a failed save is shown and can be tried again', (tester) async {
    final files = FakeFilesPlatform()
      ..saves.add(const FilesFailure(FilesError.files));
    await _open(tester, files: files);
    await tester.tap(find.byKey(const Key('diagnostics-export')));
    await tester.pumpAndSettle();
    expect(find.text('Could not save the file.'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('diagnostics-retry')));
    await tester.pumpAndSettle();
    expect(find.text('Could not save the file.'), findsNothing);
    expect(files.saved, hasLength(1));
    await tester.pump(const Duration(seconds: 10));
    await disposeApp(tester);
  });

  appTest('without a save picker it goes to the share sheet or download', (
    tester,
  ) async {
    final exports = <String>[];
    await _open(
      tester,
      overrides: [
        diagnosticSaverProvider.overrideWithValue((export, {origin}) async {
          exports.add(export.name);
          return const DiagnosticSaveResult();
        }),
      ],
    );
    await tester.tap(find.byKey(const Key('diagnostics-export')));
    await tester.pumpAndSettle();
    expect(exports, hasLength(1));
    expect(find.textContaining('Saved'), findsNothing);
    await disposeApp(tester);
  });

  appTest('clear asks first, then leaves the empty state', (tester) async {
    final container = await _open(tester);
    final record = container.read(diagnosticsProvider).record;
    await tester.tap(find.byKey(const Key('diagnostics-clear')));
    await tester.pumpAndSettle();
    expect(find.text('Clear diagnostics?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(record.events, isNotEmpty);

    await tester.tap(find.byKey(const Key('diagnostics-clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('diagnostics-clear-confirm')));
    await tester.pumpAndSettle();
    expect(record.events, isEmpty);
    expect(find.byKey(const Key('diagnostics-empty')), findsOneWidget);
    expect(_row(tester, 'diagnostics-export').enabled, isFalse);
    expect(_row(tester, 'diagnostics-clear').enabled, isFalse);
    await disposeApp(tester);
  });

  appTest('fits 200% text, the confirmation open too', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _open(tester);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const Key('diagnostics-clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('diagnostics-clear')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('diagnostics-clear-confirm')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await disposeApp(tester);
  });

  appTest('the Chinese page', (tester) async {
    await _open(
      tester,
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.language: 'zh-TW',
        },
      ),
    );
    expect(find.text('匯出診斷紀錄'), findsOneWidget);
    await disposeApp(tester);
  });
}
