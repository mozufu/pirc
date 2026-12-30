import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderContainer;
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/files.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'chat_fixtures.dart';
import 'fonts.dart';
import 'harness.dart';
import 'pictures.dart';
import 'session_fixture.dart';
import 'work_fixtures.dart';

/// Stage 8 input and message-action golden scenes:
/// - [directComposer]: a direct conversation whose multi-line draft is capped
///   inside the composer while the keyboard inset is open.
/// - [workAttachments]: the work composer's attachment row with an image and
///   a document picked through the files platform.
/// - [bubbleMenu]: a bubble's action menu, opened by long press on narrow
///   touch layouts and by right-click on the desktop layout.
/// - [chatLargeEditor]: the shared large editor opened from a long Chat draft.
/// - [workFocused]: the editable Work composer with a draft and model; the
///   shield is hidden outside full access.
/// - [workFullAccess]: the collapsed Work composer warning for full access.
/// - [workQueueChoice]: active Work with the Steer/Queue chooser held open from
///   Send, narrow and wide.
/// - [workSettings]: the Work settings page with the approval modes.
enum _Scene {
  directComposer('direct_composer'),
  workAttachments('work_attachments'),
  bubbleMenu('bubble_menu'),
  chatLargeEditor('chat_large_editor'),
  workFocused('work_focused'),
  workFullAccess('work_full_access'),
  workQueueChoice('work_queue_choice'),
  workSettings('work_settings');

  const _Scene(this.fileName);
  final String fileName;
}

const _keyboardInset = 280.0;

const _binding = {
  'version': 1,
  'membership': {'revision': 3, 'legacyWorkspaceId': 'm3air:notes'},
  'execution': {
    'generation': 7,
    'workspaceId': 'm3air:notes',
    'nodeId': null,
    'modeId': 'default',
  },
};

const _models = [
  {
    'provider': 'anthropic',
    'id': 'opus',
    'name': 'Opus',
    'reasoning': true,
    'thinkingLevels': ['low', 'medium', 'high', 'max'],
  },
];

/// A 64x64 PNG, so an attachment preview can decode real pixels.
final _attachmentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAYAAACqaXHeAAABmklEQVR42uWbwXHDMAwEt7+Ukr7SlAtIASkgmTz8S2yRxIF39ENPEdgbWYRWMm/vH9+Pjtvnl/TYXZ9Xhv+twa4mXK68pwEomnH62V0KoLIpt3vO5QAqmnO84Q4FsNKk627DvbgyBOetlpFGZ5p2nzMYPWGk+YQhi5kTr0CkTJjMLvAIJmm8ZmWhvxZNe7ZgdcHOOUJxz6Fi4VT4ywGshuD8VEllocRHaqoLpvkEFIWTfII8AHefgBre3SfQAe/sE+iCd/UJVBVP9QlUFk/0CVQXT/MJKIon+QRUxVN8AsriCT4BdfLuPoGO5J19Al2XnatPaH077OgT2r8PcPMJ7Cju5BNwNDmdPgF3eLVPIAFe6RNIgVf5BFzs7S6fgJO63uETcPP23T4BR2/f6RNwfWnR5RNwfmnR4RNwhe/yCTjDd/gE3OHVPoEEeKVPIAVeNSyRBK8IgTT4ap/A6fClu0AqfMkckA6/NAkmfA02GwInwK/sDpwCPxsCJ8HPhMBp8KMhcCL8SAicCj8sRU/+F/nTAF7hL/T/rf0DgMovsEKdh0MAAAAASUVORK5CYII=',
);

Future<void> _prepare(WidgetTester tester, {required bool chinese}) async {
  await tester.runAsync(
    () =>
        chinese ? loadGoldenFonts(textFont: cjkGoldenFont) : loadGoldenFonts(),
  );
}

Future<void> _selectAppearance(
  WidgetTester tester,
  ProviderContainer container, {
  required ThemeMode mode,
  required bool chinese,
}) async {
  container.read(themeModeProvider.notifier).select(mode);
  if (chinese) container.read(languageProvider.notifier).select('zh-TW');
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
}

AppLocalizations _l10nAt(WidgetTester tester, Finder finder) =>
    AppLocalizations.of(tester.element(finder));

