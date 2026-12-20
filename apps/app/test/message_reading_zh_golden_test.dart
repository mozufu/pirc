@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/chat_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

// Keep the CJK face in a separate test isolate from the Latin goldens.
void main() {
  for (final width in goldenWidths) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      final name = 'reading_large_zh_${width.toInt()}_${mode.name}';
      appTest(name, (tester) async {
        await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
        final fixture = ConversationFixture()
          ..messages = [
            messageJson(1, '上線前還要檢查什麼？', authorKind: 'user'),
            messageJson(2, '''上線前的檢查清單
一、確認這次更新的內容
二、核對繁體中文翻譯
三、切換亮色與暗色模式
四、在手機上傳送訊息
五、在平板上開啟群組
六、展開並閱讀長訊息
七、旋轉螢幕後繼續閱讀
八、檢查輸入中的草稿
九、複製最後一段文字
十、重新連線
十一、核對測試結果
十二、分享報告''', authorId: 'p-butler'),
          ];
        (fixture.pots.first['profile'] as Map)['name'] = '管家';
        final container = await pumpApp(
          tester,
          gateway: fixture.install(),
          location: '/chat?open=pot:p-butler',
          width: width,
          height: goldenHeight(width),
          reduceMotion: true,
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        );
        container.read(languageProvider.notifier).select('zh-TW');
        container.read(themeModeProvider.notifier).select(mode);
        container.read(textScaleProvider.notifier).select(textScales.last);
        await tester.pumpAndSettle();
        expect(find.text('顯示完整訊息').hitTestable(), findsOneWidget);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/$name.png'),
        );
      });
    }
  }
}
