import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/pairing_v2.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/links.dart';
import 'package:pirc_app/src/platform/scanner.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/harness.dart';

final _start = DateTime(2026, 11, 27, 9);
const _poll = Duration(seconds: 1);

/// The hosts that have the pairing page: the Web build has none.
final _hosts = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.macOS,
});

/// Android scans and macOS does not.
bool get _android => defaultTargetPlatform == TargetPlatform.android;

String get _deviceName => _android ? 'Android phone' : 'Mac';

const _tooMany =
    'Too many pairing requests are open on the Gateway. Try again in a few minutes.';

/// What a proxy's rate limit answers, not the Gateway: nginx's own page.
ApiResponse _proxyLimit() => ApiResponse(
  429,
  utf8.encode(
    '<html>\r\n<head><title>429 Too Many Requests</title></head>\r\n'
    '<body>\r\n<center><h1>429 Too Many Requests</h1></center>\r\n'
    '<hr><center>nginx</center>\r\n</body>\r\n</html>\r\n',
  ),
  headers: const {'content-type': 'text/html'},
);

/// A Gateway with one pairing v2 request, `p1`.
class _PairingGateway extends FakeGateway {
  int capabilitiesCalls = 0;
  bool failCapabilities = false;
  int? holdCapabilityCall;
  Completer<void>? holdAtCapability;

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (request.method == 'GET' && request.path == '/api/capabilities') {
      capabilitiesCalls++;
      if (holdCapabilityCall == capabilitiesCalls) {
        await holdAtCapability!.future;
      }
      if (failCapabilities) {
        requests.add(request);
        throw const TransportException('down');
      }
    }
    return super.answer(request);
  }
}

class _Pairing {
  _Pairing() {
    gateway.json['POST /api/pairing/requests'] = (request) {
      created.add(request);
      return createReply ??
          reply(201, {
            'id': 'p1',
            'expiresAt': _start.millisecondsSinceEpoch + ttl.inMilliseconds,
            'serverNow': _start.millisecondsSinceEpoch,
            'approvePath': approvePath,
          });
    };
    gateway.routes.add((request) async {
      if (request.path != '/api/pairing/requests/p1/claim') return null;
      claims.add(request);
      final body = request.json! as Map<String, Object?>;
      final code = body['code'] as String?;
      if (code != null) await hold?.future;
      if (code == null) await holdRead?.future;
      if (ended != null) return ended!;
      if (code != null && codeReply != null) return codeReply!;
      if (code == null || status == 'pending') {
        return reply(202, {
          'status': status,
          'expiresAt': _start.millisecondsSinceEpoch + 600000,
          'serverNow': now.millisecondsSinceEpoch,
        });
      }
      if (code != '123456') {
        wrong++;
        if (wrong >= 5) {
          return apiError(410, 'pairing_ended');
        }
        return reply(403, {
          'error': {
            'code': 'invalid_code',
            'message': 'The confirmation code is wrong',
            'details': {'attemptsLeft': 5 - wrong},
          },
        });
      }
      if (loseAnswers > 0) {
        loseAnswers--;
        throw const TransportException('response lost');
      }
      return reply(200, {
        'device': {
          'id': 'd1',
          'name': 'Android phone',
          'createdAt': now.millisecondsSinceEpoch,
          'expiresAt': now.millisecondsSinceEpoch + 30 * 86400000,
          'lastUsedAt': now.millisecondsSinceEpoch,
          'idleExpiresAt': now.millisecondsSinceEpoch + 7 * 86400000,
        },
        'token': token,
      });
    });
  }

  final gateway = _PairingGateway();
  final links = FakeAppLinks();
  final saved = Saved.unpaired();
  final created = <ApiRequest>[];
  final claims = <ApiRequest>[];
  DateTime now = _start;
  String status = 'pending';
  ApiResponse? createReply;
  ApiResponse? ended;

  /// Answers a claim with a code, before checking it.
  ApiResponse? codeReply;

  /// Holds a claim with a code until completed.
  Completer<void>? hold;

  /// Holds a state read until completed.
  Completer<void>? holdRead;