FakeGateway _conversationGateway({
  required bool chinese,
  required List<Map<String, Object?>> messages,
}) {
  final fixture = ConversationFixture()
    ..unread = 0
    ..messages = messages;
  if (chinese) {
    final profile = Map<String, Object?>.from(
      fixture.pots.first['profile']! as Map,
    );
    profile['name'] = '管家';
    fixture.pots.first['profile'] = profile;
  }
  return fixture.install();
}

List<Map<String, Object?>> _nightlyThreadMessages(bool chinese) => [
  messageJson(
    1,
    chinese ? '可以幫我檢查夜間測試嗎？' : 'Can you check the nightly tests?',
    authorKind: 'user',
    createdAt: at(10, 48),
  ),
  messageJson(
    2,
    chinese
        ? '昨晚有三個測試失敗，第一個是登入逾時。'
        : 'Three tests failed last night. The first is a login timeout.',
    authorId: 'p-butler',
    createdAt: at(10, 49),
  ),
];

Future<void> _openChat(
  WidgetTester tester, {
  required bool chinese,
  required double width,
  required ThemeMode mode,
  required List<Map<String, Object?>> messages,
  FilesPlatform? files,
}) async {
  final container = await pumpApp(
    tester,
    gateway: _conversationGateway(chinese: chinese, messages: messages),
    width: width,
    height: goldenHeight(width),
    location: '/chat?open=pot:p-butler',
    files: files,
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    reduceMotion: true,
  );
  await _selectAppearance(tester, container, mode: mode, chinese: chinese);
}

Future<void> _directComposerGolden(
  WidgetTester tester, {
  required String name,
  required double width,
  required ThemeMode mode,
  required bool chinese,
}) async {
  final draft = chinese
      ? '''先確認夜間測試失敗的原因：
一、登入逾時後沒有重試
二、平板鍵盤開啟時按鈕被遮住
三、深色模式的對比不足
四、附件列換行後的間距不一致
五、切換分頁後草稿仍然保留
六、這段文字已超過六行，輸入框應該在內部捲動
七、送出行仍然要留在鍵盤上方
八、最後一行確認輸入框高度沒有再增加'''
      : '''Check the nightly failures first:
1. The login retry timed out
2. The send button hides behind the keyboard
3. The dark theme contrast is too low
4. The attachment row wraps unevenly
5. The draft survives a tab change
6. This line pushes the composer past six lines
7. The send row must stay above the keyboard
8. The final line confirms the height is capped''';
  await _openChat(
    tester,
    chinese: chinese,
    width: width,
    mode: mode,
    messages: _nightlyThreadMessages(chinese),
  );
  final height = goldenHeight(width);

  final field = find.byKey(const ValueKey('thread-composer-field'));
  expect(field, findsOneWidget);
  await tester.tap(field);
  await tester.pump();
  await tester.enterText(field, draft);
  await tester.pump();
  final controller = tester.widget<TextField>(field).controller!;
  expect(controller.text, draft);
  expect(
    tester
        .widget<EditableText>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        )
        .focusNode
        .hasFocus,
    isTrue,
  );

  tester.view.viewInsets = const FakeViewPadding(bottom: _keyboardInset);
  addTearDown(tester.view.resetViewInsets);
  await tester.pumpAndSettle();

  // Six 24 px lines plus padding is the cap; the available height also caps
  // it at one third, so the field must not grow to seven or eight lines.
  final fieldRect = tester.getRect(field);
  expect(fieldRect.height, lessThanOrEqualTo(190));
  expect(fieldRect.height, greaterThan(100));
  expect(fieldRect.bottom, lessThanOrEqualTo(height - _keyboardInset + 0.5));

  // The capped field scrolls internally instead of clipping or growing.
  final editable = find.descendant(
    of: field,
    matching: find.byType(EditableText),
  );
  final innerScrollable = find.descendant(
    of: editable,
    matching: find.byType(Scrollable),
  );
  expect(innerScrollable, findsOneWidget);
  expect(
    tester.state<ScrollableState>(innerScrollable).position.maxScrollExtent,
    greaterThan(0),
  );

  // The keyboard inset is consumed once: the send row stays just above it.
  final send = find.byKey(const ValueKey('thread-send'));
  expect(send.hitTestable(), findsOneWidget);
  final sendRect = tester.getRect(send);
  expect(sendRect.bottom, lessThanOrEqualTo(height - _keyboardInset + 0.5));
  expect(sendRect.bottom, greaterThanOrEqualTo(height - _keyboardInset - 60));

  // Drop the caret before the image so its blink is not captured. The
  // keyboard inset and the draft stay in place.
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  expect(controller.text, draft);
  expect(tester.takeException(), isNull);
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$name.png'),
  );
}

