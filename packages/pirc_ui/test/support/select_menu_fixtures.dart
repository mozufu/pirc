import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

const menuKey = ValueKey<String>('pirc-select-menu');
const sheetKey = ValueKey<String>('pirc-select-sheet');
const sheetHandleKey = ValueKey<String>('pirc-select-sheet-handle');

class PircTestApp extends StatelessWidget {
  const PircTestApp({
    super.key,
    required this.home,
    this.brightness = Brightness.light,
    this.preference = PircMotionPreference.system,
    this.disableAnimations = false,
    this.locale,
    this.localizationsDelegates,
  });

  final Widget home;
  final Brightness brightness;
  final PircMotionPreference preference;
  final bool disableAnimations;
  final Locale? locale;
  final Iterable<LocalizationsDelegate<dynamic>>? localizationsDelegates;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: PircTheme.of(brightness),
      locale: locale,
      supportedLocales: locale == null ? const [Locale('en')] : [locale!],
      localizationsDelegates: localizationsDelegates,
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

Future<void> pumpPirc(
  WidgetTester tester,
  Widget home, {
  Brightness brightness = Brightness.light,
  Size size = const Size(375, 812),
  PircMotionPreference preference = PircMotionPreference.system,
  bool disableAnimations = false,
  EdgeInsets padding = EdgeInsets.zero,
  EdgeInsets viewInsets = EdgeInsets.zero,
  Locale? locale,
  Iterable<LocalizationsDelegate<dynamic>>? localizationsDelegates,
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
    PircTestApp(
      home: home,
      brightness: brightness,
      preference: preference,
      disableAnimations: disableAnimations,
      locale: locale,
      localizationsDelegates: localizationsDelegates,
    ),
  );
  await tester.pump();
}

Future<void> pumpPircMotion(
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
      builder: (context, value, _) => PircTestApp(
        home: home,
        preference: value,
        disableAnimations: disableAnimations,
      ),
    ),
  );
  await tester.pump();
}

List<PircSelectOption<String>> colorOptions({bool withLong = false}) => [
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

List<PircSelectOption<String>> actionOptions() => const [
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

List<PircSelectOption<int>> numberOptions(int count, {int selected = 0}) => [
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

class SelectHost<T> extends StatefulWidget {
  const SelectHost({
    super.key,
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
    this.closeLabel,
    this.barrierLabel,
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
  final String? closeLabel;
  final String? barrierLabel;
  final String? semanticLabel;
  final bool autofocus;

  @override
  State<SelectHost<T>> createState() => _SelectHostState<T>();
}

class _SelectHostState<T> extends State<SelectHost<T>> {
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
      barrierLabel: widget.barrierLabel,
      semanticLabel: widget.semanticLabel,
      autofocus: widget.autofocus,
    );
  }
}

class TabsHost extends StatefulWidget {
  const TabsHost({super.key});

  @override
  State<TabsHost> createState() => _TabsHostState();
}

class _TabsHostState extends State<TabsHost> {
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

Color? fieldBorderColor(WidgetTester tester, Finder scope) {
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

double? opacityAncestor(WidgetTester tester, Finder child) {
  final opacities = find.ancestor(of: child, matching: find.byType(Opacity));
  if (opacities.evaluate().isEmpty) return null;
  return tester.widget<Opacity>(opacities.first).opacity;
}

/// How far [child] is slid down, as a share of its height.
double slideAncestor(WidgetTester tester, Finder child) => tester
    .widget<FractionalTranslation>(
      find.ancestor(of: child, matching: find.byType(FractionalTranslation)),
    )
    .translation
    .dy;

Color? focusedRowBorderColor(WidgetTester tester, String label) {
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

List<String?> modalBarrierLabels(WidgetTester tester) => tester
    .widgetList<ModalBarrier>(find.byType(ModalBarrier))
    .map((barrier) => barrier.semanticsLabel)
    .whereType<String>()
    .toList();
