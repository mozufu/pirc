import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/first_send.dart';
import 'support/harness.dart';

(FakeGateway, FakeSubmissions) _gateway() {
  final gateway = FakeGateway();
  gateway.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
  return (gateway, FakeSubmissions(gateway));
}

Future<void> _open(WidgetTester tester, FakeGateway gateway, Saved saved) =>
    pumpApp(
      tester,
      gateway: gateway,
      location: '/work?open=new',
      reduceMotion: true,
      saved: saved,
    );

bool _editable(WidgetTester tester) =>
    tester.widget<TextField>(newConversationField).enabled!;

void main() {
  appTest('a restart with an open operation asks by itself', (tester) async {
    final (gateway, _) = _gateway();
    await _open(
      tester,
      gateway,
      Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.firstSendJournal: '{"operationId":"op-1","message":"Hi"}',
          '${PrefKeys.draftPrefix}new': 'Hi',
        },
      ),
    );
    expect(_editable(tester), isTrue);
    expect(find.text('Not sent.'), findsOneWidget);
  });

  appTest('a lost dispatch reply is settled without a press', (tester) async {
    final (gateway, submissions) = _gateway();
    submissions.faults['dispatch'] = (s) {
      submissions.deliver(s!);
      throw const TransportException('timed out');
    };
    await _open(tester, gateway, Saved());
    await pickWorkspace(tester);
    await sendDraft(tester, 'Hi');
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    expect(submissions.delivered, ['Hi']);
    // The conversation opened; the next new one is empty.
    expect(newConversationField, findsNothing);
  });

  for (final status in [502, 504]) {
    appTest('a dispatch answered $status is asked about, not refused', (
      tester,
    ) async {
      final (gateway, submissions) = _gateway();
      submissions.faults['dispatch'] = (s) {
        submissions.deliver(s!);
        return ApiResponse(status, const []);
      };
      await _open(tester, gateway, Saved());
      await pickWorkspace(tester);
      await sendDraft(tester, 'Hi');
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      expect(submissions.delivered, ['Hi']);
      expect(find.text('Not sent.'), findsNothing);
      expect(newConversationField, findsNothing);
    });
  }

  appTest('a token refused during the send does not leave "Sending"', (
    tester,
  ) async {
    final (gateway, submissions) = _gateway();
    final saved = Saved();
    var refused = false;
    submissions.faults['prepare'] = (_) {
      if (refused) return null;
      refused = true;
      // Rotated meanwhile: the app connects again with the new token.
      saved.secrets.write(deviceTokenKey, 'new-token');
      return apiError(401, 'pairing_required', 'token');
    };
    await _open(tester, gateway, saved);
    await pickWorkspace(tester);
    await sendDraft(tester, 'Hi');

    expect(find.text('Sending…'), findsNothing);
    expect(_editable(tester), isTrue);
  });

  appTest('without an answer another conversation can be started', (
    tester,
  ) async {
    final (gateway, submissions) = _gateway();
    submissions.faults['dispatch'] = (_) =>
        throw const TransportException('timed out');
    submissions.faults['receipt'] = (_) =>
        throw const TransportException('timed out');
    await _open(tester, gateway, Saved());
    await pickWorkspace(tester);
    await sendDraft(tester, 'Hi');
    expect(_editable(tester), isFalse);

    await tester.tap(find.text('Start another conversation'));
    await tester.pumpAndSettle();

    expect(_editable(tester), isTrue);
    // Its conversation holds the message.
    expect(
      tester.widget<TextField>(newConversationField).controller!.text,
      isEmpty,
    );
  });

  for (final edited in ['Second', '']) {
    appTest('after "Not sent" a restart shows what was typed last: "$edited"', (
      tester,
    ) async {
      final (gateway, submissions) = _gateway();
      submissions.faults['accept'] = (_) =>
          apiError(409, 'update_draining', 'draining');
      await _open(tester, gateway, Saved());
      await pickWorkspace(tester);
      await sendDraft(tester, 'First');
      await tester.enterText(newConversationField, edited);
      await tester.pumpAndSettle();

      final prefs = await SharedPreferences.getInstance();
      await tester.pump(draftWriteDelay);
      final saved = Saved(
        prefs: {for (final key in prefs.getKeys()) key: prefs.get(key)!},
      );
      await disposeApp(tester);
      await _open(tester, gateway, saved);

      expect(
        tester.widget<TextField>(newConversationField).controller!.text,
        edited,
      );
    });
  }
}
