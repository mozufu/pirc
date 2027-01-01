import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/platform/files.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/work/project_screen.dart';
import 'package:pirc_app/src/work/timeline.dart';
import 'package:pirc_app/src/work/work_conversation.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';

/// The app's own drags from the edge. Android keeps the edges of the screen to
/// its Back gesture; a phone's browser elsewhere does not.
final _ownEdges = TargetPlatformVariant.only(TargetPlatform.iOS);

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

class _SwipeWork {
  _SwipeWork() {
    final s = FixtureSession('joined-mid-stream.json');
    session = s;
    final sessionJson = s.snapshot['session']! as Map;
    sessionJson['name'] = 'Swipe work';
    sessionJson['binding'] = _binding;
    s.snapshot['agent'] = {
      'model': {'provider': 'anthropic', 'id': 'opus'},
      'thinkingLevel': 'medium',
    };
    final history = s.snapshot['history']! as List;
    for (var i = 0; i < 24; i++) {
      history.add({
        'role': 'user',
        'content': 'History item $i',
        'timestamp': 1100 + i,
      });
    }
    history.add({
      'role': 'assistant',
      'content': 'Swipe selection target',
      'stopReason': 'stop',
      'timestamp': 2000,
    });
    gateway = s.install();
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
  }

  late final FixtureSession session;
  late final FakeGateway gateway;

  int get commandWrites =>
      gateway.sent('POST', '/api/sessions/s2/commands').length;

  bool get submissionWrites => gateway.requests.any(
    (request) => request.path.contains('/conversation-submissions'),
  );
}

Future<ProviderContainer> _open(
  WidgetTester tester, {
  required _SwipeWork work,
  required double width,
  bool fromProject = false,
  FilesPlatform? files,
}) async {
  final container = await pumpApp(
    tester,
    gateway: work.gateway,
    width: width,
    height: 900,
    location: fromProject
        ? '/work?open=project%3Am3air%3Anotes'
        : '/work?open=s2',
    reduceMotion: true,
    files: files,
  );
  if (fromProject) {
    expect(find.byType(ProjectScreen), findsOneWidget);
    await tester.tap(find.textContaining('Swipe work', findRichText: true));
    await tester.pumpAndSettle();
    expect(find.byType(WorkConversation), findsOneWidget);
    final uri = _location(container);
    expect(uri.queryParameters['open'], 's2');
    expect(uri.queryParameters['from'], 'project:m3air:notes');
  }
  return container;
}

Future<(_SwipeWork, ProviderContainer)> _start(
  WidgetTester tester, {
  required double width,
  bool fromProject = false,
  FilesPlatform? files,
}) async {
  final work = _SwipeWork();
  final container = await _open(
    tester,
    work: work,
    width: width,
    fromProject: fromProject,
    files: files,
  );
  return (work, container);
}

Uri _location(ProviderContainer container) =>
    container.read(routerProvider).routeInformationProvider.value.uri;

Rect _pane(WidgetTester tester) =>
    tester.getRect(find.byType(WorkConversation));

Offset _paneEdge(WidgetTester tester, {double y = 0.5}) {
  final pane = _pane(tester);
  return Offset(pane.left + 8, pane.top + pane.height * y);
}

bool _focusInComposer() =>
    FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<TextField>() !=
    null;

Finder _historyItem(int index) =>
    find.textContaining('History item $index', findRichText: true);

({Finder finder, double top}) _visibleHistory(WidgetTester tester) {
  for (var i = 0; i < 24; i++) {
    final finder = _historyItem(i);
    if (finder.evaluate().isEmpty) continue;
    final rect = tester.getRect(finder.first);
    if (rect.top > 90 && rect.bottom < 800) {
      return (finder: finder, top: rect.top);
    }
  }
  throw TestFailure('no history item visible');
}

Future<({Finder finder, double top})> _prepare(WidgetTester tester) async {
  final field = find.byKey(const Key('composer-field'));
  await tester.tap(field);
  await tester.enterText(field, 'Swipe draft');
  await tester.pump();
  tester.widget<TextField>(field).controller!.selection = const TextSelection(
    baseOffset: 2,
    extentOffset: 7,
  );
  await tester.pump();
  final timeline = find.descendant(
    of: find.byType(WorkTimeline),
    matching: find.byType(Scrollable),
  );
  await tester.drag(timeline, const Offset(0, 500));
  await tester.pumpAndSettle();
  final anchor = _visibleHistory(tester);
  return anchor;
}

