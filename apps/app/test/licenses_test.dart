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

  test('the ported code notice names every source and its licence', () async {
    installRenderer();
    final notice = StringBuffer();
    await for (final entry in LicenseRegistry.licenses) {
      if (!entry.packages.contains('Ported code')) continue;
      for (final paragraph in entry.paragraphs) {
        notice.writeln(paragraph.text);
      }
    }
    final text = notice.toString().replaceAll(RegExp(r'\s+'), ' ');
    for (final line in const [
      'Copyright (c) 2014 - 2022 Knut Sveidqvist',
      'Copyright (c) 2019 - present, iVis@Bilkent.',
      'Copyright (c) 2019 iVis@Bilkent',
      'Copyright (c) 2016-2018, The Cytoscape Consortium.',
      'Copyright (c) 2015-2021 Hexagon',
      'Copyright (c) 2025 Mario Zechner',
      'Copyright (c) 2023 Promplate Dev Team',
      'Copyright (c) 2025-2026 Can Bölük',
      'Copyright (c) 2026 Stencil Labs, Inc.',
      'Copyright (c) 2026 pi-observational-memory contributors',
      'Copyright 2023 Anthropic, PBC.',
      'Copyright (c) 2013-2020 Khan Academy and other contributors',
      'Copyright 2026 OpenAI',
      'Copyright 2025 Anthropic PBC',
      'Copyright (c) Microsoft Corporation',
      'Portions Copyright 2017 Google Inc.',
      'Cure53 and other contributors',
      'Copyright 2015, Mike Bostock',
      'Copyright 2015 The Chromium Authors',
      // The licence texts themselves.
      'The above copyright notice and this permission notice shall be included',
      'TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION',
      'END OF TERMS AND CONDITIONS',
      'Neither the name of the author nor the names of contributors',
      'Neither the name of Google LLC nor the names of its',
    ]) {
      expect(text, contains(line));
    }
  });
}
