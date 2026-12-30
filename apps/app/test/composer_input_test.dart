import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/chat/group_conversation_screen.dart';
import 'package:pirc_app/src/chat/thread_view.dart';
import 'package:pirc_app/src/composer/composer_drafts.dart';
import 'package:pirc_app/src/composer/composer_input.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/files.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/work/composer/attachments.dart';
import 'package:pirc_app/src/work/composer/composer_controller.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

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

class _WorkSession {
  _WorkSession() {
    final fixture = FixtureSession('joined-mid-stream.json');
    session = fixture;
    final sessionJson = fixture.snapshot['session']! as Map;
    sessionJson['name'] = 'Composer work';
    sessionJson['binding'] = _binding;
    fixture.snapshot['agent'] = {
      'model': {'provider': 'anthropic', 'id': 'opus'},
      'thinkingLevel': 'medium',
    };
    final gateway = fixture.install();
    this.gateway = gateway;
    gateway.json['GET /api/models'] = (_) => {'models': _models};
    gateway.json['GET /api/workspaces'] = (_) => {
      'workspaces': [
        {
          'id': 'm3air:notes',
          'hostId': 'h',
          'displayName': 'Notes',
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
    gateway.json['GET /api/model-approvals'] = (_) => {
      'approvals': <Object?>[],
    };
    gateway.json['GET /api/effect-approvals'] = (_) => {
      'effectApprovals': <Object?>[],
    };
    gateway.json['POST /api/sessions/s2/commands'] = (request) => reply(202, {
      'command': {
        'id': (request.json! as Map)['commandId'],
        'sessionId': 's2',
        'status': 'accepted',
      },
    });
  }

  late final FixtureSession session;
  late final FakeGateway gateway;

  List<Map> get payloads => [
    for (final request in gateway.sent('POST', '/api/sessions/s2/commands'))
      (request.json! as Map)['payload'] as Map,
  ];
}

Widget _host(
  Widget child, {
  Size size = const Size(375, 812),
  double inset = 0,
  double textScale = 1,
}) => PircMotionScope(
  preference: PircMotionPreference.full,
  child: MaterialApp(
    theme: appTheme(Brightness.light),
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    builder: (context, child) {
      final media = MediaQuery.of(context);
      return MediaQuery(
        data: media.copyWith(
          size: size,
          viewInsets: EdgeInsets.only(bottom: inset),
          textScaler: TextScaler.linear(textScale),
        ),
        child: child!,
      );
    },
    home: Scaffold(
      body: Align(alignment: Alignment.bottomCenter, child: child),
    ),
  ),
);

Future<void> _setView(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}

String _location(ProviderContainer container) => container
    .read(routerProvider)
    .routeInformationProvider
    .value
    .uri
    .toString();

Future<void> _withPlatform(
  TargetPlatform platform,
  Future<void> Function() body,
) async {
  debugDefaultTargetPlatformOverride = platform;
  try {
    await body();
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
}

Future<void> _type(WidgetTester tester, Finder field, String text) async {
  await tester.tap(field);
  await tester.pump();
  await tester.enterText(field, text);
  await tester.pump();
}

void _mockClipboard(WidgetTester tester, String? text) {
  String? current = text;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      switch (call.method) {
        case 'Clipboard.getData':
          return current == null ? null : {'text': current};
        case 'Clipboard.hasStrings':
          return {'value': current != null};
        case 'Clipboard.setData':
          current = (call.arguments as Map?)?['text'] as String?;
          return null;
        default:
          return null;
      }
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
}

Finder _chip(String name) =>
    find.ancestor(of: find.text(name), matching: find.byType(InputChip));

void main() {
  group('composer field', () {
    testWidgets('grows over 250ms, caps at six lines and scrolls inside', (
      tester,
    ) async {
      await _setView(tester, const Size(375, 812));
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(
          ThreadComposer(
            hint: 'Message',
            controller: controller,
            onSend: (_) async => true,
          ),
        ),
      );
      final field = find.byKey(const ValueKey('thread-composer-field'));
      final sizeOf = find.byType(ComposerField);
      final restHeight = tester.getSize(sizeOf).height;
      expect(restHeight, closeTo(52, 1));

      await tester.enterText(field, 'one\ntwo\nthree\nfour');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 125));
      final middle = tester.getSize(sizeOf).height;
      expect(middle, greaterThan(restHeight + 1));
      expect(middle, lessThan(restHeight + 72 - 1));
      await tester.pump(const Duration(milliseconds: 125));
      expect(tester.getSize(sizeOf).height, closeTo(4 * 24 + 28, 2));

      await tester.enterText(field, List.filled(10, 'line').join('\n'));
      await tester.pumpAndSettle();
      final capped = tester.getSize(sizeOf).height;
      expect(capped, closeTo(6 * 24 + 28, 2));
      final scrollable = find.descendant(
        of: field,
        matching: find.byType(Scrollable),
      );
      expect(scrollable, findsWidgets);
      expect(
        tester
            .state<ScrollableState>(scrollable.first)
            .position
            .maxScrollExtent,
        greaterThan(0),
      );
    });

    testWidgets('one third of available height caps a short window', (
      tester,
    ) async {
      await _setView(tester, const Size(600, 300));
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(
          ThreadComposer(
            hint: 'Message',
            controller: controller,
            onSend: (_) async => true,
          ),
          size: const Size(600, 300),
        ),
      );
      final field = find.byKey(const ValueKey('thread-composer-field'));
      await tester.enterText(field, List.filled(10, 'line').join('\n'));
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(ComposerField)).height,
        lessThanOrEqualTo(100.5),
      );
      expect(
        tester.getSize(find.byType(ComposerField)).height,
        greaterThan(52),
      );
    });