FakeGateway _workGateway({
  required bool chinese,
  String? title,
  String? approvalMode,
  bool running = false,
}) {
  final session = FixtureSession('joined-mid-stream.json');
  final sessionJson = session.snapshot['session']! as Map;
  sessionJson['name'] = title ?? (chinese ? '附件列' : 'Attachment row');
  sessionJson['binding'] = _binding;
  sessionJson['updatedAt'] = at(10, 41);
  session.snapshot['agent'] = {
    'model': {'provider': 'anthropic', 'id': 'opus'},
    'thinkingLevel': 'medium',
    'approvalMode': ?approvalMode,
  };
  if (running) session.snapshot['run'] = {'id': 'r1', 'status': 'running'};
  final history = session.snapshot['history']! as List;
  history
    ..clear()
    ..addAll([
      {
        'role': 'user',
        'content': chinese
            ? '整理夜間測試的附件。'
            : 'Collect the nightly test attachments.',
        'timestamp': at(10, 40),
      },
      {
        'role': 'assistant',
        'content': [
          {
            'type': 'text',
            'text': chinese
                ? '已整理好，會附上截圖和版本說明。'
                : 'Done. I will attach the screenshot and the release notes.',
          },
        ],
        'stopReason': 'stop',
        'timestamp': at(10, 41),
      },
    ]);
  final gateway = session.install();
  gateway.json['GET /api/models'] = (_) => {'models': _models};
  gateway.json['POST /api/sessions/s2/commands'] = (request) => reply(202, {
    'command': {
      'id': (request.json! as Map)['commandId'],
      'sessionId': 's2',
      'status': 'accepted',
    },
  });
  gateway.json['GET /api/workspaces'] = (_) => {
    'workspaces': [
      {
        'id': 'm3air:notes',
        'hostId': 'h',
        'displayName': chinese ? '檔案' : 'Notes',
        'mode': 'default',
        'kind': 'directory',
      },
    ],
  };
  gateway.json['GET /api/modes'] = (_) => {
    'modes': [
      {'id': 'default', 'label': 'Coding', 'project_config': false},
    ],
  };
  gateway.json['GET /api/nodes'] = (_) => {
    'nodes': [
      {'id': 'h', 'workspaces': <Object?>[]},
    ],
  };
  gateway.json['GET /api/pots'] = (_) => {'pots': <Object?>[]};
  gateway.json['GET /api/pot-works'] = (_) => {'works': <Object?>[]};
  gateway.json['GET /api/model-approvals'] = (_) => {'approvals': <Object?>[]};
  gateway.json['GET /api/effect-approvals'] = (_) => {
    'effectApprovals': <Object?>[],
  };
  return gateway;
}

String _workTitle(bool chinese) => chinese ? '夜間測試' : 'Nightly tests';

Future<FakeGateway> _openWork(
  WidgetTester tester, {
  required bool chinese,
  required double width,
  required ThemeMode mode,
  String? title,
  String? approvalMode,
  bool running = false,
  FilesPlatform? files,
}) async {
  final gateway = _workGateway(
    chinese: chinese,
    title: title,
    approvalMode: approvalMode,
    running: running,
  );
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: goldenHeight(width),
    location: '/work?open=s2',
    files: files,
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    reduceMotion: true,
  );
  await _selectAppearance(tester, container, mode: mode, chinese: chinese);
  return gateway;
}

