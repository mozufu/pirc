import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/connection_screens.dart';
import 'package:pirc_app/src/connection/pairing.dart';
import 'package:pirc_app/src/connection/pairing_v2.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/first_run/onboarding_avatar.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/links.dart';
import 'package:pirc_app/src/platform/scanner.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';
import 'support/welcome_test_harness.dart';

const _link = 'pirc://pair?url=https%3A%2F%2Fgateway.test&token=new-token';
final _now = DateTime(2026, 11, 27, 9);
const _poll = Duration(seconds: 1);

OnboardingMood _mood(WidgetTester tester) {
  final avatar = tester.widget<OnboardingAvatar>(find.byType(OnboardingAvatar));
  return avatar.mood;
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  int max = 80,
}) async {
  for (var i = 0; i < max && !condition(); i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
}

final _avatarFinder = find.byKey(const Key('pairing-avatar'));
final _v2Address = find.byKey(const Key('pairing-v2-address'));
final _v2Name = find.byKey(const Key('pairing-v2-name'));
final _v2Start = find.byKey(const Key('pairing-v2-start'));
final _v2Code = find.byKey(const Key('pairing-v2-code'));
final _v2Claim = find.byKey(const Key('pairing-v2-claim'));

/// A Gateway whose capabilities calls can be held or made to fail, for
/// observing the real connecting and offline pairing states.
class _CapabilityGateway extends FakeGateway {
  final holds = <int, Completer<void>>{};
  int capabilitiesCalls = 0;
  bool failCapabilities = false;
  int failFrom = 1;

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (request.method == 'GET' && request.path == '/api/capabilities') {
      capabilitiesCalls++;
      final hold = holds.remove(capabilitiesCalls);
      if (hold != null) {
        requests.add(request);
        await hold.future;
        return reply(200, capabilities);
      }
      if (failCapabilities && capabilitiesCalls >= failFrom) {
        requests.add(request);
        throw const TransportException('down');
      }
    }
    return super.answer(request);
  }
}

/// A Gateway that refuses the saved token (401) so the old pairing expired.
class _RefusingGateway extends FakeGateway {
  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (request.method == 'GET' && request.path == '/api/capabilities') {
      requests.add(request);
      return apiError(401, 'unauthenticated');
    }
    return super.answer(request);
  }
}

