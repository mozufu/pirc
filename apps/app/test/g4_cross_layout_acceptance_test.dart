import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/chat_list_screen.dart';
import 'package:pirc_app/src/chat/pot_conversation_screen.dart';
import 'package:pirc_app/src/chat/pot_profile_screen.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/work/panels/files_panel.dart';
import 'package:pirc_app/src/work/panels/panel_container.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

const _chat = '/chat?open=pot%3Ap-butler';
const _profile = '/chat?open=pot%3Ap-butler&side=profile';

/// Every width in the G4 layout matrix, including both sides of the three
/// breakpoints and the round trip back to the start.
const _roundTripWidths = [
  1300.0,
  1200.0,
  1199.0,
  1000.0,
  900.0,
  899.0,
  700.0,
  600.0,
  599.0,
  375.0,
  599.0,
  600.0,
  700.0,
  899.0,
  900.0,
  1000.0,
  1199.0,
  1200.0,
  1300.0,
];

const _baseFiles = {
  'path': '',
  'entries': [
    {'name': 'lib', 'kind': 'dir'},
    {'name': 'README.md', 'kind': 'file', 'size': 12},
  ],
  'truncated': false,
};

List<Map<String, Object?>> _extraMessages(int count) => [
  for (var i = 0; i < count; i++)
    messageJson(
      8 + i,
      'Older message $i with enough words to wrap at narrow widths.',
      authorKind: i.isEven ? 'pot' : 'user',
      authorId: i.isEven ? 'p-butler' : null,
      createdAt: at(10, 34) + (i + 1) * 1000,
      threadId: 't-butler',
    ),
];

Uri _uri(ProviderContainer container) =>
    container.read(routerProvider).routeInformationProvider.value.uri;

String _path(ProviderContainer container) =>
    container.read(routerProvider).state.uri.path;

int _rootPageCount(WidgetTester tester) =>
    tester.widgetList<Navigator>(find.byType(Navigator)).first.pages.length;

ScrollableState _scrollable(WidgetTester tester, Key key) {
  final finder = find.descendant(
    of: find.byKey(key, skipOffstage: false),
    matching: find.byType(Scrollable, skipOffstage: false),
    skipOffstage: false,
  );
  expect(finder, findsWidgets, reason: 'scrollable for $key');
  return tester.state<ScrollableState>(finder.first);
}

Future<void> _resize(
  WidgetTester tester,
  double width, {
  double height = 560,
}) async {
  tester.view.physicalSize = Size(width, height);
  await tester.pumpAndSettle();
}

bool _fieldHasFocus(WidgetTester tester, Key key) {
  final editable = find.descendant(
    of: find.byKey(key, skipOffstage: false),
    matching: find.byType(EditableText, skipOffstage: false),
    skipOffstage: false,
  );
  if (editable.evaluate().isEmpty) return false;
  return tester.widget<EditableText>(editable.first).focusNode.hasFocus;
}

void _installFiles(FakeGateway gateway, int extraFiles) {
  gateway.routes.add((request) {
    if (request.path != '/api/sessions/s2/files') return null;
    if (request.query['path'] == 'lib') {
      return reply(200, {
        'path': 'lib',
        'entries': [
          {'name': 'main.dart', 'kind': 'file', 'size': 20},
          for (var i = 0; i < extraFiles; i++)
            {'name': 'lib-$i.txt', 'kind': 'file', 'size': 20},
        ],
        'truncated': false,
      });
    }
    return reply(200, {
      ..._baseFiles,
      'entries': [
        {'name': 'lib', 'kind': 'dir'},
        {'name': 'README.md', 'kind': 'file', 'size': 12},
        for (var i = 0; i < extraFiles; i++)
          {'name': 'note-$i.txt', 'kind': 'file', 'size': 12},
      ],
    });
  });
  gateway.routes.add((request) {
    if (request.path != '/api/sessions/s2/files/content') return null;
    return reply(200, {
      'path': request.query['path'],
      'size': 20,
      'binary': false,
      'truncated': false,
      'content': 'void main() {}',
    });
  });
}

class _PaintCounters {
  final builds = <String, int>{};
  final paints = <String, int>{};
  bool attached = false;

  void attach() {
    attached = true;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      final name = element.widget.runtimeType.toString();
      builds[name] = (builds[name] ?? 0) + 1;
    };
    debugOnProfilePaint = (renderObject) {
      final name = renderObject.runtimeType.toString();
      paints[name] = (paints[name] ?? 0) + 1;
    };
  }

  void clear() {
    builds.clear();
    paints.clear();
  }

  void detach() {
    if (!attached) return;
    attached = false;
    debugOnRebuildDirtyWidget = null;
    debugOnProfilePaint = null;
  }
}

