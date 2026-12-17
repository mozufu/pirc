import 'dart:io';

/// The kinds of direct framework UI entry points covered by the UI gate
/// quick check (`plans/app-ui-consistency.md`, UI gate item 5 and P0-2g).
enum UiGateKind { dropdown, menu, picker, overlay }

/// Framework entry points that must go through a shared pirc_ui wrapper.
///
/// Names are matched at call sites, not in comments, strings, type
/// annotations or declarations. Add new Flutter entry points here only when
/// the scanner also has a regression test for them.
const Map<String, UiGateKind> uiGateApis = <String, UiGateKind>{
  // Dropdowns.
  'DropdownButton': UiGateKind.dropdown,
  'DropdownButtonFormField': UiGateKind.dropdown,
  'DropdownMenu': UiGateKind.dropdown,

  // Menus and selection toolbars.
  'PopupMenuButton': UiGateKind.menu,
  'MenuAnchor': UiGateKind.menu,
  'MenuBar': UiGateKind.menu,
  'SubmenuButton': UiGateKind.menu,
  'MenuItemButton': UiGateKind.menu,
  'showMenu': UiGateKind.menu,
  'AdaptiveTextSelectionToolbar': UiGateKind.menu,
  'SearchAnchor': UiGateKind.menu,

  // Pickers.
  'showDatePicker': UiGateKind.picker,
  'showDateRangePicker': UiGateKind.picker,
  'showTimePicker': UiGateKind.picker,
  'Autocomplete': UiGateKind.picker,
  'RawAutocomplete': UiGateKind.picker,
  'CalendarDatePicker': UiGateKind.picker,
  'DatePickerDialog': UiGateKind.picker,
  'DateRangePickerDialog': UiGateKind.picker,
  'TimePickerDialog': UiGateKind.picker,
  'CupertinoPicker': UiGateKind.picker,
  'CupertinoDatePicker': UiGateKind.picker,
  'CupertinoTimerPicker': UiGateKind.picker,

  // Direct overlays and transient surfaces.
  'showDialog': UiGateKind.overlay,
  'showModalBottomSheet': UiGateKind.overlay,
  'showGeneralDialog': UiGateKind.overlay,
  'showBottomSheet': UiGateKind.overlay,
  'showAdaptiveDialog': UiGateKind.overlay,
  'showCupertinoDialog': UiGateKind.overlay,
  'showCupertinoModalPopup': UiGateKind.overlay,
  'showLicensePage': UiGateKind.overlay,
  'showAboutDialog': UiGateKind.overlay,
  'showSearch': UiGateKind.overlay,
  'showSnackBar': UiGateKind.overlay,
  'OverlayEntry': UiGateKind.overlay,
  'OverlayPortal': UiGateKind.overlay,
};

/// A direct framework entry point found in Dart source.
class UiGateCallSite {
  const UiGateCallSite({
    required this.path,
    required this.line,
    required this.column,
    required this.api,
    required this.kind,
  });

  final String path;
  final int line;
  final int column;
  final String api;
  final UiGateKind kind;

  @override
  String toString() => '$path:$line:$column $api (${kind.name})';
}

/// A shared pirc_ui wrapper implementation allowed to call framework APIs
/// directly, provided its component legend, gallery sample and tests exist.
class UiGateSharedWrapper {
  const UiGateSharedWrapper({
    required this.path,
    required this.calls,
    required this.legend,
    required this.gallery,
    required this.tests,
    required this.testName,
  });

  /// Exact implementation file under `packages/pirc_ui/lib/src/`.
  final String path;

  /// Framework API -> maximum calls inside this implementation file.
  final Map<String, int> calls;

  /// Exact component name heading in `docs/design/components.md`.
  final String legend;

  /// Exact section name in `packages/pirc_ui/test/support/gallery.dart`.
  final String gallery;

  /// Test file under `packages/pirc_ui/test/` that covers the wrapper.
  final String tests;