/// A Gateway with one pairing v2 request, `p1`, covering every real phase.
class _V2Gateway extends FakeGateway {
  _V2Gateway() {
    json['POST /api/pairing/requests'] = (request) {
      created.add(request);
      return createReply ??
          reply(201, {
            'id': 'p1',
            'expiresAt': now.add(ttl).millisecondsSinceEpoch,
            'serverNow': now.millisecondsSinceEpoch,
            'approvePath': approvePath,
          });
    };
    routes.add((request) async {
      if (request.path != '/api/pairing/requests/p1/claim') return null;
      claims.add(request);
      final body = request.json! as Map<String, Object?>;
      final code = body['code'] as String?;
      if (code != null) {
        final hold = holdClaim;
        if (hold != null) {
          holdClaim = null;
          await hold.future;
        }
        if (codeReply != null) return codeReply!;
      }
      if (ended != null) return ended!;
      if (code == null || status == 'pending') {
        return reply(202, {
          'status': status,
          'expiresAt': now.add(ttl).millisecondsSinceEpoch,
          'serverNow': now.millisecondsSinceEpoch,
        });
      }
      if (code != '123456') {
        wrong++;
        if (wrong >= maxWrong) return apiError(410, 'pairing_ended');
        return reply(403, {
          'error': {
            'code': 'invalid_code',
            'message': 'The confirmation code is wrong',
            'details': {'attemptsLeft': maxWrong - wrong},
          },
        });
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

  final links = FakeAppLinks();
  final created = <ApiRequest>[];
  final claims = <ApiRequest>[];
  DateTime now = _now;
  String status = 'pending';
  ApiResponse? createReply;
  ApiResponse? codeReply;
  ApiResponse? ended;
  Completer<void>? holdCreate;
  Completer<void>? holdClaim;
  final holds = <int, Completer<void>>{};
  int capabilitiesCalls = 0;
  bool failCapabilities = false;
  int failFrom = 1;
  int maxWrong = 5;
  int wrong = 0;
  String token = 'pirc_dev_v2';
  String approvePath = '/?pair=p1';
  Duration ttl = const Duration(minutes: 10);

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (request.method == 'GET' && request.path == '/api/capabilities') {
      capabilitiesCalls++;
      final hold = holds.remove(capabilitiesCalls);
      if (hold != null) {
        requests.add(request);
        await hold.future;
        return reply(200, capabilities);
      }
      if (failCapabilities && capabilitiesCalls >= failFrom) {
        requests.add(request);
        throw const TransportException('down');
      }
    }
    if (request.method == 'POST' && request.path == '/api/pairing/requests') {
      final hold = holdCreate;
      if (hold != null) {
        holdCreate = null;
        await hold.future;
      }
    }
    return super.answer(request);
  }
}

Future<ProviderContainer> _pumpV2(
  WidgetTester tester,
  _V2Gateway gateway, {
  Scanner? scanner,
  bool reduceMotion = true,
  SecretStore? secrets,
}) => pumpApp(
  tester,
  gateway: gateway,
  saved: Saved.unpaired(),
  width: 375,
  height: 812,
  links: gateway.links,
  scanner: scanner,
  reduceMotion: reduceMotion,
  platformSecrets: secrets != null,
  overrides: [
    if (secrets != null) secretStoreProvider.overrideWithValue(secrets),
    pairingV2EnabledProvider.overrideWithValue(true),
    pairingV2PollIntervalProvider.overrideWithValue(_poll),
    clockProvider.overrideWithValue(() => gateway.now),
  ],
);

Future<void> _openV2Address(WidgetTester tester) async {
  if (_v2Address.evaluate().isEmpty) {
    await _tapVisible(tester, find.byKey(const Key('pairing-mode-toggle')));
    await tester.pumpAndSettle();
  }
}

Future<void> _startV2(
  WidgetTester tester, {
  String address = 'https://gateway.test',
  String? name,
}) async {
  await _openV2Address(tester);
  await tester.enterText(_v2Address, address);
  if (name != null) await tester.enterText(_v2Name, name);
  await tester.pump();
  await _tapVisible(tester, _v2Start);
  await tester.pump();
}

Future<void> _approveV2(WidgetTester tester, _V2Gateway gateway) async {
  gateway.status = 'approved';
  await tester.pump(_poll);
  await tester.pumpAndSettle();
}

Future<void> _sendCode(
  WidgetTester tester,
  String code, {
  bool settle = true,
}) async {
  await tester.ensureVisible(_v2Code);
  await tester.pump();
  await tester.enterText(_v2Code, code);
  await _tapVisible(tester, _v2Claim);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

/// A secret store whose token write waits until the test completes it, to
/// observe the saved-but-not-yet-online pairing state.
class _HeldSecrets implements SecretStore {
  _HeldSecrets(this.hold);
  final Completer<void> hold;
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    await hold.future;
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

class _FixedConnection extends ConnectionController {
  _FixedConnection(this._initial);
  final ConnectionStatus _initial;

  @override
  ConnectionStatus build() => _initial;

  void update(ConnectionStatus status) => state = status;
}

class _FixedPairing extends PairingController {
  _FixedPairing(this._initial);
  final PairingState _initial;

  @override
  PairingState build() => _initial;
}

class _FixedV2 extends PairingV2Controller {
  _FixedV2(this._initial);
  final PairingV2State _initial;

  @override
  PairingV2State build() => _initial;
}

void main() {
  appTest('the pairing screen shows one stable 64 px centered avatar above '
      'the heading with token spacing', (tester) async {
    await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved.unpaired(),
      width: 375,
      height: 812,
      reduceMotion: true,
      overrides: [pairingV2EnabledProvider.overrideWithValue(true)],
    );
    expect(find.byType(OnboardingAvatar), findsOneWidget);
    final avatar = tester.widget<OnboardingAvatar>(
      find.byType(OnboardingAvatar),
    );
    expect(avatar.diameter, 64);
    expect(avatar.mood, OnboardingMood.idle);
    final avatarRect = tester.getRect(_avatarFinder);
    expect(avatarRect.size, const Size(64, 64));
    expect(avatarRect.center.dx, closeTo(375 / 2, 0.5));
    expect(avatarRect.top, greaterThanOrEqualTo(0));
    expect(avatarRect.bottom, lessThanOrEqualTo(812));
    final heading = find.text('Pair this device');
    expect(
      tester.getRect(heading).top - avatarRect.bottom,
      closeTo(PircSpacing.stackLg, 0.01),
    );
    final before = tester.element(_avatarFinder);

    // v1 invalid keeps the same avatar element above the error.
    await tester.enterText(find.byKey(const Key('pairing-link')), 'not-a-link');
    await _tapVisible(tester, find.byKey(const Key('pairing-submit')));
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.failed);
    expect(find.byType(OnboardingAvatar), findsOneWidget);
    expect(identical(before, tester.element(_avatarFinder)), isTrue);
    expect(find.text('This is not a pairing link.'), findsOneWidget);

    // Switching to the v2 address keeps the same element, mood and geometry.
    await _tapVisible(tester, find.byKey(const Key('pairing-mode-toggle')));
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.idle);
    expect(find.byType(OnboardingAvatar), findsOneWidget);
    expect(identical(before, tester.element(_avatarFinder)), isTrue);
    expect(tester.getRect(_avatarFinder).size, const Size(64, 64));
    expect(
      tester.getRect(find.text('Pair with a browser')).top -
          tester.getRect(_avatarFinder).bottom,
      closeTo(PircSpacing.stackLg, 0.01),
    );
  });

  appTest('the avatar stays visible above the keyboard and in a tiny '
      'viewport without overflow', (tester) async {
    await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved.unpaired(),
      width: 375,
      height: 667,
      scanner: FakeScanner(),
      reduceMotion: true,
    );
    var avatarRect = tester.getRect(_avatarFinder);
    expect(avatarRect.top, greaterThanOrEqualTo(0));
    expect(avatarRect.bottom, lessThanOrEqualTo(667));

    const keyboard = 280.0;
    tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    final visibleBottom = 667 - keyboard;
    avatarRect = tester.getRect(_avatarFinder);
    expect(avatarRect.top, greaterThanOrEqualTo(0));
    expect(avatarRect.bottom, lessThanOrEqualTo(visibleBottom));
    final scan = tester.getRect(find.byKey(const Key('pairing-scan')));
    expect(scan.top, greaterThanOrEqualTo(0));
    expect(scan.bottom, lessThanOrEqualTo(visibleBottom));

    await disposeApp(tester);
    tester.view.resetViewInsets();
    await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved.unpaired(),
      width: 320,
      height: 360,
      reduceMotion: true,
    );
    expect(tester.takeException(), isNull);
    avatarRect = tester.getRect(_avatarFinder);
    expect(avatarRect.size, const Size(64, 64));
    expect(avatarRect.top, greaterThanOrEqualTo(0));
    expect(avatarRect.bottom, lessThanOrEqualTo(360));

    tester.view.viewInsets = const FakeViewPadding(bottom: 140);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    expect(tester.takeException(), isNull);
    avatarRect = tester.getRect(_avatarFinder);
    expect(avatarRect.top, greaterThanOrEqualTo(0));
    expect(avatarRect.bottom, lessThanOrEqualTo(220));
    final submit = find.byKey(const Key('pairing-submit'));
    await tester.ensureVisible(submit);
    await tester.pump();
    expect(tester.takeException(), isNull);
    final submitRect = tester.getRect(submit);
    expect(submitRect.top, greaterThanOrEqualTo(0));
    expect(submitRect.bottom, lessThanOrEqualTo(220));
    expect(submitRect.right, lessThanOrEqualTo(320));
  });

