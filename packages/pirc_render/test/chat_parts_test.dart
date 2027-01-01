import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/pirc_render.dart';

const _svg = '<svg viewBox="0 0 4 2"><rect width="4" height="2"/></svg>';

List<String> _split(String source) => [
  for (final part in NativeChatPart.split(source))
    '${part.language ?? 'text'}: ${part.source}',
];

void main() {
  test('pictures stand between the texts, in order', () {
    expect(
      _split(
        'one\n\n```svg\n$_svg\n```\n```mermaid\npie\n```\ntwo\n\n$_svg\n\n'
        'three',
      ),
      [
        'text: one',
        'svg: $_svg',
        'mermaid: pie',
        'text: two',
        'svg: $_svg',
        'text: three',
      ],
    );
  });

  test('a message without a picture is one text, as it was', () {
    for (final source in [
      'plain',
      '```dart\nfinal a = 1;\n```\n\nafter',
      '````\n```svg\n$_svg\n```\n````',
      '```svg\n$_svg',
      '```svg\n<svg viewBox="0 0 4 2"><rect></svg>\n```',
      '```xml\n$_svg\n```',
      'in a line $_svg of words',
    ]) {
      expect(_split(source), ['text: $source']);
    }
  });

  test('a picture in a list loses the indent of its fence', () {
    expect(_split('1. first\n\n   ```mermaid\n   pie\n     "a": 1\n   ```'), [
      'text: 1. first',
      'mermaid: pie\n  "a": 1',
    ]);
  });

  test('a link finds its address in another text', () {
    final parts = _split('see [it][a]\n\n$_svg\n\n[a]: https://a.test');
    expect(parts.first, 'text: see [it][a]\n\n[a]: https://a.test');
  });
}
