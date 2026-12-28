// the real Checkpoints panel, pressed as a user presses it, with its
// control and checkpoint requests answered by a real Gateway and Node.
//
// Started by `the_shipped_panel_recovers_a_change` in
// crates/pirc-conformance/tests/checkpoints.rs, which sets RECOVERY_GATEWAY,
// RECOVERY_HEADERS and RECOVERY_SESSION. Every other route keeps the usual fixture.
// RECOVERY_JOURNEY=preview stops after the first
// press of Preview, on the newest run, which has RECOVERY_OPERATIONS operations.
// RECOVERY_JOURNEY=leave prepares a copy, goes back to the list and opens
// the same run again; RECOVERY_JOURNEY=stay is its control and stays there.
// RECOVERY_JOURNEY=long reads the whole list of the newest run.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';

const _base = '/api/sessions/s2';
final _environment = Platform.environment;

/// Requests that wait for the real Gateway: a widget test runs on a fake
/// clock, so real input and output only happens inside `runAsync`.
final _waiting = <(ApiRequest, Completer<ApiResponse?>)>[];

Future<ApiResponse> _ask(ApiRequest request) async {
  final path = request.path.replaceFirst(
    's2',
    _environment['RECOVERY_SESSION']!,
  );
  final target = Uri.parse(_environment['RECOVERY_GATEWAY']!).replace(
    path: path,
    queryParameters: request.query.isEmpty ? null : request.query,
  );
  final client = HttpClient();
  try {
    final call = await client.openUrl(request.method, target);
    final headers = jsonDecode(_environment['RECOVERY_HEADERS']!) as Map;
    headers.forEach((name, value) => call.headers.set('$name', '$value'));
    final json = request.json;
    if (json != null) {
      call.headers.contentType = ContentType.json;
      call.add(utf8.encode(jsonEncode(json)));
    }
    final answer = await call.close();
    final body = await answer.fold(<int>[], (all, part) => all..addAll(part));
    // ignore: avoid_print
    print(
      '${request.method} ${request.path.replaceFirst(_base, '…')} '
      '${jsonEncode(json)} -> ${answer.statusCode} '
      '${answer.statusCode == 200 ? '' : utf8.decode(body)}',
    );
    return ApiResponse(
      answer.statusCode,
      body,
      headers: const {'content-type': 'application/json'},
    );
  } finally {
    client.close(force: true);
  }
}

/// Pumps until no request waits and nothing changes on the screen.
Future<void> _settle(WidgetTester tester) async {
  for (var quiet = 0; quiet < 4;) {
    await tester.pump(const Duration(milliseconds: 50));
    if (_waiting.isEmpty) {
      quiet++;
      continue;
    }
    quiet = 0;
    final (request, done) = _waiting.removeAt(0);
    done.complete(await tester.runAsync(() => _ask(request)));
  }
  await tester.pumpAndSettle();
}

/// Ticks every box that the panel offers and that is not ticked: the user
/// confirms whatever review the panel asks for.
Future<int> _confirmReviews(WidgetTester tester) async {
  var ticked = 0;
  for (var round = 0; round < 5; round++) {
    final open = find.byWidgetPredicate(
      (w) => w is CheckboxListTile && w.value == false && w.onChanged != null,
    );
    if (open.evaluate().isEmpty) break;
    await tester.tap(open.first);
    await _settle(tester);
    ticked++;
  }
  return ticked;
}

List<String> _texts() => [
  for (final e in find.byType(Text).evaluate())
    if ((e.widget as Text).data case final String text) text,
];

/// The texts of the open run, from the top of its list to the end.
Future<List<String>> _everyText(WidgetTester tester) async {
  final list = tester
      .state<ScrollableState>(
        find
            .ancestor(
              of: find.byType(CheckboxListTile).first,
              matching: find.byType(Scrollable),
            )
            .first,
      )
      .position;
  final seen = _texts();
  while (list.pixels < list.maxScrollExtent) {
    list.jumpTo((list.pixels + 300).clamp(0, list.maxScrollExtent));
    await _settle(tester);
    seen.addAll(_texts());
  }
  return seen;
}

void main() {
  final connected = _environment.containsKey('RECOVERY_GATEWAY');

  appTest(
    'recovering a change in the Checkpoints panel opens a new conversation',
    (tester) async {
      HttpOverrides.global = null; // flutter_test answers 400 to everything
      final s = FixtureSession('joined-mid-stream.json');
      final gateway = s.install();
      gateway.json.removeWhere((route, _) => route.contains('$_base/control'));
      gateway.routes.add((request) {
        if (!request.path.startsWith('$_base/control') &&
            !request.path.startsWith('$_base/checkpoints')) {
          return null;
        }
        // The app gives its lease back while the test ends, when nobody asks
        // the real Gateway any more.
        if (request.path == '$_base/control/release') return reply(204, null);
        final done = Completer<ApiResponse?>();
        _waiting.add((request, done));
        return done.future;
      });
      final container = await pumpApp(
        tester,
        gateway: gateway,
        location: '/work?open=s2&side=panel:checkpoints',
        settle: false,
      );
      await _settle(tester);
      expect(
        find.text('Read only: another device controls this work.'),
        findsNothing,
      );
      // The newest run comes first.
      final operations = _environment['RECOVERY_OPERATIONS'] ?? '1';
      await tester.tap(find.textContaining('$operations files').first);
      await _settle(tester);
      var reviews = await _confirmReviews(tester);
      if (_environment['RECOVERY_JOURNEY'] == 'long') {
        final seen = await _everyText(tester);
        // ignore: avoid_print
        print('${seen.length} texts: ${seen.toSet()}');
        expect(
          seen,
          contains(anyOf('late.txt', contains('incomplete'))),
          reason: 'the last change, or a word about it',
        );
        return;
      }
      if (_environment['RECOVERY_JOURNEY'] == 'preview') {
        await tester.tap(find.text('Preview').last);
        await _settle(tester);
        // ignore: avoid_print
        print('on the screen: ${_texts()}');
        expect(find.text('Recover'), findsOneWidget, reason: 'the preview');
        return;
      }
      if (_environment['RECOVERY_JOURNEY'] case final journey?) {
        for (final button in ['Preview', 'Recover']) {
          await tester.tap(find.text(button).last);
          await _settle(tester);
        }
        final ready = find.text('Continue in a new conversation');
        expect(ready, findsOneWidget, reason: 'the copy was just prepared');
        if (journey == 'leave') {
          await tester.tap(find.byTooltip('Back').last);
          await _settle(tester);
          await tester.tap(find.textContaining('$operations files').first);
          await _settle(tester);
        }
        // ignore: avoid_print
        print('on the screen: ${_texts()}');
        expect(ready, findsOneWidget, reason: 'the copy is still ready');
        return;
      }
      for (final button in [
        'Preview',
        'Recover',
        'Continue in a new conversation',
      ]) {
        await tester.tap(find.text(button).last);
        await _settle(tester);
        reviews += await _confirmReviews(tester);
      }
      final location = container
          .read(routerProvider)
          .routeInformationProvider
          .value
          .uri;
      // ignore: avoid_print
      print('reviews offered: $reviews; location: $location');
      // ignore: avoid_print
      print('on the screen: ${_texts()}');
      expect(
        location.queryParameters['open'],
        isNot('s2'),
        reason: 'the new conversation opens',
      );
    },
    skip: !connected,
  );
}