  appTest('v1 maps idle, invalid and unreachable to the avatar mood and '
      'keeps the input and error text', (tester) async {
    final gateway = FakeGateway();
    await pumpApp(
      tester,
      gateway: gateway,
      saved: Saved.unpaired(),
      width: 375,
      height: 812,
      reduceMotion: true,
    );
    expect(_mood(tester), OnboardingMood.idle);

    final field = find.byKey(const Key('pairing-link'));
    await tester.enterText(field, 'https://gateway.test/pair');
    await _tapVisible(tester, find.byKey(const Key('pairing-submit')));
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.failed);
    expect(find.text('This is not a pairing link.'), findsOneWidget);
    expect(
      tester.widget<TextField>(field).controller!.text,
      'https://gateway.test/pair',
    );

    gateway.sendError = const TransportException('down');
    await tester.enterText(field, _link);
    await _tapVisible(tester, find.byKey(const Key('pairing-submit')));
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.failed);
    expect(find.text('The Gateway could not be reached.'), findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, _link);
  });

  appTest('an invalid scan or scan failure maps to failed and a cancelled '
      'scan returns to idle', (tester) async {
    final scanner = FakeScanner([
      'not-a-pairing-code',
      null,
      const ScanFailure('SCAN'),
    ]);
    final gateway = FakeGateway();
    await pumpApp(
      tester,
      gateway: gateway,
      saved: Saved.unpaired(),
      width: 375,
      height: 812,
      scanner: scanner,
      reduceMotion: true,
    );
    expect(_mood(tester), OnboardingMood.idle);
    final scan = find.byKey(const Key('pairing-scan'));
    await _tapVisible(tester, scan);
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.failed);
    expect(find.text('This QR code is not a pairing link.'), findsOneWidget);

    await _tapVisible(tester, scan);
    await tester.pumpAndSettle();
    expect(scanner.scans, 2);
    expect(_mood(tester), OnboardingMood.idle);
    expect(find.text('This QR code is not a pairing link.'), findsNothing);

    await _tapVisible(tester, scan);
    await tester.pumpAndSettle();
    expect(scanner.scans, 3);
    expect(_mood(tester), OnboardingMood.failed);
    expect(
      find.text(
        'The scanner could not be opened. Try again, or paste the link.',
      ),
      findsOneWidget,
    );
    expect(gateway.requests, isEmpty);
  });

  appTest('deep link confirmation awaits, checking is thinking, and success '
      'waits for the real online connection', (tester) async {
    final hold = Completer<void>();
    final gateway = _CapabilityGateway()..holds[1] = hold;
    final links = FakeAppLinks(initial: _link);
    final saved = Saved.unpaired();
    final container = await pumpApp(
      tester,
      gateway: gateway,
      saved: saved,
      width: 375,
      height: 812,
      links: links,
      reduceMotion: true,
    );
    final handle = tester.ensureSemantics();
    expect(_mood(tester), OnboardingMood.awaiting);
    expect(
      find.text(
        'A pairing link for gateway.test was opened. Tap Pair to use it.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('new-token'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('new-token')), findsNothing);
    expect(gateway.requests, isEmpty);
    expect(saved.secrets.values, isEmpty);
    final before = tester.element(_avatarFinder);

    await _tapVisible(tester, find.byKey(const Key('pairing-submit')));
    await _pumpUntil(tester, () => gateway.capabilitiesCalls == 1);
    await tester.pump();
    expect(_mood(tester), OnboardingMood.thinking);
    expect(identical(before, tester.element(_avatarFinder)), isTrue);
    expect(find.text('Checking…'), findsOneWidget);
    expect(find.text('Paired and connected'), findsNothing);
    expect(find.byKey(const Key('pairing-success')), findsNothing);
    expect(saved.secrets.values, isEmpty);

    hold.complete();
    await tester.pumpAndSettle();
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
    expect(saved.secrets.values[deviceTokenKey], 'new-token');
    expect(find.byKey(const Key('pairing-submit')), findsNothing);
    expect(find.byKey(const Key('pairing-success')), findsOneWidget);
    expect(find.text('Paired and connected'), findsOneWidget);
    expect(find.byType(OnboardingAvatar), findsNothing);
    handle.dispose();
  });

  appTest('an expired pairing maps to failed and keeps its notice, while a '
      'pending deep-link confirmation is awaiting', (tester) async {
    await pumpApp(
      tester,
      gateway: _RefusingGateway(),
      saved: Saved(),
      width: 375,
      height: 812,
      reduceMotion: true,
    );
    expect(_mood(tester), OnboardingMood.failed);
    expect(
      find.text('Pairing expired; your settings are kept.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('pairing-expired')), findsOneWidget);
    await disposeApp(tester);

    final gateway = _RefusingGateway();
    final links = FakeAppLinks();
    await pumpApp(
      tester,
      gateway: gateway,
      saved: Saved(),
      width: 375,
      height: 812,
      links: links,
      reduceMotion: true,
    );
    expect(_mood(tester), OnboardingMood.failed);
    links.push(_link);
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.awaiting);
    expect(
      find.text('Pairing expired; your settings are kept.'),
      findsOneWidget,
    );
    expect(
      find.text(
        'A pairing link for gateway.test was opened. Tap Pair to use it.',
      ),
      findsOneWidget,
    );
  });

  appTest('v2 address maps scan and validation errors to failed and recovers '
      'to idle', (tester) async {
    final gateway = _V2Gateway();
    final scanner = FakeScanner([
      'not-a-gateway-address',
      'https://other.test',
    ]);
    await _pumpV2(tester, gateway, scanner: scanner);
    expect(_mood(tester), OnboardingMood.idle);
    await _openV2Address(tester);
    expect(_mood(tester), OnboardingMood.idle);
    final scan = find.byKey(const Key('pairing-scan'));
    await _tapVisible(tester, scan);
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.failed);
    expect(
      find.text('This QR code is not a pairing link or a Gateway address.'),
      findsOneWidget,
    );

    await _tapVisible(tester, scan);
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.idle);
    expect(
      tester.widget<TextField>(_v2Address).controller!.text,
      'https://other.test',
    );
    expect(
      find.text('This QR code is not a pairing link or a Gateway address.'),
      findsNothing,
    );

    await tester.enterText(_v2Name, '');
    await tester.enterText(_v2Address, 'https://gateway.test');
    await _tapVisible(tester, _v2Start);
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.failed);
    expect(
      find.text('Give a device name of 1 to 100 characters.'),
      findsOneWidget,
    );

    await tester.enterText(_v2Name, 'Android phone');
    await tester.enterText(_v2Address, 'gateway.test/api');
    await _tapVisible(tester, _v2Start);
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.failed);
    expect(
      find.text('This is not a Gateway address, such as https://pirc.example.'),
      findsOneWidget,
    );
    expect(gateway.created, isEmpty);
  });

  appTest('v2 maps creating and claiming to thinking, waiting and approved '
      'to awaiting, and wrong code to failed', (tester) async {
    final createHold = Completer<void>();
    final gateway = _V2Gateway()
      ..links.browserFails = true
      ..holdCreate = createHold;
    final container = await _pumpV2(tester, gateway);
    await _openV2Address(tester);
    expect(_mood(tester), OnboardingMood.idle);
    final before = tester.element(_avatarFinder);

    await tester.enterText(_v2Address, 'https://gateway.test');
    await tester.pump();
    await _tapVisible(tester, _v2Start);
    await tester.pump();
    expect(container.read(pairingV2Provider).phase, PairingV2Phase.creating);
    expect(_mood(tester), OnboardingMood.thinking);
    expect(find.text('Asking the Gateway…'), findsOneWidget);
    expect(gateway.created, isEmpty);

    createHold.complete();
    await tester.pumpAndSettle();
    expect(container.read(pairingV2Provider).phase, PairingV2Phase.waiting);
    expect(_mood(tester), OnboardingMood.awaiting);
    expect(
      find.text('Waiting for the approval in the browser…'),
      findsOneWidget,
    );
    // A browser warning does not turn the awaiting state into a failure.
    expect(
      find.text('The browser could not be opened. Open this address yourself:'),
      findsOneWidget,
    );

    await _approveV2(tester, gateway);
    expect(container.read(pairingV2Provider).phase, PairingV2Phase.approved);
    expect(_mood(tester), OnboardingMood.awaiting);
    expect(
      find.text('Approved. Type the 6-digit code that the browser shows.'),
      findsOneWidget,
    );

    await _sendCode(tester, '000000');
    expect(container.read(pairingV2Provider).phase, PairingV2Phase.wrongCode);
    expect(_mood(tester), OnboardingMood.failed);
    expect(find.text('Wrong code. 4 tries left.'), findsOneWidget);
    expect(_v2Code, findsOneWidget);
    expect(identical(before, tester.element(_avatarFinder)), isTrue);

    final claimHold = Completer<void>();
    gateway.holdClaim = claimHold;
    await _sendCode(tester, '123456', settle: false);
    expect(container.read(pairingV2Provider).phase, PairingV2Phase.claiming);
    expect(_mood(tester), OnboardingMood.thinking);
    expect(find.text('Checking…'), findsOneWidget);
    expect(find.text('Paired and connected'), findsNothing);

    claimHold.complete();
    await tester.pumpAndSettle();
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
    expect(find.byKey(const Key('pairing-v2-code')), findsNothing);
    expect(find.byKey(const Key('pairing-success')), findsOneWidget);
    expect(find.text('Paired and connected'), findsOneWidget);
  });

  appTest('v2 wrong code exhaustion, denied, expired and failed map to failed '
      'with their existing text', (tester) async {
    // Five wrong codes end the request.
    final wrong = _V2Gateway()..maxWrong = 5;
    await _pumpV2(tester, wrong);
    await _startV2(tester);
    await tester.pumpAndSettle();
    await _approveV2(tester, wrong);
    for (var i = 0; i < 5; i++) {
      await _sendCode(tester, '000000');
    }
    expect(_mood(tester), OnboardingMood.failed);
    expect(
      find.text(
        'Too many wrong codes ended this request. Start again to make a new one.',
      ),
      findsOneWidget,
    );
    expect(_v2Code, findsNothing);
    await disposeApp(tester);

    // Denied in the browser.
    final denied = _V2Gateway();
    await _pumpV2(tester, denied);
    await _startV2(tester);
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.awaiting);
    denied.ended = apiError(410, 'pairing_ended');
    await tester.pump(_poll);
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.failed);
    expect(
      find.text(
        'The request was denied in the browser. Start again to make a new one.',
      ),
      findsOneWidget,
    );
    await _tapVisible(tester, find.byKey(const Key('pairing-v2-restart')));
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.idle);
    await disposeApp(tester);

    // Expired before approval.
    final expired = _V2Gateway()..ttl = const Duration(seconds: 2);
    await _pumpV2(tester, expired);
    await _startV2(tester);
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.awaiting);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.failed);
    expect(
      find.text('The request expired. Start again to make a new one.'),
      findsOneWidget,
    );
    await disposeApp(tester);

    // A Gateway that answers 429.
    final failed = _V2Gateway()
      ..createReply = apiError(429, 'too_many_requests');
    await _pumpV2(tester, failed);
    await _startV2(tester);
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.failed);
    expect(
      find.text(
        'Too many pairing requests are open on the Gateway. Try again in a few minutes.',
      ),
      findsOneWidget,
    );
  });

  appTest('saved v2 pairing is failed offline with its retry and only '
      'succeeds after the real online retry', (tester) async {
    final gateway = _V2Gateway()
      ..failCapabilities = true
      ..failFrom = 1;
    await _pumpV2(tester, gateway);
    await _startV2(tester);
    await tester.pumpAndSettle();
    await _approveV2(tester, gateway);
    await _sendCode(tester, '123456');
    expect(find.byKey(const Key('pairing-v2-paired')), findsOneWidget);
    expect(_mood(tester), OnboardingMood.failed);
    expect(find.text('The Gateway could not be reached.'), findsOneWidget);
    expect(find.byKey(const Key('pairing-v2-retry')), findsOneWidget);
    expect(find.text('Paired and connected'), findsNothing);
    expect(gateway.created, hasLength(1));
    final claimsBefore = gateway.claims.length;

    gateway.failCapabilities = false;
    await _tapVisible(tester, find.byKey(const Key('pairing-v2-retry')));
    await tester.pumpAndSettle();
    expect(gateway.capabilitiesCalls, 2);
    expect(gateway.created, hasLength(1));
    expect(gateway.claims, hasLength(claimsBefore));
    expect(find.byKey(const Key('pairing-success')), findsOneWidget);
    expect(find.text('Paired and connected'), findsOneWidget);
  });

  appTest('v2 paired state is thinking while credentials save, failed '
      'offline or on error, and success only once online', (tester) async {
    final hold = Completer<void>();
    final secrets = _HeldSecrets(hold);
    final gateway = _V2Gateway();
    await _pumpV2(tester, gateway, secrets: secrets);
    await _startV2(tester);
    await tester.pumpAndSettle();
    await _approveV2(tester, gateway);
    await _sendCode(tester, '123456', settle: false);
    await _pumpUntil(tester, () => gateway.claims.length == 2);
    await tester.pump();
    expect(_mood(tester), OnboardingMood.thinking);
    expect(find.text('Checking…'), findsOneWidget);
    expect(find.text('Paired and connected'), findsNothing);
    expect(find.byKey(const Key('pairing-v2-paired')), findsOneWidget);

    hold.complete();
    await tester.pumpAndSettle();
    expect(secrets.values[deviceTokenKey], 'pirc_dev_v2');
    expect(find.byKey(const Key('pairing-success')), findsOneWidget);
    expect(find.text('Paired and connected'), findsOneWidget);
  });

  appTest('saved v1 credentials map connecting to thinking, offline to '
      'failed with retry, and online success after retry', (tester) async {
    final gateway = _CapabilityGateway()
      ..failCapabilities = true
      ..failFrom = 2;
    await pumpApp(
      tester,
      gateway: gateway,
      saved: Saved.unpaired(),
      width: 375,
      height: 812,
      reduceMotion: true,
    );
    await tester.enterText(find.byKey(const Key('pairing-link')), _link);
    await _tapVisible(tester, find.byKey(const Key('pairing-submit')));
    await tester.pumpAndSettle();
    expect(gateway.capabilitiesCalls, 2);
    expect(_mood(tester), OnboardingMood.failed);
    expect(find.text('The Gateway could not be reached.'), findsOneWidget);
    final retry = find.byKey(const Key('pairing-retry'));
    expect(retry, findsOneWidget);
    expect(tester.widget(retry), isA<FilledButton>());
    expect(find.text('Paired and connected'), findsNothing);

    gateway.failCapabilities = false;
    await _tapVisible(tester, retry);
    await tester.pumpAndSettle();
    expect(gateway.capabilitiesCalls, 3);
    expect(find.byKey(const Key('pairing-success')), findsOneWidget);
    expect(find.text('Paired and connected'), findsOneWidget);
  });

  appTest('controlled saved pairing and v2 paired states map connecting '
      'thinking, offline failed and online success', (tester) async {
    final connection = _FixedConnection(
      const ConnectionStatus(ConnectionPhase.connecting),
    );
    await pumpFirstRunApp(
      tester,
      const PairingScreen(),
      disableAnimations: true,
      overrides: [
        connectionProvider.overrideWith(() => connection),
        pairingProvider.overrideWith(
          () => _FixedPairing(const PairingState(PairingPhase.paired)),
        ),
        scannerProvider.overrideWithValue(null),
        appLinksProvider.overrideWithValue(null),
      ],
    );
    expect(_mood(tester), OnboardingMood.thinking);
    expect(find.text('Checking…'), findsOneWidget);
    expect(find.byKey(const Key('pairing-status')), findsOneWidget);

    connection.update(const ConnectionStatus(ConnectionPhase.offline));
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.failed);
    expect(find.text('The Gateway could not be reached.'), findsOneWidget);
    expect(find.byKey(const Key('pairing-retry')), findsOneWidget);

    connection.update(const ConnectionStatus(ConnectionPhase.online));
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.success);
    await disposeApp(tester);

    final v2Connection = _FixedConnection(
      const ConnectionStatus(ConnectionPhase.connecting),
    );
    await pumpFirstRunApp(
      tester,
      const PairingScreen(),
      disableAnimations: true,
      overrides: [
        connectionProvider.overrideWith(() => v2Connection),
        pairingV2EnabledProvider.overrideWithValue(true),
        pairingV2Provider.overrideWith(
          () => _FixedV2(
            const PairingV2State(
              PairingV2Phase.paired,
              deviceName: 'Android phone',
            ),
          ),
        ),
        scannerProvider.overrideWithValue(null),
        appLinksProvider.overrideWithValue(null),
      ],
    );
    expect(_mood(tester), OnboardingMood.thinking);
    expect(find.byKey(const Key('pairing-v2-status')), findsOneWidget);

    v2Connection.update(const ConnectionStatus(ConnectionPhase.offline));
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.failed);
    expect(find.text('The Gateway could not be reached.'), findsOneWidget);
    expect(find.byKey(const Key('pairing-v2-retry')), findsOneWidget);

    v2Connection.update(const ConnectionStatus(ConnectionPhase.online));
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.success);
  });

  appTest('default full motion renders awaiting and thinking with bounded '
      'pumps and never reports premature success', (tester) async {
    final hold = Completer<void>();
    final gateway = _CapabilityGateway()..holds[1] = hold;
    final links = FakeAppLinks();
    final saved = Saved.unpaired();
    final container = await pumpApp(
      tester,
      gateway: gateway,
      saved: saved,
      width: 375,
      height: 812,
      links: links,
      settle: false,
    );
    await _pumpUntil(
      tester,
      () => find.byType(OnboardingAvatar).evaluate().isNotEmpty,
    );
    expect(find.byType(OnboardingAvatar), findsOneWidget);
    expect(_mood(tester), OnboardingMood.idle);
    expect(
      PircMotionPolicy.of(tester.element(find.byType(OnboardingAvatar))).isFull,
      isTrue,
    );
    final before = tester.element(_avatarFinder);

    links.push(_link);
    await _pumpUntil(
      tester,
      () => find
          .text(
            'A pairing link for gateway.test was opened. Tap Pair to use it.',
          )
          .evaluate()
          .isNotEmpty,
    );
    expect(_mood(tester), OnboardingMood.awaiting);
    expect(identical(before, tester.element(_avatarFinder)), isTrue);
    // Bounded pumps while the real avatar ticks in the default mode.
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.takeException(), isNull);
    expect(_mood(tester), OnboardingMood.awaiting);
    expect(find.byKey(const Key('pairing-success')), findsNothing);

    await _tapVisible(tester, find.byKey(const Key('pairing-submit')));
    await _pumpUntil(tester, () => gateway.capabilitiesCalls == 1);
    await tester.pump();
    expect(_mood(tester), OnboardingMood.thinking);
    expect(identical(before, tester.element(_avatarFinder)), isTrue);
    expect(find.text('Checking…'), findsOneWidget);
    expect(find.text('Paired and connected'), findsNothing);
    expect(saved.secrets.values, isEmpty);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.takeException(), isNull);
    expect(_mood(tester), OnboardingMood.thinking);

    hold.complete();
    await _pumpUntil(
      tester,
      () => container.read(connectionProvider).phase == ConnectionPhase.online,
    );
    await _pumpUntil(
      tester,
      () => find.byKey(const Key('pairing-success')).evaluate().isNotEmpty,
    );
    expect(find.byKey(const Key('pairing-submit')), findsNothing);
    expect(saved.secrets.values[deviceTokenKey], 'new-token');
    expect(find.byKey(const Key('pairing-success')), findsOneWidget);
    expect(find.text('Paired and connected'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
