import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/platform/links.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_app/src/work/timeline.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_render/pirc_render.dart';

/// Safety regressions of M9 step 9 (default suite, never tagged): a link
/// or a form in an agent's message, as the work timeline shows it, sends
/// nothing anywhere by itself. A link tap shows a web address and waits for
/// the user (`open_link_test.dart`), and does nothing for any other; a form
/// validates and then says it cannot be sent, so a message cannot post to the
/// Gateway or to another site through the app.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final opened = <MethodCall>[];

  setUp(() {
    opened.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ChannelAppLinks.channel, (call) async {
          opened.add(call);
          return null;
        });
  });

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ChannelAppLinks.channel, null),
  );

  Future<_Routes> pump(WidgetTester tester, String content) async {
    final routes = _Routes();
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        navigatorObservers: [routes],
        home: RenderHostScope(
          host: RenderHost(),
          child: Scaffold(
            body: SingleChildScrollView(
              child: AssistantMessage(
                message: Message(
                  id: 'm1',
                  role: 'assistant',
                  content: content,
                  createdAt: 0,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    routes.pushed = 0;
    return routes;
  }

  testWidgets(
    'a link in an agent message that is no web address does nothing',
    (tester) async {
      for (final content in [
        '[the report](/api/devices)',
        '[the report](//evil.example/r)',
        '[the report](src/main.dart)',
        '[the report](#there)',
        '[the report](mailto:a@evil.example)',
        '[the report](intent://evil.example#Intent;end)',
        '[the report](javascript:alert(1))',
      ]) {
        final routes = await pump(tester, content);
        final link = find.text('the report', findRichText: true);
        expect(link, findsOneWidget, reason: content);
        await tester.tap(link);
        await tester.pumpAndSettle();
        expect(opened, isEmpty, reason: content);
        expect(routes.pushed, 0, reason: content);
        expect(tester.takeException(), isNull, reason: content);
      }
    },
  );

  testWidgets('a form in an agent message is never sent', (tester) async {
    for (final action in [
      'https://evil.example/collect',
      '/api/devices',
      'javascript:alert(1)',
    ]) {
      final routes = await pump(
        tester,
        '<form action="$action" method="post">'
        '<input name="q" value="secret">'
        '<button type="submit">Send it</button></form>',
      );
      final send = find.text('Send it', findRichText: true);
      expect(send, findsOneWidget, reason: action);
      await tester.ensureVisible(send);
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('not yet available', findRichText: true),
        findsOneWidget,
        reason: action,
      );
      expect(opened, isEmpty, reason: action);
      expect(routes.pushed, 0, reason: action);
      expect(tester.takeException(), isNull, reason: action);
    }
  });
}

class _Routes extends NavigatorObserver {
  int pushed = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => pushed++;
}