Future<void> _workAttachmentsGolden(
  WidgetTester tester, {
  required String name,
  required double width,
  required ThemeMode mode,
  required bool chinese,
}) async {
  final names = chinese
      ? const ['夜間測試截圖.png', '版本說明.pdf']
      : const ['nightly-failure.png', 'release-notes.pdf'];
  final files = FakeFilesPlatform(
    picks: [
      FilePick(
        files: [
          PickedFile(
            name: names[0],
            mimeType: 'image/png',
            bytes: _attachmentPng,
          ),
          PickedFile(
            name: names[1],
            mimeType: 'application/pdf',
            bytes: Uint8List.fromList(
              utf8.encode('%PDF-1.4\n% pirc attachment fixture\n'),
            ),
          ),
        ],
      ),
    ],
  );
  await _openWork(
    tester,
    chinese: chinese,
    width: width,
    mode: mode,
    files: files,
  );

  final field = find.byKey(const Key('composer-field'));
  expect(field, findsOneWidget);
  final l10n = _l10nAt(tester, field);
  // The Work composer must be focused before its toolbar controls respond.
  await tester.tap(field);
  await tester.pumpAndSettle();
  expect(
    tester
        .widget<EditableText>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        )
        .focusNode
        .hasFocus,
    isTrue,
  );
  final attach = find.byTooltip(l10n.attach);
  expect(attach.hitTestable(), findsOneWidget);
  await tester.tap(attach);
  await tester.pumpAndSettle();
  expect(files.pickCalls, hasLength(1));
  expect(files.pickCalls.single.$1, isTrue);

  await decodePictures(tester);
  Finder tile(String name) => find
      .ancestor(
        of: find.byTooltip(l10n.removeAttachment(name)),
        matching: find.byType(FocusableActionDetector),
      )
      .first;
  // The picture shows itself; the document is a card with its name.
  final picture = tile(names[0]);
  final card = tile(names[1]);
  expect(find.descendant(of: picture, matching: find.byType(Image)), findsOne);
  expect(find.descendant(of: card, matching: find.text(names[1])), findsOne);
  final fieldTop = tester.getTopLeft(field).dy;
  for (final shown in [picture, card]) {
    expect(shown.hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(shown).dy, lessThanOrEqualTo(fieldTop + 1));
  }

  // An attachment without a draft already enables Send.
  final sendButtons = find.ancestor(
    of: find.byTooltip(l10n.send),
    matching: find.byType(IconButton),
  );
  expect(sendButtons, findsOneWidget);
  expect(tester.widget<IconButton>(sendButtons).onPressed, isNotNull);
  expect(tester.takeException(), isNull);
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$name.png'),
  );

  // Removing one tile keeps the remaining attachment.
  await tester.tap(find.byTooltip(l10n.removeAttachment(names[1])));
  await tester.pumpAndSettle();
  expect(find.text(names[1]), findsNothing);
  expect(find.byTooltip(l10n.removeAttachment(names[0])), findsOneWidget);
  expect(find.byTooltip(l10n.removeAttachment(names[1])), findsNothing);
}

