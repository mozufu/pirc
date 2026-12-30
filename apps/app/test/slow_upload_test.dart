import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/work/composer/attachments.dart';

import 'support/first_send.dart';
import 'support/harness.dart';
import 'support/second_tab_session.dart';

/// 1 Mbit/s, one step a second.
const _rate = 125 * 1000;
const _size = 5 * 1000 * 1000;

final _picker = filePickerProvider.overrideWithValue(
  () async => AttachmentPick([
    PendingAttachment(
      id: 'f1',
      name: 'notes.bin',
      mimeType: 'application/octet-stream',
      bytes: Uint8List(_size),
    ),
  ]),
);

/// Takes [request]'s body at [_rate] before anything answers it.
Route _slow(bool Function(String path) upload) => (request) async {
  if (!upload(request.path)) return null;
  final total = request.bytes!.length;
  for (var sent = _rate; sent < total + _rate; sent += _rate) {
    await Future<void>.delayed(const Duration(seconds: 1));
    request.onProgress?.call(sent < total ? sent : total, total);
  }
  return null;
};

final _emptyPicker = filePickerProvider.overrideWithValue(
  () async => AttachmentPick([
    PendingAttachment(
      id: 'f1',
      name: 'empty.txt',
      mimeType: 'text/plain',
      bytes: Uint8List(0),
    ),
  ]),
);

/// A browser reports the progress of an empty body as 0 of 0.
Route _emptyProgress(void Function() seen) => (request) {
  if (request.bytes == null ||
      !request.path.contains('/uploads') &&
          !request.path.contains('/attachments/')) {
    return null;
  }
  seen();
  request.onProgress?.call(0, 0);
  return null;
};

Future<void> _wait(WidgetTester tester, int seconds) async {
  for (var i = 0; i < seconds; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

void main() {
  appTest('a slow attachment is sent in one attempt and shows progress', (
    tester,
  ) async {
    final s = ControlledSession(tester);
    var uploads = 0;
    s.gateway.routes.insert(
      0,
      _slow((path) {
        final upload = path.endsWith('/uploads');
        if (upload) uploads++;
        return upload;
      }),
    );
    await s.open(overrides: [_picker]);
    await s.type('Hello');
    await tester.tap(find.byTooltip('Attach files'));
    await tester.pumpAndSettle();
    await s.press();

    await _wait(tester, 20);
    expect(find.textContaining('Uploading notes.bin: 5'), findsOneWidget);
    await _wait(tester, 25);
    await tester.pumpAndSettle();

    expect(uploads, 1);
    expect(s.acceptedTexts, ['Hello']);
  });

  appTest('a stored upload is used again', (tester) async {
    final s = ControlledSession(tester);
    var uploads = 0;
    var failOnce = true;
    s.gateway.routes.insert(0, (request) {
      if (request.path.endsWith('/uploads')) uploads++;
      if (request.path.endsWith('/commands') && failOnce) {
        failOnce = false;
        return apiError(409, 'update_draining', 'draining');
      }
      return null;
    });
    await s.open(overrides: [_picker]);
    await s.type('Hello');
    await tester.tap(find.byTooltip('Attach files'));
    await tester.pumpAndSettle();
    await s.press();
    await tester.pumpAndSettle();
    expect(s.acceptedTexts, isEmpty);

    await s.press();
    await tester.pumpAndSettle();

    expect(uploads, 1);
    expect(s.acceptedTexts, ['Hello']);
  });

  appTest('a new conversation takes a slow attachment in one attempt', (
    tester,
  ) async {
    final gateway = FakeGateway();
    gateway.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
    var uploads = 0;
    gateway.routes.add(
      _slow((path) {
        final upload = path.contains('/attachments/');
        if (upload) uploads++;
        return upload;
      }),
    );
    final submissions = FakeSubmissions(gateway);
    await pumpApp(
      tester,
      gateway: gateway,
      location: '/work?open=new',
      reduceMotion: true,
      overrides: [_picker],
    );
    await pickWorkspace(tester);
    await tester.tap(newConversationField);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Attach files'));
    await tester.pumpAndSettle();
    await tester.enterText(newConversationField, 'Hello');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));

    await _wait(tester, 20);
    expect(find.textContaining('Uploading notes.bin: 5'), findsOneWidget);
    await _wait(tester, 25);
    await tester.pumpAndSettle();

    expect(uploads, 1);
    expect(submissions.delivered, ['Hello']);
  });

  appTest('an empty file is sent', (tester) async {
    final s = ControlledSession(tester);
    var uploads = 0;
    s.gateway.routes.insert(0, _emptyProgress(() => uploads++));
    await s.open(overrides: [_emptyPicker]);
    await s.type('Hello');
    await tester.tap(find.byTooltip('Attach files'));
    await tester.pumpAndSettle();
    await s.press();
    await tester.pumpAndSettle();

    expect(uploads, 1);
    expect(s.acceptedTexts, ['Hello']);
  });

  appTest('a new conversation takes an empty file', (tester) async {
    final gateway = FakeGateway();
    gateway.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
    var uploads = 0;
    gateway.routes.add(_emptyProgress(() => uploads++));
    final submissions = FakeSubmissions(gateway);
    await pumpApp(
      tester,
      gateway: gateway,
      location: '/work?open=new',
      reduceMotion: true,
      overrides: [_emptyPicker],
    );
    await pickWorkspace(tester);
    await tester.tap(newConversationField);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Attach files'));
    await tester.pumpAndSettle();
    await tester.enterText(newConversationField, 'Hello');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();

    expect(uploads, 1);
    expect(submissions.delivered, ['Hello']);
  });
}
