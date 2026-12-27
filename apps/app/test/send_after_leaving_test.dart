import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pirc_app/src/work/composer/attachments.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';
import 'support/second_tab_session.dart';
import 'support/work_fixtures.dart';

Future<void> _leave(WidgetTester tester) async {
  GoRouter.of(tester.element(ControlledSession.composer)).go('/work');
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(ControlledSession.composer, findsNothing);
}

void main() {
  appTest('left while control is being taken: the message is sent once', (
    tester,
  ) async {
    final s = ControlledSession(tester);
    final hold = Completer<void>();
    s.gateway.routes.insert(0, (request) async {
      if (request.path.endsWith('/control/acquire') && s.node != null) {
        await hold.future;
      }
      return null;
    });
    await s.open(width: 400);
    s.acquire('other-phone', force: true);
    await tester.pumpAndSettle();
    await s.type('Hello');
    await s.press();
    await _leave(tester);

    hold.complete();
    await s.elapse(const Duration(seconds: 2));

    expect(s.acceptedTexts, ['Hello']);
  });

  appTest('left during an upload: the message is sent once', (tester) async {
    final s = ControlledSession(tester);
    s.uploadHold = Completer<void>();
    await s.open(
      width: 400,
      overrides: [
        filePickerProvider.overrideWithValue(
          () async => AttachmentPick([
            PendingAttachment(
              id: 'f1',
              name: 'notes.txt',
              mimeType: 'text/plain',
              bytes: Uint8List.fromList([1, 2]),
            ),
          ]),
        ),
      ],
    );
    await s.type('Hello');
    await tester.tap(find.byTooltip('Attach files'));
    await tester.pumpAndSettle();
    await s.press();
    await _leave(tester);

    s.uploadHold!.complete();
    await s.elapse(const Duration(seconds: 2));

    expect(s.acceptedTexts, ['Hello']);
  });

  appTest('a send that fails after the page was left marks the row', (
    tester,
  ) async {
    final s = ControlledSession(tester);
    final hold = Completer<void>();
    s.gateway.routes.insert(0, (request) async {
      if (request.path.endsWith('/control/acquire') && s.node != null) {
        await hold.future;
        throw const TransportException('connection refused');
      }
      return null;
    });
    s.gateway.json['GET /api/sessions'] = (_) => {
      'sessions': [sessionJson('s2', 'Release notes')],
    };
    await s.open(width: 400);
    s.acquire('other-phone', force: true);
    await tester.pumpAndSettle();
    await s.type('Hello');
    await s.press();
    await _leave(tester);
    expect(find.textContaining('Not sent'), findsNothing);

    hold.complete();
    await s.elapse(const Duration(seconds: 2));
    expect(find.textContaining('Not sent'), findsOneWidget);

    await tester.tap(find.textContaining('Release notes'));
    await tester.pumpAndSettle();
    expect(s.draft, 'Hello');
    s.gateway.routes.removeAt(0);
    await s.press();
    await _leave(tester);
    expect(s.acceptedTexts, ['Hello']);
    expect(find.textContaining('Not sent'), findsNothing);
  });

  appTest('left before the question about the other device: marked, unsent', (
    tester,
  ) async {
    final s = ControlledSession(tester);
    final hold = Completer<void>();
    var holding = false;
    s.gateway.routes.insert(0, (request) async {
      if (holding && request.path.endsWith('/control')) await hold.future;
      return null;
    });
    s.gateway.json['GET /api/sessions'] = (_) => {
      'sessions': [sessionJson('s2', 'Release notes')],
    };
    await s.open(width: 400);
    s.acquire('other-phone', force: true);
    s.actedAt['other-phone'] = s.now;
    await tester.pumpAndSettle();
    await s.type('Hello');
    holding = true;
    await s.press();
    await _leave(tester);

    hold.complete();
    await s.elapse(const Duration(seconds: 2));

    expect(tester.takeException(), isNull);
    expect(s.accepted, isEmpty);
    expect(find.textContaining('Not sent'), findsOneWidget);
  });
}
