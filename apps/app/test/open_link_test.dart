import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/linked_text.dart';
import 'package:pirc_app/src/message_fold.dart';
import 'package:pirc_app/src/open_link.dart';
import 'package:pirc_app/src/platform/links.dart';
import 'package:pirc_app/src/platform/web_page.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fonts.dart';

const _address =
    'https://files.example.com/reports/2027/january.html?from=chat';

Future<FakeAppLinks> _pump(
  WidgetTester tester,
  Widget child, {
  bool browserFails = false,
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  Size size = const Size(375, 812),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({
    PrefKeys.gatewayUrl: 'https://pirc.home.example',
  });
  final links = FakeAppLinks(browserFails: browserFails);
  final toasts = PircToastController();
  addTearDown(toasts.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
        appLinksProvider.overrideWithValue(links),
        webPageProvider.overrideWithValue(null),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: appTheme(brightness),
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) =>
            PircToastScope(controller: toasts, child: child!),
        home: Scaffold(
          body: SafeArea(
            child: Padding(padding: const EdgeInsets.all(16), child: child),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return links;
}

Widget _pot(String body) => FoldableMessageBody(
  messageId: 'm',
  source: body,
  chat: true,
  compact: true,
);

void main() {
  final open = find.byKey(const ValueKey('link-open'));

  test('a link opens only a whole web address of another server', () {
    final gateway = Uri.parse('https://pirc.home.example');
    for (final good in [
      _address,
      'http://127.0.0.1:8080/x',
      'https://xn--r8jz45g.jp/',
      'https://pirc.home.example:8443/',
    ]) {
      expect('${linkAddress(good, gateway: gateway)}', good);
    }
    for (final bad in [
      'https://google.com@evil.example/',
      'https://user:secret@evil.example/',
      'https://PIRC.home.example./api/devices',
      'https://pirc.home.example/?pair=x',
      'http://pirc.home.example/',
      'https://例え.jp/',
      'https:///path',
      'https:evil.example',
      'ftp://evil.example/',
      'javascript:alert(1)',
      '/api/devices',
      '//evil.example/',
    ]) {
      expect(linkAddress(bad, gateway: gateway), isNull, reason: bad);
    }
  });

  testWidgets('a tap shows where a link goes, and Open opens it', (
    tester,
  ) async {
    final links = await _pump(tester, _pot('See [bank.example]($_address).'));
    await tester.tapOnText(find.textRange.ofSubstring('bank.example'));
    await tester.pumpAndSettle();
    expect(find.text('Open this link?'), findsOneWidget);
    expect(find.text('files.example.com'), findsOneWidget);
    expect(find.text(_address), findsOneWidget);
    expect(links.opened, isEmpty);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(links.opened, isEmpty);
    expect(open, findsNothing);

    await tester.tapOnText(find.textRange.ofSubstring('bank.example'));
    await tester.pumpAndSettle();
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(links.opened, [Uri.parse(_address)]);
    expect(open, findsNothing);
  });

  testWidgets('a link written as HTML asks in Work too', (tester) async {
    final links = await _pump(
      tester,
      const FoldableMessageBody(
        messageId: 'm',
        source: '<p>Read <a href="$_address">the report</a> now.</p>',
      ),
    );
    await tester.tapOnText(find.textRange.ofSubstring('the report'));
    await tester.pumpAndSettle();
    expect(find.text(_address), findsOneWidget);
    expect(links.opened, isEmpty);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(links.opened, [Uri.parse(_address)]);
  });

  testWidgets('a link in the own words opens in the same way', (tester) async {
    final links = await _pump(
      tester,
      Builder(
        builder: (context) =>
            Bubble.mine(text: linkedText(context, 'Look at $_address.')),
      ),
    );
    await tester.tapOnText(find.textRange.ofSubstring(_address));
    await tester.pumpAndSettle();
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(links.opened, [Uri.parse(_address)]);
  });

  testWidgets('an address that may not open is shown to copy', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    const own = 'https://pirc.home.example/api/devices';
    final links = await _pump(tester, _pot('[here]($own)'));
    await tester.tapOnText(find.textRange.ofSubstring('here'));
    await tester.pumpAndSettle();
    expect(find.text('This link cannot be opened here'), findsOneWidget);
    expect(find.text('Open'), findsNothing);
    await tester.tap(find.text('Copy address'));
    await tester.pumpAndSettle();
    expect(copied, own);
    expect(links.opened, isEmpty);
  });

  testWidgets('a look-alike name is told, and a missing browser too', (
    tester,
  ) async {
    await _pump(
      tester,
      _pot('[shop](https://xn--80ak6aa92e.com/)'),
      browserFails: true,
    );
    await tester.tapOnText(find.textRange.ofSubstring('shop'));
    await tester.pumpAndSettle();
    expect(find.textContaining('letters that can look'), findsOneWidget);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.textContaining('browser did not open'), findsOneWidget);
    expect(open, findsOneWidget);
  });

  group('golden', () {
    for (final width in [375.0, 700.0, 1000.0, 1300.0]) {
      for (final brightness in Brightness.values) {
        for (final locale in [const Locale('en'), const Locale('zh')]) {
          final name =
              'open_link_${width.toInt()}_${brightness.name}'
              '${locale.languageCode == 'zh' ? '_zh' : ''}';
          testWidgets(name, (tester) async {
            await tester.runAsync(
              () => loadGoldenFonts(textFont: cjkGoldenFont),
            );
            await _pump(
              tester,
              _pot('See [the report]($_address).'),
              brightness: brightness,
              locale: locale,
              size: Size(width, goldenHeight(width)),
            );
            await tester.tapOnText(find.textRange.ofSubstring('the report'));
            await tester.pumpAndSettle();
            await expectLater(
              find.byType(MaterialApp),
              matchesGoldenFile('goldens/$name.png'),
            );
          }, tags: 'golden');
        }
      }
    }
  });
}
