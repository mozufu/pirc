import 'dart:ui';

import 'package:xml/xml.dart';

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
  });

  /// The cleaned document.
  final String source;
  final String? title;

  /// The words drawn in it, one line each.
  final String text;
  final Size size;

  /// Whether it names its own size. Otherwise it is as wide as its place.
  final bool fixedSize;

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
