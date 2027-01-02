import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'open_link.dart';

final _address = RegExp(r'https?://[^\s<>"，。、；：！？）」』】]+');
final _trailing = RegExp(r'''[.,;:!?'*_~]+$''');

/// The user's own words with the addresses in them drawn as links, as the
/// answers draw theirs. A tap asks before one opens.
Object linkedText(BuildContext context, String text) {
  final spans = <InlineSpan>[];
  var end = 0;
  for (final match in _address.allMatches(text)) {
    var address = match[0]!.replaceFirst(_trailing, '');
    // A closing bracket belongs to the sentence unless it was opened inside.
    while (address.endsWith(')') &&
        ')'.allMatches(address).length > '('.allMatches(address).length) {
      address = address
          .substring(0, address.length - 1)
          .replaceFirst(_trailing, '');
    }
    if (Uri.tryParse(address)?.host.isEmpty ?? true) continue;
    if (match.start > end) {
      spans.add(TextSpan(text: text.substring(end, match.start)));
    }
    end = match.start + address.length;
    spans.add(
      Bubble.link(context, address, recognizer: linkTap(context, address)),
    );
  }
  if (spans.isEmpty) return text;
  if (end < text.length) spans.add(TextSpan(text: text.substring(end)));
  return TextSpan(children: spans);
}
