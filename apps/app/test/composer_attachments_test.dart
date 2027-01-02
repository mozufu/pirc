import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_app/src/composer/composer_input.dart';
import 'package:pirc_app/src/work/composer/attachments.dart';

import 'support/harness.dart';
import 'support/pictures.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

PendingAttachment _file(
  String id,
  String name,
  String mimeType,
  Uint8List bytes, {
  String? uploadId,
}) => PendingAttachment(
  id: id,
  name: name,
  mimeType: mimeType,
  bytes: bytes,
  uploadId: uploadId,
);

/// The row alone, at the width of a phone.
class _Row {
  _Row(this.attachments, {this.brightness = Brightness.light});

  final List<PendingAttachment> attachments;
  final Brightness brightness;
  final removed = <String>[];

  Future<void> pump(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 812);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_build());
    await decodePictures(tester);
  }

  Widget _build() => MaterialApp(
    theme: appTheme(brightness),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: Scaffold(
      body: StatefulBuilder(
        builder: (context, setState) => Align(
          alignment: Alignment.topLeft,
          child: ComposerAttachmentRow(
            attachments: List.of(attachments),
            onDeleted: (id) => setState(() {
              removed.add(id);
              attachments.removeWhere((a) => a.id == id);
            }),
            onReplaced: (id, next) => setState(() {
              final at = attachments.indexWhere((a) => a.id == id);
              attachments[at] = next;
            }),
          ),
        ),
      ),
    ),
  );
}

Finder _tile(String id) => find.byKey(ValueKey('attachment-$id'));

Finder _remove(String id) => find.byKey(ValueKey('attachment-remove-$id'));

Finder _picture(String id) =>
    find.descendant(of: _tile(id), matching: find.byType(RawImage));

