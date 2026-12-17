import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'support/ui_gate_baseline.dart';
import 'support/ui_gate_scan.dart';

void main() {
  final root = _findRepoRoot();

  group('UI gate quick check', () {
    test('baseline uses exact files under the two packages', () {
      expect(
        uiGateBaselineProblems(uiGateBaseline),
        isEmpty,
        reason: uiGateBaselineProblems(uiGateBaseline).join('\n'),
      );
      final packageWide = <String, Map<UiGateKind, int>>{
        'apps/app/lib': {UiGateKind.overlay: 1},
      };
      expect(uiGateBaselineProblems(packageWide), isNotEmpty);
      final wildcard = <String, Map<UiGateKind, int>>{
        'apps/app/lib/src/*.dart': {UiGateKind.menu: 1},
      };
      expect(uiGateBaselineProblems(wildcard), isNotEmpty);
    });

    test('no new direct dropdown, menu, picker or overlay calls', () {
      final scan = scanUiGateSources(root);
      expect(scan.calls, isNotEmpty);
      expect(
        scan.calls.any((call) => call.path.startsWith('apps/app/lib/')),
        isTrue,
      );
      expect(
        scan.calls.any((call) => call.path.startsWith('packages/pirc_ui/lib/')),
        isTrue,
      );
      final violations = findUiGateViolations(
        scan: scan,
        baseline: uiGateBaseline,
        sharedWrappers: uiGateSharedWrappers,
      );
      expect(violations, isEmpty, reason: formatUiGateViolations(violations));
    });

    test('shared wrapper exemptions require legend, gallery and tests', () {
      final problems = _sharedWrapperProblems(root);
      expect(problems, isEmpty, reason: problems.join('\n'));
    });
  });

  group('UI gate scanner', () {
    test('finds generic, multiline, named and aliased calls', () {
      const source = '''import 'package:flutter/material.dart' as m;
final a = m.DropdownButton<String>(
  value: null,
  items: const [],
);
final b = DropdownMenu<Map<String, Object?>>(
  dropdownMenuEntries: const [],
);
final c = m
    .showDialog<Map<String, Object?>>(
  context,
  builder: (_) => const SizedBox(),
);
final d = PopupMenuButton<int>.icon(
  icon: const Icon(Icons.more_horiz),
  itemBuilder: (_) => const [],
);
final e = Messenger.of(context)
    .showSnackBar(const SnackBar(content: Text('x')));
final f = showTimePicker(
  context: context,
  initialTime: initial,
);
final g = m.DropdownButton
    <String?>(
  value: null,
  items: const [],
);
''';
      final calls = scanDartSource(source);
      expect(calls.map((call) => call.api).toList(), [
        'DropdownButton',
        'DropdownMenu',
        'showDialog',
        'PopupMenuButton',
        'showSnackBar',
        'showTimePicker',
        'DropdownButton',
      ]);
      expect(calls.map((call) => call.kind).toList(), [
        UiGateKind.dropdown,
        UiGateKind.dropdown,
        UiGateKind.overlay,
        UiGateKind.menu,
        UiGateKind.overlay,
        UiGateKind.picker,
        UiGateKind.dropdown,
      ]);
    });

    test('finds menu, picker and direct overlay entry points', () {
      const source = '''
final a = showDatePicker(context: context, firstDate: first, lastDate: last);
final b = MenuAnchor(menuChildren: const []);
final c = showGeneralDialog<void>(context: context, pageBuilder: null);
final d = showLicensePage(context: context);
final e = OverlayEntry(builder: (_) => const SizedBox());
final f = OverlayPortal(overlayChildBuilder: (_) => const SizedBox());
''';
      expect(scanDartSource(source).map((call) => call.api).toList(), [
        'showDatePicker',
        'MenuAnchor',
        'showGeneralDialog',
        'showLicensePage',
        'OverlayEntry',
        'OverlayPortal',
      ]);
      expect(scanDartSource(source).map((call) => call.kind).toList(), [
        UiGateKind.picker,
        UiGateKind.menu,
        UiGateKind.overlay,
        UiGateKind.overlay,
        UiGateKind.overlay,
        UiGateKind.overlay,
      ]);
    });

    test('ignores docs, comments, strings and interpolations', () {
      const source = r'''
// showDialog(context: context, builder: (context) => const SizedBox());
/// Prefer the shared wrapper over DropdownButton<String>(items: []).
/* nested /* PopupMenuButton<int>( */ showMenu(context) */
final a = 'showDialog()';
final b = "DropdownButton<String>(";
final c = r'showTimePicker(context: context)';
final d = """
showSnackBar(...)
DropdownMenu(
""";
final e = "prefix ${'showDialog()'} suffix";
final f = "prefix ${helper('DropdownButton(')} suffix";
''';
      expect(scanDartSource(source), isEmpty);
    });

    test('contextual identifiers do not change block declarations', () {
      const source = '''
void check(bool extension) {
  if (extension) {
    showDialog<void>(context: context, builder: (_) => const SizedBox());
  }
  final mixin = extension;
  if (mixin) {
    showTimePicker(context: context, initialTime: initial);
  }
  showSnackBar(const SnackBar(content: Text('x')));
}

extension Labels on String {
  void run() {
    showDialog<void>(context: context, builder: (_) => const SizedBox());
  }
}
''';
      expect(scanDartSource(source).map((call) => call.api).toList(), [
        'showDialog',
        'showTimePicker',
        'showSnackBar',
        'showDialog',
      ]);
    });

    test('ignores class, constructor and function declarations', () {
      const source = '''
class DropdownButton<T> {
  const DropdownButton({super.key});
  factory DropdownButton.icon() = _DropdownButton;
}

class MenuAnchor {
  MenuAnchor();
}

class TimePickerDialog {
  const TimePickerDialog();
}

class Panel {
  void showSnackBar(String message) {}
  Future<void> showDialog() async {}
}

void showDialog(Object context) {}
Future<bool> showMenu() async => true;
void showTimePicker();
''';
      expect(scanDartSource(source), isEmpty);
    });

    test('finds calls inside class members and after keywords', () {
      const source = '''
class Panel {
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      itemBuilder: (_) => const [],
    );
  }

  Future<void> open() async {
    if (ready) {
      await showDialog<void>(
        context: context,
        builder: (_) => const SizedBox(),
      );
    }
    final menu = const DropdownMenu<int>(dropdownMenuEntries: []);
    onTap: () => showSnackBar(const SnackBar(content: Text(''))),
    return menu;
  }
}
''';
      expect(scanDartSource(source).map((call) => call.api).toList(), [
        'PopupMenuButton',
        'showDialog',
        'DropdownMenu',
        'showSnackBar',
      ]);
    });

    test('handles comments between tokens and reports line and column', () {
      const source =
          'final a = 1;\n'
          '  final b = showDialog<void>( /* note */\n'
          '    context,\n'
          '  );\n';
      final call = scanDartSource(source).single;
      expect(call.api, 'showDialog');
      expect(call.kind, UiGateKind.overlay);
      expect(call.line, 2);
      expect(call.column, 13);
    });

    test('baseline per file and kind may decrease but never increase', () {
      final scan = UiGateScan([
        _site('apps/app/lib/src/a.dart', 'showDialog', UiGateKind.overlay),
        _site('apps/app/lib/src/a.dart', 'showDialog', UiGateKind.overlay),
        _site('apps/app/lib/src/a.dart', 'DropdownButton', UiGateKind.dropdown),
      ]);
      const baseline = {
        'apps/app/lib/src/a.dart': {
          UiGateKind.overlay: 3,
          UiGateKind.dropdown: 1,
        },
      };
      expect(
        findUiGateViolations(
          scan: scan,
          baseline: baseline,
          sharedWrappers: const [],
        ),
        isEmpty,
      );
      final violations = findUiGateViolations(
        scan: scan,
        baseline: const {
          'apps/app/lib/src/a.dart': {
            UiGateKind.overlay: 1,
            UiGateKind.dropdown: 1,
          },
        },
        sharedWrappers: const [],
      );
      expect(violations, hasLength(1));
      expect(violations.single.kind, UiGateKind.overlay);
      expect(violations.single.found, 2);
      expect(violations.single.allowed, 1);
    });

    test('a package-wide baseline key does not exempt a file', () {
      final scan = UiGateScan([
        _site('apps/app/lib/src/a.dart', 'showDialog', UiGateKind.overlay),
      ]);
      final violations = findUiGateViolations(
        scan: scan,
        baseline: const {
          'apps/app/lib': {UiGateKind.overlay: 99},
        },
        sharedWrappers: const [],
      );
      expect(violations, hasLength(1));
      expect(violations.single.found, 1);
      expect(violations.single.allowed, 0);
    });

    test('violation output names the call and points to the wrapper', () {
      final call = _site(
        'apps/app/lib/src/a.dart',
        'showModalBottomSheet',
        UiGateKind.overlay,
        line: 7,
        column: 3,
      );
      final text = formatUiGateViolations([
        UiGateViolation(
          path: call.path,
          kind: call.kind,
          found: 1,
          allowed: 0,
          calls: [call],
        ),
      ]);
      expect(text, contains('apps/app/lib/src/a.dart: 1 overlay call(s)'));
      expect(text, contains('baseline allows 0'));
      expect(text, contains('a.dart:7:3 showModalBottomSheet'));
      expect(text, contains('shared pirc_ui overlay wrapper'));
    });

    test('shared wrapper allowance is exact to file and API count', () {
      final scan = UiGateScan([
        _site(
          'packages/pirc_ui/lib/src/components/menus.dart',
          'showMenu',
          UiGateKind.menu,
        ),
        _site(
          'packages/pirc_ui/lib/src/components/menus.dart',
          'showMenu',
          UiGateKind.menu,
        ),
        _site(
          'packages/pirc_ui/lib/src/components/menus.dart',
          'showDialog',
          UiGateKind.overlay,
        ),
        _site('apps/app/lib/src/menus.dart', 'showMenu', UiGateKind.menu),
      ]);
      final wrapper = _wrapper(
        path: 'packages/pirc_ui/lib/src/components/menus.dart',
        calls: const {'showMenu': 1},
      );
      final violations = findUiGateViolations(
        scan: scan,
        baseline: const {},
        sharedWrappers: [wrapper],
      );
      expect(
        violations.map((v) => '${v.path}:${v.kind.name}:${v.found}').toList(),
        [
          'apps/app/lib/src/menus.dart:menu:1',
          'packages/pirc_ui/lib/src/components/menus.dart:menu:1',
          'packages/pirc_ui/lib/src/components/menus.dart:overlay:1',
        ],
      );
    });

    test('shared wrapper exemptions require full documented evidence', () {
      UiGateSharedWrapper make({
        String path = 'packages/pirc_ui/lib/src/components/menus.dart',
        Map<String, int> calls = const {'showMenu': 1},
        String legend = 'ActionMenu',
        String gallery = 'ActionMenu',
        String tests = 'packages/pirc_ui/test/components_test.dart',
        String testName = 'ActionMenu opens and returns',
      }) => UiGateSharedWrapper(
        path: path,
        calls: calls,
        legend: legend,
        gallery: gallery,
        tests: tests,
        testName: testName,
      );

      List<String> check(
        UiGateSharedWrapper wrapper, {
        String componentsDoc = '### ActionMenu\n',
        String gallerySource = "('ActionMenu', Placeholder()),",
        Map<String, String?> testSources = const {
          'packages/pirc_ui/test/components_test.dart':
              "testWidgets('ActionMenu opens and returns', ...);",
        },
        bool fileExists = true,
      }) => uiGateSharedWrapperProblems(
        wrappers: [wrapper],
        componentsDoc: componentsDoc,
        gallerySource: gallerySource,
        testSources: testSources,
        fileExists: (_) => fileExists,
      );

      expect(check(make()), isEmpty);
      expect(
        check(make(), componentsDoc: '### OtherMenu\n').join('\n'),
        contains('component legend'),
      );
      expect(
        check(
          make(),
          gallerySource: "('OtherMenu', Placeholder()),",
        ).join('\n'),
        contains('gallery section'),
      );
      expect(
        check(make(), testSources: const {}).join('\n'),
        contains('test file'),
      );
      expect(
        check(
          make(),
          testSources: const {
            'packages/pirc_ui/test/components_test.dart':
                "testWidgets('Something else', ...);",
          },
        ).join('\n'),
        contains('test name'),
      );
      expect(
        check(make(), fileExists: false).join('\n'),
        contains('implementation file is missing'),
      );
      expect(
        check(make(path: 'apps/app/lib/src/menus.dart')).join('\n'),
        contains('exact file'),
      );
      expect(
        check(make(path: 'packages/pirc_ui/lib/src/*.dart')).join('\n'),
        contains('exact file'),
      );
      expect(
        check(make(calls: const {'showPircMenu': 1})).join('\n'),
        contains('not a tracked framework entry point'),
      );
    });
  });
}

