import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/document_frame.dart';

import 'support/document_frame_fake.dart';

/// Safety regression (never tagged): the host of the sandboxed frame for agent
/// HTML. What the frame's page says is what a hostile document can say, so only
/// a height it clamps and paces reaches the app. The browser's side is tested in
/// web_document_frame_test.dart (Chrome) and scripts/e2e/web-bundle.mjs.
void main() {
  const html = '<p>document</p>';

  double height(WidgetTester tester) =>
      tester.getSize(find.byKey(const ValueKey('fake-document-frame'))).height;

  Future<FakeDocumentFrame> pump(
    WidgetTester tester, {
    String document = html,
    FakeDocumentFrames? frames,
  }) async {
    final made = frames ?? FakeDocumentFrames();
    await pumpDocumentPage(
      tester,
      frames: made,
      body: DocumentFrameView(html: document),
    );
    return made.frames.last;
  }

  /// Past the pause between two heights.
  Future<void> rest(WidgetTester tester) =>
      tester.pump(DocumentFrameView.resizeInterval * 2);

  testWidgets('the document is given once, when the page asks', (tester) async {
    final frame = await pump(tester);
    expect(frame.label, 'Document');
    expect(frame.sent, isEmpty);
    expect(find.bySemanticsLabel('Loading document…'), findsOneWidget);
    frame.page.ready();
    // Said again, as a document or a reload of the page can.
    frame.page.ready();
    await tester.pump();
    frame.page.ready();
    expect(frame.sent, [html]);
    expect(find.bySemanticsLabel('Loading document…'), findsNothing);
  });

  testWidgets('it has all the room until the document tells its height', (
    tester,
  ) async {
    final frame = await pump(tester);
    expect(height(tester), 600);
    // Before it has the document, no height is one of the document's.
    frame.page.height(100);
    await rest(tester);
    expect(height(tester), 600);
    frame.page.ready();
    await tester.pump();
    frame.page.height(120);
    await tester.pump();
    expect(height(tester), 120);
    expect(tester.getSize(find.byType(DocumentFrameView)).width, 400);
  });

  testWidgets('a height is kept between the least and the room', (
    tester,
  ) async {
    final frame = await pump(tester);
    frame.page.ready();
    await tester.pump();
    for (final (asked, given) in [
      (1e9, 600.0),
      (0.0, DocumentFrameView.minHeight),
      (300.5, 300.5),
      (double.maxFinite, 600.0),
    ]) {
      await rest(tester);
      frame.page.height(asked);
      await tester.pump();
      expect(height(tester), given, reason: '$asked');
    }
  });

  testWidgets('what is no height changes nothing', (tester) async {
    final frame = await pump(tester);
    frame.page.ready();
    await tester.pump();
    frame.page.height(200);
    await rest(tester);
    for (final value in [
      double.nan,
      double.infinity,
      double.negativeInfinity,
      -1.0,
    ]) {
      frame.page.height(value);
      await rest(tester);
      expect(height(tester), 200, reason: '$value');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('a flood of heights resizes at most once an interval', (
    tester,
  ) async {
    final frame = await pump(tester);
    frame.page.ready();
    await tester.pump();
    frame.page.height(100);
    await tester.pump();
    for (var i = 0; i < 1000; i++) {
      frame.page.height(200.0 + i % 100);
    }
    frame.page.height(300);
    await tester.pump();
    expect(height(tester), 100);
    await tester.pump(DocumentFrameView.resizeInterval);
    await tester.pump();
    // The last one asked for, none of those between.
    expect(height(tester), 300);
    frame.page.height(400);
    await tester.pump();
    expect(height(tester), 300);
    await tester.pump(DocumentFrameView.resizeInterval);
    await tester.pump();
    expect(height(tester), 400);
  });

  testWidgets('a refusal is said in words and ends the frame', (tester) async {
    final frame = await pump(tester);
    frame.page.refused();
    await tester.pump();
    expect(
      find.byKey(const ValueKey('document-frame-refused')),
      findsOneWidget,
    );
    expect(frame.disposed, isTrue);
    // Nothing said afterwards counts.
    frame.page.ready();
    frame.page.height(100);
    await tester.pump(DocumentFrameView.loadLimit);
    expect(frame.sent, isEmpty);
    expect(
      find.byKey(const ValueKey('document-frame-refused')),
      findsOneWidget,
    );
  });

  testWidgets('a refusal after the document was given changes nothing', (
    tester,
  ) async {
    final frame = await pump(tester);
    frame.page.ready();
    frame.page.refused();
    await tester.pump();
    expect(find.byKey(const ValueKey('document-frame-refused')), findsNothing);
    expect(frame.disposed, isFalse);
  });

  testWidgets('a page that loads and says nothing is not available', (
    tester,
  ) async {
    final frame = await pump(tester);
    frame.page.loaded();
    await tester.pump(
      DocumentFrameView.answerLimit - const Duration(milliseconds: 1),
    );
    expect(frame.disposed, isFalse);
    // A second load does not start the wait again.
    frame.page.loaded();
    await tester.pump(const Duration(milliseconds: 1));
    expect(
      find.byKey(const ValueKey('document-frame-unavailable')),
      findsOneWidget,
    );
    expect(frame.disposed, isTrue);
  });

  testWidgets('a page that never loads is not available either', (
    tester,
  ) async {
    final frame = await pump(tester);
    await tester.pump(DocumentFrameView.loadLimit);
    expect(
      find.byKey(const ValueKey('document-frame-unavailable')),
      findsOneWidget,
    );
    expect(frame.disposed, isTrue);
  });

  testWidgets('another document gets another frame', (tester) async {
    final frames = FakeDocumentFrames();
    final first = await pump(tester, frames: frames);
    first.page.ready();
    await tester.pump();
    first.page.height(100);
    await tester.pump();
    final second = await pump(tester, frames: frames, document: '<p>next</p>');
    expect(frames.frames, hasLength(2));
    expect(first.disposed, isTrue);
    expect(height(tester), 600);
    second.page.ready();
    expect(second.sent, ['<p>next</p>']);
    // The same document keeps its frame.
    await pump(tester, frames: frames, document: '<p>next</p>');
    expect(frames.frames, hasLength(2));
  });

  testWidgets('taking the widget away ends the frame', (tester) async {
    final frame = await pump(tester);
    frame.page.ready();
    await tester.pumpWidget(const SizedBox());
    expect(frame.disposed, isTrue);
    frame.page.height(100);
    frame.page.ready();
    await tester.pump(DocumentFrameView.loadLimit);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a dialog or a menu over the frame takes its pointer away', (
    tester,
  ) async {
    final frame = await pump(tester);
    frame.page.ready();
    await tester.pumpAndSettle();
    // The page's own first frames may ignore the pointer for a moment.
    expect(frame.covered.lastOrNull ?? false, isFalse);

    final context = tester.element(find.byType(DocumentFrameView));
    for (final open in [
      () => showDialog<void>(
        context: context,
        builder: (context) => const AlertDialog(content: Text('over')),
      ),
      () => showMenu<int>(
        context: context,
        position: const RelativeRect.fromLTRB(10, 10, 10, 10),
        items: const [PopupMenuItem(value: 1, child: Text('over'))],
      ),
      () => showModalBottomSheet<void>(
        context: context,
        builder: (context) => const Text('over'),
      ),
    ]) {
      frame.covered.clear();
      open();
      await tester.pumpAndSettle();
      expect(frame.covered, [true]);
      Navigator.of(context).pop();
      await tester.pumpAndSettle();
      expect(frame.covered, [true, false]);
    }
  });

  testWidgets('so does a message of the app over a part of it, only there', (
    tester,
  ) async {
    final frame = await pump(tester);
    frame.page.ready();
    await tester.pumpAndSettle();
    frame.page.height(300);
    await tester.pumpAndSettle(DocumentFrameView.resizeInterval);
    frame.covered.clear();
    final overlay = Overlay.of(tester.element(find.byType(DocumentFrameView)));
    OverlayEntry message(double top) => OverlayEntry(
      builder: (context) => Positioned(
        left: 0,
        right: 0,
        top: top,
        height: 40,
        child: const Material(child: Text('saved')),
      ),
    );

    // Below the frame, which ends at 300.
    final below = message(400);
    overlay.insert(below);
    await tester.pumpAndSettle();
    expect(frame.covered, isEmpty);

    final over = message(280);
    overlay.insert(over);
    await tester.pumpAndSettle();
    expect(frame.covered, [true]);
    over.remove();
    over.dispose();
    await tester.pumpAndSettle();
    expect(frame.covered, [true, false]);
    below.remove();
    below.dispose();
  });

  testWidgets('a pointer on the app takes the keyboard back', (tester) async {
    final frames = FakeDocumentFrames();
    await pumpDocumentPage(
      tester,
      frames: frames,
      body: const Column(
        children: [
          SizedBox(height: 300, child: DocumentFrameView(html: html)),
          Text('beside'),
        ],
      ),
    );
    final frame = frames.frames.single;
    frame.page.ready();
    await tester.pump();
    expect(frame.releases, 0);
    await tester.tap(find.text('beside'));
    expect(frame.releases, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.tapAt(const Offset(10, 10));
    expect(frame.releases, 1);
  });

  testWidgets('Tab reaches the frame and goes on past it either way', (
    tester,
  ) async {
    final frames = FakeDocumentFrames();
    final before = FocusNode(), after = FocusNode();
    addTearDown(before.dispose);
    addTearDown(after.dispose);
    await pumpDocumentPage(
      tester,
      frames: frames,
      body: Column(
        children: [
          TextButton(
            focusNode: before,
            onPressed: () {},
            child: const Text('before'),
          ),
          const SizedBox(height: 300, child: DocumentFrameView(html: html)),
          TextButton(
            focusNode: after,
            onPressed: () {},
            child: const Text('after'),
          ),
        ],
      ),
    );
    final frame = frames.frames.single;
    frame.page.ready();
    await tester.pump();
    const ring = ValueKey('document-frame-focus');
    Future<void> settle() async {
      // A move past the frame waits for a turn of the event loop.
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
    }

    Future<void> tab() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await settle();
    }

    await tab();
    expect(before.hasPrimaryFocus, isTrue);
    expect(frame.focuses, 0);
    expect(find.byKey(ring), findsNothing);
    await tab();
    expect(frame.focuses, 1);
    expect(find.byKey(ring), findsOneWidget);

    // Out of the document's end, and out of its start.
    frame.page.left(forward: true);
    await settle();
    expect(after.hasPrimaryFocus, isTrue);
    expect(find.byKey(ring), findsNothing);
    frame.page.left(forward: false);
    await settle();
    expect(before.hasPrimaryFocus, isTrue);
    // Neither took the keyboard back into the document.
    expect(frame.focuses, 1);

    // Nor does a focus that no Tab brought.
    tester
        .widget<Focus>(
          find
              .descendant(
                of: find.byType(DocumentFrameView),
                matching: find.byWidgetPredicate(
                  (widget) => widget is Focus && widget.focusNode != null,
                ),
              )
              .first,
        )
        .focusNode!
        .requestFocus();
    await settle();
    expect(frame.focuses, 1);
    expect(find.byKey(ring), findsNothing);

    // A pointer on the app ends the ring.
    before.requestFocus();
    await settle();
    await tab();
    expect(find.byKey(ring), findsOneWidget);
    await tester.tap(find.text('after'));
    await settle();
    expect(find.byKey(ring), findsNothing);
  });

  testWidgets('without a browser there is no frame', (tester) async {
    await pumpDocumentPage(
      tester,
      frames: null,
      body: const DocumentFrameView(html: html),
    );
    expect(
      find.byKey(const ValueKey('document-frame-unavailable')),
      findsOneWidget,
    );
  });
}
