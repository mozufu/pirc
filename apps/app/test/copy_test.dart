import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/copy.dart';
import 'package:pirc_ui/pirc_ui.dart';

void main() {
  for (final refused in [false, true]) {
    testWidgets(refused ? 'a refused copy says so' : 'a copy is confirmed', (
      tester,
    ) async {
      final copied = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          if (refused) throw PlatformException(code: 'REFUSED');
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final toast = PircToastController();
      addTearDown(toast.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: PircTheme.of(Brightness.light),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          builder: (context, child) =>
              PircToastHost(controller: toast, child: child!),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => copyText(context, 'Some words'),
                child: const Text('Press'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Press'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(copied, refused ? isEmpty : ['Some words']);
      expect(find.text('Copied'), refused ? findsNothing : findsOneWidget);
      expect(
        find.text('Could not copy'),
        refused ? findsOneWidget : findsNothing,
      );
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });
  }

  test('everything the app copies is confirmed', () {
    final direct = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File &&
            file.path.endsWith('.dart') &&
            file.readAsStringSync().contains('Clipboard.setData'))
          file.path,
    ];
    expect(direct, ['lib/src/copy.dart']);
  });
}
