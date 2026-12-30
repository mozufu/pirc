import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/ui_gate_baseline.dart';

enum _Kind { dropdown, menu, picker, overlay }

const _apis = <String, _Kind>{
  'DropdownButton': _Kind.dropdown,
  'DropdownButtonFormField': _Kind.dropdown,
  'DropdownMenu': _Kind.dropdown,
  'PopupMenuButton': _Kind.menu,
  'MenuAnchor': _Kind.menu,
  'RawMenuAnchor': _Kind.menu,
  'RawMenuAnchorGroup': _Kind.menu,
  'MenuBar': _Kind.menu,
  'SubmenuButton': _Kind.menu,
  'MenuItemButton': _Kind.menu,
  'CheckboxMenuButton': _Kind.menu,
  'RadioMenuButton': _Kind.menu,
  'CupertinoMenuAnchor': _Kind.menu,
  'showMenu': _Kind.menu,
  'AdaptiveTextSelectionToolbar': _Kind.menu,
  'TextSelectionToolbar': _Kind.menu,
  'CupertinoTextSelectionToolbar': _Kind.menu,
  'CupertinoAdaptiveTextSelectionToolbar': _Kind.menu,
  'DesktopTextSelectionToolbar': _Kind.menu,
  'CupertinoDesktopTextSelectionToolbar': _Kind.menu,
  'TextSelectionToolbarLayoutDelegate': _Kind.menu,
  'SpellCheckSuggestionsToolbar': _Kind.menu,
  'CupertinoSpellCheckSuggestionsToolbar': _Kind.menu,
  'SearchAnchor': _Kind.menu,
  'showDatePicker': _Kind.picker,
  'showDateRangePicker': _Kind.picker,
  'showTimePicker': _Kind.picker,
  'Autocomplete': _Kind.picker,
  'RawAutocomplete': _Kind.picker,
  'CalendarDatePicker': _Kind.picker,
  'DatePickerDialog': _Kind.picker,
  'DateRangePickerDialog': _Kind.picker,
  'TimePickerDialog': _Kind.picker,
  'CupertinoPicker': _Kind.picker,
  'CupertinoDatePicker': _Kind.picker,
  'CupertinoTimerPicker': _Kind.picker,
  'PopupRoute': _Kind.overlay,
  'RawDialogRoute': _Kind.overlay,
  'DialogRoute': _Kind.overlay,
  'ModalBottomSheetRoute': _Kind.overlay,
  'CupertinoDialogRoute': _Kind.overlay,
  'CupertinoModalPopupRoute': _Kind.overlay,
  'CupertinoSheetRoute': _Kind.overlay,
  'showDialog': _Kind.overlay,
  'showRawDialog': _Kind.overlay,
  'showModalBottomSheet': _Kind.overlay,
  'showCupertinoSheet': _Kind.overlay,
  'showGeneralDialog': _Kind.overlay,
  'showBottomSheet': _Kind.overlay,
  'showAdaptiveDialog': _Kind.overlay,
  'showCupertinoDialog': _Kind.overlay,
  'showCupertinoModalPopup': _Kind.overlay,
  'showLicensePage': _Kind.overlay,
  'showAboutDialog': _Kind.overlay,
  'showAdaptiveAboutDialog': _Kind.overlay,
  'showSearch': _Kind.overlay,
  'showSnackBar': _Kind.overlay,
  'showMaterialBanner': _Kind.overlay,
  'Overlay': _Kind.overlay,
  'OverlayEntry': _Kind.overlay,
  'OverlayPortal': _Kind.overlay,
};

class _Call {
  const _Call(this.path, this.line, this.column, this.api, this.kind);

  final String path;
  final int line;
  final int column;
  final String api;
  final _Kind kind;
}

class _CallCollector extends RecursiveAstVisitor<void> {
  _CallCollector(this.path, this.lineInfo, this.importPrefixes);

  final String path;
  final LineInfo lineInfo;
  final Set<String> importPrefixes;
  final calls = <_Call>[];