  /// Test or group name that must appear in [tests].
  final String testName;
}

/// One file/kind over its baseline allowance.
class UiGateViolation {
  const UiGateViolation({
    required this.path,
    required this.kind,
    required this.found,
    required this.allowed,
    required this.calls,
  });

  final String path;
  final UiGateKind kind;
  final int found;
  final int allowed;
  final List<UiGateCallSite> calls;
}

/// Scans both the app and shared UI sources for direct framework entry calls.
UiGateScan scanUiGateSources(Directory repoRoot) {
  final calls = <UiGateCallSite>[];
  final roots = ['apps/app/lib', 'packages/pirc_ui/lib'];
  final rootPath = _withTrailingSeparator(repoRoot.absolute.path);
  for (final relativeRoot in roots) {
    final directory = Directory('${repoRoot.path}/$relativeRoot');
    if (!directory.existsSync()) {
      throw StateError('UI gate scan root is missing: $relativeRoot');
    }
    final files =
        directory
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final absolutePath = file.absolute.path;
      if (!absolutePath.startsWith(rootPath)) {
        throw StateError('File is outside the repository: $absolutePath');
      }
      final relativePath = absolutePath
          .substring(rootPath.length)
          .replaceAll(Platform.pathSeparator, '/');
      final source = file.readAsStringSync();
      for (final site in scanDartSource(source)) {
        calls.add(
          UiGateCallSite(
            path: relativePath,
            line: site.line,
            column: site.column,
            api: site.api,
            kind: site.kind,
          ),
        );
      }
    }
  }
  return UiGateScan(calls);
}

/// The result of scanning [Directory] sources, with counts by file and kind.
class UiGateScan {
  UiGateScan(this.calls);

  final List<UiGateCallSite> calls;

  Map<String, Map<UiGateKind, int>> get counts {
    final result = <String, Map<UiGateKind, int>>{};
    for (final call in calls) {
      final byKind = result.putIfAbsent(call.path, () => {});
      byKind[call.kind] = (byKind[call.kind] ?? 0) + 1;
    }
    return result;
  }
}

/// Pure source scanner used by the quick check and its unit tests.
///
/// It tokenizes enough Dart to ignore comments and strings, then recognizes
/// framework names in call position. It handles line breaks, generic
/// arguments, named constructors, import prefixes (`m.DropdownButton`) and
/// member calls (`messenger.showSnackBar`), while skipping declarations.
List<UiGateCallSite> scanDartSource(String source) {
  final tokens = _tokenize(source);
  final calls = <UiGateCallSite>[];
  final contexts = <_BraceContext>[];
  var parenDepth = 0;
  var bracketDepth = 0;
  var pendingClassBody = false;

  for (var i = 0; i < tokens.length; i++) {
    final token = tokens[i];
    final kind = token.kind == _TokenKind.identifier
        ? uiGateApis[token.text]
        : null;
    if (kind != null) {
      final openParen = _callOpenParen(tokens, i);
      if (openParen != null &&
          !_isConstructorDeclaration(
            tokens,
            i,
            contexts,
            parenDepth,
            bracketDepth,
          ) &&
          !_isFunctionDeclaration(tokens, i, openParen)) {
        calls.add(
          UiGateCallSite(
            path: '',
            line: token.line,
            column: token.column,
            api: token.text,
            kind: kind,
          ),
        );
      }
    }

    if (token.kind == _TokenKind.identifier) {
      if (_opensClassBody(tokens, i)) pendingClassBody = true;
    } else if (token.kind == _TokenKind.punctuation) {
      switch (token.text) {
        case '{':
          contexts.add(
            _BraceContext(
              isClassBody: pendingClassBody,
              parenDepth: parenDepth,
              bracketDepth: bracketDepth,
            ),
          );
          pendingClassBody = false;
        case '}':
          if (contexts.isNotEmpty) contexts.removeLast();
        case '(':
          parenDepth++;
        case ')':
          if (parenDepth > 0) parenDepth--;
        case '[':
          bracketDepth++;
        case ']':
          if (bracketDepth > 0) bracketDepth--;
        case ';':
          pendingClassBody = false;
      }
    }
  }
  return calls;
}