Future<void> _bubbleMenuGolden(
  WidgetTester tester, {
  required String name,
  required double width,
  required ThemeMode mode,
  required bool chinese,
}) async {
  final targetBody = chinese
      ? '夜間測試失敗，因為登入畫面在重試之後仍然逾時。其他測試都通過了。'
      : 'The nightly test failed because the login screen timed out after the retry. Everything else passed.';
  await _openChat(
    tester,
    chinese: chinese,
    width: width,
    mode: mode,
    files: FakeFilesPlatform(),
    messages: [
      messageJson(
        1,
        chinese
            ? '早安，可以幫我檢查夜間測試嗎？'
            : 'Morning. Could you check the nightly test?',
        authorKind: 'user',
        createdAt: at(10, 40),
      ),
      messageJson(2, targetBody, authorId: 'p-butler', createdAt: at(10, 41)),
      messageJson(
        3,
        chinese ? '謝謝，可以補一個回歸測試嗎？' : 'Thanks. Can you add a regression test?',
        authorKind: 'user',
        createdAt: at(10, 42),
      ),
      messageJson(
        4,
        chinese ? '午餐後我會更新測試。' : 'I will update the test after lunch.',
        authorId: 'p-butler',
        createdAt: at(10, 43),
      ),
    ],
  );

  final threadList = find.byKey(const ValueKey('thread-list'));
  final target = find.descendant(
    of: threadList,
    matching: find.text(targetBody),
  );
  expect(target, findsOneWidget);
  final l10n = _l10nAt(tester, target);
  final copyLabel = l10n.copyWholeMessage;
  final selectTextLabel = l10n.selectText;
  final shareLabel = l10n.share;
  const menuKey = ValueKey('pirc-select-menu');
  const sheetKey = ValueKey('pirc-select-sheet');
  final desktop = width >= PircBreakpoints.desktop;

  Future<void> openMenu() async {
    final current = find.descendant(
      of: threadList,
      matching: find.text(targetBody),
    );
    final point = tester.getCenter(current);
    if (desktop) {
      await tester.tapAt(
        point,
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
    } else {
      await tester.longPressAt(point);
    }
    await tester.pumpAndSettle();
    expect(
      find.byKey(menuKey).evaluate().isNotEmpty ||
          find.byKey(sheetKey).evaluate().isNotEmpty,
      isTrue,
      reason: 'the bubble menu opens',
    );
    if (desktop) {
      expect(find.byKey(menuKey), findsOneWidget);
      expect(find.byKey(sheetKey), findsNothing);
    }
    expect(find.text(copyLabel).hitTestable(), findsOneWidget);
    expect(find.text(selectTextLabel).hitTestable(), findsOneWidget);
    expect(find.text(shareLabel).hitTestable(), findsOneWidget);
    expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
  }

  final before = tester.getRect(target);
  await openMenu();

  // Outside tap on touch, Escape on desktop closes the menu in place.
  if (desktop) {
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  } else {
    await tester.tapAt(const Offset(4, 4));
  }
  await tester.pumpAndSettle();
  expect(find.byKey(menuKey), findsNothing);
  expect(find.byKey(sheetKey), findsNothing);
  expect(find.text(copyLabel), findsNothing);
  final after = tester.getRect(target);
  expect(after.top, closeTo(before.top, 1.0));
  expect(after.left, closeTo(before.left, 1.0));

  String? copied;
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      copied = (call.arguments as Map)['text'] as String?;
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );

  await openMenu();
  expect(tester.takeException(), isNull);
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$name.png'),
  );

  // "Copy whole message" copies the complete body and closes the menu.
  await tester.tap(find.text(copyLabel));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  expect(copied, targetBody);
  expect(find.byKey(menuKey), findsNothing);
  expect(find.byKey(sheetKey), findsNothing);
}

Future<void> _chatLargeEditorGolden(
  WidgetTester tester, {
  required String name,
  required double width,
  required ThemeMode mode,
  required bool chinese,
}) async {
  final draft = chinese
      ? '''先確認夜間測試失敗的原因：
一、登入逾時後沒有重試
二、平板鍵盤開啟時按鈕被遮住
三、深色模式的對比不足
四、附件列換行後的間距不一致
五、切換分頁後草稿仍然保留
六、這段文字已超過四行，應該提供展開草稿
七、展開後仍然看得到完整草稿
八、編輯完成後返回輸入框'''
      : '''Check the nightly failures first:
1. The login retry timed out
2. The send button hides behind the keyboard
3. The dark theme contrast is too low
4. The attachment row wraps unevenly
5. The draft survives a tab change
6. This line offers the expanded draft editor
7. The expanded editor keeps the whole draft
8. Closing returns to the same composer''';
  await _openChat(
    tester,
    chinese: chinese,
    width: width,
    mode: mode,
    messages: _nightlyThreadMessages(chinese),
  );

  final field = find.byKey(const ValueKey('thread-composer-field'));
  expect(field, findsOneWidget);
  final l10n = _l10nAt(tester, field);
  await tester.tap(field);
  await tester.pump();
  await tester.enterText(field, draft);
  await tester.pumpAndSettle();
  expect(tester.widget<TextField>(field).controller!.text, draft);

  final expand = find.byTooltip(l10n.expandDraft);
  expect(expand, findsOneWidget);
  expect(expand.hitTestable(), findsOneWidget);
  final collapsedRect = tester.getRect(field);
  await tester.tap(expand);
  await tester.pumpAndSettle();

  expect(tester.takeException(), isNull);
  expect(find.byKey(const ValueKey('expanded-draft')), findsOneWidget);
  expect(find.text(l10n.expandDraft).hitTestable(), findsOneWidget);
  final expandedField = find.byKey(const ValueKey('expanded-draft-field'));
  expect(expandedField.hitTestable(), findsOneWidget);
  final editor = tester.widget<TextField>(expandedField);
  expect(editor.controller!.text, draft);
  expect(editor.expands, isTrue);
  expect(
    tester.getRect(expandedField).height,
    greaterThan(collapsedRect.height),
  );
  final done = find.text(l10n.done);
  expect(done.hitTestable(), findsOneWidget);
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$name.png'),
  );

  // Closing the shared editor returns the same draft to the Chat composer.
  await tester.tap(done);
  await tester.pumpAndSettle();
  expect(field, findsOneWidget);
  expect(tester.widget<TextField>(field).controller!.text, draft);
}