  void _add(String api, int offset) {
    final kind = _apis[api];
    if (kind == null) return;
    final at = lineInfo.getLocation(offset);
    calls.add(_Call(path, at.lineNumber, at.columnNumber, api, kind));
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final method = node.methodName;
    if (_apis.containsKey(method.name)) {
      _add(method.name, method.offset);
    } else if (node.target case final SimpleIdentifier target) {
      _add(target.name, target.offset);
    } else if (node.target case final PrefixedIdentifier target) {
      _add(target.identifier.name, target.identifier.offset);
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final type = node.constructorName.type;
    final prefix = type.importPrefix;
    // Without resolution, `const Foo.bar()` may be read as prefix `Foo` and
    // type `bar`. An actual import prefix is declared in the unit.
    final usePrefix =
        prefix != null && !importPrefixes.contains(prefix.name.lexeme);
    final token = usePrefix ? prefix.name : type.name;
    _add(token.lexeme, token.offset);
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    final superclass = node.extendsClause?.superclass;
    if (superclass != null) {
      final prefix = superclass.importPrefix;
      final usePrefix =
          prefix != null && !importPrefixes.contains(prefix.name.lexeme);
      final token = usePrefix ? prefix.name : superclass.name;
      _add(token.lexeme, token.offset);
    }
    super.visitClassDeclaration(node);
  }
}

List<_Call> _scanSource(String source, {String path = ''}) {
  final parsed = parseString(
    content: source,
    path: path,
    throwIfDiagnostics: false,
  );
  if (parsed.errors.isNotEmpty) {
    throw StateError('Cannot parse $path: ${parsed.errors.first}');
  }
  final prefixes = {
    for (final directive in parsed.unit.directives.whereType<ImportDirective>())
      if (directive.prefix case final prefix?) prefix.name,
  };
  final visitor = _CallCollector(path, parsed.lineInfo, prefixes);
  parsed.unit.accept(visitor);
  return visitor.calls;
}

class _RepoScan {
  _RepoScan(this.calls, this.files);

  final List<_Call> calls;
  final Map<String, int> files;
}

_RepoScan _scanRepository(Directory root) {
  final calls = <_Call>[];
  final counts = <String, int>{};
  final prefix = '${root.absolute.path}${Platform.pathSeparator}';
  for (final tree in ['apps/app/lib', 'packages/pirc_ui/lib']) {
    final directory = Directory('${root.path}/$tree');
    if (!directory.existsSync()) throw StateError('Missing $tree');
    final files =
        directory
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    counts[tree] = 0;
    for (final file in files) {
      final absolute = file.absolute.path;
      if (!absolute.startsWith(prefix)) {
        throw StateError('File outside repository: $absolute');
      }
      final path = absolute
          .substring(prefix.length)
          .replaceAll(Platform.pathSeparator, '/');
      calls.addAll(_scanSource(file.readAsStringSync(), path: path));
      counts[tree] = counts[tree]! + 1;
    }
  }
  return _RepoScan(calls, counts);
}

class _Wrapper {
  const _Wrapper({
    required this.path,
    required this.calls,
    required this.component,
    required this.legend,
    required this.gallery,
    required this.tests,
  });

