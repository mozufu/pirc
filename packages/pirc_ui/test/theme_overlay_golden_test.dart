@Tags(['golden'])
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/fonts.dart';

ThemeData _responsiveTheme(Brightness brightness, double width) {
  final theme = PircTheme.of(brightness);
  final snackWidth = math.min(
    PircSize.snackbarWidth,
    math.max(0.0, width - 2 * PircSpacing.gutterPhone),
  );
  return theme.copyWith(
    snackBarTheme: theme.snackBarTheme.copyWith(width: snackWidth),
  );
}

const _dialogTitle = 'Delete this pot and keep its saved conversations?';
const _dialogBody =
    'Tester keeps coordinator instructions, saved memory notes and its '
    'recent work history. Deleting the pot stops new work immediately; '
    'existing conversations stay readable, and any handoff items are '
    'returned to you before the pot is removed.';
const _snackText =
    'Saved. The new settings are now active on every device signed in to '
    'this Gateway.';

Future<void> _pumpScene(
  WidgetTester tester, {
  required Brightness brightness,
  required Size size,
  required Widget home,
  double keyboard = 0,
}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = size * 2;
  addTearDown(tester.view.reset);
  final colors = PircTheme.colors(brightness);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: _responsiveTheme(brightness, size.width),
      builder: (context, child) => MediaQuery(
        data: MediaQueryData(
          size: size,
          devicePixelRatio: 2,
          padding: const EdgeInsets.only(top: 24),
          viewPadding: const EdgeInsets.only(top: 24),
          viewInsets: EdgeInsets.only(bottom: keyboard),
          disableAnimations: true,
        ),
        child: PircMotionScope(
          preference: PircMotionPreference.reduced,
          child: Stack(
            fit: StackFit.expand,
            children: [
              child!,
              if (keyboard > 0)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: keyboard,
                  child: ColoredBox(
                    color: colors['surface.subtle']!,
                    child: Center(
                      child: Icon(
                        LucideIcons.keyboard,
                        size: 32,
                        color: colors['text.faint'],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      home: home,
    ),
  );
}

Widget _backdrop(BuildContext context, {String title = 'Settings'}) {
  final colors = PircColorTokens.of(context);
  Widget row(String title, String subtitle) => GroupedRow(
    title: title,
    subtitle: subtitle,
    trailing: Icon(
      LucideIcons.chevronRight,
      size: PircSize.iconInline,
      color: colors['text.faint'],
    ),
    onTap: () {},
  );
  return Scaffold(
    appBar: AppBar(title: Text(title)),
    body: Builder(
      builder: (context) => ListView(
        padding: const EdgeInsets.only(bottom: PircSpacing.stackXl),
        children: [
          const GroupLabel('Account'),
          GroupedList(
            children: [
              row('Profile', 'Name and picture'),
              row('Language', 'English'),
            ],
          ),
          const GroupLabel('Appearance'),
          GroupedList(
            children: [
              row('Theme', 'Follow system'),
              row('Motion effects', 'Reduced'),
            ],
          ),
        ],
      ),
    ),
  );
}

void _useKeyboardFocus() {
  final previous = FocusManager.instance.highlightStrategy;
  FocusManager.instance.highlightStrategy =
      FocusHighlightStrategy.alwaysTraditional;
  addTearDown(() => FocusManager.instance.highlightStrategy = previous);
}

Future<void> _showDialogScene(
  WidgetTester tester, {
  required Brightness brightness,
  required Size size,
  required String golden,
  FocusNode? confirmFocus,
}) async {
  await _pumpScene(
    tester,
    brightness: brightness,
    size: size,
    home: Builder(builder: (context) => _backdrop(context)),
  );
  final context = tester.element(find.byType(Scaffold));
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text(_dialogTitle),
        content: const Text(_dialogBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            focusNode: confirmFocus,
            style: dangerButtonStyle(context),
            onPressed: () => Navigator.pop(context),
            child: const Text('Delete pot'),
          ),
        ],
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.text(_dialogTitle), findsOneWidget);
  expect(tester.takeException(), isNull);
  if (confirmFocus != null) {
    confirmFocus.requestFocus();
    await tester.pumpAndSettle();
    expect(confirmFocus.hasFocus, isTrue);
    expect(find.bySemanticsLabel('Delete pot'), findsOneWidget);
    final buttonMaterial = tester.widget<Material>(
      find
          .descendant(
            of: find.widgetWithText(FilledButton, 'Delete pot'),
            matching: find.byType(Material),
          )
          .first,
    );
    final focusedShape = buttonMaterial.shape! as StadiumBorder;
    expect(
      focusedShape.side,
      BorderSide(
        color: PircTheme.colors(brightness)['accent.default']!,
        width: PircSize.strokeFocus,
      ),
    );
  }
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$golden.png'),
  );
}

Future<void> _showSheetScene(
  WidgetTester tester, {
  required Brightness brightness,
  required Size size,
  required String golden,
  double keyboard = 0,
  FocusNode? confirmFocus,
}) async {
  await _pumpScene(
    tester,
    brightness: brightness,
    size: size,
    keyboard: keyboard,
    home: Builder(builder: (context) => _backdrop(context)),
  );
  final context = tester.element(find.byType(Scaffold));
  unawaited(
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        final colors = PircColorTokens.of(context);
        final text = Theme.of(context).textTheme;
        return SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.8,
              ),
              child: ColoredBox(
                color: colors['surface.grouped'],
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        PircSpacing.gutterPhone,
                        0,
                        PircSpacing.gutterPhone,
                        PircSpacing.stackSm,
                      ),
                      child: Text('Reader model', style: text.titleLarge),
                    ),
                    GroupedList(
                      children: [
                        RadioRow(
                          title: 'Use the default model',
                          subtitle: 'Follows your Gateway setting',
                          selected: true,
                          onTap: () {},
                        ),
                        RadioRow(
                          title: 'Claude Sonnet',
                          subtitle: 'anthropic · fast for summaries',
                          selected: false,
                          onTap: () {},
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        PircSpacing.gutterPhone,
                        PircSpacing.stackMd,
                        PircSpacing.gutterPhone,
                        PircSpacing.stackSm,
                      ),
                      child: Row(
                        spacing: PircSpacing.stackSm,
                        children: [
                          Expanded(
                            child: FilledButton(
                              style: plainButtonStyle(context),
                              onPressed: () {},
                              child: const Text('Cancel'),
                            ),
                          ),
                          Expanded(
                            child: FilledButton(
                              focusNode: confirmFocus,
                              style: inkButtonStyle(context),
                              onPressed: () {},
                              child: const Text('Save'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
  await tester.pumpAndSettle();
  expect(find.text('Reader model'), findsOneWidget);
  expect(
    Theme.of(
      tester.element(find.text('Reader model')),
    ).bottomSheetTheme.showDragHandle,
    isTrue,
  );
  expect(find.byType(BottomSheet), findsOneWidget);
  if (keyboard > 0) {
    final contentBottom = tester
        .getRect(find.widgetWithText(FilledButton, 'Save'))
        .bottom;
    expect(contentBottom, lessThanOrEqualTo(size.height - keyboard));
  }
  if (confirmFocus != null) {
    confirmFocus.requestFocus();
    await tester.pumpAndSettle();
    expect(confirmFocus.hasFocus, isTrue);
    expect(find.bySemanticsLabel('Save'), findsOneWidget);
    final buttonMaterial = tester.widget<Material>(
      find
          .descendant(
            of: find.widgetWithText(FilledButton, 'Save'),
            matching: find.byType(Material),
          )
          .first,
    );
    final focusedShape = buttonMaterial.shape! as StadiumBorder;
    expect(
      focusedShape.side,
      BorderSide(
        color: PircTheme.colors(brightness)['accent.default']!,
        width: PircSize.strokeFocus,
      ),
    );
  }
  expect(tester.takeException(), isNull);
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$golden.png'),
  );
}

Future<void> _snackScene(
  WidgetTester tester, {
  required Brightness brightness,
  required Size size,
  required String golden,
}) async {
  await _pumpScene(
    tester,
    brightness: brightness,
    size: size,
    home: Builder(builder: (context) => _backdrop(context)),
  );
  final context = tester.element(find.byType(Scaffold));
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(const SnackBar(content: Text(_snackText)));
  await tester.pumpAndSettle();
  expect(find.byType(SnackBar), findsOneWidget);
  expect(find.text(_snackText), findsOneWidget);
  final material = tester.widget<Material>(
    find
        .descendant(of: find.byType(SnackBar), matching: find.byType(Material))
        .first,
  );
  final rect = tester.getRect(
    find
        .descendant(of: find.byType(SnackBar), matching: find.byType(Material))
        .first,
  );
  expect(material.color, PircTheme.colors(brightness)['text.primary']);
  expect(
    rect.width,
    math.min(PircSize.snackbarWidth, size.width - 2 * PircSpacing.gutterPhone),
  );
  expect(rect.left, greaterThanOrEqualTo(PircSpacing.gutterPhone - 0.5));
  expect(tester.takeException(), isNull);
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$golden.png'),
  );
}

void main() {
  setUpAll(loadGoldenFonts);

  for (final brightness in Brightness.values) {
    final mode = brightness.name;
    testWidgets('open dialog narrow long text, $mode', (tester) async {
      await _showDialogScene(
        tester,
        brightness: brightness,
        size: const Size(320, 640),
        golden: 'overlay_dialog_narrow_$mode',
      );
    });

    testWidgets('open dialog desktop focus, $mode', (tester) async {
      _useKeyboardFocus();
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await _showDialogScene(
        tester,
        brightness: brightness,
        size: const Size(1000, 700),
        golden: 'overlay_dialog_desktop_focus_$mode',
        confirmFocus: focus,
      );
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();
      expect(find.text(_dialogTitle), findsNothing);
    });

    testWidgets('open sheet narrow grouped keyboard and handle, $mode', (
      tester,
    ) async {
      await _showSheetScene(
        tester,
        brightness: brightness,
        size: const Size(375, 812),
        keyboard: 280,
        golden: 'overlay_sheet_narrow_keyboard_$mode',
      );
    });

    testWidgets('open sheet desktop focus, $mode', (tester) async {
      _useKeyboardFocus();
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await _showSheetScene(
        tester,
        brightness: brightness,
        size: const Size(1000, 700),
        golden: 'overlay_sheet_desktop_focus_$mode',
        confirmFocus: focus,
      );
    });

    testWidgets('snackbar narrow long text, $mode', (tester) async {
      await _snackScene(
        tester,
        brightness: brightness,
        size: const Size(375, 700),
        golden: 'overlay_snackbar_narrow_$mode',
      );
    });

    testWidgets('snackbar desktop width limit, $mode', (tester) async {
      await _snackScene(
        tester,
        brightness: brightness,
        size: const Size(1000, 700),
        golden: 'overlay_snackbar_desktop_$mode',
      );
    });
  }
}
