import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:pirc_ui/src/hardware_typing.dart';

void main() {
  late FocusNode field;

  setUp(() {
    HardwareTyping.reset();
    field = FocusNode();
  });
  tearDown(() {
    HardwareTyping.reset();
    field.dispose();
  });

  Future<void> pump(
    WidgetTester tester, {
    TargetPlatform platform = TargetPlatform.android,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 760);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: PircTheme.of(Brightness.light).copyWith(platform: platform),
        home: Scaffold(
          body: Column(
            children: [
              PircMessageActions(
                onCopyWhole: () {},
                copyWholeLabel: 'Copy whole message',
                child: const SizedBox(height: 60, child: Text('A message')),
              ),
              // A computer would leave the field at a click outside it.
              TextField(focusNode: field, onTapOutside: (_) {}),
            ],
          ),
        ),
      ),
    );
  }

  void keyboard(WidgetTester tester, {required bool shown}) =>
      tester.view.viewInsets = FakeViewPadding(bottom: shown ? 300 : 0);

  Future<void> openAndClose(WidgetTester tester, {bool mouse = false}) async {
    final at = tester.getCenter(find.text('A message'));
    if (mouse) {
      await tester.tapAt(
        at,
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
    } else {
      await tester.longPressAt(at);
    }
    await tester.pumpAndSettle();
    expect(find.text('Copy whole message'), findsOneWidget);
    await tester.tapAt(const Offset(200, 740));
    await tester.pumpAndSettle();
    expect(find.text('Copy whole message'), findsNothing);
  }

  testWidgets('a keyboard on the screen comes back', (tester) async {
    await pump(tester);
    await tester.showKeyboard(find.byType(TextField));
    keyboard(tester, shown: true);
    await tester.pump();
    await openAndClose(tester);
    expect(field.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('a keyboard that was put away stays away', (tester) async {
    await pump(tester);
    await tester.showKeyboard(find.byType(TextField));
    keyboard(tester, shown: true);
    await tester.pump();
    // The user puts it away; the field keeps the focus.
    tester.testTextInput.hide();
    keyboard(tester, shown: false);
    await tester.pump();
    expect(field.hasFocus, isTrue);
    await openAndClose(tester);
    expect(field.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
    // Also after an action of the menu.
    await tester.longPressAt(tester.getCenter(find.text('A message')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy whole message'));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('with a real keyboard the focus returns', (tester) async {
    await pump(tester);
    field.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await openAndClose(tester);
    expect(field.hasFocus, isTrue);
  });

  testWidgets('on a computer the focus returns', (tester) async {
    await pump(tester, platform: TargetPlatform.macOS);
    field.requestFocus();
    await tester.pump();
    await openAndClose(tester, mouse: true);
    expect(field.hasFocus, isTrue);
    await openAndClose(tester);
    expect(field.hasFocus, isTrue);
  });
}