  /// How many answers to the right code never arrive.
  int loseAnswers = 0;
  String approvePath = '/?pair=p1';
  Duration ttl = const Duration(minutes: 10);
  String token = 'pirc_dev_v2';
  int wrong = 0;

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    Scanner? scanner,
    SecretStore? secrets,
  }) => pumpApp(
    tester,
    gateway: gateway,
    saved: saved,
    width: 420,
    links: links,
    scanner: scanner ?? (_android ? FakeScanner() : null),
    platformSecrets: secrets != null,
    reduceMotion: true,
    overrides: [
      if (secrets != null) secretStoreProvider.overrideWithValue(secrets),
      pairingV2PollIntervalProvider.overrideWithValue(_poll),
      clockProvider.overrideWithValue(() => now),
    ],
  );

  /// Gives the address and asks for a request.
  Future<void> begin(WidgetTester tester) async {
    if (find.byKey(const Key('pairing-v2-address')).evaluate().isEmpty) {
      await tester.tap(find.byKey(const Key('pairing-manual-toggle')));
      await tester.pumpAndSettle();
    }
    await tester.enterText(
      find.byKey(const Key('pairing-v2-address')),
      'https://gateway.test',
    );
    await tester.tap(find.byKey(const Key('pairing-v2-start')));
    await tester.pumpAndSettle();
  }

  Future<void> approve(WidgetTester tester) async {
    status = 'approved';
    await tester.pump(_poll);
    await tester.pumpAndSettle();
  }

  Future<void> sendCode(WidgetTester tester, String code) async {
    await tester.enterText(find.byKey(const Key('pairing-v2-code')), code);
    await tester.tap(find.byKey(const Key('pairing-v2-claim')));
    await tester.pumpAndSettle();
  }
}

String _status(WidgetTester tester) =>
    tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(const Key('pairing-v2-status')),
            matching: find.byType(Text),
            matchRoot: true,
          ),
        )
        .data ??
    '';

