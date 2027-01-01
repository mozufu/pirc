import 'dart:ui';

import 'package:xml/xml.dart';

import 'html_background_gradient.dart' show parseNativeCssColor;
import 'svg_dimensions.dart';

/// An SVG a message holds as text, made safe to draw as a still picture:
/// scripts, embedded pictures and foreign content are gone, and so is every
/// address outside the document.
class NativeSvg {
  const NativeSvg._({
    required this.source,
    required this.title,
    required this.text,
    required this.size,
    required this.fixedSize,
    required this._inks,
  });

  /// The cleaned document.
  final String source;
  final String? title;

  /// The words drawn in it, one line each.
  final String text;
  final Size size;

  /// Whether it names its own size. Otherwise it is as wide as its place.
  final bool fixedSize;

  final _Inks _inks;

  /// Whether it has a ground of its own under all of it.
  bool get covered => _inks.covered;

  /// What it has to lie on to be read on a page of [brightness], or null when
  /// it can be drawn straight on the page: it has a ground of its own, or its
  /// colours show there.
  Color? paper(Brightness brightness) {
    if (_inks.covered) return null;
    return _inks.ground ??
        switch (brightness) {
          Brightness.dark when _inks.dark => const Color(0xffffffff),
          Brightness.light when _inks.onlyLight => const Color(0xff1c1c1e),
          _ => null,
        };
  }

  /// A source longer than this stays text.
  static const maxLength = 256 * 1024;
  static const _maxRatio = 50;
  static const _kept = 32;
  static final _known = <String, NativeSvg?>{};

  /// The picture in [source], or null when it is not one that can be drawn.
  static NativeSvg? of(String source) {
    if (source.length > maxLength ||
        !source.contains('<svg') ||
        !source.trimRight().endsWith('>')) {
      return null;
    }
    if (_known.containsKey(source)) {
      return _known[source] = _known.remove(source);
    }
    if (_known.length >= _kept) _known.remove(_known.keys.first);
    return _known[source] = _read(source);
  }

  static NativeSvg? _read(String source) {
    try {
      final root = XmlDocument.parse(source.trim()).rootElement;
      if (root.name.local != 'svg') return null;
      final elements = [root, ...root.descendantElements];
      String? title;
      final text = <String>[];
      final rules = _StyleRules();
      for (final element in elements) {
        switch (element.name.local) {
          case 'style':
            rules.read(element.innerText);
          case 'title':
            if (element.parent == root) title ??= _line(element.innerText);
          case 'text':
            text.add(_line(element.innerText));
        }
      }
      for (final element in elements) {
        if (element != root && _dropped.contains(element.name.local)) {
          element.remove();
          continue;
        }
        element.attributes.removeWhere(_leads);
        rules.apply(element);
      }
      final cleaned = root.toXmlString();
      final size = svgImageSize(cleaned);
      if (size.isEmpty ||
          !size.isFinite ||
          size.aspectRatio > _maxRatio ||
          size.aspectRatio < 1 / _maxRatio) {
        return null;
      }
      bool fixed(String name) {
        final value = root.getAttribute(name);
        return value != null && !value.contains('%');
      }

      return NativeSvg._(
        source: cleaned,
        title: title == null || title.isEmpty ? null : title,
        text: text.where((line) => line.isNotEmpty).join('\n'),
        size: size,
        fixedSize: fixed('width') || fixed('height'),
        inks: _Inks.of(root, size),
      );
    } on Object {
      return null;
    }
  }

  static String _line(String text) =>
      text.replaceAll(RegExp(r'\s+'), ' ').trim();

  static const _dropped = {
    'script',
    'style',
    'image',
    'foreignObject',
    'iframe',
    'audio',
    'video',
    'animate',
    'animateMotion',
    'animateTransform',
    'set',
    'handler',
    'listener',
  };

  /// Whether an attribute runs something or points outside the document.
  static bool _leads(XmlAttribute attribute) {
    final name = attribute.name.local.toLowerCase();
    final value = attribute.value.trimLeft();
    if (name.startsWith('on')) return true;
    if (name == 'href' || name == 'src') return !value.startsWith('#');
    return _outside.hasMatch(value);
  }

  static final _outside = RegExp(
    r'''url\(\s*["']?\s*(?!["'\s#])''',
    caseSensitive: false,
  );
}

/// The simple rules of a `<style>` in an SVG (an element, a class or an ID).
/// The library that draws it reads none, and everything would be black.
class _StyleRules {
  final _byElement = <String, String>{};
  final _byClass = <String, String>{};
  final _byId = <String, String>{};

  static final _skipped = RegExp(r'/\*.*?\*/|@[^;{}]*;', dotAll: true);
  static final _rule = RegExp(r'([^{}]+)\{([^{}]*)\}');
  static final _selector = RegExp(r'^([.#]?)([A-Za-z_][\w-]*)$');

  void read(String css) {
    for (final rule in _rule.allMatches(css.replaceAll(_skipped, ''))) {
      final declarations = [
        for (final part in rule[2]!.split(';'))
          if (part.contains(':') && !NativeSvg._outside.hasMatch(part))
            part.replaceAll('!important', '').trim(),
      ].join(';');
      if (declarations.isEmpty) continue;
      for (final selector in rule[1]!.split(',')) {
        final match = _selector.firstMatch(selector.trim());
        if (match == null) continue;
        final rules = switch (match[1]) {
          '.' => _byClass,
          '#' => _byId,
          _ => _byElement,
        };
        rules.update(
          match[2]!,
          (known) => '$known;$declarations',
          ifAbsent: () => declarations,
        );
      }
    }
  }