  final String path;
  final Map<String, int> calls;
  final String component;
  final List<String> legend;
  final List<String> gallery;
  final List<String> tests;
}

/// Shared pirc_ui wrappers allowed to call framework APIs directly. Evidence
/// may live in standalone test or documentation files; no fixed file or
/// heading is required, but every listed file must mention the component.
const _sharedWrappers = <_Wrapper>[
  _Wrapper(
    path: 'packages/pirc_ui/lib/src/components/pirc_hold_chooser.dart',
    // `Overlay.of` only measures where the button stands.
    calls: {'OverlayPortal': 1, 'Overlay': 1},
    component: 'PircHoldChooser',
    legend: ['docs/design/components.md'],
    gallery: ['packages/pirc_ui/test/support/hold_chooser_gallery.dart'],
    tests: ['packages/pirc_ui/test/hold_chooser_test.dart'],
  ),
  _Wrapper(
    path: 'packages/pirc_ui/lib/src/components/pirc_select_sheet.dart',
    calls: {'PopupRoute': 1},
    component: 'PircSelectSheet',
    legend: ['docs/design/components.md'],
    gallery: ['packages/pirc_ui/test/support/gallery.dart'],
    tests: ['packages/pirc_ui/test/select_sheet_test.dart'],
  ),
  _Wrapper(
    path: 'packages/pirc_ui/lib/src/components/select_menu_overlay.dart',
    calls: {'PopupRoute': 1},
    component: 'PircActionMenu',
    legend: ['docs/design/components.md'],
    gallery: ['packages/pirc_ui/test/support/gallery.dart'],
    tests: ['packages/pirc_ui/test/action_menu_test.dart'],
  ),
  _Wrapper(
    path: 'packages/pirc_ui/lib/src/components/pirc_sheet.dart',
    calls: {'PopupRoute': 1},
    component: 'PircSheet',
    legend: ['docs/design/first-run-controls.md'],
    gallery: ['packages/pirc_ui/test/support/pirc_sheet_gallery.dart'],
    tests: ['packages/pirc_ui/test/pirc_sheet_test.dart'],
  ),
  _Wrapper(
    path: 'packages/pirc_ui/lib/src/components/time_picker.dart',
    calls: {'RawDialogRoute': 1},
    component: 'PircTimePicker',
    legend: ['docs/design/controls.md'],
    gallery: ['packages/pirc_ui/test/support/time_picker_gallery.dart'],
    tests: ['packages/pirc_ui/test/time_picker_test.dart'],
  ),
  _Wrapper(
    path: 'packages/pirc_ui/lib/src/components/selection_toolbar.dart',
    calls: {'TextSelectionToolbarLayoutDelegate': 1},
    component: 'PircTextSelectionToolbar',
    legend: ['docs/design/controls.md'],
    gallery: ['packages/pirc_ui/test/support/selection_toolbar_gallery.dart'],
    tests: ['packages/pirc_ui/test/selection_toolbar_test.dart'],
  ),
];

List<String> _baselineProblems(Map<String, Map<String, int>> baseline) => [
  for (final entry in baseline.entries)
    if (!entry.key.endsWith('.dart') ||
        entry.key.contains('*') ||
        !(entry.key.startsWith('apps/app/lib/') ||
            entry.key.startsWith('packages/pirc_ui/lib/')) ||
        entry.value.isEmpty ||
        entry.value.values.any((count) => count <= 0))
      '${entry.key}: baseline keys must be exact files with positive counts',
];

List<String> _findViolations(
  Iterable<_Call> calls,
  Map<String, Map<String, int>> baseline,
  List<_Wrapper> wrappers,
) {
  final allowances = <String, Map<String, int>>{};
  for (final wrapper in wrappers) {
    final byApi = allowances.putIfAbsent(wrapper.path, () => {});
    for (final entry in wrapper.calls.entries) {
      byApi[entry.key] = (byApi[entry.key] ?? 0) + entry.value;
    }
  }
  final grouped = <String, Map<_Kind, List<_Call>>>{};
  for (final call in calls) {
    final left = allowances[call.path]?[call.api] ?? 0;
    if (left > 0) {
      allowances[call.path]![call.api] = left - 1;
      continue;
    }
    grouped
        .putIfAbsent(call.path, () => {})
        .putIfAbsent(call.kind, () => [])
        .add(call);
  }
  final failures = <String>[];
  final paths = grouped.keys.toList()..sort();
  for (final path in paths) {
    final kinds = grouped[path]!.keys.toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    for (final kind in kinds) {
      final found = grouped[path]![kind]!;
      final allowed = baseline[path]?[kind.name] ?? 0;
      if (found.length <= allowed) continue;
      failures.add(
        '$path: ${found.length} ${kind.name} call(s), baseline allows $allowed.',
      );
      for (final call in found) {
        failures.add('  ${call.path}:${call.line}:${call.column} ${call.api}');
      }
      failures.add(switch (kind) {
        _Kind.dropdown =>
          'Use the shared pirc_ui select field (UI gate item 5, P0-2g).',
        _Kind.menu =>
          'Use the shared pirc_ui action menu (UI gate item 5, P0-2g).',
        _Kind.picker =>
          'Use the shared pirc_ui picker (UI gate item 5, P0-2g).',
        _Kind.overlay =>
          'Use the shared pirc_ui overlay wrapper (UI gate item 5, P0-2c).',
      });
    }
  }
  return failures;
}

List<String> _wrapperProblems(
  Iterable<_Wrapper> wrappers,
  Map<String, String> files,
) {
  final problems = <String>[];
  final seen = <String>{};
  for (final wrapper in wrappers) {
    final path = wrapper.path;
    if (!path.startsWith('packages/pirc_ui/lib/src/') ||
        !path.endsWith('.dart') ||
        path.contains('*') ||
        !files.containsKey(path)) {
      problems.add('$path: exact wrapper implementation file is missing');
    }
    if (wrapper.calls.isEmpty) problems.add('$path: no wrapper calls listed');
    for (final entry in wrapper.calls.entries) {
      if (!_apis.containsKey(entry.key)) {
        problems.add('$path: ${entry.key} is not tracked');
      }
      if (entry.value <= 0) {
        problems.add('$path: ${entry.key} count must be positive');
      }
      if (!seen.add('$path::${entry.key}')) {
        problems.add('$path: duplicate ${entry.key}');
      }
    }
    if (wrapper.component.trim().isEmpty) {
      problems.add('$path: component name is required');
    }
    void evidence(String label, List<String> paths, bool Function(String) ok) {
      if (paths.isEmpty) {
        problems.add('$path: missing $label evidence');
        return;
      }
      for (final evidencePath in paths) {
        final source = files[evidencePath];
        if (!ok(evidencePath) || source == null) {
          problems.add('$path: $label evidence $evidencePath is missing');
        } else if (!source.contains(wrapper.component)) {
          problems.add(
            '$path: $label evidence $evidencePath does not mention '
            '${wrapper.component}',
          );
        }
      }
    }

    evidence(
      'legend',
      wrapper.legend,
      (p) => p.startsWith('docs/') && p.endsWith('.md'),
    );
    evidence(
      'gallery',
      wrapper.gallery,
      (p) => p.startsWith('packages/pirc_ui/test/') && p.endsWith('.dart'),
    );
    evidence(
      'tests',
      wrapper.tests,
      (p) => p.startsWith('packages/pirc_ui/test/') && p.endsWith('_test.dart'),
    );
  }
  return problems;
}

Map<String, String> _readFiles(Directory root, Iterable<String> paths) {
  final sources = <String, String>{};
  for (final path in paths.toSet()) {
    final file = File('${root.path}/$path');
    if (file.existsSync()) sources[path] = file.readAsStringSync();
  }
  return sources;
}

Directory _repoRoot() {
  var directory = Directory.current.absolute;
  while (true) {
    if (File('${directory.path}/apps/app/pubspec.yaml').existsSync() &&
        File('${directory.path}/packages/pirc_ui/pubspec.yaml').existsSync()) {
      return directory;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Repository root not found from ${Directory.current}.');
    }
    directory = parent;
  }
}

void main() {
  final root = _repoRoot();

  test('UI gate baseline is exact per-file overlay-only allowances', () {
    expect(_baselineProblems(uiGateBaseline), isEmpty);
    expect(uiGateBaseline.values.expand((kinds) => kinds.keys).toSet(), {
      'overlay',
    });
    expect(
      _baselineProblems({
        'apps/app/lib': {'overlay': 1},
      }),
      isNotEmpty,
    );
    expect(
      _baselineProblems({
        'apps/app/lib/src/*.dart': {'menu': 1},
      }),
      isNotEmpty,
    );
  });

  test('no new direct dropdown, menu, picker or overlay calls', () {
    final scan = _scanRepository(root);
    expect(scan.files['apps/app/lib'], greaterThan(0));
    expect(scan.files['packages/pirc_ui/lib'], greaterThan(0));
    final failures = _findViolations(
      scan.calls,
      uiGateBaseline,
      _sharedWrappers,
    );
    expect(failures, isEmpty, reason: failures.join('\n'));
  });

  test('shared wrapper evidence is complete', () {
    final paths = [
      for (final wrapper in _sharedWrappers) ...[
        wrapper.path,
        ...wrapper.legend,
        ...wrapper.gallery,
        ...wrapper.tests,
      ],
    ];
    final problems = _wrapperProblems(_sharedWrappers, _readFiles(root, paths));
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test('PircSheet wrapper registry is exact for the AST scanner', () {
    final wrapper = _sharedWrappers.singleWhere(
      (entry) => entry.component == 'PircSheet',
    );
    expect(wrapper.path, 'packages/pirc_ui/lib/src/components/pirc_sheet.dart');
    expect(wrapper.calls, {'PopupRoute': 1});
    expect(wrapper.legend, ['docs/design/first-run-controls.md']);
    expect(wrapper.gallery, [
      'packages/pirc_ui/test/support/pirc_sheet_gallery.dart',
    ]);
    expect(wrapper.tests, ['packages/pirc_ui/test/pirc_sheet_test.dart']);
    final source = File('${root.path}/${wrapper.path}').readAsStringSync();
    final calls = _scanSource(source, path: wrapper.path);
    expect(calls.map((call) => '${call.kind.name}:${call.api}').toList(), [
      'overlay:PopupRoute',
    ]);
    // One extra direct overlay in the wrapper would exceed its allowance.
    final withExtra = [
      ...calls,
      _Call(wrapper.path, 1, 1, 'showModalBottomSheet', _Kind.overlay),
    ];
    final failures = _findViolations(
      withExtra,
      uiGateBaseline,
      _sharedWrappers,
    );
    expect(
      failures.join('\n'),
      contains('${wrapper.path}: 1 overlay call(s), baseline allows 0.'),
    );
    expect(failures.join('\n'), contains('showModalBottomSheet'));
  });

  group('AST scanner', () {
    test(
      'finds aliases, generics, multiline, named calls and interpolation',
      () {
        const source = r'''
import 'package:flutter/material.dart' as m;
final a = m.DropdownButton<String>(value: null, items: const []);
final b = DropdownMenu<Map<String, Object?>>(dropdownMenuEntries: const []);
final c = m
    .showDialog<Map<String, Object?>>(context: c, builder: b);
final d = PopupMenuButton<int>.icon(icon: i, itemBuilder: b);
final e = Messenger.of(c).showSnackBar(const SnackBar(content: Text('x')));
final f = showTimePicker(context: c, initialTime: t);
final g = m.DropdownButton
    <String?>(value: null, items: const []);
final h = DropdownButton.icon();
final i = showDatePicker(context: c, firstDate: d, lastDate: e);
final j = MenuAnchor(menuChildren: const []);
final k = showGeneralDialog<void>(context: c, pageBuilder: null);
final l = showLicensePage(context: c);
final n = OverlayEntry(builder: b);
final o = OverlayPortal(overlayChildBuilder: b);
final p = 'prefix ${showDialog<void>(context: c, builder: b)} suffix';
final q = m.DropdownButton.icon();
final r = const DropdownButton.icon();
''';
        final calls = _scanSource(source);
        expect(calls.map((call) => '${call.kind.name}:${call.api}'), [
          'dropdown:DropdownButton',
          'dropdown:DropdownMenu',
          'overlay:showDialog',
          'menu:PopupMenuButton',
          'overlay:showSnackBar',
          'picker:showTimePicker',
          'dropdown:DropdownButton',
          'dropdown:DropdownButton',
          'picker:showDatePicker',
          'menu:MenuAnchor',
          'overlay:showGeneralDialog',
          'overlay:showLicensePage',
          'overlay:OverlayEntry',
          'overlay:OverlayPortal',
          'overlay:showDialog',
          'dropdown:DropdownButton',
          'dropdown:DropdownButton',
        ]);
      },
    );

    test('ignores docs, comments, literals, declarations and tear-offs', () {
      const source = r'''
// showDialog(context: context, builder: block);
/// Prefer the shared wrapper over DropdownButton<String>(items: []).
/* nested /* PopupMenuButton<int>( */ showMenu(context); */
final a = 'showDialog()';
final b = "DropdownButton<String>(";
final c = r'showTimePicker(context: context)';
final d = """
showSnackBar(...)
DropdownMenu(
""";
final e = "${'showDialog()'}";
final otherNamedCtor = const MyWidget.showDialog();
final tearOff = showDialog;
void showDialog(Object context) {}
void showTimePicker() {}
Future<bool> showMenu() async => true;
class DropdownButton<T> {
  const DropdownButton({super.key});
  factory DropdownButton.icon() = _DropdownButton;
}
class Panel {
  void showSnackBar(String message) {}
}
''';
      expect(_scanSource(source), isEmpty);
    });

    test('reports exact locations through comments and line breaks', () {
      const source =
          'final a = 1;\n'
          'final b = showDialog<void>( /* note */\n'
          '  context,\n'
          '  builder: b,\n'
          ');\n';
      final call = _scanSource(source).single;
      expect((call.api, call.line, call.column), ('showDialog', 2, 11));
    });

    test('tracks new Flutter entry points and route subclasses', () {
      const source = '''
import 'package:flutter/material.dart' as m;
class MenuRoute extends PopupRoute<void> {}
class AliasedRoute extends m.ModalBottomSheetRoute<void> {}
class DialogHost extends RawDialogRoute<void> {}
class OtherWidget extends StatelessWidget {}
final a = showRawDialog<void>(context: context, builder: null);
final b = showAdaptiveAboutDialog(context: context);
final c = showCupertinoSheet<void>(context: context, pageBuilder: null);
final d = showMaterialBanner(const MaterialBanner(content: Text('x')));
final e = CupertinoMenuAnchor(menuChildren: const []);
final f = TextSelectionToolbar.editableText(editableTextState: state);
final g = RawMenuAnchor(menuChildren: const []);
final h = TextSelectionToolbarLayoutDelegate(anchorAbove: offset);
''';
      final calls = _scanSource(source);
      expect(calls.map((call) => '${call.kind.name}:${call.api}'), [
        'overlay:PopupRoute',
        'overlay:ModalBottomSheetRoute',
        'overlay:RawDialogRoute',
        'overlay:showRawDialog',
        'overlay:showAdaptiveAboutDialog',
        'overlay:showCupertinoSheet',
        'overlay:showMaterialBanner',
        'menu:CupertinoMenuAnchor',
        'menu:TextSelectionToolbar',
        'menu:RawMenuAnchor',
        'menu:TextSelectionToolbarLayoutDelegate',
      ]);
    });
  });

  group('baseline ratchet', () {
    _Call call(String path, String api, _Kind kind) =>
        _Call(path, 1, 1, api, kind);

    test('counts may decrease per file and kind but never increase', () {
      final calls = [
        call('apps/app/lib/src/a.dart', 'showDialog', _Kind.overlay),
        call('apps/app/lib/src/a.dart', 'showDialog', _Kind.overlay),
        call('apps/app/lib/src/a.dart', 'DropdownButton', _Kind.dropdown),
      ];
      expect(
        _findViolations(calls, const {
          'apps/app/lib/src/a.dart': {'overlay': 3, 'dropdown': 1},
        }, const []),
        isEmpty,
      );
      final failures = _findViolations(calls, const {
        'apps/app/lib/src/a.dart': {'overlay': 1, 'dropdown': 1},
      }, const []);
      final text = failures.join('\n');
      expect(
        text,
        contains(
          'apps/app/lib/src/a.dart: 2 overlay call(s), baseline allows 1',
        ),
      );
      expect(text, contains('a.dart:1:1 showDialog'));
      expect(text, contains('shared pirc_ui overlay wrapper'));
    });

    test('package-wide keys and wrong wrapper files do not exempt', () {
      final calls = [
        call('apps/app/lib/src/menus.dart', 'showMenu', _Kind.menu),
        call(
          'packages/pirc_ui/lib/src/components/menus.dart',
          'showMenu',
          _Kind.menu,
        ),
        call(
          'packages/pirc_ui/lib/src/components/menus.dart',
          'showMenu',
          _Kind.menu,
        ),
        call(
          'packages/pirc_ui/lib/src/components/menus.dart',
          'showDialog',
          _Kind.overlay,
        ),
      ];
      const wrapper = _Wrapper(
        path: 'packages/pirc_ui/lib/src/components/menus.dart',
        calls: {'showMenu': 1},
        component: 'ActionMenu',
        legend: [],
        gallery: [],
        tests: [],
      );
      final text = _findViolations(
        calls,
        const {
          'apps/app/lib': {'menu': 99},
        },
        const [wrapper],
      ).join('\n');
      expect(
        text,
        contains(
          'apps/app/lib/src/menus.dart: 1 menu call(s), baseline allows 0',
        ),
      );
      expect(
        text,
        contains(
          'packages/pirc_ui/lib/src/components/menus.dart: 1 menu call(s), '
          'baseline allows 0',
        ),
      );
      expect(
        text,
        contains(
          'packages/pirc_ui/lib/src/components/menus.dart: 1 overlay '
          'call(s), baseline allows 0',
        ),
      );
    });
  });

  group('shared wrapper evidence', () {
    const wrapper = _Wrapper(
      path: 'packages/pirc_ui/lib/src/components/action_menu.dart',
      calls: {'showMenu': 1},
      component: 'ActionMenu',
      legend: ['docs/design/action_menu_notes.md'],
      gallery: ['packages/pirc_ui/test/action_menu_examples_test.dart'],
      tests: ['packages/pirc_ui/test/action_menu_test.dart'],
    );
    const files = {
      'packages/pirc_ui/lib/src/components/action_menu.dart':
          'class ActionMenu {}',
      'docs/design/action_menu_notes.md':
          'ActionMenu is the shared action menu.', // no heading needed
      'packages/pirc_ui/test/action_menu_examples_test.dart':
          'Widget example() => ActionMenu();',
      'packages/pirc_ui/test/action_menu_test.dart':
          "testWidgets('ActionMenu opens', (tester) async {});",
    };

    test('accepts standalone legend and standalone gallery/test files', () {
      expect(_wrapperProblems(const [wrapper], files), isEmpty);
    });

    test('rejects missing files, wrong paths and missing component names', () {
      expect(
        _wrapperProblems(const [
          wrapper,
        ], {...files}..remove(wrapper.path)).join('\n'),
        contains('exact wrapper implementation'),
      );
      expect(
        _wrapperProblems(
          const [wrapper],
          {...files, wrapper.legend.single: 'No mention'},
        ).join('\n'),
        contains('does not mention ActionMenu'),
      );
      expect(
        _wrapperProblems(const [
          wrapper,
        ], {...files}..remove(wrapper.gallery.single)).join('\n'),
        contains('gallery evidence'),
      );
      const malicious = _Wrapper(
        path: 'packages/pirc_ui/lib/src/components/*.dart',
        calls: {'showPircMenu': 1},
        component: 'ActionMenu',
        legend: ['packages/pirc_ui/test/action_menu_test.dart'],
        gallery: ['packages/pirc_ui/test/action_menu_examples_test.dart'],
        tests: ['packages/pirc_ui/test/action_menu_test.dart'],
      );
      final text = _wrapperProblems(const [malicious], files).join('\n');
      expect(text, contains('exact wrapper implementation'));
      expect(text, contains('not tracked'));
      expect(text, contains('legend evidence'));
    });
  });
}