void main() {
  test('G4 widths split at 599/600, 899/900 and 1199/1200', () {
    expect(PircLayout.forWidth(375), PircLayout.compact);
    expect(PircLayout.forWidth(599), PircLayout.compact);
    expect(PircLayout.forWidth(600), PircLayout.portrait);
    expect(PircLayout.forWidth(700), PircLayout.portrait);
    expect(PircLayout.forWidth(899), PircLayout.portrait);
    expect(PircLayout.forWidth(900), PircLayout.landscape);
    expect(PircLayout.forWidth(1000), PircLayout.landscape);
    expect(PircLayout.forWidth(1199), PircLayout.landscape);
    expect(PircLayout.forWidth(1200), PircLayout.desktop);
    expect(PircLayout.forWidth(1300), PircLayout.desktop);
  });

  appTest(
    'chat profile round-trips every layout boundary with draft, selection, '
    'reading anchor, side scroll and route intact',
    (tester) async {
      final fixture = PotProfileFixture();
      // No live avatar ticker while the widths change.
      for (final pot in fixture.pots) {
        pot['status'] = 'idle';
        pot['needsYou'] = 0;
      }
      fixture.messages.addAll(_extraMessages(30));
      final gateway = fixture.install();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 1300,
        height: 560,
        location: _chat,
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );

      const composerKey = ValueKey('thread-composer-field');
      const draft = 'Keep this draft across layouts';
      const selection = TextSelection(baseOffset: 5, extentOffset: 9);
      final composer = find.byKey(composerKey);
      await tester.enterText(composer, draft);
      await tester.pump();
      tester.widget<TextField>(composer).controller!.selection = selection;
      await tester.pump();

      await tester.drag(
        find.byKey(const ValueKey('thread-list')),
        const Offset(0, 300),
      );
      await tester.pumpAndSettle();
      final threadPixels = _scrollable(
        tester,
        const ValueKey('thread-list'),
      ).position.pixels;
      expect(threadPixels, greaterThan(0));

      await tester.tap(find.byKey(const ValueKey('thread-header')));
      await tester.pumpAndSettle();
      expect(_uri(container).toString(), _profile);
      expect(find.byType(PotProfileScreen), findsOneWidget);
      await tester.drag(
        find.byKey(const ValueKey('profile-scroll')),
        const Offset(0, -160),
      );
      await tester.pumpAndSettle();
      final sidePixels = _scrollable(
        tester,
        const ValueKey('profile-scroll'),
      ).position.pixels;
      expect(sidePixels, greaterThan(0));
      final pagesBefore = _rootPageCount(tester);
      expect(pagesBefore, 1);

      for (final width in _roundTripWidths) {
        final reason = 'width $width';
        await _resize(tester, width, height: 560);
        expect(tester.takeException(), isNull, reason: reason);
        expect(_uri(container).toString(), _profile, reason: '$reason route');
        expect(
          _rootPageCount(tester),
          pagesBefore,
          reason: '$reason route count',
        );
        expect(
          tester
              .widget<AdaptiveScaffold>(find.byType(AdaptiveScaffold))
              .selectedIndex,
          AppTab.chat.index,
          reason: '$reason tab',
        );

        final layout = PircLayout.forWidth(width);
        expect(
          find.byType(NavigationBar),
          layout == PircLayout.compact ? findsOneWidget : findsNothing,
          reason: '$reason bottom bar',
        );
        expect(
          find.byType(ChatListScreen),
          layout == PircLayout.landscape || layout == PircLayout.desktop
              ? findsOneWidget
              : findsNothing,
          reason: '$reason persistent list',
        );
        expect(
          find.byType(PotProfileScreen),
          findsOneWidget,
          reason: '$reason profile pane',
        );

        if (layout == PircLayout.compact) {
          expect(
            find.byKey(PircSideKeys.panel),
            findsNothing,
            reason: '$reason full-page profile has no 440 panel',
          );
          expect(find.byKey(PircSideKeys.scrim), findsNothing, reason: reason);
        } else if (layout == PircLayout.portrait) {
          final panel = tester.getRect(find.byKey(PircSideKeys.panel));
          expect(panel.width, closeTo(440, 0.5), reason: '$reason panel width');
          expect(
            panel.right,
            closeTo(width, 0.5),
            reason: '$reason panel edge',
          );
          expect(
            find.byKey(PircSideKeys.scrim),
            findsOneWidget,
            reason: reason,
          );
        } else if (layout == PircLayout.landscape) {
          expect(find.byKey(PircSideKeys.panel), findsNothing, reason: reason);
          expect(
            find.byType(PotConversationScreen),
            findsNothing,
            reason: '$reason profile replaces conversation',
          );
        } else {
          expect(find.byKey(PircSideKeys.panel), findsNothing, reason: reason);
          expect(
            find.byType(PotConversationScreen),
            findsOneWidget,
            reason: '$reason conversation beside right column',
          );
          final side = tester.getRect(find.byType(PotProfileScreen));
          expect(side.width, closeTo(400, 0.5), reason: '$reason right width');
          expect(side.right, closeTo(width, 0.5), reason: '$reason right edge');
        }

        final field = tester.widget<TextField>(
          find.byKey(composerKey, skipOffstage: false),
        );
        expect(field.controller!.text, draft, reason: '$reason draft');
        expect(
          field.controller!.selection,
          selection,
          reason: '$reason selection',
        );
        expect(
          _scrollable(tester, const ValueKey('thread-list')).position.pixels,
          closeTo(threadPixels, 0.5),
          reason: '$reason thread scroll',
        );
        expect(
          _scrollable(tester, const ValueKey('profile-scroll')).position.pixels,
          closeTo(sidePixels, 0.5),
          reason: '$reason profile scroll',
        );
      }

      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
      final counters = _PaintCounters()..attach();
      addTearDown(counters.detach);
      try {
        counters.clear();
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(counters.builds, isEmpty, reason: 'resting page rebuilds');
        expect(counters.paints, isEmpty, reason: 'resting or hidden repaint');
        expect(tester.binding.transientCallbackCount, 0);
        expect(tester.binding.hasScheduledFrame, isFalse);
      } finally {
        counters.detach();
      }
    },
  );

  appTest('work panel round-trips every layout boundary with folder, listing '
      'scroll, open file, composer draft and route intact', (tester) async {
    final session = FixtureSession('joined-mid-stream.json');
    final gateway = session.install();
    _installFiles(gateway, 40);
    final container = await pumpApp(
      tester,
      gateway: gateway,
      width: 1300,
      height: 600,
      location: '/work?open=s2&side=panel:files',
      reduceMotion: true,
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );

    expect(find.byType(PanelContainer), findsOneWidget);
    expect(tester.getSize(find.byType(PanelContainer)).width, closeTo(400, 1));
    const composerKey = Key('composer-field');
    final composer = find.byKey(composerKey);
    await tester.enterText(composer, 'Keep the work draft');
    await tester.pump();
    tester.widget<TextField>(composer).controller!.selection =
        const TextSelection(baseOffset: 2, extentOffset: 6);
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();

    await tester.tap(find.text('lib'));
    await tester.pumpAndSettle();
    expect(find.text('/ lib'), findsOneWidget);
    final listing = find.descendant(
      of: find.byType(FilesPanel),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      ),
    );
    expect(listing, findsOneWidget);
    await tester.drag(listing, const Offset(0, -240));
    await tester.pumpAndSettle();
    final listingState = tester.state<ScrollableState>(listing);
    final listingPixels = listingState.position.pixels;
    expect(listingPixels, greaterThan(0));
    final pagesBefore = _rootPageCount(tester);
    expect(_uri(container).queryParameters, {
      'open': 's2',
      'side': 'panel:files',
    });

    for (final width in _roundTripWidths) {
      final reason = 'width $width';
      await _resize(tester, width, height: 600);
      expect(tester.takeException(), isNull, reason: reason);
      expect(_uri(container).queryParameters, {
        'open': 's2',
        'side': 'panel:files',
      }, reason: '$reason route');
      expect(
        _rootPageCount(tester),
        pagesBefore,
        reason: '$reason route count',
      );
      expect(find.text('/ lib'), findsOneWidget, reason: '$reason folder');
      expect(find.byType(PanelContainer), findsOneWidget, reason: reason);
      expect(
        identical(tester.state<ScrollableState>(listing), listingState),
        isTrue,
        reason: '$reason listing element',
      );
      expect(
        listingState.position.pixels,
        closeTo(listingPixels, 0.5),
        reason: '$reason listing scroll',
      );

      final scaffold = tester.widget<AdaptiveScaffold>(
        find.byType(AdaptiveScaffold),
      );
      final layout = PircLayout.forWidth(width);
      if (layout == PircLayout.compact) {
        expect(
          tester.getSize(find.byType(PanelContainer)).width,
          closeTo(width, 1),
          reason: '$reason full-page panel at compact width',
        );
        expect(scaffold.sideFullPage, isTrue, reason: reason);
        expect(find.byKey(PircSideKeys.scrim), findsNothing, reason: reason);
      } else if (layout == PircLayout.portrait) {
        expect(
          tester.getSize(find.byType(PanelContainer)).width,
          closeTo(width - 77, 1),
          reason: '$reason portrait full-page panel beside the rail',
        );
        expect(scaffold.sideFullPage, isTrue, reason: reason);
        expect(find.byKey(PircSideKeys.scrim), findsNothing, reason: reason);
        expect(find.byKey(PircSideKeys.barrier), findsNothing, reason: reason);
      } else if (layout == PircLayout.landscape) {
        final panel = tester.getRect(find.byType(PanelContainer));
        expect(panel.width, closeTo(width - 398, 1), reason: reason);
        expect(panel.right, closeTo(width, 1), reason: reason);
        expect(find.byKey(PircSideKeys.scrim), findsNothing, reason: reason);
        expect(find.byKey(PircSideKeys.barrier), findsNothing, reason: reason);
      } else {
        final panel = tester.getRect(find.byType(PanelContainer));
        expect(panel.width, closeTo(400, 1), reason: reason);
        expect(panel.right, closeTo(width, 1), reason: reason);
        expect(find.byKey(PircSideKeys.scrim), findsNothing, reason: reason);
        expect(find.byKey(PircSideKeys.barrier), findsNothing, reason: reason);
      }
      final field = tester.widget<TextField>(
        find.byKey(composerKey, skipOffstage: false),
      );
      expect(
        field.controller!.text,
        'Keep the work draft',
        reason: '$reason composer draft',
      );
      expect(
        field.controller!.selection,
        const TextSelection(baseOffset: 2, extentOffset: 6),
        reason: '$reason composer selection',
      );
    }

    // Open a file and repeat the boundary round trip with its content,
    // path and route kept.
    await _resize(tester, 1300, height: 600);
    await tester.drag(listing, const Offset(0, 400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('main.dart'));
    await tester.pumpAndSettle();
    expect(find.text('void main() {}'), findsOneWidget);
    expect(find.text('/ lib'), findsOneWidget);
    for (final width in _roundTripWidths) {
      final reason = 'open file width $width';
      await _resize(tester, width, height: 600);
      expect(tester.takeException(), isNull, reason: reason);
      expect(_uri(container).queryParameters, {
        'open': 's2',
        'side': 'panel:files',
      }, reason: '$reason route');
      expect(find.text('/ lib'), findsOneWidget, reason: '$reason path');
      expect(
        find.text('void main() {}'),
        findsOneWidget,
        reason: '$reason content',
      );
    }

    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  appTest('settings push round-trips layout boundaries keeping the open page, '
      'covered draft and pop destination', (tester) async {
    final gateway = FakeGateway();
    gateway.json['GET /api/device'] = (_) => {
      'device': {
        'id': 'd1',
        'name': 'Pixel 9',
        'createdAt': 1000,
        'expiresAt': 2000,
        'lastUsedAt': 1500,
      },
    };
    final container = await pumpApp(
      tester,
      gateway: gateway,
      width: 899,
      height: 700,
      location: '/settings/device',
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.motion: 'reduced',
        },
      ),
    );
    final field = find.byKey(const Key('this-device-name'));
    await tester.enterText(field, 'Boundary draft');
    await tester.pump();
    expect(tester.widget<TextField>(field).controller!.text, 'Boundary draft');

    final router = container.read(routerProvider);
    unawaited(router.push('/settings/general'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(_path(container), '/settings/general');
    final pagesBefore = _rootPageCount(tester);
    expect(pagesBefore, 2);

    for (final width in _roundTripWidths) {
      final reason = 'width $width';
      tester.view.physicalSize = Size(width, 700);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: reason);
      expect(_path(container), '/settings/general', reason: '$reason route');
      expect(
        _rootPageCount(tester),
        pagesBefore,
        reason: '$reason route count',
      );
      expect(find.text('Language'), findsOneWidget, reason: reason);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const Key('this-device-name'), skipOffstage: false),
            )
            .controller!
            .text,
        'Boundary draft',
        reason: '$reason covered field draft',
      );
    }

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(_path(container), '/settings/device');
    expect(_rootPageCount(tester), 1);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('this-device-name')))
          .controller!
          .text,
      'Boundary draft',
    );
    expect(
      _fieldHasFocus(tester, const Key('this-device-name')),
      isTrue,
      reason: 'focus returns to the covered device-name field',
    );
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
