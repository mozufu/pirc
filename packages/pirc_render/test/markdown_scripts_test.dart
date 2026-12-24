import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/pirc_render.dart';

/// Which content gets the "holds scripts" note (P34): HTML with a script
/// element, not text that only mentions one.
void main() {
  test('finds a script element of the HTML', () {
    for (final source in [
      '<script>alert(1)</script>',
      'Before.\n\n<script type="module">\nstart();\n</script>\n\nAfter.',
      '<div>\n<p>Chart</p>\n<SCRIPT src="chart.js"></SCRIPT>\n</div>',
      'A tag in a line <script>go()</script> of prose.',
      '> <script>go()</script>',
      '- item\n\n  <script>go()</script>',
      '<svg><script>go()</script></svg>',
      '| a | b |\n| - | - |\n| <script>go()</script> | 2 |',
    ]) {
      expect(NativeMarkdown.holdsScripts(source), isTrue, reason: source);
    }
  });

  test('does not take code, comments or plain text for one', () {
    for (final source in [
      '',
      'Scripts run at build time.',
      '```html\n<script>alert(1)</script>\n```',
      'Write `<script>` before the body.',
      '    <script>alert(1)</script>',
      '<!-- <script>alert(1)</script> -->',
      '<textarea><script></script></textarea>',
      '<scripts>not an element of that name</scripts>',
      '<div onclick="go()">Only a handler.</div>',
      '| a |\n| - |\n| `<script>` |',
      '&lt;script&gt;alert(1)&lt;/script&gt;',
    ]) {
      expect(NativeMarkdown.holdsScripts(source), isFalse, reason: source);
    }
  });
}
