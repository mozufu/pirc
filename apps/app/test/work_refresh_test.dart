import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/work/work_data.dart';
import 'package:pirc_app/src/work/work_list_screen.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';
import 'support/work_fixtures.dart';

Finder _rowFor(String title) => find.byWidgetPredicate(
  (widget) => widget is WorkRow && widget.item.title == title,
);

void main() {
  appTest(
    'a failed hint refresh surfaces as an error instead of masking it as the '
    'previous list',
    (tester) async {
      final fixture = WorkFixture();
      final gateway = fixture.install();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 812,
        location: '/work',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(_rowFor('Fix the login keyboard'), findsOneWidget);

      gateway.json['GET /api/sessions'] = (_) =>
          apiError(500, 'internal', 'boom');
      gateway.socket('/api/hints')!.push({'type': 'sessions_changed'});
      for (var i = 0; i < 50; i++) {
        await tester.pump();
        if (container.read(workListProvider).hasError) break;
      }
      final failed = container.read(workListProvider);
      expect(failed.hasError, isTrue);
      expect(failed.isLoading, isFalse);
      expect(failed.error, isA<PircException>());
      expect(find.text('The list could not be loaded.'), findsOneWidget);
      final stale = _rowFor('Check the nightly test');
      expect(stale, findsOneWidget);
      await tester.tapAt(tester.getCenter(stale));
      await tester.pump();
      expect(gateway.sent('POST', '/api/sessions/s-nightly/read'), isEmpty);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(find.byType(WorkRow), findsNothing);

      final retry = Completer<ApiResponse?>();
      gateway.json.remove('GET /api/sessions');
      gateway.routes.insert(0, (request) {
        if (request.method == 'GET' && request.path == '/api/sessions') {
          return retry.future;
        }
        return null;
      });
      await tester.tap(find.text('Try again'));
      await tester.pump();
      await tester.pump();
      final retrying = container.read(workListProvider);
      expect(retrying.isLoading, isTrue);
      expect(retrying.hasError, isFalse);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('The list could not be loaded.'), findsNothing);
      expect(find.byType(PircProgress), findsNothing);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump();
      expect(find.byType(PircProgress), findsOneWidget);
      retry.complete(reply(200, {'sessions': fixture.sessions}));
      for (var i = 0; i < 50; i++) {
        await tester.pump();
        if (_rowFor('Fix the login keyboard').evaluate().isNotEmpty) break;
      }
      final recovered = container.read(workListProvider);
      expect(recovered.hasError, isFalse);
      expect(recovered.isLoading, isFalse);
      expect(_rowFor('Fix the login keyboard'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.byType(PircProgress), findsNothing);
    },
  );

  appTest(
    'a hint refresh keeps the previous rows and their identity while loading, '
    'then updates them in place',
    (tester) async {
      final fixture = WorkFixture();
      final gateway = fixture.install();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 812,
        location: '/work',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      final oldRow = _rowFor('Fix the login keyboard');
      expect(oldRow, findsOneWidget);
      final oldElement = tester.element(oldRow);
      final oldFlash = tester.state(
        find.descendant(of: oldRow, matching: find.byType(PircAttentionFlash)),
      );

      final pending = Completer<ApiResponse?>();
      gateway.json.remove('GET /api/sessions');
      gateway.routes.insert(0, (request) {
        if (request.method == 'GET' && request.path == '/api/sessions') {
          return pending.future;
        }
        return null;
      });
      final session = fixture.sessions.firstWhere(
        (item) => item['id'] == 's-fix',
      );
      session['name'] = 'Fix the keyboard layout';
      session['runStatus'] = 'waiting_input';
      gateway.socket('/api/hints')!.push({'type': 'sessions_changed'});
      for (var i = 0; i < 50; i++) {
        await tester.pump();
        final loading = container.read(workListProvider);
        if (loading.isLoading && loading.hasValue) break;
      }
      await tester.pump();
      final loading = container.read(workListProvider);
      expect(loading.isLoading, isTrue);
      expect(loading.hasValue, isTrue);
      expect(loading.hasError, isFalse);
      expect(
        loading.value!.groups
            .expand((g) => g.items)
            .any((item) => item.title == 'Fix the login keyboard'),
        isTrue,
      );
      expect(_rowFor('Fix the login keyboard'), findsOneWidget);
      expect(_rowFor('Fix the keyboard layout'), findsNothing);
      expect(find.byType(PircProgress), findsNothing);
      expect(identical(tester.element(oldRow), oldElement), isTrue);
      expect(
        identical(
          tester.state(
            find.descendant(
              of: oldRow,
              matching: find.byType(PircAttentionFlash),
            ),
          ),
          oldFlash,
        ),
        isTrue,
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(PircProgress), findsNothing);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump();
      expect(find.byType(PircProgress), findsOneWidget);
      expect(_rowFor('Fix the login keyboard'), findsOneWidget);
      expect(identical(tester.element(oldRow), oldElement), isTrue);

      pending.complete(reply(200, {'sessions': fixture.sessions}));
      for (var i = 0; i < 50; i++) {
        await tester.pump();
        final loaded = container.read(workListProvider);
        if (!loaded.isLoading && loaded.hasValue) break;
      }
      final loaded = container.read(workListProvider);
      expect(loaded.isLoading, isFalse);
      expect(loaded.hasError, isFalse);
      final newRow = _rowFor('Fix the keyboard layout');
      expect(newRow, findsOneWidget);
      expect(_rowFor('Fix the login keyboard'), findsNothing);
      expect(identical(tester.element(newRow), oldElement), isTrue);
      expect(
        identical(
          tester.state(
            find.descendant(
              of: newRow,
              matching: find.byType(PircAttentionFlash),
            ),
          ),
          oldFlash,
        ),
        isTrue,
      );
    },
  );
}
