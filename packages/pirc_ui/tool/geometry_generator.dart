part of 'generate_tokens.dart';

String generateGeometry(String source) {
  final geometry = _map(_decodeJson(source), 'geometry');
  const rootKeys = {
    r'$about',
    'viewBox',
    'shapes',
    'random',
    'eyes',
    'moodToEyes',
    'expressionToEyes',
    'expressions',
    'triggerOptions',
    'badges',
    'outline',
    'palette',
    'motionStyle',
    'overlays',
  };
  for (final key in geometry.keys) {
    if (!key.startsWith(r'$') && !rootKeys.contains(key)) {
      throw FormatException('geometry has unknown key "$key"');
    }
  }

  final viewBox = _list(geometry['viewBox'], 'viewBox');
  if (viewBox.length != 4 ||
      _number(viewBox[0], 'viewBox[0]') != 0 ||
      _number(viewBox[1], 'viewBox[1]') != 0 ||
      _number(viewBox[2], 'viewBox[2]') != 100 ||
      _number(viewBox[3], 'viewBox[3]') != 100) {
    throw const FormatException('viewBox must be [0, 0, 100, 100]');
  }

  final shapesRaw = _map(geometry['shapes'], 'shapes');
  if (shapesRaw.isEmpty) throw const FormatException('shapes is empty');
  final shapeIds = <String>{};
  final shapeIdents = <String>{};
  final shapeSql = StringBuffer();
  for (final MapEntry(:key, :value) in shapesRaw.entries) {
    if (key.startsWith(r'$')) continue;
    final path = 'shapes.$key';
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]*$').hasMatch(key)) {
      throw FormatException('$path has an invalid shape name');
    }
    if (!shapeIds.add(key)) throw FormatException('Duplicate shape "$key"');
    final ident = '_shape${key[0].toUpperCase()}${key.substring(1)}';
    _checkName(shapeIdents, ident, 'shapes');
    final shape = _map(value, path);
    final label = _string(shape['label'], '$path.label');
    final kind = _string(shape['kind'], '$path.kind');
    final kindEnum = switch (kind) {
      'basic' => 'basic',
      'special' => 'special',
      _ => throw FormatException('$path.kind must be basic or special'),
    };
    final body = _string(shape['body'], '$path.body');
    _validateSvgPath(body, '$path.body');
    final partsRaw = _list(shape['parts'], '$path.parts');
    final partIds = <String>{};
    final parts = StringBuffer();
    for (var i = 0; i < partsRaw.length; i++) {
      final partPath = '$path.parts[$i]';
      final part = _map(partsRaw[i], partPath);
      final id = _string(part['id'], '$partPath.id');
      if (!partIds.add(id)) {
        throw FormatException('$partPath duplicate part id "$id"');
      }
      final d = _string(part['d'], '$partPath.d');
      _validateSvgPath(d, '$partPath.d');
      final pivot = part['pivot'];
      if (pivot == null) {
        parts.write('PircPotShapePart(id: ${_str(id)}, path: ${_str(d)}), ');
      } else {
        final point = _point(pivot, '$partPath.pivot');
        parts.write(
          'PircPotShapePart(id: ${_str(id)}, path: ${_str(d)}, '
          'pivot: Offset(${_num(point.x)}, ${_num(point.y)})), ',
        );
      }
    }
    final eye = _map(shape['eye'], '$path.eye');
    final eyeDy = _number(eye['dy'], '$path.eye.dy');
    final eyeScale = _number(eye['scale'], '$path.eye.scale');
    if (eyeScale <= 0) {
      throw FormatException('$path.eye.scale must be positive');
    }
    final badge = _point(shape['badge'], '$path.badge');
    if (badge.x < 0 || badge.x > 100 || badge.y < 0 || badge.y > 100) {
      throw FormatException('$path.badge must be inside the 100-grid');
    }
    final exclusiveRaw = shape['exclusiveAnim'];
    final exclusive = exclusiveRaw == null
        ? null
        : _string(exclusiveRaw, '$path.exclusiveAnim');
    final highlightRaw = shape['highlight'];
    String? highlight;
    if (highlightRaw != null) {
      final spot = _map(highlightRaw, '$path.highlight');
      final d = _string(spot['d'], '$path.highlight.d');
      _validateSvgPath(d, '$path.highlight.d');
      final fill = _color(_string(spot['fill'], '$path.highlight.fill'));
      final alpha = _number(spot['opacity'], '$path.highlight.opacity');
      if (alpha <= 0 || alpha > 1) {
        throw FormatException('$path.highlight.opacity must be in (0, 1]');
      }
      final argb = ((alpha * 255).round() << 24) | (fill & 0xFFFFFF);
      highlight =
          'PircPotHighlight(path: ${_str(d)}, color: Color(${_hex(argb)}))';
    }
    _writeShapeConst(
      shapeSql,
      ident,
      id: key,
      label: label,
      kind: kindEnum,
      body: body,
      parts: parts.toString().trimRight(),
      eyeDy: eyeDy,
      eyeScale: eyeScale,
      badge: badge,
      exclusiveAnim: exclusive,
      highlight: highlight,
    );
  }

  // Eyes
  final eyes = _map(geometry['eyes'], 'eyes');
  final centers = _map(eyes['centers'], 'eyes.centers');
  final leftCenter = _point(centers['left'], 'eyes.centers.left');
  final rightCenter = _point(centers['right'], 'eyes.centers.right');
  final smallEye = _map(eyes['smallSize'], 'eyes.smallSize');
  final smallMaxPx = _number(smallEye['maxPx'], 'eyes.smallSize.maxPx');
  final smallFactor = _number(smallEye['factor'], 'eyes.smallSize.factor');
  final pointsPerEye = _wholeNumber(eyes['pointsPerEye'], 'eyes.pointsPerEye');
  if (pointsPerEye <= 0) {
    throw const FormatException('eyes.pointsPerEye must be positive');
  }
  final typesRaw = _map(eyes['types'], 'eyes.types');
  if (typesRaw.isEmpty) throw const FormatException('eyes.types is empty');
  final typesOut = StringBuffer();
  final typeNames = <String>{};
  for (final MapEntry(:key, :value) in typesRaw.entries) {
    if (key.startsWith(r'$')) continue;
    final path = 'eyes.types.$key';
    final type = _map(value, path);
    final label = _string(type['label'], '$path.label');
    final width = _number(type['w'], '$path.w');
    final height = _number(type['h'], '$path.h');
    if (width <= 0 || height <= 0) {
      throw FormatException('$path dimensions must be positive');
    }
    String? tiltText;
    if (type.containsKey('left') ||
        type.containsKey('right') ||
        type.containsKey('roll')) {
      final left = _map(type['left'], '$path.left');
      final right = _map(type['right'], '$path.right');
      final roll = _map(type['roll'], '$path.roll');
      final leftSide = _eyeSide(left, '$path.left');
      final rightSide = _eyeSide(right, '$path.right');
      final rollOrigin = _point(roll['origin'], '$path.roll.origin');
      final rollDeg = _number(roll['deg'], '$path.roll.deg');
      tiltText =
          'PircPotEyeTilt(left: $leftSide, right: $rightSide, '
          'roll: PircPotEyeRoll(degrees: ${_num(rollDeg)}, '
          'origin: Offset(${_num(rollOrigin.x)}, ${_num(rollOrigin.y)})))';
    }
    final ident = _identifier(key);
    _checkName(typeNames, ident, 'eyes.types');
    typesOut.writeln(
      '    ${_str(key)}: PircPotEyeType(id: ${_str(key)}, '
      'label: ${_str(label)}, width: ${_num(width)}, '
      'height: ${_num(height)}${tiltText == null ? '' : ', tilt: $tiltText'}),',
    );
  }
  final formsRaw = _map(eyes['forms'], 'eyes.forms');
  if (formsRaw.isEmpty) throw const FormatException('eyes.forms is empty');
  final formNames = <String>{};
  for (final MapEntry(:key, :value) in formsRaw.entries) {
    if (key.startsWith(r'$')) continue;
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]*$').hasMatch(key)) {
      throw FormatException('eyes.forms has invalid form name "$key"');
    }
    if (!formNames.add(key)) {
      throw FormatException('Duplicate eye form "$key"');
    }
    _string(value, 'eyes.forms.$key');
  }
  final moodRaw = _map(geometry['moodToEyes'], 'moodToEyes');
  final moodOut = StringBuffer();
  for (final MapEntry(:key, :value) in moodRaw.entries) {
    if (key.startsWith(r'$')) continue;
    final forms = _formPair(value, 'moodToEyes.$key', formNames);
    moodOut.writeln(
      '    ${_str(key)}: <String>[${forms.map(_str).join(', ')}],',
    );
  }
  if (moodRaw.isEmpty) throw const FormatException('moodToEyes is empty');

  final expressionsRaw = _map(geometry['expressions'], 'expressions');
  if (expressionsRaw.isEmpty) {
    throw const FormatException('expressions is empty');
  }
  final expressionOut = StringBuffer();
  final expressionNames = <String>{};
  for (final MapEntry(:key, :value) in expressionsRaw.entries) {
    if (key.startsWith(r'$')) continue;
    final path = 'expressions.$key';
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]*$').hasMatch(key)) {
      throw FormatException('$path has an invalid expression name');
    }
    if (!expressionNames.add(key)) {
      throw FormatException('Duplicate expression "$key"');
    }
    final expr = _map(value, path);
    final label = _string(expr['label'], '$path.label');
    final overlay = expr['overlay'] == null
        ? null
        : _string(expr['overlay'], '$path.overlay');
    final body = expr['body'] == null
        ? null
        : _string(expr['body'], '$path.body');
    final eyesOffsetRaw = expr['eyesOffset'];
    _Point? eyesOffset;
    if (eyesOffsetRaw != null) {
      eyesOffset = _point(eyesOffsetRaw, '$path.eyesOffset');
    }
    final defaultTrigger = expr['defaultTrigger'] == null
        ? null
        : _string(expr['defaultTrigger'], '$path.defaultTrigger');
    final args = <String>[
      'label: ${_str(label)}',
      if (overlay != null) 'overlay: ${_str(overlay)}',
      if (body != null) 'body: ${_str(body)}',
      if (eyesOffset != null)
        'eyesOffset: Offset(${_num(eyesOffset.x)}, ${_num(eyesOffset.y)})',
      if (defaultTrigger != null) 'defaultTrigger: ${_str(defaultTrigger)}',
    ];
    expressionOut.writeln(
      '    ${_str(key)}: PircPotExpression(${args.join(', ')}),',
    );
  }

  final expressionToEyesRaw = _map(
    geometry['expressionToEyes'],
    'expressionToEyes',
  );
  if (!_sameKeys(expressionToEyesRaw, expressionNames)) {
    throw const FormatException(
      'expressionToEyes must define the same expressions',
    );
  }
  final expressionEyesOut = StringBuffer();
  for (final key in expressionNames) {
    final forms = _formPair(
      expressionToEyesRaw[key],
      'expressionToEyes.$key',
      formNames,
    );
    expressionEyesOut.writeln(
      '    ${_str(key)}: <String>[${forms.map(_str).join(', ')}],',
    );
  }

  final triggerOptions = _stringList(
    geometry['triggerOptions'],
    'triggerOptions',
  );
  final triggerUnique = <String>{};
  for (final option in triggerOptions) {
    if (!triggerUnique.add(option)) {
      throw FormatException('Duplicate trigger option "$option"');
    }
  }

  final badges = _map(geometry['badges'], 'badges');
  final priority = _stringList(badges['priority'], 'badges.priority');
  final prioritySet = priority.toSet();
  if (prioritySet.length != priority.length) {
    throw const FormatException('badges.priority has duplicate names');
  }
  final labels = _stringMap(badges['labels'], 'badges.labels');
  final looks = _stringMap(badges['look'], 'badges.look');
  final defaults = _stringMap(badges['defaults'], 'badges.defaults');
  if (!_sameKeys(labels, prioritySet) || !_sameKeys(looks, prioritySet)) {
    throw const FormatException(
      'badges labels and look must match the priority names',
    );
  }
  for (final key in ['size', 'position', 'ring']) {
    _string(badges[key], 'badges.$key');
  }

  final outline = _map(geometry['outline'], 'outline');
  _string(outline['note'], 'outline.note');
  _string(outline['strokeWidthUnits'], 'outline.strokeWidthUnits');

  final palette = _map(geometry['palette'], 'palette');
  final paletteDefault = _colorList(palette['default'], 'palette.default');
  final paletteMono = _colorList(palette['mono'], 'palette.mono');
  _string(palette['eyeColor'], 'palette.eyeColor');

  final motionStyle = _map(geometry['motionStyle'], 'motionStyle');
  final motionStyleValues = <String, double>{};
  for (final key in ['calm', 'natural', 'lively', 'static']) {
    final value = _number(motionStyle[key], 'motionStyle.$key');
    if (value < 0) {
      throw FormatException('motionStyle.$key must not be negative');
    }
    motionStyleValues[key] = value;
  }

  final overlays = _map(geometry['overlays'], 'overlays');
  final spiralLeft = _string(overlays['spiralLeft'], 'overlays.spiralLeft');
  final spiralRight = _string(overlays['spiralRight'], 'overlays.spiralRight');
  _validateSvgPath(spiralLeft, 'overlays.spiralLeft');
  _validateSvgPath(spiralRight, 'overlays.spiralRight');
  final sweat = _map(overlays['sweatDrop'], 'overlays.sweatDrop');
  final sweatPath = _string(sweat['d'], 'overlays.sweatDrop.d');
  _validateSvgPath(sweatPath, 'overlays.sweatDrop.d');
  final sweatFill = _string(sweat['fill'], 'overlays.sweatDrop.fill');
  _color(sweatFill);
  final question = _glyph(overlays['question'], 'overlays.question');
  final exclaim = _glyph(overlays['exclaim'], 'overlays.exclaim');
  final sleepRaw = _list(overlays['sleep'], 'overlays.sleep');
  if (sleepRaw.isEmpty) {
    throw const FormatException('overlays.sleep must not be empty');
  }
  final sleepOut = StringBuffer();
  for (var i = 0; i < sleepRaw.length; i++) {
    sleepOut.write('${_glyph(sleepRaw[i], 'overlays.sleep[$i]')}, ');
  }

  final out = StringBuffer()
    ..writeln('// Generated by tool/generate_tokens.dart from')
    ..writeln('// docs/design/data/pot-avatar.json. Do not edit.')
    ..writeln('// ignore_for_file: constant_identifier_names')
    ..writeln()
    ..writeln("import 'package:flutter/painting.dart';")
    ..writeln()
    ..writeln('enum PircPotShapeKind { basic, special }')
    ..writeln()
    ..writeln('class PircPotShapePart {')
    ..writeln('  const PircPotShapePart({')
    ..writeln('    required this.id,')
    ..writeln('    required this.path,')
    ..writeln('    this.pivot,')
    ..writeln('  });')
    ..writeln('  final String id;')
    ..writeln('  final String path;')
    ..writeln('  final Offset? pivot;')
    ..writeln('}')
    ..writeln()
    ..writeln('class PircPotHighlight {')
    ..writeln('  const PircPotHighlight({required this.path, ')
    ..writeln('    required this.color});')
    ..writeln('  final String path;')
    ..writeln('  final Color color;')
    ..writeln('}')
    ..writeln()
    ..writeln('class PircPotShape {')
    ..writeln('  const PircPotShape({')
    ..writeln('    required this.id,')
    ..writeln('    required this.label,')
    ..writeln('    required this.kind,')
    ..writeln('    required this.bodyPath,')
    ..writeln('    required this.parts,')
    ..writeln('    required this.eyeDy,')
    ..writeln('    required this.eyeScale,')
    ..writeln('    required this.badgeAnchor,')
    ..writeln('    this.exclusiveAnim,')
    ..writeln('    this.highlight,')
    ..writeln('  });')
    ..writeln('  final String id;')
    ..writeln('  final String label;')
    ..writeln('  final PircPotShapeKind kind;')
    ..writeln('  final String bodyPath;')
    ..writeln('  final List<PircPotShapePart> parts;')
    ..writeln('  final double eyeDy;')
    ..writeln('  final double eyeScale;')
    ..writeln('  final Offset badgeAnchor;')
    ..writeln('  final String? exclusiveAnim;')
    ..writeln('  final PircPotHighlight? highlight;')
    ..writeln('}')
    ..writeln()
    ..writeln('class PircPotEyeSide {')
    ..writeln('  const PircPotEyeSide({')
    ..writeln('    required this.center,')
    ..writeln('    required this.widthScale,')
    ..writeln('    required this.heightScale,')
    ..writeln('    required this.formScale,')
    ..writeln('  });')
    ..writeln('  final Offset center;')
    ..writeln('  final double widthScale;')
    ..writeln('  final double heightScale;')
    ..writeln('  final double formScale;')
    ..writeln('}')
    ..writeln()
    ..writeln('class PircPotEyeRoll {')
    ..writeln('  const PircPotEyeRoll({')
    ..writeln('    required this.degrees,')
    ..writeln('    required this.origin,')
    ..writeln('  });')
    ..writeln('  final double degrees;')
    ..writeln('  final Offset origin;')
    ..writeln('}')
    ..writeln()
    ..writeln('class PircPotEyeTilt {')
    ..writeln('  const PircPotEyeTilt({')
    ..writeln('    required this.left,')
    ..writeln('    required this.right,')
    ..writeln('    required this.roll,')
    ..writeln('  });')
    ..writeln('  final PircPotEyeSide left;')
    ..writeln('  final PircPotEyeSide right;')
    ..writeln('  final PircPotEyeRoll roll;')
    ..writeln('}')
    ..writeln()
    ..writeln('class PircPotEyeType {')
    ..writeln('  const PircPotEyeType({')
    ..writeln('    required this.id,')
    ..writeln('    required this.label,')
    ..writeln('    required this.width,')
    ..writeln('    required this.height,')
    ..writeln('    this.tilt,')
    ..writeln('  });')
    ..writeln('  final String id;')
    ..writeln('  final String label;')
    ..writeln('  final double width;')
    ..writeln('  final double height;')
    ..writeln('  final PircPotEyeTilt? tilt;')
    ..writeln('}')
    ..writeln()
    ..writeln('class PircPotExpression {')
    ..writeln('  const PircPotExpression({')
    ..writeln('    required this.label,')
    ..writeln('    this.overlay,')
    ..writeln('    this.body,')
    ..writeln('    this.eyesOffset,')
    ..writeln('    this.defaultTrigger,')
    ..writeln('  });')
    ..writeln('  final String label;')
    ..writeln('  final String? overlay;')
    ..writeln('  final String? body;')
    ..writeln('  final Offset? eyesOffset;')
    ..writeln('  final String? defaultTrigger;')
    ..writeln('}')
    ..writeln()
    ..writeln('class PircPotGlyph {')
    ..writeln('  const PircPotGlyph({')
    ..writeln('    required this.text,')
    ..writeln('    required this.at,')
    ..writeln('    required this.size,')
    ..writeln('    this.weight,')
    ..writeln('  });')
    ..writeln('  final String text;')
    ..writeln('  final Offset at;')
    ..writeln('  final double size;')
    ..writeln('  final int? weight;')
    ..writeln('}')
    ..writeln()
    ..writeln('class PircPotOverlayData {')
    ..writeln('  const PircPotOverlayData({')
    ..writeln('    required this.spiralLeft,')
    ..writeln('    required this.spiralRight,')
    ..writeln('    required this.sweatDropPath,')
    ..writeln('    required this.sweatDropColor,')
    ..writeln('    required this.question,')
    ..writeln('    required this.exclaim,')
    ..writeln('    required this.sleep,')
    ..writeln('  });')
    ..writeln('  final String spiralLeft;')
    ..writeln('  final String spiralRight;')
    ..writeln('  final String sweatDropPath;')
    ..writeln('  final Color sweatDropColor;')
    ..writeln('  final PircPotGlyph question;')
    ..writeln('  final PircPotGlyph exclaim;')
    ..writeln('  final List<PircPotGlyph> sleep;')
    ..writeln('}')
    ..writeln()
    ..write(shapeSql)
    ..writeln('abstract final class PircPotGeometry {')
    ..writeln('  static const viewBox = Size(100, 100);')
    ..writeln('  static const shapes = <PircPotShape>[')
    ..writeAll([
      for (final id in shapeIds)
        '    _shape${id[0].toUpperCase()}${id.substring(1)},\n',
    ])
    ..writeln('  ];')
    ..writeln('  static const shapesById = <String, PircPotShape>{')
    ..writeAll([
      for (final id in shapeIds)
        '    ${_str(id)}: _shape${id[0].toUpperCase()}${id.substring(1)},\n',
    ])
    ..writeln('  };')
    ..writeln(
      '  static const eyeLeftCenter = Offset(${_num(leftCenter.x)}, ${_num(leftCenter.y)});',
    )
    ..writeln(
      '  static const eyeRightCenter = Offset(${_num(rightCenter.x)}, ${_num(rightCenter.y)});',
    )
    ..writeln('  static const eyePointsPerEye = $pointsPerEye;')
    ..writeln('  static const eyeSmallMaxPx = ${_num(smallMaxPx)};')
    ..writeln('  static const eyeSmallFactor = ${_num(smallFactor)};')
    ..writeln('  static const eyeTypes = <String, PircPotEyeType>{')
    ..write(typesOut)
    ..writeln('  };')
    ..writeln('  static const eyeForms = <String, String>{')
    ..writeAll([
      for (final entry in _values(formsRaw))
        '    ${_str(entry.key)}: ${_str(_string(entry.value, 'eyes.forms.${entry.key}'))},\n',
    ])
    ..writeln('  };')
    ..writeln('  static const moodToEyes = <String, List<String>>{')
    ..write(moodOut)
    ..writeln('  };')
    ..writeln('  static const expressionToEyes = <String, List<String>>{')
    ..write(expressionEyesOut)
    ..writeln('  };')
    ..writeln('  static const expressions = <String, PircPotExpression>{')
    ..write(expressionOut)
    ..writeln('  };')
    ..writeln('  static const triggerOptions = <String>[')
    ..writeAll([for (final option in triggerOptions) '    ${_str(option)},\n'])
    ..writeln('  ];')
    ..writeln('  static const badgePriority = <String>[')
    ..writeAll([for (final badge in priority) '    ${_str(badge)},\n'])
    ..writeln('  ];')
    ..writeln('  static const badgeLabels = <String, String>{')
    ..writeAll([
      for (final entry in labels.entries)
        '    ${_str(entry.key)}: ${_str(entry.value)},\n',
    ])
    ..writeln('  };')
    ..writeln('  static const badgeDefaults = <String, String>{')
    ..writeAll([
      for (final entry in defaults.entries)
        '    ${_str(entry.key)}: ${_str(entry.value)},\n',
    ])
    ..writeln('  };')
    ..writeln('  static const badgeLooks = <String, String>{')
    ..writeAll([
      for (final entry in looks.entries)
        '    ${_str(entry.key)}: ${_str(entry.value)},\n',
    ])
    ..writeln('  };')
    ..writeln('  static const overlays = PircPotOverlayData(')
    ..writeln('    spiralLeft: ${_str(spiralLeft)},')
    ..writeln('    spiralRight: ${_str(spiralRight)},')
    ..writeln('    sweatDropPath: ${_str(sweatPath)},')
    ..writeln('    sweatDropColor: Color(${_hex(_color(sweatFill))}),')
    ..writeln('    question: $question,')
    ..writeln('    exclaim: $exclaim,')
    ..writeln('    sleep: <PircPotGlyph>[${sleepOut.toString().trimRight()}],')
    ..writeln('  );')
    ..writeln(
      '  static const motionStyleCalm = ${_num(motionStyleValues['calm']!)};',
    )
    ..writeln(
      '  static const motionStyleNatural = ${_num(motionStyleValues['natural']!)};',
    )
    ..writeln(
      '  static const motionStyleLively = ${_num(motionStyleValues['lively']!)};',
    )
    ..writeln(
      '  static const motionStyleStatic = ${_num(motionStyleValues['static']!)};',
    )
    ..writeln('  static const paletteDefault = <Color>[')
    ..writeAll([
      for (final color in paletteDefault)
        '    Color(${_hex(_color(color))}),\n',
    ])
    ..writeln('  ];')
    ..writeln('  static const paletteMono = <Color>[')
    ..writeAll([
      for (final color in paletteMono) '    Color(${_hex(_color(color))}),\n',
    ])
    ..writeln('  ];')
    ..writeln('}');
  return out.toString();
}

void _writeShapeConst(
  StringBuffer out,
  String ident, {
  required String id,
  required String label,
  required String kind,
  required String body,
  required String parts,
  required double eyeDy,
  required double eyeScale,
  required _Point badge,
  required String? exclusiveAnim,
  required String? highlight,
}) {
  out.writeln('const $ident = PircPotShape(');
  out.writeln('  id: ${_str(id)},');
  out.writeln('  label: ${_str(label)},');
  out.writeln('  kind: PircPotShapeKind.$kind,');
  out.writeln('  bodyPath: ${_str(body)},');
  out.writeln('  parts: <PircPotShapePart>[$parts],');
  out.writeln('  eyeDy: ${_num(eyeDy)},');
  out.writeln('  eyeScale: ${_num(eyeScale)},');
  out.writeln('  badgeAnchor: Offset(${_num(badge.x)}, ${_num(badge.y)}),');
  if (exclusiveAnim != null) {
    out.writeln('  exclusiveAnim: ${_str(exclusiveAnim)},');
  }
  if (highlight != null) out.writeln('  highlight: $highlight,');
  out.writeln(');');
  out.writeln();
}