/// Returns violations where a file/kind exceeds its baseline allowance after
/// registered shared wrapper calls are removed.
List<UiGateViolation> findUiGateViolations({
  required UiGateScan scan,
  required Map<String, Map<UiGateKind, int>> baseline,
  required List<UiGateSharedWrapper> sharedWrappers,
}) {
  final allowances = <String, Map<String, int>>{};
  for (final wrapper in sharedWrappers) {
    final byApi = allowances.putIfAbsent(wrapper.path, () => {});
    for (final MapEntry(:key, :value) in wrapper.calls.entries) {
      byApi[key] = (byApi[key] ?? 0) + value;
    }
  }

  final countedSites = <String, Map<UiGateKind, List<UiGateCallSite>>>{};
  for (final call in scan.calls) {
    final byApi = allowances[call.path];
    final remaining = byApi?[call.api] ?? 0;
    if (remaining > 0) {
      byApi![call.api] = remaining - 1;
      continue;
    }
    countedSites
        .putIfAbsent(call.path, () => {})
        .putIfAbsent(call.kind, () => [])
        .add(call);
  }

  final violations = <UiGateViolation>[];
  final paths = countedSites.keys.toList()..sort();
  for (final path in paths) {
    final byKind = countedSites[path]!;
    final kinds = byKind.keys.toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    for (final kind in kinds) {
      final calls = byKind[kind]!;
      final allowed = baseline[path]?[kind] ?? 0;
      if (calls.length > allowed) {
        violations.add(
          UiGateViolation(
            path: path,
            kind: kind,
            found: calls.length,
            allowed: allowed,
            calls: calls,
          ),
        );
      }
    }
  }
  return violations;
}

/// Human-readable failure text for new direct framework calls.
String formatUiGateViolations(Iterable<UiGateViolation> violations) {
  final lines = <String>[];
  for (final violation in violations) {
    lines.add(
      '${violation.path}: ${violation.found} ${violation.kind.name} '
      'call(s), baseline allows ${violation.allowed}.',
    );
    for (final call in violation.calls) {
      lines.add('  ${call.path}:${call.line}:${call.column} ${call.api}');
    }
    lines.add(_wrapperHint(violation.kind));
  }
  return lines.join('\n');
}

String _wrapperHint(UiGateKind kind) => switch (kind) {
  UiGateKind.dropdown =>
    'Use the shared pirc_ui select field (UI gate item 5, P0-2g); '
        'direct DropdownButton/DropdownButtonFormField/DropdownMenu calls '
        'must go through it.',
  UiGateKind.menu =>
    'Use the shared pirc_ui action menu (UI gate item 5, P0-2g); '
        'direct menu entry points must go through it.',
  UiGateKind.picker =>
    'Use the shared pirc_ui picker (UI gate item 5, P0-2g); '
        'direct Flutter/Cupertino pickers must go through it.',
  UiGateKind.overlay =>
    'Use the shared pirc_ui overlay wrapper (UI gate items 4–5, P0-2c/P2-1d); '
        'direct overlays, sheets, dialogs, notices and the root overlay must '
        'go through it.',
};

/// Validates the baseline keys: exact Dart files under the two scanned
/// package lib trees, with positive per-kind counts. No package-wide keys.
List<String> uiGateBaselineProblems(
  Map<String, Map<UiGateKind, int>> baseline,
) {
  final problems = <String>[];
  for (final MapEntry(:key, :value) in baseline.entries) {
    if (!key.endsWith('.dart') || key.contains('*')) {
      problems.add('$key: baseline keys must be exact .dart files');
    }
    if (!key.startsWith('apps/app/lib/') &&
        !key.startsWith('packages/pirc_ui/lib/')) {
      problems.add('$key: baseline keys must be under a package lib/ tree');
    }
    if (value.isEmpty) {
      problems.add('$key: baseline file entry has no kinds');
    }
    for (final entry in value.entries) {
      if (entry.value <= 0) {
        problems.add('$key ${entry.key.name}: baseline count must be positive');
      }
    }
  }
  return problems;
}

