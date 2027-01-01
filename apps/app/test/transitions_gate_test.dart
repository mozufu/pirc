import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// The one table of movements: every class that puts something over a page,
/// and how it moves. What is not in here fails the test below.
const _table = <String, PircTransition>{
  'apps/app/lib/src/route_transition.dart:_PircTransitionRoute':
      PircTransition.page,
  'packages/pirc_ui/lib/src/components/pirc_select_sheet.dart:_PircSelectSheetRoute':
      PircTransition.sheet,
  'packages/pirc_ui/lib/src/components/pirc_sheet.dart:_PircSheetRoute':
      PircTransition.sheet,
  'packages/pirc_ui/lib/src/components/select_menu_overlay.dart:_PircAnchoredMenuRoute':
      PircTransition.menu,
  'packages/pirc_ui/lib/src/transitions.dart:_PircDialogRoute':
      PircTransition.dialog,
  'packages/pirc_ui/lib/src/transitions.dart:_PircViewerRoute':
      PircTransition.viewer,
};

/// Pages and routes of the framework, which would move in their own way.
const _framework = {
  'MaterialPageRoute',
  'MaterialPage',
  'CupertinoPageRoute',
  'CupertinoPage',
  'PageRouteBuilder',
  'CustomTransitionPage',
  'DialogRoute',
  'RawDialogRoute',
  'CupertinoDialogRoute',
  'ModalBottomSheetRoute',
  'CupertinoModalPopupRoute',
  'CupertinoSheetRoute',
  'showDialog',
  'showAdaptiveDialog',
  'showGeneralDialog',
  'showRawDialog',
  'showCupertinoDialog',
  'showCupertinoModalPopup',
  'showCupertinoSheet',
  'showModalBottomSheet',
  'showLicensePage',
  'showAboutDialog',
  'showSearch',
  'showMenu',
};

/// What a message draws as a browser would, and not the app.
const _browser = {
  'packages/pirc_render/lib/src/html_select_widget.dart: showMenu',
};

/// The pages without a movement: a tab, which has its own, and the short check
/// of a tapped notification.
const _still = 2;

class _Scan extends RecursiveAstVisitor<void> {
  _Scan(this.path);

  final String path;

  /// The routes that are declared, with the kind they name.
  final routes = <String, String?>{};
  final problems = <String>[];
  int still = 0;

  void _used(String name) {
    if (name == 'NoTransitionPage') still++;
    if (_framework.contains(name) && !_browser.contains('$path: $name')) {
      problems.add('$path: $name moves in its own way');
    }
  }

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    final parent = node.extendsClause?.superclass.name.lexeme ?? '';
    if (parent.endsWith('Route')) {
      final source = node.toSource();
      routes['$path:${node.namePart.typeName.lexeme}'] = RegExp(
        r'PircTransition\.(\w+)',
      ).firstMatch(source)?.group(1);
    }
    super.visitClassDeclaration(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    _used(node.methodName.name);
    if (node.methodName.name == 'GoRoute') _goRoute(node.argumentList);
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final type = node.constructorName.type.name.lexeme;
    _used(type);
    if (type == 'GoRoute') _goRoute(node.argumentList);
    super.visitInstanceCreationExpression(node);
  }

  void _goRoute(ArgumentList list) {
    final source = list.toSource();
    final names = {
      for (final argument in list.arguments)
        if (argument is NamedExpression) argument.name.label.name: argument,
    };
    final page = names['pageBuilder']?.expression.toSource();
    if (names.containsKey('builder') ||
        (page == null && !names.containsKey('redirect')) ||
        (page != null &&
            !page.contains('pircRoutePage(') &&
            !page.contains('NoTransitionPage('))) {
      problems.add(
        '$path: a route of the router without an entry: '
        '${source.substring(0, source.length.clamp(0, 80))}',
      );
    }
  }
}

_Scan _scan(String source, {String path = 'a.dart'}) {
  final scan = _Scan(path);
  parseString(content: source, path: path).unit.accept(scan);
  return scan;
}

List<String> _problems(Map<String, String?> routes, {bool whole = true}) => [
  for (final MapEntry(key: route, value: kind) in routes.entries)
    if (_table[route]?.name != kind || kind == null)
      '$route moves as $kind, and the table says ${_table[route]?.name}',
  if (whole)
    for (final route in _table.keys)
      if (!routes.containsKey(route)) '$route is in the table, but not there',
];

void main() {
  test('every route and overlay moves as the table says', () {
    final routes = <String, String?>{};
    final problems = <String>[];
    var files = 0;
    var still = 0;
    for (final tree in [
      'apps/app',
      'packages/pirc_ui',
      'packages/pirc_render',
    ]) {
      for (final file
          in Directory('../../$tree/lib')
              .listSync(recursive: true)
              .whereType<File>()
              .where((file) => file.path.endsWith('.dart'))) {
        final scan = _scan(
          file.readAsStringSync(),
          path: file.path.substring('../../'.length),
        );
        routes.addAll(scan.routes);
        problems.addAll(scan.problems);
        still += scan.still;
        files++;
      }
    }
    expect(files, greaterThan(200));
    expect([...problems, ..._problems(routes)], isEmpty);
    expect(still, _still);
  });

  test('a route or overlay without an entry is found', () {
    final own = _scan('class _New<T> extends PopupRoute<T> {}');
    expect(_problems(own.routes, whole: false), hasLength(1));
    for (final source in [
      'f(c) => showDialog<void>(context: c, builder: b);',
      'f(c) => Navigator.of(c).push(MaterialPageRoute<void>(builder: b));',
      'f(c) => PageRouteBuilder<void>(pageBuilder: b);',
      "final r = GoRoute(path: '/new', builder: (c, s) => const Text('x'));",
      "final r = GoRoute(path: '/new', pageBuilder: (c, s) => OtherPage());",
    ]) {
      expect(_scan(source).problems, hasLength(1), reason: source);
    }
    expect(
      _scan(
        "final r = GoRoute(path: '/new', redirect: (c, s) => '/');\n"
        "final t = GoRoute(path: '/t', pageBuilder: (c, s) => pircRoutePage("
        "context: c, state: s, child: const Text('x')));",
      ).problems,
      isEmpty,
    );
  });
}
