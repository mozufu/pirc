@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/chat_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

const _diagram =
    '```mermaid\nflowchart LR\n'
    'A[Phone] --> B[Gateway] --> C{Which node?}\n'
    'C --> D[Home]\nC --> E[Office]\n```';
const _svg =
    '```svg\n<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 240 110">'
    '<title>Tests per day</title><style>.bar { fill: #3b6fd4 } '
    'text { font-size: 11px; fill: #444 }</style>'
    '<line x1="10" y1="90" x2="230" y2="90" stroke="#999"/>'
    '<rect class="bar" x="25" y="50" width="40" height="40"/>'
    '<rect class="bar" x="100" y="30" width="40" height="60"/>'
    '<rect class="bar" x="175" y="12" width="40" height="78"/>'
    '<text x="35" y="104">Mon</text><text x="110" y="104">Tue</text>'
    '<text x="184" y="104">Wed</text></svg>\n```';

/// One with a ground of its own, as wide as a page.
const _night =
    '```svg\n<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 320 140">'
    '<title>Last night</title><rect width="320" height="140" rx="10" '
    'fill="#201c37"/><path d="M20 100L90 60L160 84L230 30L300 52" '
    'stroke="#76efda" stroke-width="4" fill="none"/>'
    '<text x="20" y="30" font-size="14" fill="#f6f4ff">Hits</text></svg>\n```';

const _table =
    '| Check | Passed | Share |\n|---|---:|---:|\n| Unit | 420 | 98% |\n'
    '| Widget | 77 | 100% |\n\n- [x] Nightly run\n- [ ] Release\n\n'
    '1. First\n2. Second';

/// The pictures of a message, in Chat and in Work, and one opened large.
enum _Scene { chat, albums, work, source, viewer, svgViewer }

void main() {
  for (final language in ['en', 'zh']) {
    for (final scene in _Scene.values) {
      for (final width in goldenWidths) {
        for (final mode in [ThemeMode.light, ThemeMode.dark]) {
          final name =
              'pictures_${scene.name}_${language}_${width.toInt()}_'
              '${mode.name}';
          appTest(name, (tester) async {
            await tester.runAsync(loadGoldenFonts);
            final work = scene == _Scene.work;
            final session = FixtureSession('joined-mid-stream.json');
            session.snapshot['history'] = [
              {'role': 'user', 'content': 'Show me both.', 'timestamp': at(10)},
              {
                'role': 'assistant',
                'content': [
                  {
                    'type': 'text',
                    'text': '$_night\n\n$_table\n\n$_diagram\n\n$_svg',
                  },
                ],
                'stopReason': 'stop',
                'timestamp': at(10, 1),
              },
            ];
            final container = await pumpApp(
              tester,
              gateway: work
                  ? WorkFixture().install(session.install())
                  : (ConversationFixture()
                          ..messages = [
                            for (final (index, body)
                                in (scene == _Scene.albums
                                        ? [
                                            '$_night\n\n$_svg',
                                            '$_night\n\n$_svg\n\n$_diagram',
                                            [
                                              _svg,
                                              _night,
                                              _diagram,
                                              _night,
                                              _svg,
                                              _svg,
                                            ].join('\n\n'),
                                          ]
                                        : [
                                            'Last **night**:\n\n$_night\n\n'
                                                'All is well.',
                                            _diagram,
                                            _svg,
                                          ])
                                    .indexed)
                              messageJson(
                                index + 1,
                                body,
                                authorId: 'p-butler',
                              ),
                          ])
                        .install(),
              width: width,
              height: 1000,
              location: work ? '/work?open=s2' : '/chat?open=pot:p-butler',
              overrides: [clockProvider.overrideWithValue(() => fixedNow)],
              reduceMotion: true,
            );
            container.read(themeModeProvider.notifier).select(mode);
            if (language == 'zh') {
              container.read(languageProvider.notifier).select('zh-TW');
            }
            await tester.pumpAndSettle();
            final svg = find.byKey(const ValueKey('message-picture'));
            if (work) {
              await tester.tap(
                find.text(language == 'zh' ? '顯示完整訊息' : 'Show full message'),
              );
              await tester.pumpAndSettle();
            }
            switch (scene) {
              case _Scene.chat || _Scene.albums || _Scene.work:
                break;
              case _Scene.viewer:
                await tester.tap(
                  find.byKey(const ValueKey('native-mermaid-block')),
                );
              case _Scene.svgViewer || _Scene.source:
                await tester.tap(svg.last);
                await tester.pumpAndSettle();
                if (scene == _Scene.source) {
                  await tester.tap(
                    find.byTooltip(language == 'zh' ? '顯示原始碼' : 'Show source'),
                  );
                }
            }
            await tester.pumpAndSettle();
            await expectLater(
              find.byType(MaterialApp),
              matchesGoldenFile('goldens/$name.png'),
            );
          });
        }
      }
    }
  }
}