/// Checks the documented evidence required for each shared wrapper exemption.
List<String> uiGateSharedWrapperProblems({
  required Iterable<UiGateSharedWrapper> wrappers,
  required String componentsDoc,
  required String gallerySource,
  required Map<String, String?> testSources,
  required bool Function(String path) fileExists,
}) {
  final problems = <String>[];
  final seen = <String>{};
  for (final wrapper in wrappers) {
    final prefix = wrapper.path;
    if (!wrapper.path.startsWith('packages/pirc_ui/lib/src/') ||
        !wrapper.path.endsWith('.dart') ||
        wrapper.path.contains('*')) {
      problems.add(
        '$prefix: shared wrapper implementation must be an exact file '
        'under packages/pirc_ui/lib/src/',
      );
    }
    if (!fileExists(wrapper.path)) {
      problems.add('$prefix: shared wrapper implementation file is missing');
    }
    if (wrapper.calls.isEmpty) {
      problems.add('$prefix: shared wrapper lists no framework calls');
    }
    for (final MapEntry(:key, :value) in wrapper.calls.entries) {
      if (!uiGateApis.containsKey(key)) {
        problems.add('$prefix: $key is not a tracked framework entry point');
      }
      if (value <= 0) {
        problems.add('$prefix: $key allowance must be positive');
      }
      final id = '$prefix::$key';
      if (!seen.add(id)) {
        problems.add('$prefix: duplicate shared wrapper allowance for $key');
      }
    }
    if (wrapper.legend.trim().isEmpty ||
        !RegExp(
          '^###\\s+${RegExp.escape(wrapper.legend)}(?:\\s|\$)',
          multiLine: true,
        ).hasMatch(componentsDoc)) {
      problems.add(
        '$prefix: component legend "### ${wrapper.legend}" is missing from '
        'docs/design/components.md',
      );
    }
    if (wrapper.gallery.trim().isEmpty ||
        !RegExp(
          "\\(\\s*'${RegExp.escape(wrapper.gallery)}'\\s*,",
        ).hasMatch(gallerySource)) {
      problems.add(
        '$prefix: gallery section "${wrapper.gallery}" is missing from '
        'packages/pirc_ui/test/support/gallery.dart',
      );
    }
    if (!wrapper.tests.startsWith('packages/pirc_ui/test/') ||
        !wrapper.tests.endsWith('_test.dart')) {
      problems.add(
        '$prefix: shared wrapper tests must be a pirc_ui test file, got '
        '${wrapper.tests}',
      );
    }
    final testSource = testSources[wrapper.tests];
    if (testSource == null) {
      problems.add(
        '$prefix: shared wrapper test file ${wrapper.tests} is missing',
      );
    } else if (wrapper.testName.trim().isEmpty ||
        !testSource.contains(wrapper.testName)) {
      problems.add(
        '$prefix: test name "${wrapper.testName}" is missing from '
        '${wrapper.tests}',
      );
    }
  }
  return problems;
}

String _withTrailingSeparator(String path) =>
    path.endsWith(Platform.pathSeparator)
    ? path
    : '$path${Platform.pathSeparator}';

bool _opensClassBody(List<_Token> tokens, int index) {
  final text = tokens[index].text;
  if (text == 'class' || text == 'enum') return true;
  if (text != 'mixin' && text != 'extension') return false;
  final prev = index > 0 ? tokens[index - 1] : null;
  final next = index + 1 < tokens.length ? tokens[index + 1] : null;
  final boundary =
      prev == null ||
      (prev.kind == _TokenKind.punctuation &&
          (prev.text == '{' || prev.text == '}' || prev.text == ';'));
  if (!boundary || next == null || next.kind != _TokenKind.identifier) {
    return false;
  }
  return next.text != '=' && next.text != '.';
}