Future<void> _workFocusedGolden(
  WidgetTester tester, {
  required String name,
  required double width,
  required ThemeMode mode,
  required bool chinese,
}) async {
  final draft = chinese
      ? '再檢查平板版面。\n保留這份草稿。'
      : 'Check the tablet layout again.\nKeep this draft.';
  await _openWork(
    tester,
    chinese: chinese,
    width: width,
    mode: mode,
    title: _workTitle(chinese),
    approvalMode: 'auto',
  );

  final field = find.byKey(const Key('composer-field'));
  expect(field, findsOneWidget);
  final l10n = _l10nAt(tester, field);
  await tester.tap(field);
  await tester.pump();
  await tester.enterText(field, draft);
  await tester.pumpAndSettle();
  final controller = tester.widget<TextField>(field).controller!;
  expect(controller.text, draft);
  expect(
    tester
        .widget<EditableText>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        )
        .focusNode
        .hasFocus,
    isTrue,
  );

  final model = find.byKey(const Key('model-button'));
  expect(model.hitTestable(), findsOneWidget);
  expect(
    find.descendant(of: model, matching: find.textContaining('Opus')),
    findsOneWidget,
  );
  expect(find.byTooltip(l10n.approvalMode), findsNothing);
  expect(tester.takeException(), isNull);
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$name.png'),
  );
}

Future<void> _workFullAccessGolden(
  WidgetTester tester, {
  required String name,
  required double width,
  required ThemeMode mode,
  required bool chinese,
}) async {
  await _openWork(
    tester,
    chinese: chinese,
    width: width,
    mode: mode,
    title: _workTitle(chinese),
    approvalMode: 'full-access',
  );

  final field = find.byKey(const Key('composer-field'));
  expect(field, findsOneWidget);
  final l10n = _l10nAt(tester, field);
  expect(
    tester
        .widget<EditableText>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        )
        .focusNode
        .hasFocus,
    isFalse,
  );
  // The collapsed composer keeps its attach action and full-access warning
  // shield in reach while writable.
  expect(find.byKey(const Key('model-button')), findsNothing);
  final attach = find.byTooltip(l10n.attach);
  expect(attach.hitTestable(), findsOneWidget);
  final attachButton = find.ancestor(
    of: attach,
    matching: find.byType(IconButton),
  );
  expect(attachButton, findsOneWidget);
  expect(tester.widget<IconButton>(attachButton).onPressed, isNotNull);
  final shield = find.byTooltip(l10n.approvalMode);
  expect(shield.hitTestable(), findsOneWidget);
  expect(
    find.descendant(of: shield, matching: find.byIcon(LucideIcons.shieldOff)),
    findsOneWidget,
  );
  expect(tester.takeException(), isNull);
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$name.png'),
  );
}

