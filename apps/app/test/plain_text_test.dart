import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/plain_text.dart';

void main() {
  String chars(List<int> codes) => String.fromCharCodes(codes);

  test('ordinary text, including other scripts and emoji, is unchanged', () {
    const text = 'Update to 0.12.0 \u2014 \u66f4\u65b0 \u{1F680}\nline two';
    expect(plainText(text), text);
  });

  test('direction, zero-width and other hidden characters show as escapes', () {
    final shown = plainText(
      chars([0x78, 0x202e, 0x200b, 0x200f, 0x2066, 0x2069, 0xfeff, 0xad, 0x79]),
    );
    expect(shown, r'x\u202e\u200b\u200f\u2066\u2069\ufeff\u00ady');
  });

  test('control characters other than a line break show as escapes', () {
    expect(
      plainText(chars([0x61, 0x00, 0x0d, 0x09, 0x1b, 0x7f, 0x85, 0x0a, 0x62])),
      'a\\u0000\\u000d\\u0009\\u001b\\u007f\\u0085\nb',
    );
  });

  test('a Unicode tag character shows as its two surrogate halves', () {
    expect(plainText(chars([0x61, 0xdb40, 0xdc41, 0x62])), r'a\udb40\udc41b');
    // A lone high surrogate that is not a tag stays as it is.
    expect(plainText(chars([0xd83d, 0xde80])), chars([0xd83d, 0xde80]));
  });

  test('no hidden unit survives', () {
    final everything = chars([for (var u = 0; u < 0x3000; u++) u]);
    final shown = plainText(everything).codeUnits;
    for (var u = 0; u < 0x3000; u++) {
      if ((u < 0x20 && u != 0x0a) ||
          (u >= 0x7f && u <= 0x9f) ||
          hiddenUnit(u)) {
        expect(shown, isNot(contains(u)), reason: '$u');
      }
    }
  });
}
