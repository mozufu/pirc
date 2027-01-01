import 'markdown_syntax.dart';
import 'native_svg.dart';

/// A stretch of a chat message: text, or one picture written as text.
class NativeChatPart {
  const NativeChatPart.text(this.source) : language = null;
  const NativeChatPart.picture(this.source, String this.language);

  /// The Markdown, or what the picture is drawn from.
  final String source;

  /// `svg` or `mermaid`, or null for text.
  final String? language;

  static final _fence = RegExp(r'^( {0,3})(`{3,}|~{3,})\s*([^\s`]*)[^`]*$');
  static final _reference = RegExp(r'^ {0,3}\[[^\]]+\]:\s*\S');

  /// Takes the pictures out of a chat message, so that each can be shown as
  /// one sent between the texts. A fence that is not closed stays text, and so
  /// does a picture that cannot be drawn.
  static List<NativeChatPart> split(String source) {
    if (!source.contains('```') &&
        !source.contains('~~~') &&
        !source.contains('<svg')) {
      return [NativeChatPart.text(source)];
    }
    final lines = source.split(RegExp(r'\r\n|\r|\n'));
    final parts = <NativeChatPart>[];
    final text = <String>[];
    final references = <String>[];
    void endText() {
      if (text.any((line) => line.trim().isNotEmpty)) {
        parts.add(NativeChatPart.text(text.join('\n').trim()));
      }
      text.clear();
    }

    for (var i = 0; i < lines.length; i++) {
      final fence = _fence.firstMatch(lines[i]);
      if (fence != null) {
        final indent = fence[1]!.length;
        final mark = fence[2]!;
        final closing = RegExp(
          '^ {0,3}${RegExp.escape(mark[0])}{${mark.length},}\\s*\$',
        );
        var end = i + 1;
        while (end < lines.length && !closing.hasMatch(lines[end])) {
          end++;
        }
        final language = fence[3]!.toLowerCase();
        final body = [
          for (final line in lines.sublist(i + 1, end))
            line.replaceFirst(RegExp('^ {0,$indent}'), ''),
        ].join('\n');
        final drawn =
            end < lines.length &&
            switch (language) {
              'svg' => NativeSvg.of(body) != null,
              'mermaid' => body.trim().isNotEmpty,
              _ => false,
            };
        if (drawn) {
          endText();
          parts.add(NativeChatPart.picture(body, language));
        } else {
          text.addAll(lines.sublist(i, end < lines.length ? end + 1 : end));
        }
        i = end;
        continue;
      }
      final length = NativeSvgBlockSyntax.lengthAt(
        (offset) => i + offset < lines.length ? lines[i + offset] : null,
      );
      if (length != null) {
        final svg = lines.sublist(i, i + length).join('\n').trim();
        if (NativeSvg.of(svg) != null) {
          endText();
          parts.add(NativeChatPart.picture(svg, 'svg'));
          i += length - 1;
          continue;
        }
      }
      if (_reference.hasMatch(lines[i])) references.add(lines[i]);
      text.add(lines[i]);
    }
    endText();
    if (references.isEmpty || parts.length < 2) return parts;
    // A link may name an address that another text holds.
    return [
      for (final part in parts)
        part.language != null
            ? part
            : NativeChatPart.text('${part.source}\n\n${references.join('\n')}'),
    ];
  }
}