Finder _icon(String id, IconData icon) =>
    find.descendant(of: _tile(id), matching: find.byIcon(icon));

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('pictures show themselves and other files are cards '
        '(${brightness.name})', (tester) async {
      final row = _Row([
        _file('wide', 'wide.png', 'image/png', pngBytes(400, 100)),
        _file('tall', 'tall.png', 'image/png', pngBytes(100, 400)),
        _file('doc', 'notes.pdf', 'application/pdf', Uint8List(2048)),
        _file('bad', 'broken.png', 'image/png', Uint8List(3)),
        _file('back', 'sent.png', 'image/png', Uint8List(0), uploadId: 'u1'),
      ], brightness: brightness);
      await row.pump(tester);

      expect(_picture('wide'), findsOneWidget);
      expect(
        tester.getSize(_tile('wide')),
        const Size(attachmentTileHeight * 1.4, attachmentTileHeight),
      );
      expect(
        tester.getSize(_tile('tall')),
        const Size.square(attachmentTileHeight),
      );
      final shown = tester.widget<Image>(
        find.descendant(of: _tile('wide'), matching: find.byType(Image)),
      );
      expect(shown.fit, BoxFit.cover);

      await tester.ensureVisible(_tile('doc'));
      expect(_picture('doc'), findsNothing);
      expect(_icon('doc', LucideIcons.fileText), findsOneWidget);
      expect(find.text('notes.pdf'), findsOneWidget);
      expect(find.text('2.0 KB'), findsOneWidget);

      await tester.ensureVisible(_tile('bad'));
      expect(_picture('bad'), findsNothing);
      expect(_icon('bad', LucideIcons.fileImage), findsOneWidget);
      expect(find.text('broken.png'), findsOneWidget);

      await tester.ensureVisible(_tile('back'));
      expect(_icon('back', LucideIcons.fileImage), findsOneWidget);
      expect(find.text('sent.png'), findsOneWidget);
      expect(find.text('0 B'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a long name is cut in the middle and keeps its extension', (
    tester,
  ) async {
    const name =
        'quarterly-integration-report-for-the-whole-platform-team-final.pdf';
    final row = _Row([_file('a', name, 'application/pdf', Uint8List(1))]);
    final semantics = tester.ensureSemantics();
    await row.pump(tester);
    final shown = tester.widget<Text>(
      find.descendant(of: _tile('a'), matching: find.textContaining('\u2026')),
    );
    expect(shown.data, startsWith('quarterly'));
    expect(shown.data, endsWith('.pdf'));
    expect(shown.maxLines, 2);
    expect(
      find.bySemanticsLabel(RegExp('^${RegExp.escape(name)}, 1 B')),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('each tile has its own remove button of a full touch target', (
    tester,
  ) async {
    final row = _Row([
      _file('a', 'a.png', 'image/png', pngBytes(64, 64)),
      _file('b', 'b.txt', 'text/plain', Uint8List(1)),
    ]);
    final semantics = tester.ensureSemantics();
    await row.pump(tester);
    for (final id in ['a', 'b']) {
      final target = tester.getRect(_remove(id));
      expect(target.width, greaterThanOrEqualTo(44));
      expect(target.height, greaterThanOrEqualTo(44));
    }
    expect(
      tester.getRect(_remove('a')).overlaps(tester.getRect(_tile('b'))),
      isFalse,
    );
    expect(find.byTooltip('Remove a.png'), findsOneWidget);
    // The corner of the target, away from the circle drawn in it.
    await tester.tapAt(
      tester.getRect(_remove('a')).bottomLeft + const Offset(2, -2),
    );
    await tester.pumpAndSettle();
    expect(row.removed, ['a']);
    semantics.dispose();
  });

  testWidgets('Enter opens the focused picture', (tester) async {
    final row = _Row([_file('a', 'a.png', 'image/png', pngBytes(64, 64))]);
    await row.pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await decodePictures(tester);
    expect(find.byKey(const ValueKey('image-viewer')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('image-viewer')), findsNothing);
    expect(row.removed, isEmpty);
  });

  testWidgets('Delete removes the focused tile', (tester) async {
    final row = _Row([
      _file('a', 'a.txt', 'text/plain', Uint8List(1)),
      _file('b', 'b.txt', 'text/plain', Uint8List(1)),
    ]);
    await row.pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(row.removed, ['a']);
    expect(_tile('a'), findsNothing);
    expect(_tile('b'), findsOneWidget);
  });

  testWidgets('a large picture is decoded at the size of its tile, once', (
    tester,
  ) async {
    final row = _Row([
      _file('a', 'photo.png', 'image/png', pngBytes(2000, 1500)),
    ]);
    await row.pump(tester);
    final image = tester.widget<RawImage>(_picture('a')).image!;
    expect(image.height, lessThanOrEqualTo(attachmentTileHeight + 8));
    expect(image.width, lessThanOrEqualTo(attachmentTileHeight * 1.4 + 1));
    final first = image.clone();
    addTearDown(first.dispose);

    await tester.pumpWidget(row._build());
    await tester.pumpAndSettle();
    expect(
      tester.widget<RawImage>(_picture('a')).image!.isCloneOf(first),
      isTrue,
    );
  });

  test('the decode size covers the tile and never enlarges', () {
    final image = ThumbnailImage(Uint8List(0), const Size(437, 312));
    final photo = image.targetSize(4000, 3000);
    expect((photo.width, photo.height), (437, 328));
    final tall = image.targetSize(1080, 2340);
    expect((tall.width, tall.height), (437, 947));
    final small = image.targetSize(64, 64);
    expect((small.width, small.height), (64, 64));
    final panorama = image.targetSize(20000, 200);
    expect(panorama.width, lessThanOrEqualTo(4 * 437));
  });

  for (final work in [true, false]) {
    // A tall phone, a low one and landscape. In landscape with the keyboard
    // open the app bar and the two rows leave no room for text at 2.
    for (final (size, keyboard, scale) in [
      (const Size(375, 812), 300.0, 2.0),
      (Size(375, work ? 640 : 600), 300.0, 2.0),
      (const Size(812, 375), 150.0, 1.3),
    ]) {
      appTest('${work ? 'Work' : 'a new conversation'} with a picture and a '
          'file stays usable at ${size.width.round()} by '
          '${size.height.round()} with the keyboard and text at $scale', (
        tester,
      ) async {
        final session = FixtureSession('joined-mid-stream.json');
        final gateway = work
            ? WorkFixture().install(session.install())
            : WorkFixture().install();
        gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpApp(
          tester,
          gateway: gateway,
          width: 375,
          height: 812,
          location: work ? '/work?open=s2' : '/work?open=new',
          overrides: [
            filePickerProvider.overrideWithValue(
              () async => AttachmentPick([
                _file('a', 'photo.png', 'image/png', pngBytes(300, 200)),
                _file('b', 'report.pdf', 'application/pdf', Uint8List(9)),
              ]),
            ),
          ],
          reduceMotion: true,
        );
        await tester.tap(find.byTooltip('Attach files'));
        await decodePictures(tester);
        final field = find.byKey(
          Key(work ? 'composer-field' : 'new-conversation-field'),
        );
        await tester.enterText(field, 'one\ntwo\nthree');
        tester.view.physicalSize = size;
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final bottom = size.height - keyboard;
        for (final target in [field, find.byTooltip('Send')]) {
          expect(target.hitTestable(), findsOneWidget);
          expect(tester.getRect(target).bottom, lessThanOrEqualTo(bottom));
        }
        final strip = find.byKey(const ValueKey('composer-attachment-strip'));
        expect(
          tester.getSize(strip).height,
          composerSavesHeight(tester.element(strip))
              ? attachmentShortStripHeight
              : lessThanOrEqualTo(attachmentTileHeight + 12),
        );
        await tester.ensureVisible(_tile('a'));
        await tester.pumpAndSettle();
        expect(_remove('a').hitTestable(), findsOneWidget);
        await tester.tap(_remove('a'));
        await tester.pumpAndSettle();
        expect(_tile('a'), findsNothing);
        expect(_tile('b'), findsOneWidget);
      });
    }
  }
}