void _expectDraftAndFocus(WidgetTester tester) {
  final field = tester.widget<TextField>(
    find.byKey(const Key('composer-field')),
  );
  expect(field.controller!.text, 'Swipe draft');
  expect(
    field.controller!.selection,
    const TextSelection(baseOffset: 2, extentOffset: 7),
  );
  expect(_focusInComposer(), isTrue);
}

void _expectNoSend(_SwipeWork work) {
  expect(work.commandWrites, 0);
  expect(work.submissionWrites, isFalse);
}

Future<void> _slowDrag(WidgetTester tester, Offset start, double distance) =>
    tester.timedDragFrom(
      start,
      Offset(distance, 0),
      const Duration(seconds: 1),
    );

void main() {
  for (final width in [375.0, 700.0]) {
    appTest(
      '${width.toInt()}px: slow 30% edge back cancels and keeps work',
      (tester) async {
        final (work, container) = await _start(
          tester,
          width: width,
          fromProject: true,
        );
        final before = _location(container);
        final anchor = await _prepare(tester);
        _expectDraftAndFocus(tester);

        final pane = _pane(tester);
        final gesture = await tester.startGesture(_paneEdge(tester));
        const steps = 6;
        for (var i = 0; i < steps; i++) {
          await gesture.moveBy(Offset(pane.width * 0.30 / steps, 0));
          await tester.pump(const Duration(milliseconds: 70));
        }
        final dragged = _pane(tester).left;
        expect(
          dragged,
          greaterThan(pane.left + pane.width * 0.15),
          reason: 'the pane follows the finger before release',
        );
        await tester.pump(const Duration(milliseconds: 120));
        await gesture.up();
        await tester.pumpAndSettle();

        expect(_location(container), before);
        expect(find.byType(WorkConversation), findsOneWidget);
        expect(find.byType(ProjectScreen), findsNothing);
        expect(_pane(tester).left, closeTo(pane.left, 0.5));
        _expectDraftAndFocus(tester);
        expect(tester.getTopLeft(anchor.finder.first).dy, anchor.top);
        _expectNoSend(work);
      },
      variant: _ownEdges,
    );

    appTest(
      '${width.toInt()}px: slow edge back over 40% returns to the project once',
      (tester) async {
        final (work, container) = await _start(
          tester,
          width: width,
          fromProject: true,
        );
        final pane = _pane(tester);
        await _slowDrag(tester, _paneEdge(tester), pane.width * 0.45);
        await tester.pumpAndSettle();

        expect(find.byType(WorkConversation), findsNothing);
        expect(find.byType(ProjectScreen), findsOneWidget);
        final uri = _location(container);
        expect(uri.queryParameters['open'], 'project:m3air:notes');
        expect(uri.queryParameters['from'], isNull);
        // A second back would land on the Work list.
        await tester.pumpAndSettle();
        expect(find.byType(ProjectScreen), findsOneWidget);
        _expectNoSend(work);
      },
      variant: _ownEdges,
    );

    appTest(
      '${width.toInt()}px: control gestures and layers beat the back swipe',
      (tester) async {
        final files = FakeFilesPlatform(
          picks: [
            FilePick(
              files: [
                PickedFile(
                  name: 'note.png',
                  mimeType: 'image/png',
                  bytes: Uint8List.fromList([1, 2, 3]),
                ),
              ],
            ),
          ],
        );
        final (work, container) = await _start(
          tester,
          width: width,
          files: files,
        );
        final before = _location(container);
        final pane = _pane(tester);

        // Vertical scroll from the edge is a scroll, never a back gesture.
        final timeline = find.descendant(
          of: find.byType(WorkTimeline),
          matching: find.byType(Scrollable),
        );
        final position = tester.state<ScrollableState>(timeline).position;
        final scrolledFrom = position.pixels;
        await tester.timedDragFrom(
          _paneEdge(tester, y: 0.4),
          const Offset(0, 260),
          const Duration(milliseconds: 300),
        );
        await tester.pumpAndSettle();
        expect(position.pixels, isNot(scrolledFrom));
        expect(_location(container), before);
        await tester.drag(timeline, const Offset(0, -600));
        await tester.pumpAndSettle();

        // Work attachments are a strip starting at 28 px from the pane edge,
        // outside the 20 px edge band. A 55% horizontal drag over a tile must
        // leave the attachment intact and never navigate.
        await tester.tap(find.byKey(const Key('composer-field')));
        await tester.pump();
        await tester.tap(find.byTooltip('Attach files'));
        await tester.pumpAndSettle();
        final chip = attachmentTile('note.png');
        expect(chip, findsOneWidget);
        final chipRect = tester.getRect(chip);
        expect(
          chipRect.left - pane.left,
          greaterThan(20),
          reason: 'the attachment strip starts outside the edge band',
        );
        await tester.timedDragFrom(
          Offset(chipRect.left + 4, chipRect.center.dy),
          Offset(pane.width * 0.55, 0),
          const Duration(milliseconds: 400),
        );
        await tester.pumpAndSettle();
        expect(attachmentTile('note.png'), findsOneWidget);
        expect(_location(container), before);

        // A long press opens the message menu; Select text enters native
        // selection, and a following near-edge drag extends the selection
        // instead of navigating.
        final target = find.textContaining(
          'Swipe selection target',
          findRichText: true,
        );
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        final textRect = tester.getRect(target.first);
        final selectStart = Offset(textRect.left + 4, textRect.center.dy);
        final press = await tester.startGesture(selectStart);
        await tester.pump(const Duration(milliseconds: 650));
        await press.up();
        await tester.pumpAndSettle();
        expect(find.text('Select text'), findsOneWidget);
        await tester.tap(find.text('Select text'));
        await tester.pumpAndSettle();
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is AdaptiveTextSelectionToolbar ||
                widget is PircTextSelectionToolbar,
          ),
          findsOneWidget,
        );
        await tester.timedDragFrom(
          selectStart,
          Offset(pane.width * 0.55, 0),
          const Duration(milliseconds: 400),
        );
        await tester.pumpAndSettle();
        expect(find.byType(WorkConversation), findsOneWidget);
        expect(_location(container), before);

        // The keyboard consumes back before the page.
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pump();
        final keyboardPane = _pane(tester);
        await tester.timedDragFrom(
          Offset(keyboardPane.left + 8, keyboardPane.top + 80),
          Offset(keyboardPane.width * 0.55, 0),
          const Duration(milliseconds: 400),
        );
        await tester.pumpAndSettle();
        expect(find.byType(WorkConversation), findsOneWidget);
        expect(_location(container), before);
        tester.view.resetViewInsets();
        await tester.pump();

        // An open model sheet blocks the underlying pane's edge swipe. A
        // horizontal swipe over the sheet does not dismiss it; system back
        // closes the sheet first and leaves the conversation URI in place.
        await tester.tap(find.byKey(const Key('model-button')));
        await tester.pumpAndSettle();
        expect(find.text('Thinking'), findsOneWidget);
        final sheetPane = _pane(tester);
        await tester.timedDragFrom(
          Offset(sheetPane.left + 8, sheetPane.top + 80),
          Offset(sheetPane.width * 0.55, 0),
          const Duration(milliseconds: 400),
        );
        await tester.pumpAndSettle();
        expect(find.text('Thinking'), findsOneWidget);
        expect(find.byType(WorkConversation), findsOneWidget);
        expect(_location(container), before);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Thinking'), findsNothing);
        expect(find.byType(WorkConversation), findsOneWidget);
        expect(_location(container), before);
        _expectNoSend(work);
      },
      variant: _ownEdges,
    );
  }

  appTest(
    'a reconnect and rotation mid-drag do not commit a stale back',
    (tester) async {
      final (work, container) = await _start(
        tester,
        width: 700,
        fromProject: true,
      );
      final before = _location(container);
      final pane = _pane(tester);
      final gesture = await tester.startGesture(_paneEdge(tester));
      await gesture.moveBy(Offset(pane.width * 0.25, 0));
      await tester.pump();

      work.gateway.socket('/api/hints')!.serverClose(4400);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      tester.view.physicalSize = const Size(375, 900);
      await tester.pump();
      await gesture.moveBy(Offset(-pane.width * 0.20, 0));
      await tester.pump();
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(find.byType(WorkConversation), findsOneWidget);
      expect(find.byType(ProjectScreen), findsNothing);
      expect(_location(container), before);
      _expectNoSend(work);
    },
    variant: _ownEdges,
  );
}