    testWidgets('large font in landscape keeps the line and send usable', (
      tester,
    ) async {
      await _setView(tester, const Size(812, 375));
      tester.view.viewInsets = const FakeViewPadding(bottom: 120);
      addTearDown(tester.view.resetViewInsets);
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(
          ThreadComposer(
            hint: 'Message',
            controller: controller,
            onSend: (_) async => true,
          ),
          size: const Size(812, 375),
          textScale: 1.3,
          inset: 120,
        ),
      );
      final field = find.byKey(const ValueKey('thread-composer-field'));
      await tester.enterText(field, List.filled(10, 'line').join('\n'));
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(ComposerField)).height,
        lessThanOrEqualTo((375 - 120) / 3 + 0.5),
      );
      final send = tester.getRect(find.byKey(const ValueKey('thread-send')));
      expect(send.top, greaterThanOrEqualTo(0));
      expect(send.bottom, lessThanOrEqualTo(375 - 120 + 0.5));
      expect(
        tester
            .state<ScrollableState>(
              find
                  .descendant(of: field, matching: find.byType(Scrollable))
                  .first,
            )
            .position
            .maxScrollExtent,
        greaterThan(0),
      );
    });

    testWidgets('desktop Enter sends, Shift+Enter and IME Enter do not', (
      tester,
    ) async {
      await _withPlatform(TargetPlatform.macOS, () async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);
        final sent = <String>[];
        await tester.pumpWidget(
          _host(
            ThreadComposer(
              hint: 'Message',
              controller: controller,
              onSend: (body) async {
                sent.add(body);
                return true;
              },
            ),
          ),
        );
        final field = find.byKey(const ValueKey('thread-composer-field'));
        await _type(tester, field, 'Hello');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.pump();
        expect(sent, ['Hello']);

        await _type(tester, field, 'Line');
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        expect(sent, ['Hello']);

        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: 'ni',
            selection: TextSelection.collapsed(offset: 2),
            composing: TextRange(start: 0, end: 2),
          ),
        );
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(sent, ['Hello']);
        expect(controller.value.composing, const TextRange(start: 0, end: 2));
      });
    });

    testWidgets('touch keyboard Enter inserts a newline instead of sending', (
      tester,
    ) async {
      await _withPlatform(TargetPlatform.android, () async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);
        final sent = <String>[];
        await tester.pumpWidget(
          _host(
            ThreadComposer(
              hint: 'Message',
              controller: controller,
              onSend: (body) async {
                sent.add(body);
                return true;
              },
            ),
          ),
        );
        final field = find.byKey(const ValueKey('thread-composer-field'));
        await _type(tester, field, 'Hello');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(sent, isEmpty);
        expect(controller.text, 'Hello');
      });
    });

    testWidgets('composition keeps EditableText identity and focus, and '
        'Enter is guarded synchronously before the next frame', (tester) async {
      await _withPlatform(TargetPlatform.macOS, () async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);
        final sent = <String>[];
        await tester.pumpWidget(
          _host(
            ThreadComposer(
              hint: 'Message',
              controller: controller,
              onSend: (body) async {
                sent.add(body);
                return true;
              },
            ),
          ),
        );
        final field = find.byKey(const ValueKey('thread-composer-field'));
        await _type(tester, field, 'n');
        final editable = find.descendant(
          of: field,
          matching: find.byType(EditableText),
        );
        final element = tester.element(editable);
        final focus = tester.widget<EditableText>(editable).focusNode;
        expect(focus.hasFocus, isTrue);

        controller.value = const TextEditingValue(
          text: 'ni',
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange(start: 0, end: 2),
        );
        // No pump between composition starting and Enter.
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(sent, isEmpty);
        expect(tester.element(editable), same(element));
        expect(focus.hasFocus, isTrue);
        expect(controller.value.composing, const TextRange(start: 0, end: 2));

        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: '你好',
            selection: TextSelection.collapsed(offset: 2),
          ),
        );
        await tester.pump();
        expect(sent, isEmpty);
        expect(tester.element(editable), same(element));
        expect(focus.hasFocus, isTrue);
        expect(controller.text, '你好');

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.pump();
        expect(sent, ['你好']);
      });
    });

    testWidgets('a blur ends the composition and keeps its text', (
      tester,
    ) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(
          ThreadComposer(
            hint: 'Message',
            controller: controller,
            onSend: (_) async => true,
          ),
        ),
      );
      final field = find.byKey(const ValueKey('thread-composer-field'));
      await tester.tap(field);
      await tester.pump();
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'ni',
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange(start: 0, end: 2),
        ),
      );
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(controller.value.composing, TextRange.empty);
      expect(controller.text, 'ni');
    });

    testWidgets('thread field uses the pirc selection toolbar for paste', (
      tester,
    ) async {
      await _withPlatform(TargetPlatform.android, () async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);
        _mockClipboard(tester, 'pasted words');
        await tester.pumpWidget(
          _host(
            ThreadComposer(
              hint: 'Message',
              controller: controller,
              onSend: (_) async => true,
            ),
          ),
        );
        final field = find.byKey(const ValueKey('thread-composer-field'));
        await tester.tap(field);
        await tester.pumpAndSettle();
        final editable = find.descendant(
          of: field,
          matching: find.byType(EditableText),
        );
        tester.state<EditableTextState>(editable).showToolbar();
        await tester.pumpAndSettle();

        expect(find.byType(PircTextSelectionToolbar), findsOneWidget);
        expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
        expect(find.text('Paste'), findsOneWidget);
        await tester.tap(find.text('Paste'));
        await tester.pumpAndSettle();
        expect(controller.text, 'pasted words');
        expect(find.byType(PircTextSelectionToolbar), findsNothing);
        expect(
          tester.widget<EditableText>(editable).focusNode.hasFocus,
          isTrue,
        );
      });
    });

    testWidgets('rapid send taps call onSend once and keep a newer draft', (
      tester,
    ) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      final request = Completer<bool>();
      var sends = 0;
      await tester.pumpWidget(
        _host(
          ThreadComposer(
            hint: 'Message',
            controller: controller,
            onSend: (_) {
              sends++;
              return request.future;
            },
          ),
        ),
      );
      final field = find.byKey(const ValueKey('thread-composer-field'));
      await _type(tester, field, 'First');
      await tester.tap(find.byKey(const ValueKey('thread-send')));
      await tester.tap(find.byKey(const ValueKey('thread-send')));
      await tester.pump();
      expect(sends, 1);
      await tester.enterText(field, 'Next');
      await tester.pump();
      request.complete(true);
      await tester.pump();
      expect(controller.text, 'Next');
    });

    testWidgets('attachment row expands and collapses in place', (
      tester,
    ) async {
      final removed = <String>[];
      final attachments = <PendingAttachment>[
        PendingAttachment(
          id: 'a',
          name: 'a.png',
          mimeType: 'image/png',
          bytes: Uint8List(1),
        ),
      ];
      Widget build() => PircMotionScope(
        preference: PircMotionPreference.full,
        child: MaterialApp(
          theme: appTheme(Brightness.light),
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 120,
                child: ComposerAttachmentRow(
                  attachments: attachments,
                  onDeleted: removed.add,
                  padding: const EdgeInsets.all(8),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(build());
      final row = find.byType(ComposerAttachmentRow);
      final one = tester.getSize(row).height;
      expect(one, greaterThan(0));
      expect(_chip('a.png'), findsOneWidget);

      attachments.add(
        PendingAttachment(
          id: 'b',
          name: 'b.png',
          mimeType: 'image/png',
          bytes: Uint8List(1),
        ),
      );
      await tester.pumpWidget(build());
      await tester.pumpAndSettle();
      final two = tester.getSize(row).height;
      expect(two, greaterThan(one));

      attachments.removeAt(0);
      await tester.pumpWidget(build());
      await tester.pump(const Duration(milliseconds: 125));
      expect(tester.getSize(row).height, inExclusiveRange(one, two));
      await tester.pumpAndSettle();
      expect(tester.getSize(row).height, one);
      expect(_chip('b.png'), findsOneWidget);
      expect(tester.widget<InputChip>(_chip('b.png')).onDeleted, isNotNull);

      attachments.add(
        PendingAttachment(
          id: 'c',
          name: 'c.png',
          mimeType: 'image/png',
          bytes: Uint8List(1),
        ),
      );
      await tester.pumpWidget(build());
      await tester.pump(const Duration(milliseconds: 125));
      expect(tester.getSize(row).height, inExclusiveRange(one, two));
      await tester.pumpAndSettle();
      attachments.clear();
      await tester.pumpWidget(build());
      await tester.pump(const Duration(milliseconds: 125));
      expect(tester.getSize(row).height, inExclusiveRange(0, two));
      await tester.pumpAndSettle();
      expect(tester.getSize(row).height, 0);
    });

    testWidgets('one or two chips keep their natural height; many chips '
        'scroll inside a capped row', (tester) async {
      await _setView(tester, const Size(375, 812));
      final attachments = <PendingAttachment>[];
      Widget build({double inset = 0}) => _host(
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 375,
            child: ComposerAttachmentRow(
              attachments: attachments,
              onDeleted: (_) {},
            ),
          ),
        ),
        inset: inset,
      );
      PendingAttachment chip(String name) => PendingAttachment(
        id: name,
        name: name,
        mimeType: 'image/png',
        bytes: Uint8List(1),
      );

      attachments.add(chip('a.png'));
      await tester.pumpWidget(build());
      await tester.pumpAndSettle();
      final oneHeight = tester
          .getSize(find.byType(ComposerAttachmentRow))
          .height;
      expect(oneHeight, greaterThan(0));
      expect(
        find.byKey(const ValueKey('composer-attachment-scroll')),
        findsNothing,
      );

      attachments.add(chip('b.png'));
      await tester.pumpWidget(build());
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(ComposerAttachmentRow)).height,
        closeTo(oneHeight, 0.5),
        reason: 'two short chips stay one normal row without a scroll area',
      );
      expect(
        find.byKey(const ValueKey('composer-attachment-scroll')),
        findsNothing,
      );

      attachments
        ..clear()
        ..addAll([
          for (var i = 0; i < 16; i++)
            chip(
              'a-very-long-attachment-file-name-that-should-truncate-'
              'without-widening-the-composer-$i.png',
            ),
        ]);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpWidget(build(inset: 300));
      await tester.pumpAndSettle();
      final row = find.byType(ComposerAttachmentRow);
      expect(
        tester.getSize(row).height,
        lessThanOrEqualTo((812 - 300) / 3 + 0.5),
      );
      final scroll = find.byKey(const ValueKey('composer-attachment-scroll'));
      expect(scroll, findsOneWidget);
      final scrollable = find.descendant(
        of: scroll,
        matching: find.byType(Scrollable),
      );
      expect(
        tester
            .state<ScrollableState>(scrollable.first)
            .position
            .maxScrollExtent,
        greaterThan(0),
      );
      final label = tester.widget<Text>(
        find.text(
          'a-very-long-attachment-file-name-that-should-truncate-'
          'without-widening-the-composer-0.png',
        ),
      );
      expect(label.maxLines, 1);
      expect(label.overflow, TextOverflow.ellipsis);
      expect(tester.takeException(), isNull);
    });
  });

  group('the box and its Send button look alike', () {
    for (final (name, location, fieldKey) in const [
      ('pot', '/chat?open=pot:p-butler', ValueKey('thread-composer-field')),
      ('group', '/chat?open=t-mobile', ValueKey('thread-composer-field')),
      ('Work', '/work?open=s2', Key('composer-field')),
      ('new conversation', '/work?open=new', Key('new-conversation-field')),
    ]) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        appTest('$name, ${mode.name}', (tester) async {
          final container = await pumpApp(
            tester,
            gateway: switch (name) {
              'pot' => ConversationFixture().install(),
              'group' => GroupFixture().install(),
              _ => _WorkSession().gateway,
            },
            width: 375,
            height: 812,
            location: location,
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
            reduceMotion: true,
          );
          container.read(themeModeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
          final field = find.byKey(fieldKey);
          final fill = PircColorTokens.of(
            tester.element(field),
          )['surface.input'];
          final shell = find
              .ancestor(
                of: field,
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is DecoratedBox &&
                      widget.decoration is BoxDecoration &&
                      (widget.decoration as BoxDecoration).color == fill,
                ),
              )
              .first;
          final look =
              tester.widget<DecoratedBox>(shell).decoration as BoxDecoration;
          expect(look.boxShadow, isNull);
          expect(look.border, mode == ThemeMode.light ? isNotNull : isNull);

          // The drawn circle, not its larger touch target.
          final send = tester.getRect(
            find
                .descendant(
                  of: find.ancestor(
                    of: find.byIcon(LucideIcons.arrowUp),
                    matching: find.byType(IconButton),
                  ),
                  matching: find.byType(Material),
                )
                .last,
          );
          final box = tester.getRect(shell);
          expect(send.size, const Size.square(PircSize.composerSend));
          expect(box.height, composerRowHeight);
          expect(send.center.dy, box.center.dy);
          expect(box.right - send.right, 8);
          // The text stands on the same line.
          final text = tester.getRect(
            find.descendant(of: field, matching: find.byType(EditableText)),
          );
          expect(text.center.dy, moreOrLessEquals(box.center.dy, epsilon: 1));

          // Grown, the buttons are a row of their own under the text.
          await _type(tester, field, 'One\nTwo\nThree');
          await tester.pumpAndSettle();
          final grown = tester.getRect(shell);
          final below = tester.getRect(
            find
                .descendant(
                  of: find.ancestor(
                    of: find.byIcon(LucideIcons.arrowUp),
                    matching: find.byType(IconButton),
                  ),
                  matching: find.byType(Material),
                )
                .last,
          );
          expect(below.size, const Size.square(PircSize.composerSend));
          expect(grown.bottom - below.bottom, 8);
          expect(grown.right - below.right, 8);
          final lines = tester.getRect(
            find.descendant(of: field, matching: find.byType(EditableText)),
          );
          expect(lines.bottom, lessThanOrEqualTo(grown.bottom - 48));
          final model = find.byKey(
            Key(name == 'Work' ? 'model-button' : 'new-conversation-model'),
          );
          if (location.startsWith('/work')) {
            final chip = tester.getRect(
              find.descendant(of: model, matching: find.byType(Material)).first,
            );
            expect(chip.height, below.height);
            expect(chip.center.dy, below.center.dy);
          }
          for (final icon in [LucideIcons.plus, LucideIcons.atSign]) {
            final tool = find.descendant(
              of: shell,
              matching: find.byIcon(icon),
            );
            if (tool.evaluate().isEmpty) continue;
            expect(tester.getCenter(tool).dy, below.center.dy);
          }
          expect(
            tester
                .state<EditableTextState>(
                  find.descendant(
                    of: field,
                    matching: find.byType(EditableText),
                  ),
                )
                .widget
                .focusNode
                .hasFocus,
            isTrue,
          );
        });
      }
    }
  });

  group('keys while an input method composes', () {
    const composing = TextEditingValue(
      text: 'ni',
      selection: TextSelection.collapsed(offset: 2),
      composing: TextRange(start: 0, end: 2),
    );
    for (final (name, location, fieldKey) in const [
      ('pot', '/chat?open=pot:p-butler', ValueKey('thread-composer-field')),
      ('group', '/chat?open=t-mobile', ValueKey('thread-composer-field')),
      ('Work', '/work?open=s2', Key('composer-field')),
      ('new conversation', '/work?open=new', Key('new-conversation-field')),
    ]) {
      appTest('Enter and Escape are left to the input method: $name', (
        tester,
      ) async {
        await _withPlatform(TargetPlatform.macOS, () async {
          await pumpApp(
            tester,
            gateway: switch (name) {
              'pot' => ConversationFixture().install(),
              'group' => GroupFixture().install(),
              _ => _WorkSession().gateway,
            },
            width: 1300,
            height: 900,
            location: location,
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
            reduceMotion: true,
          );
          final field = find.byKey(fieldKey);
          await tester.tap(field);
          await tester.pumpAndSettle();
          tester.testTextInput.updateEditingValue(composing);
          await tester.pump();
          for (final key in const [
            LogicalKeyboardKey.enter,
            LogicalKeyboardKey.numpadEnter,
            LogicalKeyboardKey.escape,
          ]) {
            expect(await tester.sendKeyEvent(key), isFalse, reason: '$key');
          }
          await tester.pump();
          expect(tester.widget<TextField>(field).controller!.value, composing);
          // Without a composition the key is the composer's again.
          tester.testTextInput.updateEditingValue(
            const TextEditingValue(
              text: 'ni',
              selection: TextSelection.collapsed(offset: 2),
            ),
          );
          await tester.pump();
          expect(await tester.sendKeyEvent(LogicalKeyboardKey.enter), isTrue);
          await tester.pumpAndSettle();
        });
      });
    }
  });

  group('a composition that ends while the send is under way', () {
    for (final (name, location, fieldKey) in const [
      ('pot', '/chat?open=pot:p-butler', ValueKey('thread-composer-field')),
      ('group', '/chat?open=t-mobile', ValueKey('thread-composer-field')),
      ('Work', '/work?open=s2', Key('composer-field')),
    ]) {
      for (final typed in ['', ' and more']) {
        appTest('$name: what was sent is removed'
            '${typed.isEmpty ? '' : ', what was typed after it stays'}', (
          tester,
        ) async {
          final (gateway, path) = switch (name) {
            'pot' => (
              ConversationFixture().install(),
              '/api/threads/t-butler/messages',
            ),
            'group' => (
              GroupFixture().install(),
              '/api/threads/t-mobile/messages',
            ),
            _ => (_WorkSession().gateway, '/api/sessions/s2/commands'),
          };
          final held = Completer<void>();
          final answer = gateway.json.remove('POST $path')!;
          gateway.routes.add((request) async {
            if (request.method != 'POST' || request.path != path) return null;
            await held.future;
            final value = answer(request);
            return value is ApiResponse ? value : reply(200, value);
          });
          await pumpApp(
            tester,
            gateway: gateway,
            width: 375,
            height: 900,
            location: location,
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
            reduceMotion: true,
          );
          final field = find.byKey(fieldKey);
          await tester.tap(field);
          await tester.pumpAndSettle();
          tester.testTextInput.updateEditingValue(
            const TextEditingValue(
              text: 'ni hao',
              selection: TextSelection.collapsed(offset: 6),
              composing: TextRange(start: 3, end: 6),
            ),
          );
          await tester.pump();
          final send = find.byTooltip('Send').last;
          await tester.tap(send);
          await tester.pump();
          // The input method commits while the message is on its way.
          tester.testTextInput.updateEditingValue(
            const TextEditingValue(
              text: 'ni hao',
              selection: TextSelection.collapsed(offset: 6),
            ),
          );
          await tester.pump();
          if (typed.isNotEmpty) {
            await tester.enterText(field, 'ni hao$typed');
            await tester.pump();
          }
          held.complete();
          await tester.pumpAndSettle();
          expect(tester.widget<TextField>(field).controller!.text, typed);
          if (typed.isEmpty) {
            await tester.tap(send, warnIfMissed: false);
            await tester.pumpAndSettle();
          }
          expect(gateway.sent('POST', path), hasLength(1));
        });
      }
    }
  });

  group('drafts', () {
    appTest('pot drafts keep text, cursor and selection, not a '
        'composition, and clear when the account changes', (tester) async {
      final fixture = ConversationFixture();
      final gateway = fixture.install();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 1200,
        location: '/chat?open=pot:p-butler',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      final field = find.byKey(const ValueKey('thread-composer-field'));
      await _type(tester, field, 'Hello world');
      final controller = tester.widget<TextField>(field).controller!;
      controller.value = const TextEditingValue(
        text: 'Hello world',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 0, end: 4),
      );
      await tester.pump();
      expect(
        container
            .read(composerDraftsProvider)
            .text('pot:pot:p-butler')
            ?.composing,
        TextRange.empty,
      );
      container.read(routerProvider).go('/chat');
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      container.read(routerProvider).go('/chat?open=pot:p-butler');
      await tester.pumpAndSettle();
      final restored = tester.widget<TextField>(field).controller!;
      expect(restored.text, 'Hello world');
      expect(restored.selection, const TextSelection.collapsed(offset: 4));
      expect(restored.value.composing, TextRange.empty);

      // Switching the account clears the in-memory draft.
      gateway.capabilities = {
        ...capabilitiesJson(),
        'account': {'user': 'bob'},
      };
      await container.read(connectionProvider.notifier).start();
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).connection?.account, 'bob');
      expect(
        container.read(composerDraftsProvider).text('pot:pot:p-butler'),
        isNull,
      );
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    });

    appTest('group draft and mention targets survive switching away', (
      tester,
    ) async {
      final fixture = GroupFixture();
      final container = await pumpApp(
        tester,
        gateway: fixture.install(),
        width: 375,
        height: 1200,
        location: '/chat?open=t-mobile',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      final field = find.byKey(const ValueKey('thread-composer-field'));
      await _type(tester, field, 'Group draft');
      await tester.tap(find.byKey(const ValueKey('group-mention')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('group-mentions')),
          matching: find.text('Tester'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('group-target-p-tester')),
        findsOneWidget,
      );
      final controller = tester.widget<TextField>(field).controller!;
      controller.selection = const TextSelection.collapsed(offset: 3);
      await tester.pump();

      container.read(routerProvider).go('/chat');
      await tester.pumpAndSettle();
      container.read(routerProvider).go('/chat?open=t-mobile');
      await tester.pumpAndSettle();
      final restored = tester.widget<TextField>(field).controller!;
      expect(restored.text, 'Group draft');
      expect(restored.selection, const TextSelection.collapsed(offset: 3));
      expect(
        find.byKey(const ValueKey('group-target-p-tester')),
        findsOneWidget,
      );
    });

    appTest('mention overlay closes on Back before leaving the group', (
      tester,
    ) async {
      final fixture = GroupFixture();
      final container = await pumpApp(
        tester,
        gateway: fixture.install(),
        width: 375,
        height: 1200,
        location: '/chat?open=t-mobile',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      await tester.tap(find.byKey(const ValueKey('group-mention')));
      await tester.pumpAndSettle();
      expect(find.byType(MentionPopover<String?>), findsOneWidget);
      final before = _location(container);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(MentionPopover<String?>), findsNothing);
      expect(find.byType(GroupConversationScreen), findsOneWidget);
      expect(_location(container), before);
    });
  });

  group('work composer', () {
    appTest('desktop Enter sends once; Shift+Enter does not', (tester) async {
      await _withPlatform(TargetPlatform.macOS, () async {
        final work = _WorkSession();
        await pumpApp(
          tester,
          gateway: work.gateway,
          width: 375,
          height: 812,
          location: '/work?open=s2',
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          reduceMotion: true,
        );
        final field = find.byKey(const Key('composer-field'));
        await _type(tester, field, 'Hello work');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(work.payloads, [
          {'type': 'prompt', 'message': 'Hello work'},
        ]);
        await _type(tester, field, 'Line');
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();
        expect(work.payloads, hasLength(1));
      });
    });

    appTest('draft, cursor, selection, composition and attachments survive '
        'switching away and back', (tester) async {
      final work = _WorkSession();
      final container = await pumpApp(
        tester,
        gateway: work.gateway,
        width: 375,
        height: 812,
        location: '/work?open=s2',
        overrides: [
          clockProvider.overrideWithValue(() => fixedNow),
          filePickerProvider.overrideWithValue(
            () async => AttachmentPick([
              PendingAttachment(
                id: 'a1',
                name: 'photo.png',
                mimeType: 'image/png',
                bytes: Uint8List(3),
              ),
            ]),
          ),
        ],
        reduceMotion: true,
      );
      final field = find.byKey(const Key('composer-field'));
      await _type(tester, field, 'Work draft');
      final controller = tester.widget<TextField>(field).controller!;
      controller.value = const TextEditingValue(
        text: 'Work draft',
        selection: TextSelection(baseOffset: 2, extentOffset: 6),
        composing: TextRange(start: 0, end: 3),
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Attach files'));
      await tester.pumpAndSettle();
      expect(_chip('photo.png'), findsOneWidget);

      container.read(routerProvider).go('/work');
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      container.read(routerProvider).go('/work?open=s2');
      await tester.pumpAndSettle();
      final restored = tester.widget<TextField>(field).controller!;
      expect(restored.text, 'Work draft');
      expect(
        restored.selection,
        const TextSelection(baseOffset: 2, extentOffset: 6),
      );
      expect(restored.value.composing, TextRange.empty);
      expect(_chip('photo.png'), findsOneWidget);

      // The account scope clears the in-memory draft when it changes.
      work.gateway.capabilities = {
        ...capabilitiesJson(),
        'account': {'user': 'bob'},
      };
      await container.read(connectionProvider.notifier).start();
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).connection?.account, 'bob');
      final drafts = container.read(composerDraftsProvider);
      expect(drafts.text('s2'), isNull);
      expect(drafts.attachments('s2'), isNull);
      expect(container.read(composerProvider('s2')).attachments, isEmpty);
    });

    appTest('a late chat receipt preserves a restored first-send draft', (
      tester,
    ) async {
      final saved = Saved();
      saved.prefs['draft.new'] = 'Not sent yet';
      final container = await pumpApp(
        tester,
        gateway: WorkFixture().install(),
        saved: saved,
        location: '/work?open=new',
      );
      final field = find.byKey(const Key('new-conversation-field'));
      final controller = tester.widget<TextField>(field).controller!;
      expect(controller.text, 'Not sent yet');
      final drafts = container.read(composerDraftsProvider);
      const chat = 'pot:other';
      drafts.setText(chat, const TextEditingValue(text: 'Sent'));
      drafts.clearTextIfVersion(chat, drafts.textVersion(chat));
      await tester.pump();
      expect(controller.text, 'Not sent yet');
    });

    appTest('new conversation keeps draft, cursor, selection and attachments', (
      tester,
    ) async {
      final gateway = WorkFixture().install();
      gateway.json['GET /api/models'] = (_) => {'models': _models};
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 812,
        location: '/work?open=new',
        overrides: [
          filePickerProvider.overrideWithValue(
            () async => AttachmentPick([
              PendingAttachment(
                id: 'n1',
                name: 'note.png',
                mimeType: 'image/png',
                bytes: Uint8List(2),
              ),
            ]),
          ),
        ],
        reduceMotion: true,
      );
      final field = find.byKey(const Key('new-conversation-field'));
      await _type(tester, field, 'New draft');
      final controller = tester.widget<TextField>(field).controller!;
      controller.value = const TextEditingValue(
        text: 'New draft',
        selection: TextSelection(baseOffset: 1, extentOffset: 4),
        composing: TextRange(start: 0, end: 3),
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Attach files'));
      await tester.pumpAndSettle();
      expect(_chip('note.png'), findsOneWidget);

      container.read(routerProvider).go('/work');
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      container.read(routerProvider).go('/work?open=new');
      await tester.pumpAndSettle();
      final restored = tester.widget<TextField>(field).controller!;
      expect(restored.text, 'New draft');
      expect(
        restored.selection,
        const TextSelection(baseOffset: 1, extentOffset: 4),
      );
      expect(restored.value.composing, TextRange.empty);
      expect(_chip('note.png'), findsOneWidget);
    });

    appTest('attachment row keeps successes, names failures and re-picks', (
      tester,
    ) async {
      final work = _WorkSession();
      var pick = 0;
      await pumpApp(
        tester,
        gateway: work.gateway,
        width: 375,
        height: 812,
        location: '/work?open=s2',
        overrides: [
          clockProvider.overrideWithValue(() => fixedNow),
          filePickerProvider.overrideWithValue(() async {
            pick++;
            if (pick == 1) {
              return AttachmentPick(
                [
                  PendingAttachment(
                    id: 'ok',
                    name: 'ok.png',
                    mimeType: 'image/png',
                    bytes: Uint8List(1),
                  ),
                ],
                refused: const [RefusedFile('big.mov', RefusedFile.tooLarge)],
              );
            }
            return AttachmentPick([
              PendingAttachment(
                id: 'again',
                name: 'again.png',
                mimeType: 'image/png',
                bytes: Uint8List(1),
              ),
            ]);
          }),
        ],
        reduceMotion: true,
      );
      await tester.tap(find.byTooltip('Attach files'));
      await tester.pumpAndSettle();
      expect(_chip('ok.png'), findsOneWidget);
      expect(find.text('Not added, too large: big.mov.'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.ancestor(
                of: find.byTooltip('Attach files'),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed,
        isNotNull,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Attach files'));
      await tester.pumpAndSettle();
      expect(_chip('ok.png'), findsOneWidget);
      expect(_chip('again.png'), findsOneWidget);
    });
  });

  group('retry', () {
    appTest('pot retry keeps newer text typed while it is sent', (
      tester,
    ) async {
      final fixture = ConversationFixture();
      final gateway = fixture.install();
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 1200,
        location: '/chat?open=pot:p-butler',
        network: FakeNetworkHint(online: false),
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      final field = find.byKey(const ValueKey('thread-composer-field'));
      await _type(tester, field, 'Hello');
      gateway.sendError = const TransportException('down');
      await tester.tap(find.byKey(const ValueKey('thread-send')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('not-sent-retry')), findsOneWidget);

      gateway.sendError = null;
      final hold = Completer<ApiResponse>();
      gateway.routes.insert(0, (request) {
        if (request.method == 'POST' &&
            request.path == '/api/threads/t-butler/messages') {
          return hold.future;
        }
        return null;
      });
      await tester.tap(find.byKey(const ValueKey('not-sent-retry')));
      await tester.pump();
      await tester.enterText(field, 'Newer draft');
      await tester.pump();
      hold.complete(
        reply(200, {
          'message': messageJson(6, 'Hello', authorKind: 'user'),
          'woken': <String>[],
          'refused': <Object?>[],
        }),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, 'Newer draft');
    });

    appTest('group retry ignores a late result after the screen is disposed', (
      tester,
    ) async {
      final fixture = GroupFixture();
      final gateway = fixture.install();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 1200,
        location: '/chat?open=t-mobile',
        network: FakeNetworkHint(online: false),
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      final field = find.byKey(const ValueKey('thread-composer-field'));
      await _type(tester, field, 'Anyone there?');
      gateway.sendError = const TransportException('down');
      await tester.tap(find.byKey(const ValueKey('thread-send')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('not-sent-retry')), findsOneWidget);

      gateway.sendError = null;
      final hold = Completer<ApiResponse>();
      gateway.routes.insert(0, (request) {
        if (request.method == 'POST' &&
            request.path == '/api/threads/t-mobile/messages') {
          return hold.future;
        }
        return null;
      });
      await tester.tap(find.byKey(const ValueKey('not-sent-retry')));
      await tester.pump();
      container.read(routerProvider).go('/chat');
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      hold.complete(
        reply(200, {
          'message': messageJson(
            8,
            'Anyone there?',
            authorKind: 'user',
            threadId: 't-mobile',
          ),
          'woken': <String>[],
          'refused': <Object?>[],
        }),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('keyboard, panels and background', () {
    Future<void> expectOneKeyboardInset(
      WidgetTester tester,
      Finder field,
      Finder send,
    ) async {
      final resting = tester.getRect(field).bottom;
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();
      final open = tester.getRect(field);
      final button = tester.getRect(send);
      expect(open.bottom, lessThanOrEqualTo(812 - 300 + 0.5));
      expect(
        open.bottom,
        greaterThan(812 - 300 - 160),
        reason: 'the keyboard inset is consumed by one layer only',
      );
      expect(button.bottom, lessThanOrEqualTo(812 - 300 + 0.5));
      expect(tester.takeException(), isNull);
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pump();
      expect(tester.getRect(field).bottom, closeTo(resting, 1));
    }

    appTest('pot composer sits above one keyboard inset', (tester) async {
      final fixture = ConversationFixture();
      await pumpApp(
        tester,
        gateway: fixture.install(),
        width: 375,
        height: 812,
        location: '/chat?open=pot:p-butler',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      await expectOneKeyboardInset(
        tester,
        find.byKey(const ValueKey('thread-composer-field')),
        find.byKey(const ValueKey('thread-send')),
      );
    });

    appTest('group composer sits above one keyboard inset', (tester) async {
      final fixture = GroupFixture();
      await pumpApp(
        tester,
        gateway: fixture.install(),
        width: 375,
        height: 812,
        location: '/chat?open=t-mobile',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      await expectOneKeyboardInset(
        tester,
        find.byKey(const ValueKey('thread-composer-field')),
        find.byKey(const ValueKey('thread-send')),
      );
    });

    appTest('work composer sits above one keyboard inset', (tester) async {
      final work = _WorkSession();
      await pumpApp(
        tester,
        gateway: work.gateway,
        width: 375,
        height: 812,
        location: '/work?open=s2',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      final send = find
          .ancestor(
            of: find.byTooltip('Send'),
            matching: find.byType(IconButton),
          )
          .first;
      await expectOneKeyboardInset(
        tester,
        find.byKey(const Key('composer-field')),
        send,
      );
    });

    appTest('new conversation composer sits above one keyboard inset', (
      tester,
    ) async {
      final gateway = WorkFixture().install();
      gateway.json['GET /api/models'] = (_) => {'models': _models};
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 812,
        location: '/work?open=new',
        reduceMotion: true,
      );
      final send = find
          .ancestor(
            of: find.byTooltip('Send'),
            matching: find.byType(IconButton),
          )
          .first;
      await expectOneKeyboardInset(
        tester,
        find.byKey(const Key('new-conversation-field')),
        send,
      );
    });

    appTest('work composer grows to its capped height and scrolls inside', (
      tester,
    ) async {
      final work = _WorkSession();
      await pumpApp(
        tester,
        gateway: work.gateway,
        width: 375,
        height: 812,
        location: '/work?open=s2',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      final field = find.byKey(const Key('composer-field'));
      await tester.enterText(field, List.filled(10, 'line').join('\n'));
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(ComposerField)).height,
        closeTo(6 * 28 + 24, 2),
      );
      final scrollable = find.descendant(
        of: field,
        matching: find.byType(Scrollable),
      );
      expect(
        tester
            .state<ScrollableState>(scrollable.first)
            .position
            .maxScrollExtent,
        greaterThan(0),
      );
    });

    appTest('work draft, cursor, selection, composition and attachments '
        'survive background, columns and a panel', (tester) async {
      final work = _WorkSession();
      final container = await pumpApp(
        tester,
        gateway: work.gateway,
        width: 1300,
        height: 900,
        location: '/work?open=s2',
        overrides: [
          clockProvider.overrideWithValue(() => fixedNow),
          filePickerProvider.overrideWithValue(
            () async => AttachmentPick([
              PendingAttachment(
                id: 'p1',
                name: 'panel.png',
                mimeType: 'image/png',
                bytes: Uint8List(2),
              ),
            ]),
          ),
        ],
        reduceMotion: true,
      );
      final field = find.byKey(const Key('composer-field'));
      await _type(tester, field, 'Across layouts');
      final controller = tester.widget<TextField>(field).controller!;
      controller.value = const TextEditingValue(
        text: 'Across layouts',
        selection: TextSelection(baseOffset: 2, extentOffset: 6),
        composing: TextRange(start: 0, end: 4),
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Attach files'));
      await tester.pumpAndSettle();
      expect(_chip('panel.png'), findsOneWidget);

      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
        await tester.pump();
      }
      expect(controller.text, 'Across layouts');
      expect(
        controller.selection,
        const TextSelection(baseOffset: 2, extentOffset: 6),
      );
      expect(controller.value.composing, const TextRange(start: 0, end: 4));

      tester.view.physicalSize = const Size(700, 900);
      await tester.pumpAndSettle();
      final narrow = find.byKey(const Key('composer-field'));
      expect(
        tester.widget<TextField>(narrow).controller!.text,
        'Across layouts',
      );
      expect(_chip('panel.png'), findsOneWidget);
      tester.view.physicalSize = const Size(1300, 900);
      await tester.pumpAndSettle();

      container.read(routerProvider).go('/work?open=s2&side=panel:files');
      await tester.pumpAndSettle();
      container.read(routerProvider).go('/work?open=s2');
      await tester.pumpAndSettle();
      final restored = tester.widget<TextField>(field).controller!;
      expect(restored.text, 'Across layouts');
      expect(
        restored.selection,
        const TextSelection(baseOffset: 2, extentOffset: 6),
      );
      expect(restored.value.composing, const TextRange(start: 0, end: 4));
      expect(_chip('panel.png'), findsOneWidget);
    });

    appTest('new conversation desktop Enter sends with workspace', (
      tester,
    ) async {
      final gateway = FakeGateway();
      gateway.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
      gateway.json['GET /api/nodes'] = (_) => {
        'nodes': [
          {'id': 'laptop', 'workspaces': <Object?>[]},
        ],
      };
      gateway.json['GET /api/workspaces'] = (_) => {
        'workspaces': [
          {'id': 'laptop:pirc', 'hostId': 'laptop', 'displayName': 'pirc'},
        ],
      };
      gateway.json['GET /api/models'] = (_) => {'models': _models};
      gateway.json['POST /api/sessions/new-s/control/acquire'] = (_) => {
        'lease': {'clientId': 'me', 'generation': 1},
      };
      Map<String, Object?> preparation(String op, String state) => {
        'preparation': {
          'operationId': op,
          'state': state,
          'sessionId': 'new-s',
          'workspaceId': 'laptop:pirc',
        },
      };
      gateway.routes.add((request) {
        final match = RegExp(
          r'^/api/conversation-submissions/(?:([^/]+)/)?([a-z/-]+)$',
        ).firstMatch(request.path);
        if (match == null) return null;
        final op =
            match[1] ??
            ((request.json as Map?)?['operationId'] as String?) ??
            '';
        return switch (match[2]) {
          'prepare' ||
          'accept' ||
          'materialize' => reply(200, preparation(op, 'preparing')),
          'dispatch' ||
          'receipt' ||
          'retry' => reply(200, preparation(op, 'admitted')),
          _ => null,
        };
      });
      await _withPlatform(TargetPlatform.macOS, () async {
        final container = await pumpApp(
          tester,
          gateway: gateway,
          width: 1300,
          height: 900,
          location: '/work?open=new',
          reduceMotion: true,
        );
        await tester.tap(find.byKey(const Key('workspace-row')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('pirc').last);
        await tester.pumpAndSettle();
        final field = find.byKey(const Key('new-conversation-field'));
        await tester.enterText(field, 'Start by keyboard');
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        final prepare = gateway.requests.firstWhere(
          (r) => r.path.endsWith('/prepare'),
        );
        expect(
          ((prepare.json! as Map)['submission'] as Map)['message'],
          'Start by keyboard',
        );
        expect(_location(container), '/work?open=new-s');
      });
    });

    appTest('many long attachments scroll inside the row with the keyboard '
        'open and keep the field and send operable', (tester) async {
      final work = _WorkSession();
      final attachments = [
        for (var i = 0; i < 16; i++)
          PendingAttachment(
            id: 'f$i',
            name:
                'a-very-long-attachment-file-name-that-should-truncate-'
                'without-pushing-the-composer-off-screen-$i.png',
            mimeType: 'image/png',
            bytes: Uint8List(1),
          ),
      ];
      await pumpApp(
        tester,
        gateway: work.gateway,
        width: 375,
        height: 812,
        location: '/work?open=s2',
        overrides: [
          clockProvider.overrideWithValue(() => fixedNow),
          filePickerProvider.overrideWithValue(
            () async => AttachmentPick(attachments),
          ),
        ],
        reduceMotion: true,
      );
      await tester.tap(find.byTooltip('Attach files'));
      await tester.pumpAndSettle();
      expect(find.byType(InputChip), findsNWidgets(16));

      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();

      final field = find.byKey(const Key('composer-field'));
      final send = find
          .ancestor(
            of: find.byTooltip('Send'),
            matching: find.byType(IconButton),
          )
          .first;
      expect(tester.getRect(field).bottom, lessThanOrEqualTo(512 + 0.5));
      expect(tester.getRect(send).bottom, lessThanOrEqualTo(512 + 0.5));
      expect(tester.getRect(send).top, greaterThanOrEqualTo(0));

      final scroll = find.byKey(const ValueKey('composer-attachment-scroll'));
      expect(scroll, findsOneWidget);
      expect(
        tester.getSize(scroll).height,
        lessThanOrEqualTo((812 - 300) / 3 + 0.5),
      );
      final scrollable = find.descendant(
        of: scroll,
        matching: find.byType(Scrollable),
      );
      expect(
        tester
            .state<ScrollableState>(scrollable.first)
            .position
            .maxScrollExtent,
        greaterThan(0),
      );

      final lastChip = find.byKey(const ValueKey('attachment-f15'));
      await tester.ensureVisible(lastChip);
      await tester.pumpAndSettle();
      expect(tester.getRect(lastChip).bottom, lessThanOrEqualTo(512 + 0.5));
      expect(tester.getRect(field).bottom, lessThanOrEqualTo(512 + 0.5));
      expect(tester.getRect(send).bottom, lessThanOrEqualTo(512 + 0.5));
      final label = tester.widget<Text>(find.text(attachments.last.name));
      expect(label.maxLines, 1);
      expect(label.overflow, TextOverflow.ellipsis);
      expect(tester.takeException(), isNull);
    });

    appTest('rapid work send taps request one command', (tester) async {
      final work = _WorkSession();
      await pumpApp(
        tester,
        gateway: work.gateway,
        width: 375,
        height: 812,
        location: '/work?open=s2',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      final field = find.byKey(const Key('composer-field'));
      await _type(tester, field, 'Only once');
      final send = find
          .ancestor(
            of: find.byTooltip('Send'),
            matching: find.byType(IconButton),
          )
          .first;
      await tester.tap(send);
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(work.payloads, [
        {'type': 'prompt', 'message': 'Only once'},
      ]);
      expect(
        work.gateway.sent('POST', '/api/sessions/s2/commands'),
        hasLength(1),
      );
    });
  });
}
