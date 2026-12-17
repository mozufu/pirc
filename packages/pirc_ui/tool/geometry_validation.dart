part of 'generate_tokens.dart';

void _validateSvgPath(String path, String name) {
  final commands = RegExp(r'[MmZzLlHhVvCcSsQqTtAa]');
  final numberPattern = RegExp(
    r'[+-]?(?:(?:\d+(?:\.\d*)?)|(?:\.\d+))(?:[eE][+-]?\d+)?',
  );
  var i = 0;
  var sawCommand = false;
  var first = true;

  void skip() {
    while (i < path.length) {
      final c = path[i];
      if (c == ' ' || c == '\n' || c == '\r' || c == '\t' || c == ',') {
        i++;
      } else {
        break;
      }
    }
  }

  while (true) {
    skip();
    if (i >= path.length) break;
    final command = path[i];
    if (!commands.hasMatch(command)) {
      throw FormatException(
        'Invalid SVG path $name: unexpected "$command" at $i',
      );
    }
    if (first && command != 'M' && command != 'm') {
      throw FormatException('Invalid SVG path $name: must start with M');
    }
    i++;
    if (command == 'Z' || command == 'z') {
      if (first) {
        throw FormatException('Invalid SVG path $name: empty path');
      }
      sawCommand = true;
      first = false;
      continue;
    }
    final argumentCount = switch (command) {
      'M' || 'm' || 'L' || 'l' || 'T' || 't' => 2,
      'H' || 'h' || 'V' || 'v' => 1,
      'C' || 'c' => 6,
      'S' || 's' || 'Q' || 'q' => 4,
      'A' || 'a' => 7,
      _ => throw FormatException('Invalid SVG path $name command'),
    };
    final numbers = <double>[];
    while (true) {
      skip();
      if (i >= path.length) break;
      final c = path[i];
      if (commands.hasMatch(c)) break;
      final match = numberPattern.matchAsPrefix(path, i);
      if (match == null) {
        throw FormatException('Invalid SVG path $name: unexpected "$c" at $i');
      }
      final value = double.tryParse(match[0]!);
      if (value == null || !value.isFinite) {
        throw FormatException('Invalid SVG path $name: invalid number');
      }
      numbers.add(value);
      i = match.end;
    }
    if (numbers.isEmpty) {
      throw FormatException('Invalid SVG path $name: missing arguments');
    }
    if (numbers.length % argumentCount != 0) {
      throw FormatException(
        'Invalid SVG path $name: $command expects $argumentCount arguments',
      );
    }
    if (command == 'A' || command == 'a') {
      for (var j = 0; j + 6 < numbers.length; j += 7) {
        if ((numbers[j + 3] != 0 && numbers[j + 3] != 1) ||
            (numbers[j + 4] != 0 && numbers[j + 4] != 1)) {
          throw FormatException(
            'Invalid SVG path $name: arc flags must be 0 or 1',
          );
        }
      }
    }
    sawCommand = true;
    first = false;
  }
  if (!sawCommand) {
    throw FormatException('Invalid SVG path $name: empty path');
  }
}

String _eyeSide(Map<String, dynamic> side, String path) {
  final center = _point(side['center'], '$path.center');
  final wScale = _number(side['wScale'], '$path.wScale');
  final hScale = _number(side['hScale'], '$path.hScale');
  final formScale = _number(side['formScale'], '$path.formScale');
  return 'PircPotEyeSide(center: Offset(${_num(center.x)}, ${_num(center.y)}), '
      'widthScale: ${_num(wScale)}, heightScale: ${_num(hScale)}, '
      'formScale: ${_num(formScale)})';
}

String _glyph(Object? value, String path) {
  final glyph = _map(value, path);
  final text = _string(glyph['text'], '$path.text');
  final at = _point(glyph['at'], '$path.at');
  final size = _number(glyph['size'], '$path.size');
  if (size <= 0) throw FormatException('$path.size must be positive');
  final weight = glyph['weight'] == null
      ? null
      : _wholeNumber(glyph['weight'], '$path.weight');
  return 'PircPotGlyph(text: ${_str(text)}, '
      'at: Offset(${_num(at.x)}, ${_num(at.y)}), size: ${_num(size)}'
      '${weight == null ? '' : ', weight: $weight'})';
}

List<String> _formPair(Object? value, String path, Set<String> forms) {
  final pair = _stringList(value, path);
  if (pair.length != 2) {
    throw FormatException('$path must name two eye forms');
  }
  for (final form in pair) {
    if (!forms.contains(form)) {
      throw FormatException('$path references undefined eye form "$form"');
    }
  }
  return pair;
}

/// Requires `docs/design/tokens.json` and the geometry data to agree where
/// both carry the same source values.
