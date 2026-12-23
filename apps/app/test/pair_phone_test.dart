// Settings → Devices → Pair a phone (plans/roadmap.md M11, pairing v2): the Web
// build's QR code of the address the page is served from. The code is read back
// from the pixels on screen, and what it holds goes through the parsers the
// app's scanner uses.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/pairing.dart';
import 'package:pirc_app/src/platform/scanner.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/settings/pair_phone_panel.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'support/harness.dart';

Future<void> _open(
  WidgetTester tester, {
  String origin = 'https://gateway.test/',
  bool web = true,
  ThemeMode mode = ThemeMode.light,
}) async {
  final container = await pumpApp(
    tester,
    gateway: FakeGateway()..json['GET /api/devices'] = (_) => {'devices': []},
    web: web,
    webOrigin: Uri.parse(origin),
    location: '/settings/devices',
  );
  container.read(themeModeProvider.notifier).select(mode);
  await tester.pumpAndSettle();
}

/// Reads the QR code on screen as a scanner does, from its pixels: the dark
/// square is the symbol, the light margin around it its quiet zone. Fails
/// unless the modules are those of [text] and the margin is four modules wide.
Future<void> _expectCode(WidgetTester tester, String text) async {
  final area = tester.getRect(find.byKey(const Key('pair-phone-qr')));
  final layer = tester.binding.renderViews.single.debugLayer! as OffsetLayer;
  final (pixels, width, height) = (await tester.runAsync(() async {
    final image = await layer.toImage(area);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final size = (bytes!, image.width, image.height);
    image.dispose();
    return size;
  }))!;
  // Away from the rounded corners.
  bool dark(int x, int y) => pixels.getUint8((y * width + x) * 4) < 128;
  bool white(int x, int y) =>
      pixels.getUint32((y * width + x) * 4) == ~0 >>> 32;
  var left = width, top = height, right = 0, bottom = 0;
  for (var y = 0; y < height; y++) {
    for (var x = 12; x < width - 12; x++) {
      if (!dark(x, y) || y < 12 || y >= height - 12) continue;
      if (x < left) left = x;
      if (x > right) right = x;
      if (y < top) top = y;
      if (y > bottom) bottom = y;
    }
  }
  final expected = QrImage(QrValidator.validate(data: text).qrCode!);
  final modules = expected.moduleCount;
  final module = (right - left + 1) / modules;
  expect((bottom - top + 1) / modules, closeTo(module, 0.1));
  for (var row = 0; row < modules; row++) {
    for (var column = 0; column < modules; column++) {
      expect(
        dark(
          left + ((column + 0.5) * module).floor(),
          top + ((row + 0.5) * module).floor(),
        ),
        expected.isDark(row, column),
        reason: 'module $row,$column of "$text"',
      );
    }
  }
  for (final margin in [left, top, width - 1 - right, height - 1 - bottom]) {
    expect(margin, greaterThanOrEqualTo(4 * module), reason: 'quiet zone');
  }
  expect(white(left - 4, height ~/ 2), isTrue, reason: 'light background');
}

