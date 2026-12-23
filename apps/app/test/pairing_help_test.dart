import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/first_run/pairing_help.dart';
import 'package:pirc_app/src/platform/links.dart';
import 'package:pirc_app/src/platform/web_page.dart';

import 'support/welcome_test_harness.dart';

const _docs = [
  'https://github.com/mozufu/pirc/blob/main/docs/deploy/reverse-proxy.md#device-tokens',
  'https://github.com/mozufu/pirc/blob/main/docs/deploy/troubleshooting.md',
  'https://github.com/mozufu/pirc/blob/main/docs/deploy/quickstart-linux.md',
];

const _rowKeys = [
  Key('pairing-help-device-tokens'),
  Key('pairing-help-troubleshooting'),
  Key('pairing-help-quickstart'),
];

class _HelpHost extends StatelessWidget {
  const _HelpHost();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Builder(
        builder: (context) => FilledButton(
          key: const Key('open-help'),
          onPressed: () => showPairingHelp(context),
          child: const Text('Open help'),
        ),
      ),
    ),
  );
}

Future<void> _openHelp(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('open-help')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('pairing-help-sheet')), findsOneWidget);
}

Future<void> _tapVisible(WidgetTester tester, Key key) async {
  final finder = find.byKey(key);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('help shows concise prerequisites and three public GitHub docs '
      'without pairing secrets', (tester) async {
    await pumpFirstRunApp(tester, const _HelpHost());
    await _openHelp(tester);
    expect(
      find.text(
        'In a browser signed in to the Gateway, open Settings → Devices → '
        'Pair a phone: it shows the Gateway address as a QR code and as '
        'text. This device needs to reach that address on your private '
        'network.',
      ),
      findsOneWidget,
    );
    expect(find.text('Device tokens and the reverse proxy'), findsOneWidget);
    expect(find.text('Troubleshooting'), findsOneWidget);
    expect(find.text('Quick start: pairing and first pot'), findsOneWidget);
    expect(
      find.text('docs/deploy/reverse-proxy.md#device-tokens'),
      findsOneWidget,
    );
    expect(find.text('docs/deploy/troubleshooting.md'), findsOneWidget);
    expect(find.text('docs/deploy/quickstart-linux.md'), findsOneWidget);
    expect(find.byKey(const ValueKey('pirc-sheet')), findsOneWidget);
    expect(find.textContaining('pirc_dev_'), findsNothing);
    expect(find.textContaining('token='), findsNothing);
    expect(find.byKey(const Key('pairing-help-copy-sheet')), findsNothing);
  });

  testWidgets('browser rows open the exact GitHub docs and keep the sheet '
      'open', (tester) async {
    final links = FakeAppLinks();
    await pumpFirstRunApp(
      tester,
      const _HelpHost(),
      overrides: [appLinksProvider.overrideWithValue(links)],
    );
    await _openHelp(tester);
    for (var i = 0; i < _rowKeys.length; i++) {
      await _tapVisible(tester, _rowKeys[i]);
      expect(links.opened.last, Uri.parse(_docs[i]));
      expect(find.byKey(const Key('pairing-help-sheet')), findsOneWidget);
    }
    expect(links.opened, hasLength(3));
    expect(find.byKey(const Key('pairing-help-copy-sheet')), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pairing-help-sheet')), findsNothing);
  });

  testWidgets('Web opens a new tab for each doc without a copy sheet', (
    tester,
  ) async {
    final page = FakeWebPage();
    await pumpFirstRunApp(
      tester,
      const _HelpHost(),
      overrides: [
        isWebProvider.overrideWithValue(true),
        webPageProvider.overrideWithValue(page),
      ],
    );
    await _openHelp(tester);
    await _tapVisible(tester, _rowKeys.first);
    expect(page.opened.single, Uri.parse(_docs.first));
    expect(find.byKey(const Key('pairing-help-copy-sheet')), findsNothing);
    expect(find.byKey(const Key('pairing-help-sheet')), findsOneWidget);
  });

  for (final missingBrowser in [false, true]) {
    testWidgets(
      '${missingBrowser ? 'browser failure' : 'no browser'} shows the copy '
      'fallback with the exact address and closes back to help first',
      (tester) async {
        final clipboard = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              final args = call.arguments as Map<Object?, Object?>;
              clipboard.add(args['text'] as String);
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
        final links = missingBrowser ? null : FakeAppLinks(browserFails: true);
        await pumpFirstRunApp(
          tester,
          const _HelpHost(),
          overrides: [appLinksProvider.overrideWithValue(links)],
        );
        await _openHelp(tester);
        await _tapVisible(tester, _rowKeys.first);
        expect(
          find.byKey(const Key('pairing-help-copy-sheet')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('pairing-help-sheet')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('pairing-help-address')),
            matching: find.text(_docs.first),
          ),
          findsOneWidget,
        );
        expect(find.text('Open this address in a browser:'), findsOneWidget);

        await tester.tap(find.byKey(const Key('pairing-help-copy')));
        await tester.pumpAndSettle();
        expect(clipboard, [_docs.first]);
        expect(find.text('Copied'), findsOneWidget);
        expect(find.byIcon(LucideIcons.check), findsOneWidget);

        // Back closes the topmost copy sheet first, leaving help open.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('pairing-help-copy-sheet')), findsNothing);
        expect(find.byKey(const Key('pairing-help-sheet')), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('pairing-help-sheet')), findsNothing);
        expect(find.byKey(const Key('open-help')), findsOneWidget);
      },
    );
  }

  testWidgets('refused clipboard keeps the address and Copy available for a '
      'retry', (tester) async {
    final clipboard = <String>[];
    var refuse = true;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          if (refuse) {
            throw PlatformException(code: 'CLIPBOARD_REFUSED');
          }
          final args = call.arguments as Map<Object?, Object?>;
          clipboard.add(args['text'] as String);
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
    await pumpFirstRunApp(
      tester,
      const _HelpHost(),
      overrides: [appLinksProvider.overrideWithValue(null)],
    );
    await _openHelp(tester);
    await _tapVisible(tester, _rowKeys.first);
    expect(find.byKey(const Key('pairing-help-copy-sheet')), findsOneWidget);

    await tester.tap(find.byKey(const Key('pairing-help-copy')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(clipboard, isEmpty);
    expect(find.text('Copied'), findsNothing);
    expect(find.text('Copy'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('pairing-help-address')),
        matching: find.text(_docs.first),
      ),
      findsOneWidget,
    );

    refuse = false;
    await tester.tap(find.byKey(const Key('pairing-help-copy')));
    await tester.pumpAndSettle();
    expect(clipboard, [_docs.first]);
    expect(find.text('Copied'), findsOneWidget);
    expect(find.byIcon(LucideIcons.check), findsOneWidget);
  });

  testWidgets('help fits a narrow window, large text and keyboard, and '
      'exposes headings, link rows and copy semantics', (tester) async {
    final links = FakeAppLinks();
    final semantics = tester.ensureSemantics();
    try {
      await pumpFirstRunApp(
        tester,
        const _HelpHost(),
        size: const Size(320, 640),
        prefs: const {'textScale': 1.3},
        overrides: [appLinksProvider.overrideWithValue(links)],
      );
      await _openHelp(tester);
      expect(find.semantics.byLabel('Open help'), findsNothing);
      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(find.byKey(const ValueKey('pirc-sheet'))).width,
        320,
      );
      final titleData = tester
          .getSemantics(find.text('Help').last)
          .getSemanticsData();
      expect(titleData.flagsCollection.isHeader, isTrue);
      expect(
        find.bySemanticsLabel(
          'Device tokens and the reverse proxy, '
          'docs/deploy/reverse-proxy.md#device-tokens',
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(
          'Troubleshooting, docs/deploy/troubleshooting.md',
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(
          'Quick start: pairing and first pot, '
          'docs/deploy/quickstart-linux.md',
        ),
        findsOneWidget,
      );
      final close = tester.getSemantics(find.bySemanticsLabel('Close'));
      expect(close.label, 'Close');
      expect(close.getSemanticsData().flagsCollection.isButton, isTrue);

      tester.view.viewInsets = const FakeViewPadding(bottom: 220);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final lifted = tester.getRect(find.byKey(const ValueKey('pirc-sheet')));
      expect(lifted.bottom, lessThanOrEqualTo(640 - 220 + 0.01));
      expect(
        tester.getRect(find.byTooltip('Close')).bottom,
        lessThanOrEqualTo(lifted.bottom + 0.01),
      );
      await _tapVisible(tester, _rowKeys.last);
      expect(links.opened.single, Uri.parse(_docs.last));
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });
}
