part of 'generate_tokens.dart';

dynamic _decodeJson(String source) {
  var pos = 0;
  Never fail(String message) =>
      throw FormatException('Invalid JSON at $pos: $message');
  Never failAt(int at, String message) =>
      throw FormatException('Invalid JSON at $at: $message');

  void ws() {
    while (pos < source.length) {
      final c = source.codeUnitAt(pos);
      if (c == 0x20 || c == 0x09 || c == 0x0a || c == 0x0d) {
        pos++;
      } else {
        break;
      }
    }
  }

  String stringToken() {
    if (pos >= source.length || source.codeUnitAt(pos) != 0x22) {
      fail('expected string');
    }
    final start = pos;
    pos++;
    while (pos < source.length) {
      final c = source.codeUnitAt(pos);
      if (c == 0x5c) {
        if (pos + 1 >= source.length) failAt(pos, 'unterminated escape');
        pos += 2;
        continue;
      }
      if (c == 0x22) {
        pos++;
        try {
          return jsonDecode(source.substring(start, pos)) as String;
        } catch (_) {
          failAt(start, 'invalid string');
        }
      }
      if (c < 0x20) failAt(pos, 'control character in string');
      pos++;
    }
    failAt(start, 'unterminated string');
  }

  late dynamic Function() value;

  Map<String, dynamic> object() {
    final start = pos;
    if (source.codeUnitAt(pos) != 0x7b) fail('expected object');
    pos++;
    ws();
    final map = <String, dynamic>{};
    if (pos < source.length && source.codeUnitAt(pos) == 0x7d) {
      pos++;
      return map;
    }
    while (true) {
      ws();
      if (pos >= source.length) failAt(start, 'unterminated object');
      final keyPos = pos;
      final key = stringToken();
      if (map.containsKey(key)) {
        throw FormatException('Duplicate key "$key" at $keyPos');
      }
      ws();
      if (pos >= source.length || source.codeUnitAt(pos) != 0x3a) {
        fail('expected ":"');
      }
      pos++;
      map[key] = value();
      ws();
      if (pos >= source.length) failAt(start, 'unterminated object');
      final c = source.codeUnitAt(pos);
      if (c == 0x2c) {
        pos++;
        continue;
      }
      if (c == 0x7d) {
        pos++;
        return map;
      }
      fail('expected "," or "}"');
    }
  }

  List<dynamic> array() {
    final start = pos;
    if (source.codeUnitAt(pos) != 0x5b) fail('expected array');
    pos++;
    ws();
    final list = <dynamic>[];
    if (pos < source.length && source.codeUnitAt(pos) == 0x5d) {
      pos++;
      return list;
    }
    while (true) {
      list.add(value());
      ws();
      if (pos >= source.length) failAt(start, 'unterminated array');
      final c = source.codeUnitAt(pos);
      if (c == 0x2c) {
        pos++;
        continue;
      }
      if (c == 0x5d) {
        pos++;
        return list;
      }
      fail('expected "," or "]"');
    }
  }

  value = () {
    ws();
    if (pos >= source.length) fail('unexpected end');
    final c = source[pos];
    if (c == '{') return object();
    if (c == '[') return array();
    if (c == '"') return stringToken();
    if (source.startsWith('true', pos)) {
      pos += 4;
      return true;
    }
    if (source.startsWith('false', pos)) {
      pos += 5;
      return false;
    }
    if (source.startsWith('null', pos)) {
      pos += 4;
      return null;
    }
    final match = RegExp(
      r'-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?',
    ).matchAsPrefix(source, pos);
    if (match == null) fail('expected value');
    pos = match.end;
    final number = num.tryParse(match[0]!);
    if (number == null) failAt(match.start, 'invalid number');
    return number;
  };

  final result = value();
  ws();
  if (pos != source.length) fail('trailing data');
  return result;
}

Map<String, dynamic> _map(Object? value, String path) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return value.cast<String, dynamic>();
  throw FormatException('$path must be an object');
}

List<dynamic> _list(Object? value, String path) {
  if (value is List) return value;
  throw FormatException('$path must be a list');
}

String _string(Object? value, String path) {
  if (value is String && value.isNotEmpty) return value;
  throw FormatException('$path must be a non-empty string');
}

String _str(String value) =>
    "'${value.replaceAll('\\', '\\\\').replaceAll("'", "\\'").replaceAll(r'$', r'\$').replaceAll('\n', r'\n').replaceAll('\r', r'\r')}'";
num _rawNumber(Object? value, String path) {
  if (value is num && value.isFinite) return value;
  throw FormatException('$path must be a finite number');
}

double _number(Object? value, String path) =>
    _rawNumber(value, path).toDouble();

int _wholeNumber(Object? value, String path) {
  final number = _number(value, path);
  if (number != number.roundToDouble()) {
    throw FormatException('$path must be a whole number');
  }
  return number.toInt();
}

int _ms(Object? value, String path) {
  final ms = _wholeNumber(value, path);
  if (ms <= 0) throw FormatException('$path must be positive milliseconds');
  return ms;
}

Map<String, int> _msMap(Object? value, String path) {
  final map = _map(value, path);
  final out = <String, int>{};
  for (final MapEntry(:key, :value) in _values(map)) {
    out[key] = _ms(value, '$path.$key');
  }
  return out;
}

Map<String, double> _numberMap(Object? value, String path) {
  final map = _map(value, path);
  final out = <String, double>{};
  for (final MapEntry(:key, :value) in _values(map)) {
    out[key] = _number(value, '$path.$key');
  }
  return out;
}

Map<String, int> _intMap(Object? value, String path) {
  final map = _map(value, path);
  final out = <String, int>{};
  for (final MapEntry(:key, :value) in _values(map)) {
    out[key] = _wholeNumber(value, '$path.$key');
  }
  return out;
}