  void apply(XmlElement element) {
    final own = element.getAttribute('style');
    final styles = [
      ?_byElement[element.name.local],
      for (final name in (element.getAttribute('class') ?? '').split(' '))
        ?_byClass[name],
      ?_byId[element.getAttribute('id')],
    ];
    if (styles.isEmpty) return;
    element.setAttribute('style', [...styles, ?own].join(';'));
  }
}

/// How the drawing stands to the page under it.
class _Inks {
  const _Inks({
    required this.covered,
    required this.ground,
    required this.dark,
    required this.onlyLight,
  });

  /// Its first shape covers all of it.
  final bool covered;

  /// The background its root asks for, which the library does not draw.
  final Color? ground;

  /// Something in it cannot be read on a dark page.
  final bool dark;

  /// Nothing in it can be read on a light page.
  final bool onlyLight;

  static const _shapes = {
    'rect',
    'path',
    'circle',
    'ellipse',
    'line',
    'polyline',
    'polygon',
    'text',
  };
  static final _reference = RegExp(r'''url\(\s*["']?#([^"')\s]+)''');
  static const _undrawn = {
    'defs',
    'clipPath',
    'mask',
    'pattern',
    'marker',
    'symbol',
  };

  static _Inks of(XmlElement root, Size size) {
    final stops = <String, List<Color>>{
      for (final gradient in root.descendantElements)
        if (gradient.name.local.endsWith('Gradient'))
          ?gradient.getAttribute('id'): [
            for (final stop in gradient.childElements)
              ?_color(_own(stop, 'stop-color') ?? 'black'),
          ],
    };
    List<Color> paints(XmlElement element, String property, String? initial) {
      final value = _inherited(element, property) ?? initial;
      if (value == null || value == 'none' || value == 'currentColor') {
        return const [];
      }
      final reference = _reference.firstMatch(value);
      if (reference != null) return stops[reference[1]] ?? const [];
      return [?_color(value)];
    }

    XmlElement? first;
    final inks = <double>[];
    void visit(XmlElement element) {
      for (final child in element.childElements) {
        final name = child.name.local;
        if (_undrawn.contains(name)) continue;
        if (_shapes.contains(name)) {
          first ??= child;
          for (final color in [
            if (name != 'line') ...paints(child, 'fill', 'black'),
            ...paints(child, 'stroke', null),
          ]) {
            if (color.a > .1) inks.add(color.computeLuminance());
          }
        }
        visit(child);
      }
    }

    visit(root);
    final ground = _own(root, 'background-color') ?? _own(root, 'background');
    return _Inks(
      covered:
          first != null &&
          _covers(first!, root, size) &&
          paints(first!, 'fill', 'black').any((color) => color.a > .9),
      ground: ground == null ? null : _color(ground),
      dark: inks.any((light) => light < .12),
      onlyLight: inks.isNotEmpty && inks.every((light) => light > .6),
    );
  }

  static bool _covers(XmlElement shape, XmlElement root, Size size) {
    if (shape.name.local != 'rect') return false;
    for (XmlNode? node = shape; node is XmlElement; node = node.parent) {
      if (node.getAttribute('transform') != null) return false;
      final opacity = double.tryParse(_own(node, 'opacity') ?? '1') ?? 1;
      if (opacity < .9) return false;
    }
    final box = (root.getAttribute('viewBox') ?? '')
        .split(RegExp(r'[\s,]+'))
        .map(double.tryParse)
        .toList();
    final view = box.length == 4 && !box.contains(null)
        ? Rect.fromLTWH(box[0]!, box[1]!, box[2]!, box[3]!)
        : Offset.zero & size;
    double? length(String name, double whole) {
      final value = shape.getAttribute(name)?.trim();
      if (value == null) return null;
      if (value.endsWith('%')) {
        final part = double.tryParse(value.substring(0, value.length - 1));
        return part == null ? null : whole * part / 100;
      }
      return double.tryParse(value.replaceAll('px', ''));
    }

    final width = length('width', view.width) ?? 0;
    final height = length('height', view.height) ?? 0;
    final x = length('x', view.width) ?? 0;
    final y = length('y', view.height) ?? 0;
    const slack = .03;
    return x <= view.left + view.width * slack &&
        y <= view.top + view.height * slack &&
        x + width >= view.right - view.width * slack &&
        y + height >= view.bottom - view.height * slack;
  }

  static String? _own(XmlElement element, String property) {
    final style = element.getAttribute('style');
    if (style != null) {
      for (final part in style.split(';').reversed) {
        final colon = part.indexOf(':');
        if (colon > 0 && part.substring(0, colon).trim() == property) {
          return part.substring(colon + 1).trim();
        }
      }
    }
    return element.getAttribute(property)?.trim();
  }

  static String? _inherited(XmlElement element, String property) {
    for (XmlNode? node = element; node is XmlElement; node = node.parent) {
      final value = _own(node, property);
      if (value != null && value != 'inherit') return value;
    }
    return null;
  }

  static Color? _color(String value) => parseNativeCssColor(value.trim());
}
