import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/chat/thread_data.dart';
import 'package:pirc_app/src/chat/thread_view.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_app/src/work/timeline.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/work_fixtures.dart';

final _picture = InlineImage(
  'image/png',
  base64Encode(const [
    0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0x0d, 0x49, //
    0x48, 0x44, 0x52, 0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0, 0x1f, 0x15, //
    0xc4, 0x89, 0, 0, 0, 0x0d, 0x49, 0x44, 0x41, 0x54, 0x78, 0xda, 0x63, //
    0xfc, 0xcf, 0xc0, 0xf0, 0x1f, 0, 5, 5, 2, 0, 0x5f, 0xc8, 0xf1, 0xd2, //
    0, 0, 0, 0, 0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
  ]),
);

Future<List<String>> _pump(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(375, 760),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      child: MaterialApp(
        theme: appTheme(Brightness.light),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(body: child),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return copied;
}

Widget _chat() => ThreadMessageList(
  view: ThreadView(
    messages: [
      ThreadMessage(
        id: 'm1',
        threadId: 't',
        seq: 1,
        authorKind: 'user',
        body: 'Mine in the chat',
        createdAt: at(9),
      ),
    ],
  ),
  avatarOf: (_) => const SizedBox.square(dimension: 28),
  onLoadOlder: () {},
  onNewestShown: () {},
);

Future<void> _open(
  WidgetTester tester,
  Offset at, {
  required bool mouse,
}) async {
  if (mouse) {
    await tester.tapAt(
      at,
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
  } else {
    await tester.longPressAt(at);
  }
  await tester.pumpAndSettle();
}

Future<void> _expectMenu(
  WidgetTester tester,
  List<String> copied,
  String source,
) async {
  expect(find.text('Copy whole message'), findsOneWidget);
  expect(find.text('Select text'), findsOneWidget);
  await tester.tap(find.text('Copy whole message'));
  await tester.pumpAndSettle();
  expect(copied, [source]);
  copied.clear();
}

void main() {
  for (final mouse in [false, true]) {
    final size = mouse ? const Size(1300, 800) : const Size(375, 760);
    final how = mouse ? 'a right click' : 'a long press';

    testWidgets('$how opens the menu of an own message in a chat', (
      tester,
    ) async {
      final copied = await _pump(tester, _chat(), size: size);
      final text = find.text('Mine in the chat');
      await _open(tester, tester.getCenter(text), mouse: mouse);
      // It stands at the message, which is on the right.
      if (mouse) {
        expect(
          tester.getCenter(find.text('Copy whole message')).dx,
          greaterThan(size.width / 2),
        );
      }
      await _expectMenu(tester, copied, 'Mine in the chat');
      // And beside the words, within the bubble.
      await _open(
        tester,
        tester.getTopLeft(text) - const Offset(8, 5),
        mouse: mouse,
      );
      await _expectMenu(tester, copied, 'Mine in the chat');
    });

    testWidgets('$how opens the menu on the edge and on a picture in Work', (
      tester,
    ) async {
      for (final role in ['user', 'assistant']) {
        final message = Message(
          id: role,
          role: role,
          content: 'Words of $role',
          createdAt: at(9),
          tools: const [],
          images: [_picture],
          stopReason: 'stop',
        );
        final copied = await _pump(
          tester,
          Align(
            alignment: Alignment.topCenter,
            child: role == 'user'
                ? UserMessage(message: message)
                : AssistantMessage(message: message),
          ),
          size: size,
        );
        final menu = tester.getRect(find.byType(PircMessageMenu));
        await _open(tester, menu.topLeft + const Offset(3, 30), mouse: mouse);
        await _expectMenu(tester, copied, 'Words of $role');
        await _open(
          tester,
          tester.getCenter(find.byType(InlineImages)),
          mouse: mouse,
        );
        await _expectMenu(tester, copied, 'Words of $role');
      }
    });
  }

  testWidgets('the keyboard opens the menu of an own message', (tester) async {
    final copied = await _pump(tester, _chat(), size: const Size(1300, 800));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    await _expectMenu(tester, copied, 'Mine in the chat');
  });

  testWidgets('the text of an own message can be selected', (tester) async {
    await _pump(tester, _chat());
    await _open(
      tester,
      tester.getCenter(find.text('Mine in the chat')),
      mouse: false,
    );
    await tester.tap(find.text('Select text'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectionArea), findsOneWidget);
    expect(find.byType(PircTextSelectionToolbar), findsOneWidget);
  });
}
