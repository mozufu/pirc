import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

const _menuKey = ValueKey<String>('pirc-select-menu');
const _sheetKey = ValueKey<String>('pirc-select-sheet');

class _TestApp extends StatelessWidget {
  const _TestApp({
    required this.home,
    this.brightness = Brightness.light,
    this.preference = PircMotionPreference.system,
    this.disableAnimations = false,
  });

  final Widget home;
  final Brightness brightness;
  final PircMotionPreference preference;
  final bool disableAnimations;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: PircTheme.of(brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(disableAnimations: disableAnimations),
        child: PircMotionScope(preference: preference, child: child!),
      ),
      home: Scaffold(body: home),
    );
  }
}

Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  Brightness brightness = Brightness.light,
  Size size = const Size(375, 812),
  PircMotionPreference preference = PircMotionPreference.system,
  bool disableAnimations = false,
  EdgeInsets padding = EdgeInsets.zero,
  EdgeInsets viewInsets = EdgeInsets.zero,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding(
    left: padding.left,
    top: padding.top,
    right: padding.right,
    bottom: padding.bottom,
  );
  tester.view.viewInsets = FakeViewPadding(
    left: viewInsets.left,
    top: viewInsets.top,
    right: viewInsets.right,
    bottom: viewInsets.bottom,
  );
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    _TestApp(
      home: home,
      brightness: brightness,
      preference: preference,
      disableAnimations: disableAnimations,
    ),
  );
  await tester.pump();
}

Future<void> _pumpMotion(
  WidgetTester tester,
  ValueNotifier<PircMotionPreference> preference,
  Widget home, {
  Size size = const Size(375, 812),
  bool disableAnimations = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding.zero;
  tester.view.viewInsets = FakeViewPadding.zero;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ValueListenableBuilder<PircMotionPreference>(
      valueListenable: preference,
      builder: (context, value, _) => _TestApp(
        home: home,
        preference: value,
        disableAnimations: disableAnimations,
      ),
    ),
  );
  await tester.pump();
}

List<PircSelectOption<String>> _colors({bool withLong = false}) => [
  const PircSelectOption(value: 'red', label: 'Red', subtitle: 'Crimson'),
  const PircSelectOption(value: 'green', label: 'Green', subtitle: 'Leaf'),
  PircSelectOption(
    value: 'blue',
    label: withLong
        ? 'Blue with a much longer label that has to wrap inside a narrow menu without pushing the check mark out'
        : 'Blue',
    subtitle: withLong
        ? 'A long supporting line that also wraps in the narrow menu and keeps the row readable'
        : 'Ocean',
    icon: LucideIcons.palette,
  ),
  const PircSelectOption(value: 'amber', label: 'Amber', enabled: false),
  const PircSelectOption(value: 'violet', label: 'Violet', danger: true),
];

List<PircSelectOption<int>> _numbers(int count, {int selected = 0}) => [
  for (var i = 0; i < count; i++)
    PircSelectOption(
      value: i,
      label: i == selected
          ? 'Option $i with a very long label that wraps in a narrow row and stays readable'
          : 'Option $i',
      subtitle: i == selected
          ? 'Selected description that also wraps below the label'
          : null,
      enabled: i != 3,
    ),
];

class _SelectHost<T> extends StatefulWidget {
  const _SelectHost({
    this.fieldKey,
    required this.options,
    this.initialValue,
    this.onChanged,
    this.label = 'Color',
    this.hint = 'Pick a color',
    this.variant = PircSelectFieldVariant.form,
    this.presentation = PircSelectPresentation.auto,
    this.enabled = true,
    this.focusNode,
    this.title,
    this.closeLabel = 'Close',
    this.semanticLabel,
    this.autofocus = false,
  });

  final Key? fieldKey;
  final List<PircSelectOption<T>> options;
  final T? initialValue;
  final ValueChanged<T>? onChanged;
  final String? label;
  final String hint;
  final PircSelectFieldVariant variant;
  final PircSelectPresentation presentation;
  final bool enabled;
  final FocusNode? focusNode;
  final String? title;
  final String closeLabel;
  final String? semanticLabel;
  final bool autofocus;

  @override
  State<_SelectHost<T>> createState() => _SelectHostState<T>();
}

class _SelectHostState<T> extends State<_SelectHost<T>> {
  late T? _value = widget.initialValue;

  @override
  Widget build(BuildContext context) {
    return PircSelectField<T>(
      key: widget.fieldKey,
      options: widget.options,
      value: _value,
      onChanged: widget.onChanged == null && !widget.enabled
          ? null
          : (value) {
              setState(() => _value = value);
              widget.onChanged?.call(value);
            },
      label: widget.label,
      hint: widget.hint,
      variant: widget.variant,
      presentation: widget.presentation,
      enabled: widget.enabled,
      focusNode: widget.focusNode,
      title: widget.title,
      closeLabel: widget.closeLabel,
      semanticLabel: widget.semanticLabel,
      autofocus: widget.autofocus,
    );
  }
}

class _TabsHost extends StatefulWidget {
  const _TabsHost();

  @override
  State<_TabsHost> createState() => _TabsHostState();
}

class _TabsHostState extends State<_TabsHost> {
  String _selected = 'context';

  @override
  Widget build(BuildContext context) {
    return PanelTabs<String>(
      selected: _selected,
      onSelected: (value) => setState(() => _selected = value),
      moreLabel: 'More',
      moreIcon: LucideIcons.ellipsis,
      tabs: const [
        PanelTab('files', LucideIcons.folder, 'Files'),
        PanelTab('git', LucideIcons.gitBranch, 'Git'),
        PanelTab('terminal', LucideIcons.squareTerminal, 'Terminal'),
        PanelTab('tasks', LucideIcons.listChecks, 'Tasks'),
        PanelTab('browser', LucideIcons.globe, 'Browser'),
      ],
      more: const [
        PanelTab('context', LucideIcons.gauge, 'Context'),
        PanelTab('checkpoints', LucideIcons.history, 'Checkpoints'),
      ],
    );
  }
}

