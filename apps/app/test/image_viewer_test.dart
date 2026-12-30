import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/work/composer/attachments.dart';
import 'package:pirc_app/src/work/timeline.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';
import 'support/pictures.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

final _viewer = find.byKey(const ValueKey('image-viewer'));

Finder _in(Finder matching) => find.descendant(of: _viewer, matching: matching);

PendingAttachment _picture(String name) => PendingAttachment(
  id: name,
  name: name,
  mimeType: 'image/png',
  bytes: pngBytes(300, 200),
);

Finder _tile(String name) => find.byKey(ValueKey('attachment-$name'));

/// Opens Work or a new conversation with two pictures, a file between them and
/// a draft.
Future<Finder> _open(
  WidgetTester tester, {
  required bool work,
  ThemeMode mode = ThemeMode.light,
  double width = 375,
}) async {
  final session = FixtureSession('joined-mid-stream.json');
  final gateway = work
      ? WorkFixture().install(session.install())
      : WorkFixture().install();
  gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: 812,
    location: work ? '/work?open=s2' : '/work?open=new',
    overrides: [
      filePickerProvider.overrideWithValue(
        () async => AttachmentPick([
          _picture('one.png'),
          PendingAttachment(
            id: 'notes.txt',
            name: 'notes.txt',
            mimeType: 'text/plain',
            bytes: Uint8List(4),
          ),
          _picture('two.png'),
        ]),
      ),
    ],
    reduceMotion: true,
  );
  container.read(themeModeProvider.notifier).select(mode);
  await tester.pumpAndSettle();
  final field = find.byKey(
    Key(work ? 'composer-field' : 'new-conversation-field'),
  );
  await tester.tap(field);
  await tester.enterText(field, 'Look at these');
  await tester.tap(find.byTooltip('Attach files'));
  await decodePictures(tester);
  // The strip is at its end; the first tile is off screen on a phone.
  await tester.ensureVisible(_tile('one.png'));
  await tester.pumpAndSettle();
  return field;
}

void _expectComposerKept(WidgetTester tester, Finder field) {
  final editable = tester.widget<EditableText>(
    find.descendant(of: field, matching: find.byType(EditableText)),
  );
  expect(editable.controller.text, 'Look at these');
  expect(editable.focusNode.hasFocus, isTrue);
}

/// Taps a tile left of its remove button.
Future<void> _tapPicture(WidgetTester tester, String name) async {
  await tester.tapAt(
    tester.getRect(_tile(name)).centerLeft + const Offset(8, 0),
  );
  await decodePictures(tester);
}

void main() {
  for (final work in [true, false]) {
    appTest('${work ? 'Work' : 'a new conversation'} opens a picture on the '
        'whole screen and comes back with the draft and focus', (tester) async {
      final field = await _open(tester, work: work);
      await _tapPicture(tester, 'one.png');
      expect(_viewer, findsOneWidget);
      expect(tester.getSize(_viewer), const Size(375, 812));
      expect(_in(find.text('one.png')), findsOneWidget);
      // The file between the two is not a picture.
      expect(_in(find.text('1 / 2')), findsOneWidget);

      await tester.drag(_in(find.byType(PageView)), const Offset(-300, 0));
      await decodePictures(tester);
      expect(_in(find.text('two.png')), findsOneWidget);
      expect(_in(find.text('2 / 2')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(_in(find.text('1 / 2')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(_in(find.text('2 / 2')), findsOneWidget);

      await tester.tap(_in(find.byTooltip('Close')));
      await tester.pumpAndSettle();
      expect(_viewer, findsNothing);
      _expectComposerKept(tester, field);

      for (final leave in [
        () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
        () => tester.binding.handlePopRoute(),
      ]) {
        await _tapPicture(tester, 'one.png');
        expect(_viewer, findsOneWidget);
        await leave();
        await tester.pumpAndSettle();
        expect(_viewer, findsNothing);
        _expectComposerKept(tester, field);
      }
    });

    appTest('Remove in the viewer of ${work ? 'Work' : 'a new conversation'} '
        'takes pictures away one by one', (tester) async {
      final field = await _open(tester, work: work);
      await _tapPicture(tester, 'one.png');
      await tester.tap(_in(find.byTooltip('Remove')));
      await decodePictures(tester);
      expect(_viewer, findsOneWidget);
      expect(_in(find.text('two.png')), findsOneWidget);
      expect(_in(find.textContaining('/')), findsNothing);
      await tester.tap(_in(find.byTooltip('Remove')));
      await tester.pumpAndSettle();
      expect(_viewer, findsNothing);
      expect(_tile('one.png'), findsNothing);
      expect(_tile('two.png'), findsNothing);
      expect(_tile('notes.txt'), findsOneWidget);
      _expectComposerKept(tester, field);
    });
  }

  appTest('a file card has nothing to open', (tester) async {
    await _open(tester, work: true);
    final semantics = tester.ensureSemantics();
    await tester.ensureVisible(_tile('notes.txt'));
    await tester.pumpAndSettle();
    await tester.tapAt(
      tester.getRect(_tile('notes.txt')).bottomLeft + const Offset(20, -20),
    );
    await tester.pumpAndSettle();
    expect(_viewer, findsNothing);
    expect(
      tester.getSemantics(find.bySemanticsLabel('notes.txt, 4 B')),
      isNot(isSemantics(hasTapAction: true)),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('two.png')),
      isSemantics(hasTapAction: true, isButton: true, isImage: true),
    );
    semantics.dispose();
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    appTest('the viewer is dark in the ${mode.name} theme and zooms on two '
        'taps', (tester) async {
      await _open(tester, work: true, mode: mode);
      await _tapPicture(tester, 'one.png');
      final scaffold = tester.widget<Scaffold>(_viewer);
      expect(scaffold.backgroundColor, pircDarkColors['surface.page']);
      final view = _in(find.byType(InteractiveViewer));
      TransformationController zoom() =>
          tester.widget<InteractiveViewer>(view).transformationController!;
      Future<void> twice() async {
        await tester.tap(view);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tap(view);
        await tester.pumpAndSettle();
      }

      await twice();
      expect(zoom().value.getMaxScaleOnAxis(), 2.5);
      // Zoomed, a drag moves the picture and keeps the page.
      await tester.drag(view, const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(_in(find.text('1 / 2')), findsOneWidget);
      await twice();
      expect(zoom().value.getMaxScaleOnAxis(), 1);
    });
  }

  appTest('the images of a message open together, without Remove', (
    tester,
  ) async {
    final session = FixtureSession('joined-mid-stream.json');
    (session.snapshot['history']! as List).add({
      'role': 'assistant',
      'content': [
        for (final width in [200, 300])
          {
            'type': 'image',
            'mimeType': 'image/png',
            'data': base64Encode(pngBytes(width, 160)),
          },
      ],
      'timestamp': 1500,
    });
    await pumpApp(
      tester,
      gateway: session.install(),
      location: '/work?open=s2',
      height: 3000,
      reduceMotion: true,
    );
    await decodePictures(tester);
    final images = find.descendant(
      of: find.byType(InlineImages),
      matching: find.byType(Image),
    );
    await tester.ensureVisible(images.last);
    await tester.pumpAndSettle();
    await tester.tap(images.last);
    await decodePictures(tester);
    expect(_viewer, findsOneWidget);
    expect(_in(find.text('Image')), findsOneWidget);
    expect(_in(find.text('2 / 2')), findsOneWidget);
    expect(_in(find.byTooltip('Remove')), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_viewer, findsNothing);
  });
}