void main() {
  group('pairing v2', () {
    appTest('a fresh install shows pairing v2', (tester) async {
      final gateway = FakeGateway();
      await pumpApp(
        tester,
        gateway: gateway,
        saved: Saved.unpaired(),
        width: 420,
        scanner: _android ? FakeScanner() : null,
      );
      expect(find.text('Pair this device'), findsOneWidget);
      expect(
        find.textContaining('Give the Gateway address'),
        _android ? findsNothing : findsOneWidget,
      );
      expect(find.byType(FilledButton), findsOneWidget);
      // With a scanner it is the primary action and the fields wait for it
      // or for manual entry; without one they are shown.
      final address = find.byKey(const Key('pairing-v2-address'));
      final scan = find.byKey(const Key('pairing-scan'));
      if (_android) {
        expect(tester.widget(scan), isA<FilledButton>());
        expect(address, findsNothing);
        expect(find.byKey(const Key('pairing-v2-start')), findsNothing);
      } else {
        expect(scan, findsNothing);
        expect(address, findsOneWidget);
        expect(find.byKey(const Key('pairing-manual-toggle')), findsNothing);
        expect(
          tester.widget(find.byKey(const Key('pairing-v2-start'))),
          isA<FilledButton>(),
        );
      }
      expect(gateway.requests, isEmpty);
    }, variant: _hosts);

    appTest('a kept address shows the fields with Continue', (tester) async {
      // An expired pairing keeps the Gateway address.
      final saved = Saved.unpaired();
      saved.prefs[PrefKeys.gatewayUrl] = 'https://gateway.test/';
      await pumpApp(
        tester,
        gateway: FakeGateway(),
        saved: saved,
        width: 420,
        scanner: _android ? FakeScanner() : null,
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('pairing-v2-address')))
            .controller!
            .text,
        'https://gateway.test/',
      );
      expect(
        tester.widget(find.byKey(const Key('pairing-v2-start'))),
        isA<FilledButton>(),
      );
      expect(find.byType(FilledButton), findsOneWidget);
    }, variant: _hosts);

    appTest('manual entry expands inline and keeps what was typed', (
      tester,
    ) async {
      await pumpApp(
        tester,
        gateway: FakeGateway(),
        saved: Saved.unpaired(),
        width: 420,
        scanner: FakeScanner(),
      );
      final toggle = find.byKey(const Key('pairing-manual-toggle'));
      final address = find.byKey(const Key('pairing-v2-address'));
      final name = find.byKey(const Key('pairing-v2-name'));
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      // One primary: the scan button stays, outlined.
      expect(find.byType(FilledButton), findsOneWidget);
      expect(
        tester.widget(find.byKey(const Key('pairing-v2-start'))),
        isA<FilledButton>(),
      );
      expect(
        tester.widget(find.byKey(const Key('pairing-scan'))),
        isA<OutlinedButton>(),
      );
      expect(tester.widget<TextField>(address).focusNode!.hasFocus, isTrue);
      await tester.enterText(address, 'https://gateway.test');
      await tester.enterText(name, 'My phone');

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(address, findsNothing);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(address).controller!.text,
        'https://gateway.test',
      );
      expect(tester.widget<TextField>(name).controller!.text, 'My phone');
    });

    appTest('waits, is approved, and pairs with the code', (tester) async {
      final p = _Pairing();
      final container = await p.pump(tester);
      await p.begin(tester);

      // The request: the name, the platform and only the challenge.
      final create = p.created.single.json! as Map<String, Object?>;
      expect(create['deviceName'], _deviceName);
      expect(create['platform'], _android ? 'android' : 'macos');
      final challenge = create['challenge']! as String;
      expect(challenge, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(
        create.keys,
        unorderedEquals(['deviceName', 'platform', 'challenge']),
      );
      // These routes get no Authorization header: no token store has one.
      final transport = p.gateway.configs.indexWhere(
        (c) => c.baseUri == Uri.parse('https://gateway.test/'),
      );
      expect(await p.gateway.tokens[transport]!.read(), isNull);

      expect(find.text('This device: $_deviceName'), findsOneWidget);
      expect(find.text('Open in a browser to approve'), findsOneWidget);
      expect(p.links.opened, [Uri.parse('https://gateway.test/?pair=p1')]);
      expect(find.text('https://gateway.test/?pair=p1'), findsOneWidget);
      expect(_status(tester), 'Waiting for the approval in the browser…');

      // Still pending on the next read.
      await tester.pump(_poll);
      await tester.pumpAndSettle();
      expect(_status(tester), 'Waiting for the approval in the browser…');
      await p.approve(tester);
      expect(
        _status(tester),
        'Approved. Type the 6-digit code that the browser shows.',
      );

      await p.sendCode(tester, '123456');
      final claim = p.claims.last.json! as Map<String, Object?>;
      expect(claim['code'], '123456');
      // The verifier is sent only in the claim, and matches the challenge.
      final verifier = claim['verifier']! as String;
      expect(sha256.convert(utf8.encode(verifier)).toString(), challenge);
      expect(jsonEncode(p.created.single.json), isNot(contains(verifier)));

      expect(p.saved.secrets.values[deviceTokenKey], 'pirc_dev_v2');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PrefKeys.gatewayUrl), 'https://gateway.test/');
      expect(find.text('Pair this device'), findsNothing);

      // The success feedback follows the v2 states, once it is online.
      expect(find.byKey(const Key('pairing-success')), findsOneWidget);
      expect(find.text('Paired and connected'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 1));

      // Unpairing forgets the address: pairing starts over.
      await container.read(connectionProvider.notifier).unpair();
      await tester.pumpAndSettle();
      final address = find.byKey(const Key('pairing-v2-address'));
      if (_android) {
        expect(address, findsNothing);
        expect(find.byKey(const Key('pairing-scan')), findsOneWidget);
      } else {
        expect(tester.widget<TextField>(address).controller!.text, isEmpty);
      }
    }, variant: _hosts);

    appTest('a wrong code says how many tries are left; five end it', (
      tester,
    ) async {
      final p = _Pairing();
      await p.pump(tester);
      await p.begin(tester);
      await p.approve(tester);
      await p.sendCode(tester, '000000');
      expect(_status(tester), 'Wrong code. 4 tries left.');
      expect(p.saved.secrets.values, isEmpty);
      for (var i = 0; i < 3; i++) {
        await p.sendCode(tester, '000000');
      }
      expect(_status(tester), 'Wrong code. 1 try left.');
      await p.sendCode(tester, '000000');
      expect(
        _status(tester),
        'Too many wrong codes ended this request. Start again to make a new one.',
      );
      expect(find.byKey(const Key('pairing-v2-code')), findsNothing);
      expect(p.saved.secrets.values, isEmpty);

      await tester.tap(find.byKey(const Key('pairing-v2-restart')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pairing-v2-address')), findsOneWidget);
      // The address was kept.
      expect(find.text('https://gateway.test'), findsOneWidget);
    }, variant: _hosts);

    appTest('a request denied in the browser says so', (tester) async {
      final p = _Pairing();
      await p.pump(tester);
      await p.begin(tester);
      p.ended = apiError(410, 'pairing_ended');
      await tester.pump(_poll);
      await tester.pumpAndSettle();
      expect(
        _status(tester),
        'The request was denied in the browser. Start again to make a new one.',
      );
      expect(find.byKey(const Key('pairing-v2-code')), findsNothing);
      // No more reads after it ended.
      final reads = p.claims.length;
      await tester.pump(_poll * 3);
      expect(p.claims.length, reads);
      await tester.tap(find.byKey(const Key('pairing-v2-restart')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pairing-v2-start')), findsOneWidget);
    }, variant: _hosts);

    appTest('a request that lost its place says so and can start again', (
      tester,
    ) async {
      final p = _Pairing();
      await p.pump(tester);
      await p.begin(tester);
      p.ended = apiError(404, 'pairing_replaced');
      await tester.pump(_poll);
      await tester.pumpAndSettle();
      expect(
        _status(tester),
        "A newer pairing request took this one's place on the Gateway. "
        'Start again to make a new one.',
      );
      final reads = p.claims.length;
      await tester.pump(_poll * 3);
      expect(p.claims.length, reads);
      await tester.tap(find.byKey(const Key('pairing-v2-restart')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pairing-v2-start')), findsOneWidget);
    }, variant: _hosts);

    appTest('a request that was not approved in time expires', (tester) async {
      final p = _Pairing();
      await p.pump(tester);
      await p.begin(tester);
      expect(find.textContaining('The request ends at'), findsOneWidget);
      p.now = _start.add(const Duration(minutes: 10));
      await tester.pump(const Duration(minutes: 10));
      await tester.pumpAndSettle();
      expect(
        _status(tester),
        'The request expired. Start again to make a new one.',
      );
      expect(find.byKey(const Key('pairing-v2-restart')), findsOneWidget);
    }, variant: _hosts);

    appTest('a request the Gateway forgot (404) has expired', (tester) async {
      final p = _Pairing();
      await p.pump(tester);
      await p.begin(tester);
      p.ended = apiError(404, 'not_found');
      await tester.pump(_poll);
      await tester.pumpAndSettle();
      expect(
        _status(tester),
        'The request expired. Start again to make a new one.',
      );
    }, variant: _hosts);

    appTest('a full Gateway (429) and a wrong address say so', (tester) async {
      final p = _Pairing()..createReply = apiError(429, 'too_many_requests');
      await p.pump(tester);
      if (_android) {
        await tester.tap(find.byKey(const Key('pairing-manual-toggle')));
        await tester.pumpAndSettle();
      }
      await tester.enterText(
        find.byKey(const Key('pairing-v2-address')),
        'gateway.test/api',
      );
      await tester.tap(find.byKey(const Key('pairing-v2-start')));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'This is not a Gateway address, such as https://pirc.example.',
        ),
        findsOneWidget,
      );
      expect(p.created, isEmpty);
      await p.begin(tester);
      expect(_status(tester), _tooMany);
    }, variant: _hosts);

    appTest("a proxy's 429, which is not JSON, says the same", (tester) async {
      final p = _Pairing()..createReply = _proxyLimit();
      await p.pump(tester);
      await p.begin(tester);
      expect(_status(tester), _tooMany);
    }, variant: _hosts);

    appTest("a proxy's 429 on a poll does not end the request", (tester) async {
      final p = _Pairing()..ended = _proxyLimit();
      await p.pump(tester);
      await p.begin(tester);
      await tester.pump(_poll);
      await tester.pumpAndSettle();
      expect(p.claims, hasLength(1));
      expect(find.byKey(const Key('pairing-v2-code')), findsOneWidget);
      expect(find.text(_tooMany), findsNothing);

      // The limit is over: the next poll reads the approval.
      p.ended = null;
      await p.approve(tester);
      await p.sendCode(tester, '123456');
      expect(p.saved.secrets.values[deviceTokenKey], 'pirc_dev_v2');
    }, variant: _hosts);

    appTest("a proxy's 429 on the code keeps the request to send again", (
      tester,
    ) async {
      final p = _Pairing();
      await p.pump(tester);
      await p.begin(tester);
      await p.approve(tester);
      p.codeReply = _proxyLimit();
      await p.sendCode(tester, '123456');
      expect(find.text(_tooMany), findsOneWidget);
      expect(find.byKey(const Key('pairing-v2-code')), findsOneWidget);
      expect(p.saved.secrets.values[deviceTokenKey], isNull);

      p.codeReply = null;
      await p.sendCode(tester, '123456');
      expect(p.saved.secrets.values[deviceTokenKey], 'pirc_dev_v2');
    }, variant: _hosts);

    for (final status in [502, 503, 504]) {
      for (final (name, answer) in [
        ('page', ApiResponse(status, utf8.encode('<h1>Bad gateway</h1>'))),
        ('answer', apiError(status, 'unavailable')),
      ]) {
        appTest('a $status $name on a state read keeps the request', (
          tester,
        ) async {
          final p = _Pairing();
          await p.pump(tester);
          await p.begin(tester);
          p.ended = answer;
          await tester.pump(_poll);
          await tester.pumpAndSettle();
          p.ended = null;
          await p.approve(tester);
          await p.sendCode(tester, '123456');
          expect(p.saved.secrets.values[deviceTokenKey], p.token);
        });

        appTest('a $status $name on the code keeps the request', (
          tester,
        ) async {
          final p = _Pairing()..codeReply = answer;
          await p.pump(tester);
          await p.begin(tester);
          await p.approve(tester);
          await p.sendCode(tester, '123456');
          p.codeReply = null;
          await p.sendCode(tester, '123456');
          expect(p.saved.secrets.values[deviceTokenKey], p.token);
        });
      }
    }

    appTest('a lost answer to the right code pairs on the next press', (
      tester,
    ) async {
      final p = _Pairing()..loseAnswers = 1;
      await p.pump(tester);
      await p.begin(tester);
      // Sent before the app has read that the request was approved, so the
      // state reads go on meanwhile.
      p.status = 'approved';
      await p.sendCode(tester, '123456');
      // The Gateway claimed it: a state read now says that it ended.
      p.ended = apiError(410, 'pairing_ended');
      await tester.pump(_poll);
      await tester.pumpAndSettle();
      p.ended = null;

      await p.sendCode(tester, '123456');
      expect(p.saved.secrets.values[deviceTokenKey], p.token);
    });

    appTest('a state read still on its way does not end a sent code', (
      tester,
    ) async {
      final p = _Pairing();
      await p.pump(tester);
      await p.begin(tester);
      p.status = 'approved';
      final read = p.holdRead = Completer<void>();
      await tester.pump(_poll);
      p.holdRead = null;
      p.hold = Completer<void>();
      await tester.enterText(
        find.byKey(const Key('pairing-v2-code')),
        '123456',
      );
      await tester.tap(find.byKey(const Key('pairing-v2-claim')));
      await tester.pump();
      p.ended = apiError(410, 'pairing_ended');
      read.complete();
      await tester.pump();
      p.ended = null;
      p.hold!.complete();
      await tester.pumpAndSettle();
      expect(p.saved.secrets.values[deviceTokenKey], p.token);
    });

    appTest('a saved pairing waits offline and retries the connection', (
      tester,
    ) async {
      final p = _Pairing();
      final hold = Completer<void>();
      p.gateway
        ..failCapabilities = true
        ..holdCapabilityCall = 1
        ..holdAtCapability = hold;
      final container = await p.pump(tester);
      await p.begin(tester);
      await p.approve(tester);
      await tester.enterText(
        find.byKey(const Key('pairing-v2-code')),
        '123456',
      );
      await tester.tap(find.byKey(const Key('pairing-v2-claim')));
      for (var i = 0; i < 20 && p.gateway.capabilitiesCalls < 1; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      await tester.pump();
      expect(p.gateway.capabilitiesCalls, 1);
      expect(
        container.read(connectionProvider).phase,
        ConnectionPhase.connecting,
      );
      expect(container.read(routerProvider).state.uri.path, '/pair');
      expect(find.text('Paired and connected'), findsNothing);
      expect(p.saved.secrets.values[deviceTokenKey], 'pirc_dev_v2');

      hold.complete();
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).phase, ConnectionPhase.offline);
      expect(container.read(routerProvider).state.uri.path, '/pair');
      expect(find.byKey(const Key('pairing-v2-paired')), findsOneWidget);
      expect(find.text('The Gateway could not be reached.'), findsOneWidget);
      final retry = find.byKey(const Key('pairing-v2-retry'));
      expect(retry, findsOneWidget);
      expect(tester.widget(retry), isA<FilledButton>());
      expect(find.byKey(const Key('pairing-v2-start')), findsNothing);
      expect(find.byKey(const Key('pairing-v2-code')), findsNothing);
      expect(find.byKey(const Key('pairing-v2-claim')), findsNothing);
      expect(find.byKey(const Key('pairing-v2-restart')), findsNothing);
      expect(find.text('Paired. Connecting…'), findsNothing);
      expect(find.text('Paired and connected'), findsNothing);
      expect(p.created, hasLength(1));
      expect(p.saved.secrets.values[deviceTokenKey], 'pirc_dev_v2');
      final claimsBefore = p.claims.length;

      p.gateway.failCapabilities = false;
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(p.gateway.capabilitiesCalls, 2);
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      expect(container.read(routerProvider).state.uri.path, '/chat');
      expect(p.saved.secrets.values[deviceTokenKey], 'pirc_dev_v2');
      expect(p.created, hasLength(1));
      expect(p.claims.length, claimsBefore);
    }, variant: _hosts);

    appTest('a second press of Pair sends the code once', (tester) async {
      final p = _Pairing();
      final container = await p.pump(tester);
      await p.begin(tester);
      await p.approve(tester);
      p.hold = Completer<void>();
      await tester.enterText(
        find.byKey(const Key('pairing-v2-code')),
        '123456',
      );
      await tester.tap(find.byKey(const Key('pairing-v2-claim')));
      await tester.pump();
      expect(container.read(pairingV2Provider).phase, PairingV2Phase.claiming);
      expect(find.text('Checking…'), findsWidgets);

      Iterable<ApiRequest> withCode() =>
          p.claims.where((r) => (r.json! as Map).containsKey('code'));
      final claim = find.byKey(const Key('pairing-v2-claim'));
      expect(tester.widget<FilledButton>(claim).onPressed, isNull);
      await tester.tap(claim);
      unawaited(container.read(pairingV2Provider.notifier).claim('123456'));
      await tester.pump();
      expect(container.read(pairingV2Provider).phase, PairingV2Phase.claiming);
      expect(withCode(), hasLength(1));

      p.hold!.complete();
      await tester.pumpAndSettle();
      expect(p.saved.secrets.values[deviceTokenKey], 'pirc_dev_v2');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PrefKeys.gatewayUrl), 'https://gateway.test/');
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      expect(container.read(routerProvider).state.uri.path, '/chat');
      expect(p.created, hasLength(1));
    }, variant: _hosts);

    appTest('a browser that cannot open leaves the address to open', (
      tester,
    ) async {
      final p = _Pairing()..links.browserFails = true;
      await p.pump(tester);
      await p.begin(tester);
      expect(
        find.text(
          'The browser could not be opened. Open this address yourself:',
        ),
        findsOneWidget,
      );
      expect(find.text('https://gateway.test/?pair=p1'), findsOneWidget);
    }, variant: _hosts);
  });

  group('pairing v2 edges', () {
    appTest('a full account (409) keeps the request open', (tester) async {
      final p = _Pairing()
        ..codeReply = apiError(409, 'conflict', 'Too many devices');
      await p.pump(tester);
      await p.begin(tester);
      await p.approve(tester);
      await p.sendCode(tester, '123456');
      expect(
        find.text(
          'This account already has 10 paired devices. Remove one in a browser, then send the code again.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('pairing-v2-code')), findsOneWidget);
      // After a phone is removed, the same code pairs.
      p.codeReply = null;
      await p.sendCode(tester, '123456');
      expect(p.saved.secrets.values[deviceTokenKey], 'pirc_dev_v2');
    }, variant: _hosts);

    appTest('a 409 after the request ended means it expired', (tester) async {
      final p = _Pairing()
        ..codeReply = apiError(409, 'conflict', 'Too many devices');
      await p.pump(tester);
      await p.begin(tester);
      await p.approve(tester);
      p.now = _start.add(const Duration(minutes: 11));
      await p.sendCode(tester, '123456');
      expect(
        _status(tester),
        'The request expired. Start again to make a new one.',
      );
    }, variant: _hosts);

    appTest('a 410 after the request ended means it expired', (tester) async {
      final p = _Pairing();
      await p.pump(tester);
      await p.begin(tester);
      await p.approve(tester);
      p.now = _start.add(const Duration(minutes: 11));
      p.ended = apiError(410, 'pairing_ended');
      await p.sendCode(tester, '123456');
      expect(
        _status(tester),
        'The request expired. Start again to make a new one.',
      );
    }, variant: _hosts);

    appTest('the end time does not throw away a claim on its way', (
      tester,
    ) async {
      // A short request, so its end comes before the claim's time limit.
      final p = _Pairing()
        ..hold = Completer<void>()
        ..ttl = const Duration(seconds: 20);
      await p.pump(tester);
      await p.begin(tester);
      await p.approve(tester);
      await tester.enterText(
        find.byKey(const Key('pairing-v2-code')),
        '123456',
      );
      await tester.tap(find.byKey(const Key('pairing-v2-claim')));
      await tester.pump();
      // The request's end comes while the claim waits for its answer.
      p.now = _start.add(const Duration(seconds: 20));
      await tester.pump(const Duration(seconds: 20));
      expect(_status(tester), 'Checking…');
      p.hold!.complete();
      await tester.pumpAndSettle();
      expect(p.saved.secrets.values[deviceTokenKey], 'pirc_dev_v2');
    }, variant: _hosts);

    appTest('a claim answered after the end without a token expires', (
      tester,
    ) async {
      final p = _Pairing()
        ..hold = Completer<void>()
        ..ttl = const Duration(seconds: 20);
      await p.pump(tester);
      await p.begin(tester);
      await p.approve(tester);
      await tester.enterText(
        find.byKey(const Key('pairing-v2-code')),
        '000000',
      );
      await tester.tap(find.byKey(const Key('pairing-v2-claim')));
      await tester.pump();
      p.now = _start.add(const Duration(seconds: 20));
      await tester.pump(const Duration(seconds: 20));
      expect(_status(tester), 'Checking…');
      p.hold!.complete();
      await tester.pumpAndSettle();
      expect(
        _status(tester),
        'The request expired. Start again to make a new one.',
      );
    }, variant: _hosts);

    appTest('a failed save ends in a state that can start again', (
      tester,
    ) async {
      final p = _Pairing();
      final secrets = _FailingSecrets();
      await p.pump(tester, secrets: secrets);
      await p.begin(tester);
      await p.approve(tester);
      await p.sendCode(tester, '123456');
      // The write is tried a few times before it is given up.
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(secrets.writes, 3);
      expect(
        _status(tester),
        'This device could not save the pairing, so it was not kept. Start '
        'again. If it keeps failing, restart the device.',
      );
      await tester.tap(find.byKey(const Key('pairing-v2-restart')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pairing-v2-start')), findsOneWidget);
    }, variant: _hosts);

    appTest('a save refused once is tried again and pairs', (tester) async {
      final p = _Pairing();
      final secrets = _FailingSecrets(failures: 1);
      final container = await p.pump(tester, secrets: secrets);
      await p.begin(tester);
      await p.approve(tester);
      await p.sendCode(tester, '123456');
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(secrets.saved, p.token);
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
    }, variant: _hosts);

    appTest('a reply without a token is refused', (tester) async {
      final p = _Pairing()..token = '';
      await p.pump(tester);
      await p.begin(tester);
      await p.approve(tester);
      await p.sendCode(tester, '123456');
      expect(_status(tester), 'Pairing failed. Start again.');
      expect(p.saved.secrets.values, isEmpty);
    }, variant: _hosts);

    for (final path in [
      '//evil.test/?pair=p1',
      'https://evil.test/?pair=p1',
      '?pair=p1',
      '/\\evil.test/',
    ]) {
      appTest('an approval path of another site ($path) is not opened', (
        tester,
      ) async {
        final p = _Pairing()..approvePath = path;
        await p.pump(tester);
        await p.begin(tester);
        expect(_status(tester), 'Pairing failed. Start again.');
        expect(p.links.opened, isEmpty);
        expect(find.textContaining('evil.test'), findsNothing);
      }, variant: _hosts);
    }

    test('a Gateway address is an origin and nothing more', () {
      for (final text in ['https://gateway.test', ' https://gateway.test/ ']) {
        expect(gatewayOrigin(text), Uri.parse('https://gateway.test/'));
      }
      for (final text in [
        '',
        'gateway.test',
        'ftp://gateway.test',
        'https://gateway.test/api',
        'https://gateway.test/?a=b',
        'https://gateway.test/#a',
        'https://u:p@gateway.test',
      ]) {
        expect(gatewayOrigin(text), isNull, reason: text);
      }
    });

    test('approval addresses stay on the Gateway', () {
      final gateway = Uri.parse('https://gateway.test/');
      expect(
        approveAddressFor(gateway, '/?pair=p1'),
        Uri.parse('https://gateway.test/?pair=p1'),
      );
      expect(approveAddressFor(gateway, '//evil.test/'), isNull);
      expect(approveAddressFor(gateway, 'https://gateway.test/'), isNull);
      expect(approveAddressFor(gateway, 'pair'), isNull);
    });
  });

  group('pairing v2 states', () {
    appTest('a Gateway that cannot be reached says so', (tester) async {
      final p = _Pairing();
      p.gateway.json['POST /api/pairing/requests'] = (_) =>
          throw const TransportException('down');
      await p.pump(tester);
      await p.begin(tester);
      expect(_status(tester), 'The Gateway could not be reached.');
      expect(find.byKey(const Key('pairing-v2-code')), findsNothing);
      await tester.tap(find.byKey(const Key('pairing-v2-restart')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pairing-v2-start')), findsOneWidget);
    }, variant: _hosts);

    appTest('a code that cannot be sent keeps the request', (tester) async {
      final p = _Pairing();
      await p.pump(tester);
      await p.begin(tester);
      await p.approve(tester);
      var down = true;
      p.gateway.routes.insert(0, (request) async {
        if (down && request.path == '/api/pairing/requests/p1/claim') {
          throw const TransportException('down');
        }
        return null;
      });
      await p.sendCode(tester, '123456');
      expect(find.text('The Gateway could not be reached.'), findsOneWidget);
      expect(find.byKey(const Key('pairing-v2-code')), findsOneWidget);
      down = false;
      await p.sendCode(tester, '123456');
      expect(p.saved.secrets.values[deviceTokenKey], 'pirc_dev_v2');
    }, variant: _hosts);

    appTest('a Gateway that needs a newer app says so', (tester) async {
      final p = _Pairing()..createReply = apiError(426, 'upgrade_required');
      await p.pump(tester);
      await p.begin(tester);
      expect(
        _status(tester),
        'This app is too old for the Gateway. Update the app.',
      );
      expect(find.byKey(const Key('pairing-v2-code')), findsNothing);
      expect(p.saved.secrets.values, isEmpty);
    }, variant: _hosts);

    appTest('a restart drops an open request', (tester) async {
      final p = _Pairing();
      await p.pump(tester);
      await p.begin(tester);
      await p.approve(tester);
      expect(find.byKey(const Key('pairing-v2-code')), findsOneWidget);
      // The process ends: the verifier was only in memory.
      await disposeApp(tester);
      final claims = p.claims.length;
      await p.pump(tester);
      await tester.pump(_poll * 3);
      await tester.pumpAndSettle();
      expect(find.text('Pair this device'), findsOneWidget);
      expect(find.byKey(const Key('pairing-v2-code')), findsNothing);
      expect(find.byKey(const Key('pairing-v2-status')), findsNothing);
      expect(p.claims.length, claims);
      expect(p.created, hasLength(1));
      expect(p.saved.secrets.values, isEmpty);
    }, variant: _hosts);

    appTest('a v2 token rotates as any device token', (tester) async {
      final p = _Pairing();
      Map<String, Object?> device(Duration left) => {
        'id': 'd1',
        'name': _deviceName,
        'createdAt': _start.millisecondsSinceEpoch,
        'expiresAt': _start.add(left).millisecondsSinceEpoch,
        'lastUsedAt': _start.millisecondsSinceEpoch,
        'idleExpiresAt': _start.add(left).millisecondsSinceEpoch,
      };
      var rotations = 0;
      p.gateway.json['GET /api/device'] = (_) =>
          reply(200, {'device': device(const Duration(days: 2))});
      p.gateway.json['POST /api/device/rotate'] = (_) {
        rotations++;
        return reply(200, {
          'device': device(const Duration(days: 30)),
          'token': 'pirc_dev_v2_next',
        });
      };
      await p.pump(tester);
      await p.begin(tester);
      await p.approve(tester);
      await p.sendCode(tester, '123456');
      await tester.pumpAndSettle();
      expect(rotations, 1);
      expect(p.saved.secrets.values[deviceTokenKey], 'pirc_dev_v2_next');
    }, variant: _hosts);

    appTest('the Web build has no pairing screen', (tester) async {
      await pumpApp(
        tester,
        gateway: FakeGateway(),
        web: true,
        location: '/pair',
      );
      expect(find.text('Pair this device'), findsNothing);
      expect(find.byKey(const Key('pairing-v2-start')), findsNothing);
    });
  });

  group('scanner', () {
    appTest('a scanned address fills the pairing v2 address', (tester) async {
      final p = _Pairing();
      await p.pump(tester, scanner: FakeScanner(['https://other.test']));
      await tester.tap(find.byKey(const Key('pairing-scan')));
      await tester.pumpAndSettle();
      expect(find.text('https://other.test'), findsOneWidget);
      // The panel's next word: Continue, now the primary action.
      expect(
        find.descendant(
          of: find.byKey(const Key('pairing-v2-start')),
          matching: find.text('Continue'),
        ),
        findsOneWidget,
      );
      expect(p.created, isEmpty);
      expect(p.saved.secrets.values, isEmpty);
    });

    appTest('other codes, a closed scanner and failures', (tester) async {
      final gateway = FakeGateway();
      final saved = Saved.unpaired();
      final scanner = FakeScanner([
        'hello',
        'https://gateway.test/api',
        'pirc://other?url=https%3A%2F%2Fgateway.test&token=secret',
        null,
        const ScanFailure('SCAN_UNSUPPORTED'),
        const ScanFailure('SCAN_DOWNLOADING'),
        const ScanFailure('SCAN'),
      ]);
      await pumpApp(tester, gateway: gateway, saved: saved, scanner: scanner);
      Future<void> scan() async {
        await tester.tap(find.byKey(const Key('pairing-scan')));
        await tester.pumpAndSettle();
      }

      const other = 'This QR code is not a Gateway address.';
      await scan();
      expect(find.text(other), findsOneWidget);
      await scan();
      expect(find.text(other), findsOneWidget);
      await scan();
      expect(find.text(other), findsOneWidget);
      expect(find.textContaining('secret'), findsNothing);
      await scan();
      expect(find.text(other), findsNothing);
      await scan();
      expect(
        find.text('This device cannot scan QR codes. Type it in instead.'),
        findsOneWidget,
      );
      await scan();
      expect(
        find.text(
          'The scanner is still being installed. Try again in a moment.',
        ),
        findsOneWidget,
      );
      await scan();
      expect(
        find.text(
          'The scanner could not be opened. Try again, or type it in instead.',
        ),
        findsOneWidget,
      );
      expect(gateway.requests, isEmpty);
      expect(saved.secrets.values, isEmpty);
    });

    appTest('there is no scan button without the scanner', (tester) async {
      await pumpApp(tester, gateway: FakeGateway(), saved: Saved.unpaired());
      expect(find.byKey(const Key('pairing-scan')), findsNothing);
    });
  });
}

/// A secret store whose first [failures] writes fail, as a broken Keystore
/// does.
class _FailingSecrets implements SilentSecretStore {
  _FailingSecrets({this.failures = 1000});

  int failures;
  int writes = 0;
  String? saved;

  @override
  Future<bool> wasLost() async => false;

  @override
  Future<String?> read(String key) async => saved;

  @override
  Future<void> write(String key, String value) async {
    writes++;
    if (failures > 0) {
      failures--;
      throw PlatformException(code: 'CREDENTIALS');
    }
    saved = value;
  }

  @override
  Future<void> delete(String key) async => saved = null;
}
