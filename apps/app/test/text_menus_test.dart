import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/document_host_io.dart' as io;
import 'package:pirc_app/src/document_host.dart' as web;
import 'package:pirc_ui/pirc_ui.dart';

/// The arguments of the call that starts before [from].
String _arguments(String source, int from) {
  var at = from;
  for (var depth = 1; depth > 0; at++) {
    if (source[at] == '(') depth++;
    if (source[at] == ')') depth--;
  }
  return source.substring(from, at);
}

void main() {
  test('every text field and selectable text has the menu of the app', () {
    final calls = RegExp(
      r'(?<![A-Za-z])(TextField|TextFormField|SelectableText(?:\.rich)?|'
      r'SelectionArea)\(',
    );
    final without = [
      for (final folder in ['lib', '../../packages/pirc_ui/lib'])
        for (final file in Directory(folder).listSync(recursive: true))
          if (file is File && file.path.endsWith('.dart'))
            for (final call in calls.allMatches(file.readAsStringSync()))
              if (!_arguments(
                file.readAsStringSync(),
                call.end,
              ).contains('contextMenuBuilder:'))
                '${file.path}: ${call[1]}',
    ];
    expect(without, isEmpty);
  });

  test('documents have it too', () {
    for (final host in [
      web.documentRenderHost(),
      io.documentRenderHost(platform: TargetPlatform.android),
      io.documentRenderHost(platform: TargetPlatform.macOS),
      io.fetchedDocumentHost(documentScopeOf: (_) => null),
    ]) {
      expect(host.textMenu, pircTextMenu);
      expect(host.selectionMenu, pircSelectionMenu);
    }
  });
}