Color? _fieldBorderColor(WidgetTester tester, Finder scope) {
  final containers = tester.widgetList<Container>(
    find.descendant(of: scope, matching: find.byType(Container)),
  );
  for (final container in containers) {
    final decoration = container.foregroundDecoration;
    if (decoration is BoxDecoration && decoration.border is Border) {
      return (decoration.border! as Border).top.color;
    }
  }
  return null;
}

double? _opacityAncestor(WidgetTester tester, Finder child) {
  final opacities = find.ancestor(of: child, matching: find.byType(Opacity));
  if (opacities.evaluate().isEmpty) return null;
  return tester.widget<Opacity>(opacities.first).opacity;
}

void main() {
  group('PircOptionRow', () {
    testWidgets('selected check, danger, disabled and group semantics', (
      tester,
    ) async {
      var taps = 0;
      await _pump(
        tester,
        Column(
          children: [
            PircOptionRow(
              key: const Key('selected'),
              label: 'Selected',
              subtitle: 'Current value',
              selected: true,
              selectionGroup: true,
              onTap: () => taps++,
            ),
            PircOptionRow(
              key: const Key('danger'),
              label: 'Remove',
              danger: true,
              onTap: () => taps++,
            ),
            PircOptionRow(
              key: const Key('disabled'),
              label: 'Disabled',
              enabled: false,
              onTap: () => taps++,
            ),
          ],
        ),
      );
      final light = PircTheme.colors(Brightness.light);
      expect(
        tester.getSize(find.byKey(const Key('selected'))).height,
        greaterThanOrEqualTo(48),
      );
      final check = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const Key('selected')),
          matching: find.byIcon(LucideIcons.check),
        ),
      );
      expect(check.color, light['accent.default']);
      final danger = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const Key('danger')),
          matching: find.text('Remove'),
        ),
      );
      expect(danger.style?.color, light['status.danger']);
      final opacity = tester.widget<Opacity>(
        find.ancestor(
          of: find.text('Disabled'),
          matching: find.byType(Opacity),
        ),
      );
      expect(opacity.opacity, 0.45);
      expect(
        tester.getSemantics(find.byKey(const Key('selected'))),
        matchesSemantics(
          label: 'Selected, Current value',
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          hasSelectedState: true,
          isSelected: true,
          isInMutuallyExclusiveGroup: true,
          hasTapAction: true,
        ),
      );
      await tester.tap(find.byKey(const Key('selected')));
      await tester.tap(find.byKey(const Key('danger')));
      await tester.tap(find.byKey(const Key('disabled')));
      expect(taps, 2);
    });

    testWidgets('wraps long text and keeps the check from being pushed out', (
      tester,
    ) async {
      await _pump(
        tester,
        const SizedBox(
          width: 260,
          child: Column(
            children: [
              PircOptionRow(
                key: Key('long'),
                label:
                    'A very long option label that wraps on several lines without hiding its trailing selected check mark',
                subtitle:
                    'And a long subtitle that wraps as well at narrow widths and large text scales',
                selected: true,
                selectionGroup: true,
              ),
            ],
          ),
        ),
      );
      final row = tester.getRect(find.byKey(const Key('long')));
      final check = tester.getRect(find.byIcon(LucideIcons.check));
      expect(row.width, 260);
      expect(check.right, lessThanOrEqualTo(row.right));
      expect(
        tester.getSize(find.byKey(const Key('long'))).height,
        greaterThan(48),
      );
    });
  });

  group('PircSelectField', () {
    testWidgets('opens a long menu scrolled to the current option', (
      tester,
    ) async {
      await _pump(
        tester,
        Center(
          child: _SelectHost<int>(
            fieldKey: const Key('field'),
            options: _numbers(14, selected: 12),
            initialValue: 12,
          ),
        ),
        size: const Size(375, 812),
      );
      await tester.tap(find.byKey(const Key('field')));
      await tester.pumpAndSettle();
      expect(find.byKey(_sheetKey), findsOneWidget);
      await tester.tapAt(const Offset(180, 20));
      await tester.pumpAndSettle();
      await _pump(
        tester,
        Center(
          child: _SelectHost<int>(
            fieldKey: const Key('field'),
            options: _numbers(14, selected: 12),
            initialValue: 12,
          ),
        ),
        size: const Size(700, 812),
      );
      await tester.tap(find.byKey(const Key('field')));
      await tester.pumpAndSettle();
      final menu = tester.getRect(find.byKey(_menuKey));
      expect(menu.height, lessThanOrEqualTo(336));
      final selected = find.descendant(
        of: find.byKey(_menuKey),
        matching: find.textContaining('Option 12 with a very long label'),
      );
      expect(selected, findsOneWidget);
      final selectedRect = tester.getRect(selected);
      expect(selectedRect.top, greaterThanOrEqualTo(menu.top));
      expect(selectedRect.bottom, lessThanOrEqualTo(menu.bottom));
      expect(
        tester
            .widget<PircOptionRow>(
              find.ancestor(of: selected, matching: find.byType(PircOptionRow)),
            )
            .selected,
        isTrue,
      );
    });

    testWidgets(
      'disabled field and disabled option do nothing; cancel restores focus',
      (tester) async {
        final focus = FocusNode(debugLabel: 'field-focus');
        addTearDown(focus.dispose);
        final picked = <String>[];
        await _pump(
          tester,
          Center(
            child: _SelectHost<String>(
              fieldKey: const Key('field'),
              options: _colors(),
              initialValue: 'blue',
              focusNode: focus,
              onChanged: picked.add,
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('field')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Amber').last);
        await tester.pump();
        expect(picked, isEmpty);
        expect(find.byKey(_menuKey), findsOneWidget);
        await tester.tapAt(const Offset(180, 80));
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(picked, isEmpty);
        expect(focus.hasFocus, isTrue);

        await _pump(
          tester,
          Center(
            child: _SelectHost<String>(
              fieldKey: const Key('disabled'),
              options: _colors(),
              initialValue: 'blue',
              enabled: false,
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('disabled')));
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(
          tester
              .widget<Opacity>(
                find
                    .descendant(
                      of: find.byKey(const Key('disabled')),
                      matching: find.byType(Opacity),
                    )
                    .first,
              )
              .opacity,
          0.45,
        );
      },
    );

    testWidgets('nullable option calls onChanged(null) once, cancel does not', (
      tester,
    ) async {
      final picked = <String?>[];
      await _pump(
        tester,
        Center(
          child: _SelectHost<String?>(
            fieldKey: const Key('field'),
            label: 'Accent',
            options: const [
              PircSelectOption<String?>(value: null, label: 'Use default'),
              PircSelectOption<String?>(value: 'ink', label: 'Ink'),
              PircSelectOption<String?>(value: 'blue', label: 'Blue'),
            ],
            initialValue: 'blue',
            onChanged: picked.add,
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('field')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use default').last);
      await tester.pumpAndSettle();
      expect(picked, [null]);
      expect(find.text('Use default'), findsOneWidget);
      await tester.tap(find.byKey(const Key('field')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(180, 80));
      await tester.pumpAndSettle();
      expect(picked, [null]);
      expect(find.text('Use default'), findsOneWidget);
    });

    testWidgets(
      'settings and pill variants keep a 44 px target and Lucide arrow',
      (tester) async {
        await _pump(
          tester,
          Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 12,
              children: [
                _SelectHost<String>(
                  fieldKey: const Key('settings'),
                  label: null,
                  variant: PircSelectFieldVariant.settings,
                  options: _colors(),
                  initialValue: 'green',
                ),
                _SelectHost<String>(
                  fieldKey: const Key('pill'),
                  label: null,
                  variant: PircSelectFieldVariant.pill,
                  options: _colors(),
                  initialValue: 'blue',
                ),
              ],
            ),
          ),
        );
        for (final key in ['settings', 'pill']) {
          final rect = tester.getRect(find.byKey(Key(key)));
          expect(rect.height, greaterThanOrEqualTo(44));
          expect(rect.width, greaterThanOrEqualTo(44));
          expect(
            find.descendant(
              of: find.byKey(Key(key)),
              matching: find.byIcon(LucideIcons.chevronDown),
            ),
            findsOneWidget,
          );
        }
        await tester.tap(find.byKey(const Key('settings')));
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        await tester.tap(find.byKey(const Key('pill')));
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsOneWidget);
      },
    );
  });

  group('PircSelectFormField', () {
    testWidgets(
      'required hint, validation error, cancel keeps state and selection clears',
      (tester) async {
        final formKey = GlobalKey<FormState>();
        final picked = <String>[];
        await _pump(
          tester,
          Padding(
            padding: const EdgeInsets.all(16),
            child: Form(
              key: formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PircSelectFormField<String>(
                    key: const Key('form-field'),
                    label: 'Host',
                    hint: 'Pick a host',
                    options: const [
                      PircSelectOption(value: 'node-a', label: 'node-a'),
                      PircSelectOption(value: 'node-b', label: 'node-b'),
                      PircSelectOption(
                        value: 'node-off',
                        label: 'node-off',
                        enabled: false,
                      ),
                    ],
                    isRequired: true,
                    requiredHint: 'Required field',
                    requiredMessage: 'Choose a host',
                    autovalidateMode: AutovalidateMode.onUserInteraction,
                    onChanged: picked.add,
                  ),
                  FilledButton(
                    key: const Key('save'),
                    onPressed: () => formKey.currentState!.validate(),
                    child: const Text('Save'),
                  ),
                ],
              ),
            ),
          ),
        );
        final light = PircTheme.colors(Brightness.light);
        expect(find.text('Required field'), findsOneWidget);
        expect(find.text('Choose a host'), findsNothing);
        expect(find.text('Pick a host'), findsOneWidget);
        await tester.tap(find.byKey(const Key('save')));
        await tester.pump();
        expect(find.text('Choose a host'), findsOneWidget);
        expect(find.text('Required field'), findsNothing);
        final errorText = tester.widget<Text>(find.text('Choose a host'));
        expect(errorText.style?.color, light['status.danger']);
        expect(
          _fieldBorderColor(tester, find.byKey(const Key('form-field'))),
          light['status.danger'],
        );

        await tester.tap(find.byKey(const Key('form-field')));
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(180, 760));
        await tester.pumpAndSettle();
        expect(picked, isEmpty);
        expect(find.text('Choose a host'), findsOneWidget);

        await tester.tap(find.byKey(const Key('form-field')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('node-off').last);
        await tester.pump();
        expect(picked, isEmpty);
        await tester.tap(find.text('node-a').last);
        await tester.pumpAndSettle();
        expect(picked, ['node-a']);
        expect(find.text('Choose a host'), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(const Key('form-field')),
            matching: find.text('node-a'),
          ),
          findsOneWidget,
        );
        expect(formKey.currentState!.validate(), isTrue);
      },
    );

    testWidgets('custom validator, helper and disabled form field', (
      tester,
    ) async {
      final formKey = GlobalKey<FormState>();
      await _pump(
        tester,
        Padding(
          padding: const EdgeInsets.all(16),
          child: Form(
            key: formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PircSelectFormField<String>(
                  key: const Key('custom'),
                  label: 'Mode',
                  options: const [
                    PircSelectOption(value: 'bad', label: 'Bad'),
                    PircSelectOption(value: 'good', label: 'Good'),
                  ],
                  validator: (value) => value == 'bad' ? 'Not allowed' : null,
                  helperText: 'Choose carefully',
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  onChanged: (_) {},
                ),
                PircSelectFormField<String>(
                  key: const Key('disabled-form'),
                  label: 'Off',
                  options: _colors(),
                  enabled: false,
                  onChanged: (_) {},
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.text('Choose carefully'), findsOneWidget);
      await tester.tap(find.byKey(const Key('custom')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bad').last);
      await tester.pumpAndSettle();
      expect(find.text('Not allowed'), findsOneWidget);
      await tester.tap(find.byKey(const Key('custom')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Good').last);
      await tester.pumpAndSettle();
      expect(find.text('Not allowed'), findsNothing);
      expect(find.text('Choose carefully'), findsOneWidget);

      await tester.tap(find.byKey(const Key('disabled-form')));
      await tester.pumpAndSettle();
      expect(find.byKey(_menuKey), findsNothing);
    });
  });

  group('PircActionMenu', () {
    List<PircSelectOption<String>> actions() => const [
      PircSelectOption(value: 'copy', label: 'Copy', icon: LucideIcons.copy),
      PircSelectOption(
        value: 'archive',
        label: 'Archive',
        icon: LucideIcons.archive,
        enabled: false,
      ),
      PircSelectOption(
        value: 'remove',
        label: 'Remove',
        icon: LucideIcons.trash2,
        danger: true,
        dividerBefore: true,
      ),
    ];

    testWidgets(
      'selected check, danger, divider, disabled and selection once',
      (tester) async {
        final focus = FocusNode(debugLabel: 'action-trigger');
        addTearDown(focus.dispose);
        final picked = <String>[];
        await _pump(
          tester,
          Center(
            child: PircActionMenu<String>(
              key: const Key('actions'),
              tooltip: 'More actions',
              focusNode: focus,
              value: 'copy',
              selectionGroup: true,
              items: actions(),
              onSelected: picked.add,
            ),
          ),
        );
        expect(find.byTooltip('More actions'), findsOneWidget);
        final trigger = tester.getRect(find.byKey(const Key('actions')));
        expect(trigger.width, greaterThanOrEqualTo(44));
        expect(trigger.height, greaterThanOrEqualTo(44));
        await tester.tap(find.byKey(const Key('actions')));
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsOneWidget);
        expect(find.byIcon(LucideIcons.copy), findsOneWidget);
        expect(find.byIcon(LucideIcons.trash2), findsOneWidget);
        expect(find.byIcon(LucideIcons.check), findsOneWidget);
        expect(find.byType(PircMenuDivider), findsOneWidget);
        final light = PircTheme.colors(Brightness.light);
        expect(
          tester.widget<Text>(find.text('Remove').last).style?.color,
          light['status.danger'],
        );
        await tester.tap(find.text('Archive').last);
        await tester.pump();
        expect(picked, isEmpty);
        expect(find.byKey(_menuKey), findsOneWidget);
        await tester.tap(find.text('Remove').last);
        await tester.pumpAndSettle();
        expect(picked, ['remove']);
        expect(find.byKey(_menuKey), findsNothing);
        expect(focus.hasFocus, isTrue);
      },
    );

    testWidgets(
      'keyboard traversal skips disabled, shows focus ring, selects once and restores focus',
      (tester) async {
        final focus = FocusNode(debugLabel: 'action-trigger');
        addTearDown(focus.dispose);
        final picked = <String>[];
        await _pump(
          tester,
          Center(
            child: PircActionMenu<String>(
              key: const Key('actions'),
              tooltip: 'More actions',
              focusNode: focus,
              value: 'copy',
              items: actions(),
              onSelected: picked.add,
            ),
          ),
        );
        focus.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsOneWidget);
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'pirc-option-0');
        final light = PircTheme.colors(Brightness.light);
        expect(_focusedRowBorder(tester, 'Copy'), light['accent.default']);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'pirc-option-2');
        expect(_focusedRowBorder(tester, 'Remove'), light['accent.default']);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(picked, ['remove']);
        expect(find.byKey(_menuKey), findsNothing);
        expect(focus.hasFocus, isTrue);
      },
    );

    testWidgets('Esc, Back, outside tap and a point anchor', (tester) async {
      final focus = FocusNode(debugLabel: 'action-trigger');
      addTearDown(focus.dispose);
      final picked = <String>[];
      await _pump(
        tester,
        Center(
          child: PircActionMenu<String>(
            key: const Key('actions'),
            tooltip: 'More actions',
            focusNode: focus,
            value: 'copy',
            items: actions(),
            onSelected: picked.add,
          ),
        ),
      );
      focus.requestFocus();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(_menuKey), findsNothing);
      expect(picked, isEmpty);
      expect(focus.hasFocus, isTrue);

      await tester.tap(find.byKey(const Key('actions')));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(_menuKey), findsNothing);
      expect(picked, isEmpty);
      expect(focus.hasFocus, isTrue);

      await tester.tap(find.byKey(const Key('actions')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(find.byKey(_menuKey), findsNothing);
      expect(picked, isEmpty);
      expect(focus.hasFocus, isTrue);

      String? nullableResult;
      PircSelectResult<String?>? result;
      await _pump(
        tester,
        Center(
          child: Builder(
            builder: (context) => FilledButton(
              key: const Key('open-point'),
              onPressed: () async {
                result = await showPircActionMenu<String?>(
                  context,
                  items: const [
                    PircSelectOption<String?>(
                      value: null,
                      label: 'Use default',
                    ),
                    PircSelectOption<String?>(value: 'one', label: 'One'),
                  ],
                  anchorPoint: const Offset(370, 800),
                );
                nullableResult = result is PircSelected<String?>
                    ? (result! as PircSelected<String?>).value
                    : 'cancelled';
              },
              child: const Text('Open point'),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('open-point')));
      await tester.pumpAndSettle();
      final menu = tester.getRect(find.byKey(_menuKey));
      expect(menu.right, lessThanOrEqualTo(375 - 8));
      expect(menu.bottom, lessThanOrEqualTo(812 - 8));
      await tester.tap(find.text('Use default').last);
      await tester.pumpAndSettle();
      expect(result, isA<PircSelected<String?>>());
      expect(nullableResult, isNull);
      expect(result!.isSelected, isTrue);
    });

    testWidgets('disabled action menu does not open', (tester) async {
      var called = 0;
      await _pump(
        tester,
        Center(
          child: PircActionMenu<String>(
            key: const Key('disabled-actions'),
            tooltip: 'Disabled actions',
            enabled: false,
            items: actions(),
            onSelected: (_) => called++,
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('disabled-actions')));
      await tester.pumpAndSettle();
      expect(find.byKey(_menuKey), findsNothing);
      expect(called, 0);
    });
  });

  group('PircSelectSheet', () {
    testWidgets('opens with current option visible, title, handle and check', (
      tester,
    ) async {
      PircSelectResult<int>? result;
      await _pump(
        tester,
        Center(
          child: Builder(
            builder: (context) => FilledButton(
              key: const Key('open-sheet'),
              onPressed: () async {
                result = await showPircSelectSheet<int>(
                  context,
                  options: _numbers(30, selected: 27),
                  value: 27,
                  title:
                      'Pick a model for this pot with a long title that wraps on a narrow phone screen',
                  closeLabel: 'Close',
                );
              },
              child: const Text('Open sheet'),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pumpAndSettle();
      expect(find.byKey(_sheetKey), findsOneWidget);
      final sheet = tester.getRect(find.byKey(_sheetKey));
      expect(sheet.width, 375);
      expect(sheet.height, lessThanOrEqualTo(812 * 0.86));
      expect(_opacityAncestor(tester, find.byKey(_sheetKey)), 1);
      expect(find.textContaining('Pick a model'), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.textContaining('Pick a model'))
            .style
            ?.fontSize,
        20,
      );
      expect(find.byIcon(LucideIcons.check), findsOneWidget);
      expect(find.byTooltip('Close'), findsOneWidget);
      final selected = find.textContaining('Option 27 with a very long label');
      expect(selected, findsOneWidget);
      final selectedRect = tester.getRect(selected);
      expect(selectedRect.top, greaterThanOrEqualTo(sheet.top));
      expect(selectedRect.bottom, lessThanOrEqualTo(sheet.bottom));
      final row = find.ancestor(
        of: selected,
        matching: find.byType(PircOptionRow),
      );
      expect(tester.widget<PircOptionRow>(row).selected, isTrue);
      expect(tester.getSize(row).height, greaterThan(48));
      await tester.tap(find.text('Option 28').last);
      await tester.pumpAndSettle();
      expect(result, isA<PircSelected<int>>());
      expect((result! as PircSelected<int>).value, 28);
      expect(find.byKey(_sheetKey), findsNothing);
    });

    testWidgets(
      'close, scrim, Esc and Back cancel; nullable null is selected',
      (tester) async {
        PircSelectResult<String?>? result;
        await _pump(
          tester,
          Center(
            child: Builder(
              builder: (context) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FilledButton(
                    key: const Key('open-sheet'),
                    onPressed: () async {
                      result = await showPircSelectSheet<String?>(
                        context,
                        options: const [
                          PircSelectOption<String?>(
                            value: null,
                            label: 'Use default',
                          ),
                          PircSelectOption<String?>(value: 'ink', label: 'Ink'),
                        ],
                        value: 'ink',
                        title: 'Pick an accent',
                        closeLabel: 'Close sheet',
                      );
                    },
                    child: const Text('Open sheet'),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('open-sheet')));
        await tester.pumpAndSettle();
        expect(find.byKey(_sheetKey), findsOneWidget);
        await tester.tap(find.byTooltip('Close sheet'));
        await tester.pumpAndSettle();
        expect(result, isA<PircCancelled<String?>>());
        expect(find.byKey(_sheetKey), findsNothing);

        await tester.tap(find.byKey(const Key('open-sheet')));
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(180, 30));
        await tester.pumpAndSettle();
        expect(result, isA<PircCancelled<String?>>());
        expect(find.byKey(_sheetKey), findsNothing);

        await tester.tap(find.byKey(const Key('open-sheet')));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(result, isA<PircCancelled<String?>>());
        expect(find.byKey(_sheetKey), findsNothing);

        await tester.tap(find.byKey(const Key('open-sheet')));
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(result, isA<PircCancelled<String?>>());
        expect(find.byKey(_sheetKey), findsNothing);

        await tester.tap(find.byKey(const Key('open-sheet')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Use default').last);
        await tester.pumpAndSettle();
        expect(result, isA<PircSelected<String?>>());
        final selected = result! as PircSelected<String?>;
        expect(selected.value, isNull);
        expect(selected.isSelected, isTrue);
        expect(result!.isCancelled, isFalse);
      },
    );

    testWidgets(
      'narrow long list uses the sheet; short list and desktop use the menu',
      (tester) async {
        Future<void> openAndExpect(bool sheet) async {
          await tester.tap(find.byKey(const Key('field')));
          await tester.pumpAndSettle();
          expect(find.byKey(_sheetKey), sheet ? findsOneWidget : findsNothing);
          expect(find.byKey(_menuKey), sheet ? findsNothing : findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
        }

        await _pump(
          tester,
          Center(
            child: _SelectHost<int>(
              fieldKey: const Key('field'),
              options: _numbers(10, selected: 1),
              initialValue: 1,
            ),
          ),
          size: const Size(375, 812),
        );
        await openAndExpect(true);

        await _pump(
          tester,
          Center(
            child: _SelectHost<int>(
              fieldKey: const Key('field'),
              options: _numbers(4, selected: 1),
              initialValue: 1,
            ),
          ),
          size: const Size(375, 812),
        );
        await openAndExpect(false);

        await _pump(
          tester,
          Center(
            child: _SelectHost<int>(
              fieldKey: const Key('field'),
              options: _numbers(10, selected: 1),
              initialValue: 1,
            ),
          ),
          size: const Size(700, 812),
        );
        await openAndExpect(false);

        await _pump(
          tester,
          Center(
            child: _SelectHost<int>(
              fieldKey: const Key('field'),
              options: _numbers(2, selected: 1),
              initialValue: 1,
              presentation: PircSelectPresentation.sheet,
            ),
          ),
          size: const Size(700, 812),
        );
        await openAndExpect(true);
      },
    );

    testWidgets(
      'keyboard traversal skips disabled in the sheet and selects once',
      (tester) async {
        PircSelectResult<int>? result;
        await _pump(
          tester,
          Center(
            child: Builder(
              builder: (context) => FilledButton(
                key: const Key('open-sheet'),
                onPressed: () async {
                  result = await showPircSelectSheet<int>(
                    context,
                    options: _numbers(6, selected: 2),
                    value: 2,
                    title: 'Numbers',
                  );
                },
                child: const Text('Open sheet'),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('open-sheet')));
        await tester.pumpAndSettle();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'pirc-option-2');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'pirc-option-4');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'pirc-option-5');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(result, isA<PircSelected<int>>());
        expect((result! as PircSelected<int>).value, 5);
      },
    );

    testWidgets('respects safe area and keyboard inset', (tester) async {
      await _pump(
        tester,
        Center(
          child: Builder(
            builder: (context) => FilledButton(
              key: const Key('open-sheet'),
              onPressed: () => showPircSelectSheet<int>(
                context,
                options: _numbers(12, selected: 8),
                value: 8,
                title: 'Long list',
              ),
              child: const Text('Open sheet'),
            ),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(0, 44, 0, 34),
      );
      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pumpAndSettle();
      final sheet = tester.getRect(find.byKey(_sheetKey));
      expect(sheet.bottom, 812);
      final close = tester.getRect(find.byTooltip('Close'));
      expect(close.top, greaterThanOrEqualTo(44));
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      final lifted = tester.getRect(find.byKey(_sheetKey));
      expect(lifted.bottom, lessThanOrEqualTo(812 - 300));
      expect(lifted.height, lessThanOrEqualTo((812 - 300) * 0.86 + 0.01));
      expect(
        tester.getRect(find.textContaining('Option 8')).bottom,
        lessThanOrEqualTo(lifted.bottom),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(_sheetKey), findsNothing);
    });
  });

  group('menu placement', () {
    testWidgets('opens below at the top and flips above near the bottom', (
      tester,
    ) async {
      await _pump(
        tester,
        Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.only(top: 20),
            child: _SelectHost<String>(
              fieldKey: const Key('top-field'),
              options: _colors(),
              initialValue: 'blue',
            ),
          ),
        ),
      );
      final topField = tester.getRect(find.byKey(const Key('top-field')));
      await tester.tap(find.byKey(const Key('top-field')));
      await tester.pumpAndSettle();
      final below = tester.getRect(find.byKey(_menuKey));
      expect(below.top, greaterThanOrEqualTo(topField.bottom));
      await tester.tapAt(const Offset(180, 800));
      await tester.pumpAndSettle();

      await _pump(
        tester,
        Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 30),
            child: _SelectHost<String>(
              fieldKey: const Key('bottom-field'),
              options: _colors(),
              initialValue: 'blue',
            ),
          ),
        ),
      );
      final bottomField = tester.getRect(find.byKey(const Key('bottom-field')));
      await tester.tap(find.byKey(const Key('bottom-field')));
      await tester.pumpAndSettle();
      final above = tester.getRect(find.byKey(_menuKey));
      expect(above.bottom, lessThanOrEqualTo(bottomField.top));
      expect(above.top, greaterThanOrEqualTo(8));
    });

    testWidgets(
      'clamps to safe area on a narrow window and repositions on resize',
      (tester) async {
        await _pump(
          tester,
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 44, 20, 34),
            child: Align(
              alignment: Alignment.topCenter,
              child: _SelectHost<String>(
                fieldKey: const Key('field'),
                options: _colors(withLong: true),
                initialValue: 'blue',
              ),
            ),
          ),
          size: const Size(320, 568),
          padding: const EdgeInsets.fromLTRB(20, 44, 20, 34),
        );
        await tester.tap(find.byKey(const Key('field')));
        await tester.pumpAndSettle();
        final narrow = tester.getRect(find.byKey(_menuKey));
        expect(narrow.left, greaterThanOrEqualTo(28));
        expect(narrow.right, lessThanOrEqualTo(320 - 28));
        expect(narrow.top, greaterThanOrEqualTo(44 + 8));
        expect(narrow.bottom, lessThanOrEqualTo(568 - 34 - 8));
        final longRow = find.ancestor(
          of: find.textContaining('Blue with a much longer label').last,
          matching: find.byType(PircOptionRow),
        );
        expect(tester.getSize(longRow).height, greaterThan(48));
        expect(tester.getRect(longRow).right, lessThanOrEqualTo(narrow.right));

        tester.view.physicalSize = const Size(900, 600);
        await tester.pumpAndSettle();
        final resized = tester.getRect(find.byKey(_menuKey));
        final field = tester.getRect(find.byKey(const Key('field')));
        expect(resized.left, greaterThanOrEqualTo(8));
        expect(resized.right, lessThanOrEqualTo(900 - 8));
        expect(resized.top, greaterThanOrEqualTo(8));
        expect(resized.bottom, lessThanOrEqualTo(600 - 8));
        expect(
          resized.top >= field.bottom || resized.bottom <= field.top,
          isTrue,
        );
      },
    );

    testWidgets('stays above the keyboard inset when it opens or resizes', (
      tester,
    ) async {
      await _pump(
        tester,
        Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 20),
            child: _SelectHost<String>(
              fieldKey: const Key('field'),
              options: _colors(),
              initialValue: 'blue',
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('field')));
      await tester.pumpAndSettle();
      final before = tester.getRect(find.byKey(_menuKey));
      expect(before.bottom, lessThanOrEqualTo(812 - 8));
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await tester.pumpAndSettle();
      final after = tester.getRect(find.byKey(_menuKey));
      expect(after.bottom, lessThanOrEqualTo(812 - 320 - 8));
      expect(after.top, greaterThanOrEqualTo(8));
      await tester.tapAt(const Offset(180, 60));
      await tester.pumpAndSettle();
      expect(find.byKey(_menuKey), findsNothing);
    });
  });

  group('nested popups', () {
    testWidgets(
      'menu over a dialog closes one layer with Esc, back and outside tap',
      (tester) async {
        final fieldFocus = FocusNode(debugLabel: 'dialog-field');
        addTearDown(fieldFocus.dispose);
        var picks = 0;
        await _pump(
          tester,
          Builder(
            builder: (context) => Center(
              child: FilledButton(
                key: const Key('open-dialog'),
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (dialogContext) => AlertDialog(
                    title: const Text('Dialog title'),
                    content: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _SelectHost<String>(
                          fieldKey: const Key('dialog-field'),
                          label: 'Dialog field',
                          options: _colors(),
                          initialValue: 'blue',
                          focusNode: fieldFocus,
                          onChanged: (_) => picks++,
                        ),
                        const SizedBox(height: 12),
                        PircActionMenu<String>(
                          key: const Key('dialog-actions'),
                          tooltip: 'Dialog actions',
                          items: const [
                            PircSelectOption(value: 'one', label: 'One'),
                          ],
                          onSelected: (_) {},
                        ),
                      ],
                    ),
                  ),
                ),
                child: const Text('Open dialog'),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('open-dialog')));
        await tester.pumpAndSettle();
        expect(find.text('Dialog title'), findsOneWidget);

        await tester.tap(find.byKey(const Key('dialog-field')));
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(find.text('Dialog title'), findsOneWidget);
        expect(fieldFocus.hasFocus, isTrue);

        await tester.tap(find.byKey(const Key('dialog-field')));
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(find.text('Dialog title'), findsOneWidget);

        await tester.tap(find.byKey(const Key('dialog-actions')));
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(find.text('Dialog title'), findsOneWidget);
        expect(picks, 0);

        await tester.tap(find.byKey(const Key('dialog-field')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Green').last);
        await tester.pumpAndSettle();
        expect(picks, 1);
        expect(find.text('Dialog title'), findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Dialog title'), findsNothing);
      },
    );

    testWidgets(
      'sheet over a dialog: Esc, back and outside tap close only the sheet',
      (tester) async {
        await _pump(
          tester,
          Builder(
            builder: (context) => Center(
              child: FilledButton(
                key: const Key('open-dialog'),
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (dialogContext) => AlertDialog(
                    title: const Text('Dialog title'),
                    content: Builder(
                      builder: (contentContext) => FilledButton(
                        key: const Key('dialog-sheet'),
                        onPressed: () => showPircSelectSheet<String>(
                          contentContext,
                          options: _colors(),
                          value: 'blue',
                          title: 'Sheet title',
                        ),
                        child: const Text('Open sheet'),
                      ),
                    ),
                  ),
                ),
                child: const Text('Open dialog'),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('open-dialog')));
        await tester.pumpAndSettle();
        for (final close in <Future<void> Function()>[
          () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
          () => tester.binding.handlePopRoute(),
          () => tester.tapAt(const Offset(10, 10)),
        ]) {
          await tester.tap(find.byKey(const Key('dialog-sheet')));
          await tester.pumpAndSettle();
          expect(find.byKey(_sheetKey), findsOneWidget);
          await close();
          await tester.pumpAndSettle();
          expect(find.byKey(_sheetKey), findsNothing);
          expect(find.text('Dialog title'), findsOneWidget);
        }
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Dialog title'), findsNothing);
      },
    );
  });

  group('motion policy', () {
    testWidgets(
      'menu: full fade+scale, reduced linear fade, system limit, off and midway change',
      (tester) async {
        final preference = ValueNotifier(PircMotionPreference.full);
        addTearDown(preference.dispose);
        await _pumpMotion(
          tester,
          preference,
          Center(
            child: _SelectHost<String>(
              fieldKey: const Key('field'),
              options: _colors(),
              initialValue: 'blue',
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('field')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 75));
        final fullOpacity = _opacityAncestor(tester, find.byKey(_menuKey));
        expect(fullOpacity, isNotNull);
        expect(fullOpacity!, greaterThan(0));
        expect(fullOpacity, lessThan(1));
        final transforms = find.ancestor(
          of: find.byKey(_menuKey),
          matching: find.byType(Transform),
        );
        expect(transforms, findsOneWidget);
        expect(
          tester.widget<Transform>(transforms).transform.storage[0],
          lessThan(1),
        );
        await tester.pumpAndSettle();
        expect(_opacityAncestor(tester, find.byKey(_menuKey)), 1);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        preference.value = PircMotionPreference.reduced;
        await tester.pump();
        await tester.tap(find.byKey(const Key('field')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 75));
        final reducedOpacity = _opacityAncestor(tester, find.byKey(_menuKey));
        expect(reducedOpacity, closeTo(0.5, 0.1));
        expect(
          find.ancestor(
            of: find.byKey(_menuKey),
            matching: find.byType(Transform),
          ),
          findsNothing,
        );
        await tester.pumpAndSettle();
        expect(_opacityAncestor(tester, find.byKey(_menuKey)), 1);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        preference.value = PircMotionPreference.off;
        await tester.pump();
        await tester.tap(find.byKey(const Key('field')));
        await tester.pump();
        expect(find.byKey(_menuKey), findsOneWidget);
        expect(_opacityAncestor(tester, find.byKey(_menuKey)), 1);
        expect(
          find.ancestor(
            of: find.byKey(_menuKey),
            matching: find.byType(Transform),
          ),
          findsNothing,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(find.byKey(_menuKey), findsNothing);

        preference.value = PircMotionPreference.full;
        await tester.pump();
        await tester.tap(find.byKey(const Key('field')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 75));
        expect(_opacityAncestor(tester, find.byKey(_menuKey)), lessThan(1));
        preference.value = PircMotionPreference.off;
        await tester.pump();
        await tester.pump();
        expect(find.byKey(_menuKey), findsOneWidget);
        expect(_opacityAncestor(tester, find.byKey(_menuKey)), 1);
        expect(
          find.ancestor(
            of: find.byKey(_menuKey),
            matching: find.byType(Transform),
          ),
          findsNothing,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(find.byKey(_menuKey), findsNothing);
      },
    );

    testWidgets('system reduce-motion wins over full preference', (
      tester,
    ) async {
      await _pumpMotion(
        tester,
        ValueNotifier(PircMotionPreference.full),
        Center(
          child: _SelectHost<String>(
            fieldKey: const Key('field'),
            options: _colors(),
            initialValue: 'blue',
          ),
        ),
        disableAnimations: true,
      );
      await tester.tap(find.byKey(const Key('field')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      final opacity = _opacityAncestor(tester, find.byKey(_menuKey));
      expect(opacity, closeTo(0.5, 0.1));
      expect(
        find.ancestor(
          of: find.byKey(_menuKey),
          matching: find.byType(Transform),
        ),
        findsNothing,
      );
      await tester.pumpAndSettle();
      expect(_opacityAncestor(tester, find.byKey(_menuKey)), 1);
    });

    testWidgets('sheet: full slide+fade, reduced fade only and off instantly', (
      tester,
    ) async {
      final preference = ValueNotifier(PircMotionPreference.full);
      addTearDown(preference.dispose);
      await _pumpMotion(
        tester,
        preference,
        Center(
          child: Builder(
            builder: (context) => FilledButton(
              key: const Key('open-sheet'),
              onPressed: () => showPircSelectSheet<String>(
                context,
                options: _colors(),
                value: 'blue',
                title: 'Sheet',
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      final opacity = _opacityAncestor(tester, find.byKey(_sheetKey));
      expect(opacity, isNotNull);
      expect(opacity!, greaterThan(0));
      expect(opacity, lessThan(1));
      final translation = find.ancestor(
        of: find.byKey(_sheetKey),
        matching: find.byType(FractionalTranslation),
      );
      expect(translation, findsOneWidget);
      expect(
        tester.widget<FractionalTranslation>(translation).translation.dy,
        isNot(0),
      );
      await tester.pumpAndSettle();
      expect(_opacityAncestor(tester, find.byKey(_sheetKey)), 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      preference.value = PircMotionPreference.reduced;
      await tester.pump();
      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(
        _opacityAncestor(tester, find.byKey(_sheetKey)),
        closeTo(0.5, 0.1),
      );
      expect(
        find.ancestor(
          of: find.byKey(_sheetKey),
          matching: find.byType(FractionalTranslation),
        ),
        findsNothing,
      );
      await tester.pumpAndSettle();
      expect(_opacityAncestor(tester, find.byKey(_sheetKey)), 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      preference.value = PircMotionPreference.off;
      await tester.pump();
      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pump();
      expect(find.byKey(_sheetKey), findsOneWidget);
      expect(_opacityAncestor(tester, find.byKey(_sheetKey)), 1);
      expect(
        find.ancestor(
          of: find.byKey(_sheetKey),
          matching: find.byType(FractionalTranslation),
        ),
        findsNothing,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(_sheetKey), findsNothing);
    });

    testWidgets('option row color transition follows the policy', (
      tester,
    ) async {
      final preference = ValueNotifier(PircMotionPreference.full);
      addTearDown(preference.dispose);
      await _pumpMotion(
        tester,
        preference,
        const PircOptionRow(label: 'Row', selected: true),
      );
      AnimatedContainer animated() =>
          tester.widget<AnimatedContainer>(find.byType(AnimatedContainer));
      expect(animated().duration, PircMotion.fast);
      expect(animated().curve, PircMotion.ease);

      preference.value = PircMotionPreference.reduced;
      await tester.pump();
      expect(animated().duration, PircMotion.fast);
      expect(animated().curve, Curves.linear);

      preference.value = PircMotionPreference.off;
      await tester.pump();
      expect(animated().duration, Duration.zero);
    });
  });

  group('PanelTabs', () {
    testWidgets(
      'overflow menu keeps the selected tab and uses the shared menu',
      (tester) async {
        await _pump(tester, const _TabsHost());
        expect(find.text('Context'), findsOneWidget);
        expect(find.byTooltip('More'), findsOneWidget);
        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsOneWidget);
        expect(find.text('Context'), findsNWidgets(2));
        final check = find.byIcon(LucideIcons.check);
        expect(check, findsOneWidget);
        final checkedRow = find.ancestor(
          of: find.text('Context').last,
          matching: find.byType(PircOptionRow),
        );
        expect(tester.widget<PircOptionRow>(checkedRow).selected, isTrue);
        await tester.tap(find.text('Checkpoints').last);
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(find.text('Checkpoints'), findsOneWidget);
        expect(find.text('Context'), findsNothing);
        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<PircOptionRow>(
                find.ancestor(
                  of: find.text('Checkpoints').last,
                  matching: find.byType(PircOptionRow),
                ),
              )
              .selected,
          isTrue,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        await tester.tap(find.text('Files').last);
        await tester.pumpAndSettle();
        expect(find.text('More'), findsOneWidget);
        expect(find.text('Checkpoints'), findsNothing);
      },
    );
  });
}

Color? _focusedRowBorder(WidgetTester tester, String label) {
  final row = find.ancestor(
    of: find.text(label).last,
    matching: find.byType(PircOptionRow),
  );
  final animated = tester.widgetList<AnimatedContainer>(
    find.descendant(of: row, matching: find.byType(AnimatedContainer)),
  );
  for (final container in animated) {
    final decoration = container.foregroundDecoration;
    if (decoration is BoxDecoration && decoration.border is Border) {
      return (decoration.border! as Border).top.color;
    }
  }
  return null;
}
