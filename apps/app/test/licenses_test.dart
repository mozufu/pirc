// What Flutter's licence page must show beside what Flutter collects from each
// package's LICENSE file (M11 step 13: the app is a release asset).
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the renderer, KaTeX font and icon notices are registered', () async {
    installRenderer();
    final texts = <String, String>{};
    await for (final entry in LicenseRegistry.licenses) {
      for (final package in entry.packages) {
        texts[package] =
            '${texts[package] ?? ''}'
            '${entry.paragraphs.map((p) => p.text).join('\n')}\n';
      }
    }
    expect(texts['d3-sankey'], isNotNull);
    expect(texts['KaTeX fonts'], contains('2014-2018 Khan Academy'));
    expect(texts['KaTeX fonts'], contains('SIL OPEN FONT LICENSE'));
    expect(texts['KaTeX fonts'], contains('The MIT License (MIT)'));
    expect(texts['Lucide icons'], contains('ISC License'));
    expect(texts['Lucide icons'], contains('Lucide Icons and Contributors'));
    // The icons taken over from Feather keep its notice.
    expect(
      texts['Lucide icons'],
      contains('Copyright (c) 2013-present Cole Bemis'),
    );
  });
}
