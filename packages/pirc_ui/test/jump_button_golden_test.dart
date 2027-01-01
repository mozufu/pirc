@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/fonts.dart';

void main() {
  setUpAll(loadGoldenFonts);

  for (final brightness in Brightness.values) {
    testWidgets('jump buttons, ${brightness.name}', (tester) async {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(375 * 2, 340 * 2);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: PircTheme.of(brightness),
          home: Scaffold(
            body: Column(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                for (final (count, notice) in [
                  (0, null),
                  (3, null),
                  (128, null),
                  (2, 'A question waits for you'),
                ])
                  Center(
                    child: PircJumpButton(
                      visible: true,
                      count: count,
                      notice: notice,
                      label: 'Go to the newest message',
                      onPressed: () {},
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/jump_button_${brightness.name}.png'),
      );
    });
  }
}