class _BraceContext {
  const _BraceContext({
    required this.isClassBody,
    required this.parenDepth,
    required this.bracketDepth,
  });

  final bool isClassBody;
  final int parenDepth;
  final int bracketDepth;
}

bool _isConstructorDeclaration(
  List<_Token> tokens,
  int nameIndex,
  List<_BraceContext> contexts,
  int parenDepth,
  int bracketDepth,
) {
  if (contexts.isEmpty) return false;
  final top = contexts.last;
  if (!top.isClassBody ||
      parenDepth != top.parenDepth ||
      bracketDepth != top.bracketDepth) {
    return false;
  }
  final prev = nameIndex > 0 ? tokens[nameIndex - 1] : null;
  if (prev == null) return true;
  if (prev.kind == _TokenKind.punctuation &&
      (prev.text == '{' || prev.text == '}' || prev.text == ';')) {
    return true;
  }
  if (prev.kind == _TokenKind.identifier &&
      (prev.text == 'const' ||
          prev.text == 'factory' ||
          prev.text == 'external')) {
    final before = nameIndex > 1 ? tokens[nameIndex - 2] : null;
    if (before == null ||
        (before.kind == _TokenKind.punctuation &&
            (before.text == '{' || before.text == '}' || before.text == ';'))) {
      return true;
    }
  }
  return false;
}

const _expressionPrefixKeywords = <String>{
  'await',
  'return',
  'yield',
  'throw',
  'new',
  'const',
  'else',
  'in',
  'case',
  'do',
  'when',
  'assert',
};

bool _isFunctionDeclaration(List<_Token> tokens, int nameIndex, int openParen) {
  final prev = nameIndex > 0 ? tokens[nameIndex - 1] : null;
  if (prev != null) {
    if (prev.kind == _TokenKind.identifier &&
        !_expressionPrefixKeywords.contains(prev.text)) {
      return true;
    }
    if (prev.kind == _TokenKind.punctuation && prev.text == '>') {
      final before = nameIndex > 1 ? tokens[nameIndex - 2] : null;
      if (before == null || before.text != '=') return true;
    }
  }
  final closeParen = _matchingParen(tokens, openParen);
  if (closeParen == null) return false;
  if (prev != null && prev.kind == _TokenKind.punctuation && prev.text == '?') {
    final before = nameIndex > 1 ? tokens[nameIndex - 2] : null;
    final typeLike =
        before != null &&
        ((before.kind == _TokenKind.identifier &&
                !_expressionPrefixKeywords.contains(before.text)) ||
            before.text == '>' ||
            before.text == ']');
    final next = closeParen + 1 < tokens.length ? tokens[closeParen + 1] : null;
    if (typeLike &&
        (next == null ||
            (next.kind == _TokenKind.punctuation && next.text == ';'))) {
      return true;
    }
  }
  var nextIndex = closeParen + 1;
  if (nextIndex < tokens.length &&
      tokens[nextIndex].kind == _TokenKind.identifier &&
      (tokens[nextIndex].text == 'async' || tokens[nextIndex].text == 'sync')) {
    nextIndex++;
    if (nextIndex < tokens.length && tokens[nextIndex].text == '*') {
      nextIndex++;
    }
  }
  if (nextIndex >= tokens.length) return false;
  final next = tokens[nextIndex];
  if (next.kind != _TokenKind.punctuation) return false;
  if (next.text == '{') return true;
  if (next.text == '=' &&
      nextIndex + 1 < tokens.length &&
      tokens[nextIndex + 1].text == '>') {
    return true;
  }
  return false;
}

