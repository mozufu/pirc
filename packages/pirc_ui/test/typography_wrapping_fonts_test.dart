@Tags(['fonts'])
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/fonts.dart';

const _en = (
  chip: 'Observing a very long project name that cannot fit inside the chip',
  who: 'Operations coordinator with a very long display name',
  tag: 'Proposed handover and waiting for another device to confirm',
  quote:
      'This explanation intentionally wraps over several lines in a narrow window so the actions stay visible and reachable without clipping any of the text or controls.',
);

const _zh = (
  chip: '正在觀察一個名稱非常長的行動版專案以及其他許多工作',
  who: '負責整理決策與追蹤工作的協調者，名字非常長',
  tag: '提議交接並等待其他裝置確認及更多說明文字',
  quote: '這段說明刻意寫得很長，在狹窄視窗中需要換行，讓按鈕保持可見且可操作，文字與控制項都不會被裁切。',
);

bool _cjkLoaded = false;

Future<void> _loadFonts(WidgetTester tester) async {
  if (_cjkLoaded) return;
  await tester.runAsync(() async {
    await loadGoldenFonts();
    final bytes = await File(cjkGoldenFont).readAsBytes();
    await (FontLoader(
      'PircGoldenCjk',
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  });
  _cjkLoaded = true;
}

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  required Brightness brightness,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 1400);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: PircTheme.of(
        brightness,
        fontFamilyFallback: const ['PircGoldenCjk'],
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: const TextScaler.linear(1.3),
          disableAnimations: true,
        ),
        child: child!,
      ),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final brightness in Brightness.values) {
    for (final (locale, strings) in [('en', _en), ('zh', _zh)]) {
      final suffix = '${brightness.name} $locale';

      testWidgets('ProfileHeader ellipsizes a long chip label with real fonts '
          '($suffix)', (tester) async {
        await _loadFonts(tester);
        await _pump(
          tester,
          ProfileHeader(
            avatar: Avatar(name: strings.who, size: AvatarSize.lg),
            name: strings.who,
            intro: strings.quote,
            chips: [
              ProfileChip(strings.chip, dot: 'accent.default'),
              const ProfileChip('Hosts 1 group'),
            ],
            actions: [
              ProfileAction(
                icon: Icons.chat_bubble_outline,
                label: 'Action',
                onTap: () {},
              ),
            ],
          ),
          brightness: brightness,
        );
        expect(tester.takeException(), isNull);
        final chip = find.text(strings.chip);
        expect(chip, findsOneWidget);
        final text = tester.widget<Text>(chip);
        expect(text.maxLines, 1);
        expect(text.overflow, TextOverflow.ellipsis);
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: chip, matching: find.byType(RichText)),
        );
        expect(paragraph.didExceedMaxLines, isTrue);
        expect(tester.getRect(chip).right, lessThanOrEqualTo(320));
        expect(
          tester.getRect(find.byType(ProfileHeader)).right,
          lessThanOrEqualTo(320),
        );
      });

      testWidgets('LogRow ellipsizes a long lead name with real fonts '
          '($suffix)', (tester) async {
        await _loadFonts(tester);
        await _pump(
          tester,
          LogRow(
            avatar: Avatar(name: strings.who, size: AvatarSize.sm),
            who: strings.who,
            target: strings.tag,
            time: '23:59',
            tag: const LogTag('Message'),
            quote: strings.quote,
            note: 'Note',
          ),
          brightness: brightness,
        );
        expect(tester.takeException(), isNull);
        final row = tester.getRect(find.byType(LogRow));
        expect(row.left, 0);
        expect(row.right, lessThanOrEqualTo(320));
        final who = find.text(strings.who);
        expect(who, findsOneWidget);
        final text = tester.widget<Text>(who);
        expect(text.maxLines, 1);
        expect(text.overflow, TextOverflow.ellipsis);
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: who, matching: find.byType(RichText)),
        );
        expect(paragraph.didExceedMaxLines, isTrue);
        expect(
          tester.getRect(find.text('23:59')).right,
          lessThanOrEqualTo(320),
        );
      });

      testWidgets('LogRow ellipsizes a long tag label with real fonts '
          '($suffix)', (tester) async {
        await _loadFonts(tester);
        await _pump(
          tester,
          LogRow(
            avatar: Avatar(name: 'Tester', size: AvatarSize.sm),
            who: 'Tester',
            target: '→ Butler',
            time: '23:59',
            tag: LogTag(strings.tag, tone: LogTagTone.attention),
            quote: strings.quote,
            note: 'Note',
          ),
          brightness: brightness,
        );
        expect(tester.takeException(), isNull);
        final row = tester.getRect(find.byType(LogRow));
        expect(row.left, 0);
        expect(row.right, lessThanOrEqualTo(320));
        final tag = find.text(strings.tag);
        expect(tag, findsOneWidget);
        final text = tester.widget<Text>(tag);
        expect(text.maxLines, 1);
        expect(text.overflow, TextOverflow.ellipsis);
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: tag, matching: find.byType(RichText)),
        );
        expect(paragraph.didExceedMaxLines, isTrue);
        expect(
          tester.getRect(find.text(strings.quote)).right,
          lessThanOrEqualTo(320),
        );
      });
    }
  }
}
