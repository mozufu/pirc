/// Text from outside the app that a person is asked to approve is shown as it
/// is written, never as it could be made to look (plans/security.md, approval
/// card text): characters that are invisible or change the direction of the
/// text appear as escapes.
library;

/// Format and other invisible characters that can hide or reorder text:
/// soft hyphen, Arabic letter mark, Mongolian vowel separator, zero-width
/// characters, direction marks, embeddings, overrides and isolates, invisible
/// operators and the byte order mark.
bool hiddenUnit(int unit) =>
    unit == 0x00ad ||
    unit == 0x061c ||
    unit == 0x180e ||
    (unit >= 0x200b && unit <= 0x200f) ||
    (unit >= 0x202a && unit <= 0x202e) ||
    (unit >= 0x2060 && unit <= 0x2064) ||
    (unit >= 0x2066 && unit <= 0x206f) ||
    unit == 0xfeff;

/// A code unit as a backslash, `u` and four hex digits.
String unitEscape(int unit) => '\\u${unit.toRadixString(16).padLeft(4, '0')}';

/// [text] for reading as plain text: line breaks stay, and every other
/// control character, every hidden character and every Unicode tag character
/// (U+E0000 to U+E007F) shows as its `\uXXXX` escape (a tag character as its
/// two surrogate halves). Nothing is parsed: no Markdown, HTML or link
/// handling exists here, and the result is meant for a plain `Text`.
String plainText(String text) {
  final out = StringBuffer();
  final units = text.codeUnits;
  for (var i = 0; i < units.length; i++) {
    final unit = units[i];
    final control =
        (unit < 0x20 && unit != 0x0a) || (unit >= 0x7f && unit <= 0x9f);
    if (control || hiddenUnit(unit)) {
      out.write(unitEscape(unit));
    } else if (unit == 0xdb40 &&
        i + 1 < units.length &&
        (units[i + 1] & 0xff80) == 0xdc00) {
      out
        ..write(unitEscape(unit))
        ..write(unitEscape(units[i + 1]));
      i++;
    } else {
      out.writeCharCode(unit);
    }
  }
  return out.toString();
}