/// Returns the index of the `(` that starts a call, after optional generic
/// arguments and a named constructor (`.icon`), or null when this is not a
/// call expression.
int? _callOpenParen(List<_Token> tokens, int nameIndex) {
  var index = nameIndex + 1;
  if (index < tokens.length && tokens[index].text == '<') {
    final after = _skipAngles(tokens, index);
    if (after == null) return null;
    index = after;
  }
  if (index + 1 < tokens.length &&
      tokens[index].text == '.' &&
      tokens[index + 1].kind == _TokenKind.identifier) {
    index += 2;
    if (index < tokens.length && tokens[index].text == '<') {
      final after = _skipAngles(tokens, index);
      if (after == null) return null;
      index = after;
    }
  }
  if (index < tokens.length && tokens[index].text == '(') return index;
  return null;
}

int? _skipAngles(List<_Token> tokens, int start) {
  var depth = 0;
  for (var i = start; i < tokens.length; i++) {
    final token = tokens[i];
    if (token.kind != _TokenKind.punctuation) continue;
    if (token.text == '<') {
      depth++;
    } else if (token.text == '>') {
      depth--;
      if (depth == 0) return i + 1;
    } else if (token.text == '{' || token.text == '}' || token.text == ';') {
      return null;
    }
  }
  return null;
}

int? _matchingParen(List<_Token> tokens, int openParen) {
  var depth = 0;
  for (var i = openParen; i < tokens.length; i++) {
    final token = tokens[i];
    if (token.kind != _TokenKind.punctuation) continue;
    if (token.text == '(') {
      depth++;
    } else if (token.text == ')') {
      depth--;
      if (depth == 0) return i;
    }
  }
  return null;
}

enum _TokenKind { identifier, string, number, punctuation }

class _Token {
  const _Token(this.kind, this.text, this.line, this.column);

  final _TokenKind kind;
  final String text;
  final int line;
  final int column;
}

List<_Token> _tokenize(String source) {
  final tokens = <_Token>[];
  final reader = _Reader(source);
  while (!reader.isDone) {
    _skipWhitespaceAndComments(reader);
    if (reader.isDone) break;
    final line = reader.line;
    final column = reader.column;
    final current = reader.current;
    if (current == "'" || current == '"') {
      final value = _readString(reader, raw: false);
      tokens.add(_Token(_TokenKind.string, value, line, column));
      continue;
    }
    if (current == 'r' && (reader.peek(1) == "'" || reader.peek(1) == '"')) {
      reader.advance();
      final value = _readString(reader, raw: true);
      tokens.add(_Token(_TokenKind.string, value, line, column));
      continue;
    }
    if (_isIdentifierStart(current)) {
      final start = reader.index;
      while (!reader.isDone && _isIdentifierPart(reader.current)) {
        reader.advance();
      }
      tokens.add(
        _Token(
          _TokenKind.identifier,
          source.substring(start, reader.index),
          line,
          column,
        ),
      );
      continue;
    }
    if (_isDigit(current)) {
      final start = reader.index;
      while (!reader.isDone &&
          (_isIdentifierPart(reader.current) || reader.current == '.')) {
        reader.advance();
      }
      tokens.add(
        _Token(
          _TokenKind.number,
          source.substring(start, reader.index),
          line,
          column,
        ),
      );
      continue;
    }
    reader.advance();
    tokens.add(_Token(_TokenKind.punctuation, current, line, column));
  }
  return tokens;
}

class _Reader {
  _Reader(this.source);

  final String source;
  int index = 0;
  int line = 1;
  int column = 1;

  bool get isDone => index >= source.length;

  String get current => source[index];

  String peek([int offset = 0]) {
    final at = index + offset;
    return at >= 0 && at < source.length ? source[at] : '';
  }

  void advance() {
    if (isDone) return;
    final char = source[index++];
    if (char == '\n') {
      line++;
      column = 1;
    } else if (char == '\r') {
      if (peek() != '\n') {
        line++;
        column = 1;
      }
    } else {
      column++;
    }
  }
}

