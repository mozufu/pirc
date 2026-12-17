@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/fonts.dart';
import 'support/select_menu_fixtures.dart';

Future<void> _pumpGolden(
  WidgetTester tester, {
  required Size size,
  required Brightness brightness,
  required Widget home,
}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = Size(size.width * 2, size.height * 2);
  tester.view.padding = FakeViewPadding.zero;
  tester.view.viewInsets = FakeViewPadding.zero;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    PircTestApp(
      home: home,
      brightness: brightness,
      preference: PircMotionPreference.reduced,
      disableAnimations: true,
    ),
  );
  await tester.pump();
}

List<PircSelectOption<String>> _repeatOptions() => const [
  PircSelectOption(
    value: 'none',
    label: 'Does not repeat',
    subtitle: 'One-time event',
  ),
  PircSelectOption(
    value: 'daily',
    label: 'Every day',
    subtitle: 'Every day at 09:00',
  ),
  PircSelectOption(
    value: 'weekly',
    label: 'Every week',
    subtitle: 'Weekly on the same day',
  ),
  PircSelectOption(
    value: 'weekday',
    label:
        'Every weekday with a long label that wraps across lines in a narrow menu',
    subtitle:
        'Monday to Friday, with a longer supporting description that also wraps',
  ),
  PircSelectOption(
    value: 'custom',
    label: 'Custom interval',
    subtitle: 'Not available for this event',
    enabled: false,
  ),
];

List<PircSelectOption<String>> _modelOptions() => const [
  PircSelectOption(
    value: 'sonnet',
    label: 'Claude Sonnet',
    subtitle: 'Anthropic',
  ),
  PircSelectOption(value: 'opus', label: 'Claude Opus', subtitle: 'Anthropic'),
  PircSelectOption(value: 'gpt5', label: 'GPT-5', subtitle: 'OpenAI'),
  PircSelectOption(value: 'gpt5mini', label: 'GPT-5 mini', subtitle: 'OpenAI'),
  PircSelectOption(
    value: 'gemini-pro',
    label: 'Gemini 2.5 Pro',
    subtitle: 'Google',
  ),
  PircSelectOption(
    value: 'gemini-flash',
    label: 'Gemini 2.5 Flash',
    subtitle: 'Google',
  ),
  PircSelectOption(
    value: 'qwen3',
    label: 'qwen3 (Home-NAS)',
    subtitle: 'Ollama',
  ),
  PircSelectOption(
    value: 'llama',
    label:
        'Llama 3.3 70B instruct (local) with a longer descriptive name that wraps',
    subtitle: 'Ollama · runs on the home server',
  ),
  PircSelectOption(
    value: 'mistral',
    label: 'Mistral Large',
    subtitle: 'Mistral',
  ),
  PircSelectOption(
    value: 'deepseek',
    label: 'DeepSeek V3.2',
    subtitle: 'DeepSeek',
  ),
  PircSelectOption(value: 'command', label: 'Command A', subtitle: 'Cohere'),
  PircSelectOption(value: 'o4', label: 'o4-mini', subtitle: 'OpenAI'),
  PircSelectOption(
    value: 'haiku',
    label: 'Claude Haiku',
    subtitle: 'Anthropic',
  ),
  PircSelectOption(value: 'local', label: 'Local model', subtitle: 'Ollama'),
];

List<PircSelectOption<String>> _actionOptions() => const [
  PircSelectOption(value: 'copy', label: 'Copy', icon: LucideIcons.copy),
  PircSelectOption(value: 'share', label: 'Share', icon: LucideIcons.share),
  PircSelectOption(
    value: 'move',
    label: 'Move to project',
    icon: LucideIcons.folderInput,
  ),
  PircSelectOption(
    value: 'archive',
    label: 'Archive',
    icon: LucideIcons.archive,
    enabled: false,
  ),
  PircSelectOption(
    value: 'export',
    label: 'Export spreadsheet',
    icon: LucideIcons.sheet,
  ),
  PircSelectOption(
    value: 'remove',
    label: 'Remove',
    icon: LucideIcons.trash2,
    danger: true,
    dividerBefore: true,
  ),
];

Widget _eventPage() => Builder(
  builder: (context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 64, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('New event', style: text.titleLarge),
          const SizedBox(height: PircSpacing.stackLg),
          PircSelectField<String>(
            key: const Key('repeat-field'),
            label: 'Repeat',
            value: 'weekly',
            options: _repeatOptions(),
            onChanged: (_) {},
          ),
          const SizedBox(height: PircSpacing.stackMd),
          PircSelectFormField<String>(
            label: 'Host',
            hint: 'Pick a host',
            options: const [
              PircSelectOption(value: 'node-a', label: 'node-a'),
              PircSelectOption(value: 'node-b', label: 'node-b'),
            ],
            onChanged: (_) {},
          ),
        ],
      ),
    );
  },
);

Widget _releasePage() => Builder(
  builder: (context) {
    final text = Theme.of(context).textTheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text('Release notes', style: text.titleLarge)),
                PircActionMenu<String>(
                  key: const Key('release-actions'),
                  tooltip: 'More actions',
                  icon: LucideIcons.ellipsis,
                  value: 'copy',
                  selectionGroup: true,
                  items: _actionOptions(),
                  onSelected: (_) {},
                ),
              ],
            ),
            const SizedBox(height: PircSpacing.stackLg),
            Text(
              'Version 2.4 improves startup time and fixes the nightly test runner.',
              style: text.bodyMedium,
            ),
          ],
        ),
      ),
    );
  },
);

