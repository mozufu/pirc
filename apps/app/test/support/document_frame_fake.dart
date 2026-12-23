import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/document_frame.dart';
import 'package:pirc_app/src/render_bridge.dart';

/// Stands in for the browser's frames: what was made and what each was told.
class FakeDocumentFrames implements DocumentFrames {
  final frames = <FakeDocumentFrame>[];

  @override
  DocumentFrame create({
    required String label,
    required DocumentFrameListener listener,
  }) {
    final frame = FakeDocumentFrame(label, listener);
    frames.add(frame);
    return frame;
  }
}

class FakeDocumentFrame implements DocumentFrame {
  FakeDocumentFrame(this.label, this.page);

  final String label;

  /// What the frame's page tells the app.
  final DocumentFrameListener page;
  final sent = <String>[];
  final covered = <bool>[];
  var releases = 0;
  var focuses = 0;
  var disposed = false;

  /// As the browser's: nothing to see until it has the document, and a focus
  /// node of its own, as a platform view has.
  @override
  Widget build() => Focus(
    child: ColoredBox(
      key: const ValueKey('fake-document-frame'),
      color: sent.isEmpty ? Colors.transparent : Colors.white,
    ),
  );

  @override
  void send(String html) => sent.add(html);

  @override
  void setCovered(bool covered) => this.covered.add(covered);

  @override
  void focus() => focuses++;

  @override
  void releaseFocus() => releases++;

  @override
  void dispose() => disposed = true;
}

/// An app of one page: [body] in a window of [size], with [frames] as the
/// browser's.
Future<void> pumpDocumentPage(
  WidgetTester tester, {
  required Widget body,
  required DocumentFrames? frames,
  Size size = const Size(400, 600),
  ThemeMode mode = ThemeMode.light,
  Locale locale = const Locale('en'),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [documentFramesProvider.overrideWithValue(frames)],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: appTheme(Brightness.light),
        darkTheme: appTheme(Brightness.dark),
        themeMode: mode,
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: body),
      ),
    ),
  );
}