bool _isIdentifierStart(String char) {
  if (char.isEmpty) return false;
  final code = char.codeUnitAt(0);
  return (code >= 0x41 && code <= 0x5a) ||
      (code >= 0x61 && code <= 0x7a) ||
      code == 0x5f ||
      code == 0x24 ||
      code >= 0x80;
}

bool _isIdentifierPart(String char) {
  if (char.isEmpty) return false;
  final code = char.codeUnitAt(0);
  return _isIdentifierStart(char) || (code >= 0x30 && code <= 0x39);
}

bool _isDigit(String char) {
  if (char.isEmpty) return false;
  final code = char.codeUnitAt(0);
  return code >= 0x30 && code <= 0x39;
}

void _skipWhitespaceAndComments(_Reader reader) {
  while (!reader.isDone) {
    final current = reader.current;
    if (current == ' ' ||
        current == '\t' ||
        current == '\n' ||
        current == '\r' ||
        current == '\f') {
      reader.advance();
      continue;
    }
    if (current == '/' && reader.peek(1) == '/') {
      while (!reader.isDone && reader.current != '\n') {
        reader.advance();
      }
      continue;
    }
    if (current == '/' && reader.peek(1) == '*') {
      _skipBlockComment(reader);
      continue;
    }
    break;
  }
}

void _skipBlockComment(_Reader reader) {
  reader.advance();
  reader.advance();
  var depth = 1;
  while (!reader.isDone && depth > 0) {
    if (reader.current == '/' && reader.peek(1) == '*') {
      depth++;
      reader.advance();
      reader.advance();
    } else if (reader.current == '*' && reader.peek(1) == '/') {
      depth--;
      reader.advance();
      reader.advance();
    } else {
      reader.advance();
    }
  }
}

String _readString(_Reader reader, {required bool raw}) {
  final quote = reader.current;
  final triple = reader.peek(1) == quote && reader.peek(2) == quote;
  if (triple) {
    reader.advance();
    reader.advance();
    reader.advance();
  } else {
    reader.advance();
  }
  final value = StringBuffer();
  while (!reader.isDone) {
    if (triple) {
      if (reader.current == quote &&
          reader.peek(1) == quote &&
          reader.peek(2) == quote) {
        reader.advance();
        reader.advance();
        reader.advance();
        return value.toString();
      }
    } else {
      if (reader.current == quote) {
        reader.advance();
        return value.toString();
      }
      if (reader.current == '\n' || reader.current == '\r') {
        return value.toString();
      }
    }
    if (!raw && reader.current == r'\') {
      reader.advance();
      if (!reader.isDone) {
        value.write(reader.current);
        reader.advance();
      }
      continue;
    }
    if (!raw && reader.current == r'$' && reader.peek(1) == '{') {
      reader.advance();
      reader.advance();
      _skipInterpolation(reader);
      continue;
    }
    if (!raw && reader.current == r'$' && _isIdentifierStart(reader.peek(1))) {
      reader.advance();
      while (!reader.isDone && _isIdentifierPart(reader.peek())) {
        reader.advance();
      }
      continue;
    }
    value.write(reader.current);
    reader.advance();
  }
  return value.toString();
}

void _skipInterpolation(_Reader reader) {
  var depth = 1;
  while (!reader.isDone && depth > 0) {
    final current = reader.current;
    if (current == "'" || current == '"') {
      _readString(reader, raw: false);
      continue;
    }
    if (current == 'r' && (reader.peek(1) == "'" || reader.peek(1) == '"')) {
      reader.advance();
      _readString(reader, raw: true);
      continue;
    }
    if (current == '/' && reader.peek(1) == '/') {
      while (!reader.isDone && reader.current != '\n') {
        reader.advance();
      }
      continue;
    }
    if (current == '/' && reader.peek(1) == '*') {
      _skipBlockComment(reader);
      continue;
    }
    if (current == '{') {
      depth++;
    } else if (current == '}') {
      depth--;
    }
    reader.advance();
  }
}