Widget _modelPickerPage() => Builder(
  builder: (context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 64, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('New pot', style: text.titleLarge),
          const SizedBox(height: PircSpacing.stackLg),
          SelectHost<String>(
            fieldKey: const Key('model-field'),
            label: 'Model',
            title: 'Pick a model',
            options: _modelOptions(),
            initialValue: 'llama',
          ),
          const SizedBox(height: PircSpacing.stackMd),
          PircSelectFormField<String>(
            label: 'Workspace',
            hint: 'Pick a workspace',
            options: const [
              PircSelectOption(value: 'pirc', label: 'pirc mobile'),
              PircSelectOption(value: 'docs', label: 'docs'),
            ],
            onChanged: (_) {},
          ),
        ],
      ),
    );
  },
);

void main() {
  setUpAll(loadGoldenFonts);

  for (final brightness in Brightness.values) {
    final mode = brightness.name;

    testWidgets('opened select menu phone, $mode', (tester) async {
      await _pumpGolden(
        tester,
        size: const Size(375, 812),
        brightness: brightness,
        home: _eventPage(),
      );
      await tester.tap(find.byKey(const Key('repeat-field')));
      await tester.pumpAndSettle();
      expect(find.byKey(menuKey), findsOneWidget);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/select_menu_phone_$mode.png'),
      );
    });

    testWidgets('opened action menu phone, $mode', (tester) async {
      await _pumpGolden(
        tester,
        size: const Size(375, 812),
        brightness: brightness,
        home: _releasePage(),
      );
      await tester.tap(find.byKey(const Key('release-actions')));
      await tester.pumpAndSettle();
      expect(find.byKey(menuKey), findsOneWidget);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/action_menu_phone_$mode.png'),
      );
    });

    testWidgets('opened selection sheet phone, $mode', (tester) async {
      await _pumpGolden(
        tester,
        size: const Size(375, 812),
        brightness: brightness,
        home: _modelPickerPage(),
      );
      await tester.tap(find.byKey(const Key('model-field')));
      await tester.pumpAndSettle();
      expect(find.byKey(sheetKey), findsOneWidget);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/select_sheet_phone_$mode.png'),
      );
    });

    testWidgets('opened action menu desktop keyboard focus, $mode', (
      tester,
    ) async {
      final focus = FocusNode(debugLabel: 'golden-speed');
      addTearDown(focus.dispose);
      await _pumpGolden(
        tester,
        size: const Size(1000, 700),
        brightness: brightness,
        home: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.only(top: 48),
            child: SizedBox(
              width: 520,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Builder(
                    builder: (context) => Text(
                      'Playback',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  const SizedBox(height: PircSpacing.stackLg),
                  GroupedList(
                    children: [
                      GroupedRow(
                        title: 'Playback speed',
                        subtitle: 'Applies to new recordings',
                        trailing: PircActionMenu<double>(
                          key: const Key('speed-actions'),
                          tooltip: 'Playback speed',
                          value: 1.0,
                          focusNode: focus,
                          selectionGroup: true,
                          items: const [
                            PircSelectOption(value: 0.5, label: '0.5x'),
                            PircSelectOption(value: 1.0, label: '1x'),
                            PircSelectOption(value: 1.5, label: '1.5x'),
                            PircSelectOption(value: 2.0, label: '2x'),
                          ],
                          onSelected: (_) {},
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 8),
                            child: Text('1x'),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byKey(menuKey), findsOneWidget);
      expect(
        focusedRowBorderColor(tester, '1x'),
        PircTheme.colors(brightness)['accent.default'],
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/action_menu_desktop_focus_$mode.png'),
      );
    });
  }

  for (final brightness in Brightness.values) {
    final mode = brightness.name;

    testWidgets('opened select menu narrow long text $mode', (tester) async {
      await _pumpGolden(
        tester,
        size: const Size(320, 640),
        brightness: brightness,
        home: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 32),
            child: SelectHost<String>(
              fieldKey: const Key('narrow-field'),
              label: 'Color',
              options: colorOptions(withLong: true),
              initialValue: 'blue',
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('narrow-field')));
      await tester.pumpAndSettle();
      final menu = tester.getRect(find.byKey(menuKey));
      final field = tester.getRect(find.byKey(const Key('narrow-field')));
      expect(menu.left, greaterThanOrEqualTo(8));
      expect(menu.right, lessThanOrEqualTo(320 - 8));
      expect(menu.top, greaterThanOrEqualTo(8));
      expect(menu.bottom, lessThanOrEqualTo(field.top));
      final selectedRow = find.ancestor(
        of: find.textContaining('Blue with a much longer label').last,
        matching: find.byType(PircOptionRow),
      );
      final rowRect = tester.getRect(selectedRow);
      expect(rowRect.height, greaterThanOrEqualTo(48));
      expect(rowRect.left, greaterThanOrEqualTo(menu.left));
      expect(rowRect.right, lessThanOrEqualTo(menu.right));
      expect(
        find.descendant(
          of: selectedRow,
          matching: find.byIcon(LucideIcons.check),
        ),
        findsOneWidget,
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/select_menu_narrow_$mode.png'),
      );
    });
  }
}