void main() {
  group('Pair a phone', () {
    for (final (origin, address) in [
      ('https://gateway.test/', 'https://gateway.test'),
      (
        'https://pirc.tail-scale.example:8443/',
        'https://pirc.tail-scale.example:8443',
      ),
      ('https://[fd7a:115c:a1e0::1]:8443/', 'https://[fd7a:115c:a1e0::1]:8443'),
    ]) {
      appTest('the code holds $address, which the app reads', (tester) async {
        await _open(tester, origin: origin);
        await _expectCode(tester, address);
        // The app's own parser: an address, not a pairing link.
        expect(gatewayOrigin(address), Uri.parse('$address/'));
        expect(PairingLink.parse(address), isNull);
        expect(
          tester
              .widget<SelectableText>(
                find.byKey(const Key('pair-phone-address')),
              )
              .data,
          address,
        );
        // A screen reader is told the address twice over: by the code and by
        // the text to copy.
        expect(
          find.bySemanticsLabel('QR code of the Gateway address $address'),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel(address), findsOneWidget);
        expect(find.byKey(const Key('pair-phone-problem')), findsNothing);
      });
    }

    appTest('the code is dark on light in the dark theme', (tester) async {
      await _open(tester, mode: ThemeMode.dark);
      expect(
        Theme.of(
          tester.element(find.byKey(const Key('pair-phone-qr'))),
        ).brightness,
        Brightness.dark,
      );
      await _expectCode(tester, 'https://gateway.test');
    });

    appTest('the scanner of an app that pairs with a browser takes it', (
      tester,
    ) async {
      await pumpApp(
        tester,
        gateway: FakeGateway(),
        saved: Saved.unpaired(),
        scanner: FakeScanner(['https://gateway.test:8443']),
        overrides: [pairingV2EnabledProvider.overrideWithValue(true)],
      );
      await tester.tap(find.text('Scan QR code'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('pairing-v2-address')))
            .controller!
            .text,
        'https://gateway.test:8443',
      );
      expect(find.text('Continue'), findsOneWidget);
    });

    appTest('three lines say what to do, with the buttons of the app', (
      tester,
    ) async {
      await _open(tester);
      expect(find.text('Pair a phone'), findsOneWidget);
      expect(
        find.text(
          'Open pirc on the phone. On a new install, tap “Get started”.',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Tap “Scan QR code”, scan this code, then tap “Continue”.'),
        findsOneWidget,
      );
      expect(
        find.text(
          'In the browser that opens, tap “Approve”. Type the 6-digit code '
          'into the app, then tap “Pair”.',
        ),
        findsOneWidget,
      );
    });

    appTest('copies the address and says so', (tester) async {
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
      await _open(tester);
      final copy = find.byKey(const Key('pair-phone-copy'));
      await tester.ensureVisible(copy);
      await tester.tap(copy);
      await tester.pump();
      expect(copied, 'https://gateway.test');
      expect(find.text('Copied'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    test('knows which addresses a phone cannot use', () {
      PhoneAddressProblem? at(String origin) =>
          phoneAddressProblem(Uri.parse(origin));
      for (final origin in [
        'http://localhost:8787/',
        'https://localhost/',
        'https://LOCALHOST./',
        'https://pirc.localhost/',
        'http://127.0.0.1/',
        'https://127.1.2.3:8443/',
        'http://[::1]:8787/',
        'http://[::ffff:127.0.0.1]/',
        'http://[::ffff:7f00:1]/',
        'http://0.0.0.0:8787/',
        'http://[::]/',
      ]) {
        expect(at(origin), PhoneAddressProblem.thisComputer, reason: origin);
      }
      for (final origin in [
        'http://gateway.test/',
        'http://192.168.1.20:8787/',
        'http://100.64.0.1/',
        'http://[fd00::1]/',
      ]) {
        expect(at(origin), PhoneAddressProblem.notHttps, reason: origin);
      }
      for (final origin in [
        'https://gateway.test/',
        'https://192.168.1.20/',
        'https://localhost.example.com/',
        'https://127.example.com/',
        'https://[fd00::127]/',
      ]) {
        expect(at(origin), isNull, reason: origin);
      }
    });

    appTest('says that a phone cannot reach this computer', (tester) async {
      await _open(tester, origin: 'http://localhost:8787/');
      expect(
        find.text(
          'A phone cannot reach localhost: it names the computer you are on. '
          'Open this page at the address your phone uses, then scan.',
        ),
        findsOneWidget,
      );
    });

    appTest('says that the phone app needs HTTPS', (tester) async {
      await _open(tester, origin: 'http://gateway.test/');
      expect(
        find.text(
          'The phone app needs HTTPS, and this page’s address is HTTP. Open '
          'the Gateway at its HTTPS address, then scan.',
        ),
        findsOneWidget,
      );
    });

    appTest('the one-time link stays, and says how it differs', (tester) async {
      await _open(tester);
      expect(find.text('Pair a new device'), findsOneWidget);
      expect(
        find.text(
          'Another way: a one-time link for the new device to open or scan.',
        ),
        findsOneWidget,
      );
      // The panel holds no secret and asks the Gateway for nothing of its own.
      expect(find.byType(QrImageView), findsOneWidget);
    });

    appTest('a native app has no panel', (tester) async {
      await _open(tester, web: false);
      expect(find.text('Pair a phone'), findsNothing);
      expect(find.byType(QrImageView), findsNothing);
    });
  });
}