void _requireKeys(Map<String, Object?> map, List<String> keys, String path) {
  final missing = keys.where((key) => !map.containsKey(key)).toList();
  if (missing.isNotEmpty) {
    throw FormatException('$path is missing ${missing.join(', ')}');
  }
}

void _requireSameKeys(
  Map<String, Object?> a,
  Map<String, Object?> b,
  String aPath,
  String bPath,
) {
  final aKeys = _values(a).map((entry) => entry.key).toSet();
  final bKeys = _values(b).map((entry) => entry.key).toSet();
  if (!_sameKeys(aKeys, bKeys)) {
    final missing = aKeys.difference(bKeys).followedBy(bKeys.difference(aKeys));
    throw FormatException(
      '$aPath and $bPath define different color names: ${missing.join(', ')}',
    );
  }
}

bool _sameKeys(Object? left, Object? right) {
  final a = left is Map
      ? left.keys.toSet()
      : left is Set
      ? left
      : (left as Iterable).toSet();
  final b = right is Map
      ? right.keys.toSet()
      : right is Set
      ? right
      : (right as Iterable).toSet();
  return a.length == b.length && a.containsAll(b);
}

Set<String> _colorKeys(Map<String, dynamic> light, Map<String, dynamic> dark) =>
    {...light.keys, ...dark.keys};

void _checkName(Set<String> seen, String name, String className) {
  if (!seen.add(name)) {
    throw FormatException('Duplicate name "$name" in $className');
  }
}

_Point _point(Object? value, String path) {
  final list = _list(value, path);
  if (list.length != 2) throw FormatException('$path must have two numbers');
  return _Point(_number(list[0], '$path[0]'), _number(list[1], '$path[1]'));
}

class _Point {
  const _Point(this.x, this.y);
  final double x;
  final double y;
}

List<String> _stringList(Object? value, String path) {
  final list = _list(value, path);
  return [for (var i = 0; i < list.length; i++) _string(list[i], '$path[$i]')];
}

Map<String, String> _stringMap(Object? value, String path) {
  final map = _map(value, path);
  final out = <String, String>{};
  for (final MapEntry(:key, :value) in _values(map)) {
    out[key] = _string(value, '$path.$key');
  }
  return out;
}

List<String> _colorList(Object? value, String path) {
  final list = _stringList(value, path);
  if (list.isEmpty) throw FormatException('$path must not be empty');
  for (var i = 0; i < list.length; i++) {
    _color(list[i]);
  }
  return list;
}

/// Extracts ARGB from `#RRGGBB` or `rgb()/rgba()`.
int _color(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) throw FormatException('Empty color', value);
  final hex = RegExp(r'^#([0-9a-fA-F]{6})$').firstMatch(trimmed);
  if (hex != null) return 0xff000000 | int.parse(hex[1]!, radix: 16);
  final rgba = RegExp(
    r'^rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*(?:,\s*([\d.]+)\s*)?\)$',
  ).firstMatch(trimmed);
  if (rgba == null) throw FormatException('Unsupported color', value);
  int channel(String raw) {
    final parsed = int.parse(raw);
    if (parsed < 0 || parsed > 255) {
      throw FormatException('Color channel out of range', value);
    }
    return parsed;
  }

  final alpha = double.parse(rgba[4] ?? '1');
  if (!alpha.isFinite || alpha < 0 || alpha > 1) {
    throw FormatException('Color alpha out of range', value);
  }
  return (alpha * 255).round() << 24 |
      channel(rgba[1]!) << 16 |
      channel(rgba[2]!) << 8 |
      channel(rgba[3]!);
}

/// `0 1 2 rgba(...), 0 6 20 rgba(...)` → BoxShadow constructors.
List<String> _shadows(String value) {
  if (value.trim().startsWith('none')) return const [];
  final shadow = RegExp(
    r'(-?[\d.]+)\s+(-?[\d.]+)\s+([\d.]+)\s+(rgba\([^)]*\))',
  );
  final matches = shadow.allMatches(value).toList();
  if (matches.isEmpty) throw FormatException('Unsupported shadow', value);
  return [
    for (final match in matches)
      'BoxShadow(offset: Offset(${_num(match[1])}, ${_num(match[2])}), '
          'blurRadius: ${_num(match[3])}, '
          'color: Color(${_hex(_color(match[4]!.replaceAll(RegExp(r',\.'), ',0.')))}))',
  ];
}

String _hex(int value) =>
    '0x${value.toRadixString(16).padLeft(8, '0').toUpperCase()}';

String _num(Object? value) {
  final number = value is num ? value : num.parse('$value'.trim());
  return number == number.roundToDouble() && number is! double
      ? '$number'
      : number.toDouble().toString();
}

/// `touchTarget.min` → `touchTargetMin`; `gutter.phone` → `gutterPhone`.
String _identifier(String key) {
  if (key.isEmpty) throw const FormatException('Empty token name');
  final parts = key.split(RegExp(r'[.\-]'));
  if (parts.any((part) => part.isEmpty)) {
    throw FormatException('Invalid token name "$key"');
  }
  final identifier =
      parts.first +
      parts.skip(1).map((p) => p[0].toUpperCase() + p.substring(1)).join();
  if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(identifier)) {
    throw FormatException('Invalid token name "$key"');
  }
  return identifier;
}

Iterable<MapEntry<String, dynamic>> _values(Object? group) {
  if (group is! Map) {
    throw FormatException('Expected an object with token values');
  }
  return group.cast<String, dynamic>().entries.where(
    (entry) => !entry.key.startsWith(r'$'),
  );
}