UiGateCallSite _site(
  String path,
  String api,
  UiGateKind kind, {
  int line = 1,
  int column = 1,
}) => UiGateCallSite(
  path: path,
  line: line,
  column: column,
  api: api,
  kind: kind,
);

UiGateSharedWrapper _wrapper({
  required String path,
  required Map<String, int> calls,
}) => UiGateSharedWrapper(
  path: path,
  calls: calls,
  legend: 'ActionMenu',
  gallery: 'ActionMenu',
  tests: 'packages/pirc_ui/test/components_test.dart',
  testName: 'ActionMenu opens and returns',
);

Directory _findRepoRoot() {
  var directory = Directory.current.absolute;
  while (true) {
    if (Directory('${directory.path}/apps/app/lib').existsSync() &&
        Directory('${directory.path}/packages/pirc_ui/lib').existsSync() &&
        File('${directory.path}/docs/design/components.md').existsSync()) {
      return directory;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError(
        'Could not find the repository root from ${Directory.current.path}.',
      );
    }
    directory = parent;
  }
}

List<String> _sharedWrapperProblems(Directory root) {
  final components = File('${root.path}/docs/design/components.md');
  final gallery = File(
    '${root.path}/packages/pirc_ui/test/support/gallery.dart',
  );
  final testSources = <String, String?>{};
  for (final wrapper in uiGateSharedWrappers) {
    final test = File('${root.path}/${wrapper.tests}');
    testSources[wrapper.tests] = test.existsSync()
        ? test.readAsStringSync()
        : null;
  }
  return uiGateSharedWrapperProblems(
    wrappers: uiGateSharedWrappers,
    componentsDoc: components.existsSync() ? components.readAsStringSync() : '',
    gallerySource: gallery.existsSync() ? gallery.readAsStringSync() : '',
    testSources: testSources,
    fileExists: (path) => File('${root.path}/$path').existsSync(),
  );
}