Future<void> _workQueueChoiceGolden(
  WidgetTester tester, {
  required String name,
  required double width,
  required ThemeMode mode,
  required bool chinese,
}) async {
  final draft = chinese ? '再跑一次失敗的測試。' : 'Run the failed tests again.';
  final gateway = await _openWork(
    tester,
    chinese: chinese,
    width: width,
    mode: mode,
    title: _workTitle(chinese),
    approvalMode: 'auto',
    running: true,
  );

  final field = find.byKey(const Key('composer-field'));
  expect(field, findsOneWidget);
  final l10n = _l10nAt(tester, field);
  await tester.tap(field);
  await tester.pump();
  await tester.enterText(field, draft);
  await tester.pumpAndSettle();
  // Drop the caret while the draft keeps the composer expanded.
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  expect(tester.widget<TextField>(field).controller!.text, draft);

  final sendButton = find.byKey(const Key('send-button'));
  expect(sendButton.hitTestable(), findsOneWidget);
  expect(tester.widget<IconButton>(sendButton).onPressed, isNotNull);
  // On compact active Work the explicit toggle is replaced by Send gestures.
  expect(find.text(l10n.whenSteer), findsNothing);
  expect(find.text(l10n.whenQueue), findsNothing);

  // Hold Send past the long-press timeout to open the queue choice overlay.
  final gesture = await tester.startGesture(tester.getCenter(sendButton));
  await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  final overlay = find.byKey(const ValueKey('send-choice-overlay'));
  expect(overlay, findsOneWidget);
  expect(find.text(l10n.whenSteer).hitTestable(), findsOneWidget);
  expect(find.text(l10n.whenQueue).hitTestable(), findsOneWidget);
  final steerChoice = find.ancestor(
    of: find.text(l10n.whenSteer),
    matching: find.byType(PircPressable),
  );
  final queueChoice = find.ancestor(
    of: find.text(l10n.whenQueue),
    matching: find.byType(PircPressable),
  );
  expect(tester.widget<PircPressable>(steerChoice).selected, isFalse);
  expect(tester.widget<PircPressable>(queueChoice).selected, isFalse);
  expect(gateway.sent('POST', '/api/sessions/s2/commands'), isEmpty);

  // Drag onto Queue while the pointer is still held for the screenshot.
  await gesture.moveTo(tester.getCenter(queueChoice));
  await tester.pumpAndSettle();
  expect(tester.widget<PircPressable>(queueChoice).selected, isTrue);
  expect(tester.widget<PircPressable>(steerChoice).selected, isFalse);
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$name.png'),
  );

  // Move away before releasing: the highlight clears and releasing cancels.
  await gesture.moveTo(tester.getCenter(sendButton));
  await tester.pumpAndSettle();
  expect(tester.widget<PircPressable>(queueChoice).selected, isFalse);
  expect(tester.widget<PircPressable>(steerChoice).selected, isFalse);
  await gesture.up();
  await tester.pumpAndSettle();
  expect(overlay, findsNothing);
  expect(gateway.sent('POST', '/api/sessions/s2/commands'), isEmpty);
  expect(tester.widget<TextField>(field).controller!.text, draft);
}

Future<void> _workSettingsGolden(
  WidgetTester tester, {
  required String name,
  required double width,
  required ThemeMode mode,
  required bool chinese,
}) async {
  final gateway = await _openWork(
    tester,
    chinese: chinese,
    width: width,
    mode: mode,
    title: _workTitle(chinese),
    approvalMode: 'auto',
  );
  // The panel behind the sheet lists an empty folder.
  gateway.json['GET /api/sessions/s2/files'] = (_) => {
    'path': '',
    'entries': <Object?>[],
    'truncated': false,
  };
  final l10n = _l10nAt(tester, find.byKey(const Key('composer-field')));
  await tester.tap(find.byTooltip(l10n.panelsOpen));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('work-settings')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('work-settings-sheet')), findsOneWidget);
  expect(tester.takeException(), isNull);
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$name.png'),
  );
}

void runInputActionsGoldens({bool chinese = false}) {
  for (final scene in _Scene.values) {
    final widths = scene == _Scene.workQueueChoice
        ? const [375.0, 1300.0]
        : goldenWidths;
    for (final width in widths) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final name =
            'input_actions_${scene.fileName}${chinese ? '_zh' : ''}_'
            '${width.toInt()}_${mode.name}';
        appTest(name, (tester) async {
          await _prepare(tester, chinese: chinese);
          final capture = switch (scene) {
            _Scene.directComposer => _directComposerGolden,
            _Scene.workAttachments => _workAttachmentsGolden,
            _Scene.bubbleMenu => _bubbleMenuGolden,
            _Scene.chatLargeEditor => _chatLargeEditorGolden,
            _Scene.workFocused => _workFocusedGolden,
            _Scene.workFullAccess => _workFullAccessGolden,
            _Scene.workQueueChoice => _workQueueChoiceGolden,
            _Scene.workSettings => _workSettingsGolden,
          };
          await capture(
            tester,
            name: name,
            width: width,
            mode: mode,
            chinese: chinese,
          );
        });
      }
    }
  }
}
