import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

const _en = (
  name: 'Operations coordinator with a very long display name',
  title:
      'A very long conversation title that must wrap or shorten without pushing the actions out of this narrow phone window',
  body:
      'This explanation intentionally wraps over several lines in a narrow window so the actions stay visible and reachable without clipping any of the text or controls.',
  meta: 'Coordinated by Tester · CI-runner · a long source description',
  label: 'A long action label that stays inside the available width',
  targetName: 'Ana',
  subtitle: 'Research and testing · Can open work · \$4.20 / \$20 this month',
);

const _zh = (
  name: '負責整理決策與追蹤工作的協調者，名字非常長',
  title: '這是一個非常長的對話標題，必須在狹窄的手機視窗中換行或截短，不能把右側動作擠出畫面之外',
  body: '這段說明刻意寫得很長，在狹窄視窗中需要換行，讓按鈕保持可見且可操作，文字與控制項都不會被裁切。',
  meta: '由測試員協調 · CI-runner · 這是一段很長的來源說明文字',
  label: '這段動作標籤很長，仍然要留在可用寬度之內',
  targetName: '研究員',
  subtitle: '研究與測試 · 可以開始工作 · 每月 \$4.20 / \$20',
);

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  required Brightness brightness,
  double textScale = 1.3,
  double width = 320,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 1600);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: PircTheme.of(brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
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

      testWidgets('ChatRow keeps long titles, previews and badges in bounds '
          'at large text ($suffix)', (tester) async {
        await _pump(
          tester,
          ChatRow(
            avatar: Avatar(name: strings.name),
            title: strings.title,
            role: strings.subtitle,
            time: '23:59',
            preview: strings.body,
            previewWarning: true,
            badge: const ChatBadge.attention('99+'),
            onTap: () {},
          ),
          brightness: brightness,
        );
        expect(tester.takeException(), isNull);
        final row = tester.getRect(find.byType(ChatRow));
        expect(row.left, 0);
        expect(row.right, lessThanOrEqualTo(320));
        final badge = tester.getRect(find.text('99+'));
        expect(badge.right, lessThanOrEqualTo(row.right));
        final title = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.byWidgetPredicate(
              (w) =>
                  w is Text &&
                  (w.textSpan?.toPlainText().contains(strings.title) ?? false),
            ),
            matching: find.byType(RichText),
          ),
        );
        expect(title.maxLines, 1);
        expect(title.overflow, TextOverflow.ellipsis);
      });

      testWidgets('ProfileHeader wraps long names, intros and chips '
          'at large text ($suffix)', (tester) async {
        await _pump(
          tester,
          ProfileHeader(
            avatar: Avatar(name: strings.name, size: AvatarSize.lg),
            name: strings.name,
            intro: strings.body,
            chips: [
              ProfileChip(
                locale == 'zh' ? '正在觀察行動版專案' : 'Observing pirc',
                dot: 'accent.default',
              ),
              const ProfileChip('Hosts 1 group'),
            ],
            actions: [
              ProfileAction(
                icon: LucideIcons.messageCircle,
                label: strings.label,
                onTap: () {},
              ),
              ProfileAction(
                icon: LucideIcons.pause,
                label: 'Pause',
                onTap: () {},
              ),
            ],
          ),
          brightness: brightness,
        );
        expect(tester.takeException(), isNull);
        final name = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.text(strings.name),
            matching: find.byType(RichText),
          ),
        );
        expect(name.didExceedMaxLines, isFalse);
        expect(
          tester.getRect(find.text(strings.name)).right,
          lessThanOrEqualTo(320),
        );
        expect(
          tester.getSize(find.text(strings.name)).height,
          greaterThan(30 * 1.3),
        );
        final intro = tester.getSize(find.text(strings.body));
        expect(intro.height, greaterThan(20 * 1.3));
      });

      testWidgets('FilterChips scroll long labels and counts without overflow '
          '($suffix)', (tester) async {
        await _pump(
          tester,
          FilterChips<String>(
            selected: 'a',
            onSelected: (_) {},
            items: [
              FilterChipItem('a', strings.title, count: 12),
              FilterChipItem('b', strings.subtitle, count: 7),
              FilterChipItem('c', 'All'),
            ],
          ),
          brightness: brightness,
        );
        expect(tester.takeException(), isNull);
        expect(find.text(strings.title), findsOneWidget);
        final chip = tester.getRect(find.byType(FilterChips<String>));
        expect(chip.right, lessThanOrEqualTo(320));
      });

      testWidgets('MentionPopover keeps long member names and details '
          'inside the row ($suffix)', (tester) async {
        await _pump(
          tester,
          MentionPopover<String>(
            header: strings.body,
            onSelected: (_) {},
            options: [
              MentionOption(
                value: 'a',
                avatar: Avatar(name: strings.name, size: AvatarSize.md),
                name: strings.name,
                hostLabel: 'Host',
                detail: strings.subtitle,
              ),
            ],
          ),
          brightness: brightness,
        );
        expect(tester.takeException(), isNull);
        expect(
          tester.getRect(find.byType(MentionPopover<String>)).right,
          lessThanOrEqualTo(320),
        );
        final name = tester.renderObject<RenderParagraph>(
          find
              .descendant(
                of: find.text(strings.name),
                matching: find.byType(RichText),
              )
              .first,
        );
        expect(name.maxLines, 1);
        expect(name.overflow, TextOverflow.ellipsis);
      });

      testWidgets('LogRow wraps its quote and note at large text '
          '($suffix)', (tester) async {
        await _pump(
          tester,
          LogRow(
            avatar: Avatar(name: 'Tester', size: AvatarSize.sm),
            who: locale == 'zh' ? '研究員' : 'Tester',
            target: strings.title,
            time: '09:00',
            tag: const LogTag('Needs approval', tone: LogTagTone.attention),
            quote: strings.body,
            note: strings.meta,
            onTap: () {},
          ),
          brightness: brightness,
        );
        expect(tester.takeException(), isNull);
        final quote = tester.renderObject<RenderParagraph>(
          find
              .descendant(
                of: find.text(strings.body),
                matching: find.byType(RichText),
              )
              .first,
        );
        expect(quote.maxLines, 2);
        expect(quote.overflow, TextOverflow.ellipsis);
        expect(
          tester.getRect(find.text(strings.meta)).right,
          lessThanOrEqualTo(320),
        );
        expect(
          tester.getSize(find.text(strings.meta)).height,
          greaterThan(16 * 1.3),
        );
      });

      testWidgets('HandoverItem wraps long titles, targets, fit lines and '
          'details ($suffix)', (tester) async {
        await _pump(
          tester,
          HandoverItem(
            kind: 'Work',
            title: strings.title,
            subtitle: strings.subtitle,
            toLabel: 'To',
            target: HandoverTarget(
              label: strings.targetName,
              avatar: Avatar(name: strings.targetName, size: AvatarSize.sm),
              onTap: () {},
            ),
            fit: HandoverFit.narrowed,
            fitText: strings.body,
            details: [strings.meta],
            detailsAction: TextButton(
              onPressed: () {},
              child: Text(strings.label),
            ),
            expanded: true,
            onExpand: () {},
          ),
          brightness: brightness,
        );
        expect(tester.takeException(), isNull);
        final item = tester.getRect(find.byType(HandoverItem));
        expect(item.right, lessThanOrEqualTo(320));
        expect(
          tester.getSize(find.text(strings.body).first).height,
          greaterThan(20 * 1.3),
        );
      });

      testWidgets('Bubble and HandoffLine wrap long body, meta and handoff '
          'text ($suffix)', (tester) async {
        await _pump(
          tester,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Bubble(
                avatar: Avatar(name: strings.name, size: AvatarSize.sm),
                name: strings.name,
                hostLabel: 'Host',
                text: strings.body,
                meta: strings.meta,
              ),
              HandoffLine(
                parts: [
                  HandoffPart.name(strings.name),
                  HandoffPart(strings.title),
                ],
              ),
            ],
          ),
          brightness: brightness,
        );
        expect(tester.takeException(), isNull);
        expect(
          tester.getRect(find.byType(Bubble)).right,
          lessThanOrEqualTo(320),
        );
        expect(
          tester.getSize(find.text(strings.meta)).height,
          greaterThan(18 * 1.3),
        );
        expect(
          tester.getRect(find.byType(HandoffLine)).right,
          lessThanOrEqualTo(320),
        );
      });

      testWidgets('WorkCard keeps long titles, metadata and details within '
          'the card ($suffix)', (tester) async {
        await _pump(
          tester,
          WorkCard(
            title: strings.title,
            meta: strings.meta,
            statusLabel: 'Waiting for your answer',
            status: ResultStatus.needsInput,
            detail: strings.body,
            actionLabel: strings.label,
            onTap: () {},
            onAction: () {},
            animateIn: false,
          ),
          brightness: brightness,
        );
        expect(tester.takeException(), isNull);
        final title = tester.widget<Text>(find.text(strings.title));
        expect(title.maxLines, 2);
        expect(title.overflow, TextOverflow.ellipsis);
        expect(
          tester.getRect(find.byType(WorkCard)).right,
          lessThanOrEqualTo(320),
        );
        expect(
          tester.getRect(find.text(strings.label)).right,
          lessThanOrEqualTo(320),
        );
      });

      testWidgets('StatGrid and StatCard labels wrap instead of overflowing '
          '($suffix)', (tester) async {
        await _pump(
          tester,
          Column(
            children: [
              StatGrid(
                values: [
                  StatValue('123,456,789', strings.label),
                  const StatValue('\$12.40', 'This month'),
                ],
              ),
              StatCard(
                title: strings.title,
                tabs: const ['Usage', '用量'],
                selectedTab: 1,
                onTab: (_) {},
                child: Text(strings.body),
              ),
            ],
          ),
          brightness: brightness,
        );
        expect(tester.takeException(), isNull);
        expect(
          tester.getRect(find.byType(StatGrid)).right,
          lessThanOrEqualTo(320),
        );
        expect(
          tester.getSize(find.text(strings.label)).height,
          greaterThan(17 * 1.3),
        );
        expect(
          tester.getRect(find.byType(StatCard)).right,
          lessThanOrEqualTo(320),
        );
        expect(
          tester.getSize(find.text(strings.title)).height,
          greaterThan(15 * 1.3),
        );
      });

      testWidgets('Segmented labels shrink to fit instead of overflowing '
          '($suffix)', (tester) async {
        await _pump(
          tester,
          Segmented<String>(
            items: [
              SegmentedItem('a', strings.title),
              SegmentedItem('b', 'Work'),
            ],
            selected: 'a',
            onSelected: (_) {},
          ),
          brightness: brightness,
        );
        expect(tester.takeException(), isNull);
        expect(
          tester.getRect(find.byType(Segmented<String>)).right,
          lessThanOrEqualTo(320),
        );
      });
    }
  }
}
