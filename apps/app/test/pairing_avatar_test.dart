import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/pairing_v2.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/first_run/onboarding_avatar.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/links.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/platform/scanner.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';

const _link = 'pirc://pair?url=https%3A%2F%2Fgateway.test&token=new-token';
final _now = DateTime(2026, 11, 27, 9);
const _poll = Duration(seconds: 1);

final _avatar = find.byKey(const Key('pairing-avatar'));
final _toastAvatar = find.byKey(const Key('pairing-success-avatar'));
final _v2Address = find.byKey(const Key('pairing-v2-address'));
final _v2Name = find.byKey(const Key('pairing-v2-name'));
final _v2Start = find.byKey(const Key('pairing-v2-start'));
final _v2Code = find.byKey(const Key('pairing-v2-code'));
final _v2Claim = find.byKey(const Key('pairing-v2-claim'));

OnboardingMood _mood(WidgetTester tester) =>
    tester.widget<OnboardingAvatar>(_avatar).mood;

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

void _expectFailed(WidgetTester tester, String text) {
  expect(_mood(tester), OnboardingMood.failed);
  expect(find.text(text), findsOneWidget);
}

void _expectPairingSuccessToast(WidgetTester tester) {
  expect(find.byKey(const Key('pairing-success')), findsOneWidget);
  expect(find.text('Paired and connected'), findsOneWidget);
  final toast = tester.widget<OnboardingAvatar>(_toastAvatar);
  expect(toast.mood, OnboardingMood.success);
  expect(toast.diameter, 24);
}

/// One Gateway covering the v1 capability states and the v2 request states.
class _Gateway extends FakeGateway {
  _Gateway() {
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
        if (throwClaimOnCode) throw const TransportException('down');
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
  bool refuseCapabilities = false;
  bool failCapabilities = false;
  int failFrom = 1;
  bool throwClaimOnCode = false;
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
      if (refuseCapabilities) {
        requests.add(request);
        return apiError(401, 'unauthenticated');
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

Future<ProviderContainer> _pumpPairing(
  WidgetTester tester,
  _Gateway gateway, {
  Saved? saved,
  Scanner? scanner,
  AppLinks? links,
  SecretStore? secrets,
  bool v2 = false,
  double width = 375,
  double height = 812,
  bool reduceMotion = true,
  bool settle = true,
}) => pumpApp(
  tester,
  gateway: gateway,
  saved: saved ?? Saved.unpaired(),
  width: width,
  height: height,
  links: links ?? (v2 ? gateway.links : null),
  scanner: scanner,
  reduceMotion: reduceMotion,
  settle: settle,
  platformSecrets: secrets != null,
  overrides: [
    if (secrets != null) secretStoreProvider.overrideWithValue(secrets),
    if (v2) ...[
      pairingV2PollIntervalProvider.overrideWithValue(_poll),
      clockProvider.overrideWithValue(() => gateway.now),
    ],
  ],
);

Future<void> _openV2Address(WidgetTester tester) async {
  if (_v2Address.evaluate().isEmpty) {
    await _tapVisible(tester, find.byKey(const Key('pairing-manual-toggle')));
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

Future<void> _approveV2(WidgetTester tester, _Gateway gateway) async {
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

/// A secret store whose token write waits until the test completes it.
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

void main() {
  appTest('the pairing screen shows one stable 64 px centered avatar above '
      'the heading with token spacing', (tester) async {
    await _pumpPairing(tester, _Gateway(), v2: true);
    expect(find.byType(OnboardingAvatar), findsOneWidget);
    final avatar = tester.widget<OnboardingAvatar>(_avatar);
    expect(avatar.diameter, 64);
    expect(avatar.mood, OnboardingMood.idle);
    final rect = tester.getRect(_avatar);
    expect(rect.size, const Size(64, 64));
    expect(rect.center.dx, closeTo(375 / 2, 0.5));
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.bottom, lessThanOrEqualTo(812));
    expect(
      tester.getRect(find.text('Pair this device')).top - rect.bottom,
      closeTo(PircSpacing.stackLg, 0.01),
    );
    final before = tester.element(_avatar);

    await openPairingLink(tester);
    await tester.enterText(find.byKey(const Key('pairing-link')), 'not-a-link');
    await _tapVisible(tester, find.byKey(const Key('pairing-submit')));
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.failed);
    expect(find.byType(OnboardingAvatar), findsOneWidget);
    expect(identical(before, tester.element(_avatar)), isTrue);
    expect(find.text('This is not a pairing link.'), findsOneWidget);

    await _tapVisible(tester, find.byKey(const Key('pairing-mode-toggle')));
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.idle);
    expect(identical(before, tester.element(_avatar)), isTrue);
    expect(tester.getRect(_avatar).size, const Size(64, 64));
    expect(
      tester.getRect(find.text('Pair this device')).top -
          tester.getRect(_avatar).bottom,
      closeTo(PircSpacing.stackLg, 0.01),
    );
  });

  appTest('a tiny viewport scrolls without overflow and the keyboard keeps '
      'the primary action reachable', (tester) async {
    await _pumpPairing(tester, _Gateway(), width: 320, height: 360);
    expect(tester.takeException(), isNull);
    final rect = tester.getRect(_avatar);
    expect(rect.size, const Size(64, 64));
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.bottom, lessThanOrEqualTo(360));
    final submit = find.byKey(const Key('pairing-v2-start'));
    await tester.ensureVisible(submit);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(tester.getRect(submit).right, lessThanOrEqualTo(320));
    expect(tester.getRect(submit).bottom, lessThanOrEqualTo(360));
    await disposeApp(tester);

    final container = await _pumpPairing(
      tester,
      _Gateway(),
      height: 667,
      scanner: FakeScanner(),
    );
    container.read(textScaleProvider.notifier).select(1.3);
    await tester.pumpAndSettle();
    await _tapVisible(tester, find.byKey(const Key('pairing-manual-toggle')));
    await tester.pumpAndSettle();
    const keyboard = 280.0;
    tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(submit);
    await tester.pump();
    expect(tester.takeException(), isNull);
    final submitRect = tester.getRect(submit);
    expect(submitRect.top, greaterThanOrEqualTo(0));
    expect(submitRect.bottom, lessThanOrEqualTo(667 - keyboard));
    expect(submitRect.right, lessThanOrEqualTo(375));
  });

  appTest('v1 maps idle, invalid and unreachable to failed with input '
      'preserved', (tester) async {
    final gateway = _Gateway();
    await _pumpPairing(tester, gateway);
    expect(_mood(tester), OnboardingMood.idle);

    await openPairingLink(tester);
    expect(_mood(tester), OnboardingMood.idle);
    final field = find.byKey(const Key('pairing-link'));
    await tester.enterText(field, 'https://gateway.test/pair');
    await _tapVisible(tester, find.byKey(const Key('pairing-submit')));
    await tester.pumpAndSettle();
    _expectFailed(tester, 'This is not a pairing link.');
    expect(
      tester.widget<TextField>(field).controller!.text,
      'https://gateway.test/pair',
    );

    gateway.sendError = const TransportException('down');
    await tester.enterText(field, _link);
    await _tapVisible(tester, find.byKey(const Key('pairing-submit')));
    await tester.pumpAndSettle();
    _expectFailed(tester, 'The Gateway could not be reached.');
    expect(tester.widget<TextField>(field).controller!.text, _link);
  });

  appTest('an invalid scan or scan failure maps to failed and a cancelled '
      'scan returns to idle', (tester) async {
    final gateway = _Gateway();
    final scanner = FakeScanner([
      'not-a-pairing-code',
      null,
      const ScanFailure('SCAN'),
    ]);
    await _pumpPairing(tester, gateway, scanner: scanner);
    expect(_mood(tester), OnboardingMood.idle);
    final scan = find.byKey(const Key('pairing-scan'));
    await _tapVisible(tester, scan);
    await tester.pumpAndSettle();
    _expectFailed(
      tester,
      'This QR code is not a pairing link or a Gateway address.',
    );

    await _tapVisible(tester, scan);
    await tester.pumpAndSettle();
    expect(scanner.scans, 2);
    expect(_mood(tester), OnboardingMood.idle);
    expect(
      find.text('This QR code is not a pairing link or a Gateway address.'),
      findsNothing,
    );

    await _tapVisible(tester, scan);
    await tester.pumpAndSettle();
    _expectFailed(
      tester,
      'The scanner could not be opened. Try again, or type it in instead.',
    );
    expect(gateway.requests, isEmpty);
  });

  appTest('deep link confirmation awaits, checking is thinking, and success '
      'waits for online and uses the existing toast', (tester) async {
    final hold = Completer<void>();
    final gateway = _Gateway()..holds[1] = hold;
    final saved = Saved.unpaired();
    final handle = tester.ensureSemantics();
    final container = await _pumpPairing(
      tester,
      gateway,
      saved: saved,
      links: FakeAppLinks(initial: _link),
    );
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
    final before = tester.element(_avatar);

    await _tapVisible(tester, find.byKey(const Key('pairing-submit')));
    await _pumpUntil(tester, () => gateway.capabilitiesCalls == 1);
    await tester.pump();
    expect(_mood(tester), OnboardingMood.thinking);
    expect(identical(before, tester.element(_avatar)), isTrue);
    expect(find.text('Checking…'), findsOneWidget);
    expect(find.byKey(const Key('pairing-success')), findsNothing);
    expect(saved.secrets.values, isEmpty);

    hold.complete();
    await tester.pumpAndSettle();
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
    expect(saved.secrets.values[deviceTokenKey], 'new-token');
    _expectPairingSuccessToast(tester);
    handle.dispose();
  });

  appTest('an expired pairing maps to failed and keeps its notice, while a '
      'pending deep-link confirmation is awaiting', (tester) async {
    await _pumpPairing(
      tester,
      _Gateway()..refuseCapabilities = true,
      saved: Saved(),
    );
    _expectFailed(tester, 'Pairing expired; your settings are kept.');
    expect(find.byKey(const Key('pairing-expired')), findsOneWidget);
    await disposeApp(tester);

    final gateway = _Gateway()..refuseCapabilities = true;
    final links = FakeAppLinks();
    await _pumpPairing(tester, gateway, saved: Saved(), links: links);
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
    final gateway = _Gateway();
    final scanner = FakeScanner([
      'not-a-gateway-address',
      'https://other.test',
    ]);
    await _pumpPairing(tester, gateway, scanner: scanner, v2: true);
    await _openV2Address(tester);
    expect(_mood(tester), OnboardingMood.idle);
    final scan = find.byKey(const Key('pairing-scan'));
    await _tapVisible(tester, scan);
    await tester.pumpAndSettle();
    _expectFailed(
      tester,
      'This QR code is not a pairing link or a Gateway address.',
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
    _expectFailed(tester, 'Give a device name of 1 to 100 characters.');

    await tester.enterText(_v2Name, 'Android phone');
    await tester.enterText(_v2Address, 'gateway.test/api');
    await _tapVisible(tester, _v2Start);
    await tester.pumpAndSettle();
    _expectFailed(
      tester,
      'This is not a Gateway address, such as https://pirc.example.',
    );
    expect(gateway.created, isEmpty);
  });

  appTest('v2 maps creating and claiming to thinking, waiting and approved '
      'to awaiting, and wrong code to failed', (tester) async {
    final createHold = Completer<void>();
    final gateway = _Gateway()
      ..links.browserFails = true
      ..holdCreate = createHold;
    final container = await _pumpPairing(tester, gateway, v2: true);
    await _openV2Address(tester);
    expect(_mood(tester), OnboardingMood.idle);
    final before = tester.element(_avatar);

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
    expect(identical(before, tester.element(_avatar)), isTrue);

    final claimHold = Completer<void>();
    gateway.holdClaim = claimHold;
    await _sendCode(tester, '123456', settle: false);
    expect(container.read(pairingV2Provider).phase, PairingV2Phase.claiming);
    expect(_mood(tester), OnboardingMood.thinking);
    expect(find.text('Checking…'), findsOneWidget);
    expect(find.byKey(const Key('pairing-success')), findsNothing);

    claimHold.complete();
    await tester.pumpAndSettle();
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
    _expectPairingSuccessToast(tester);
  });

  appTest('v2 pending inline problems map to failed while a browser warning '
      'stays awaiting', (tester) async {
    final gateway = _Gateway()..links.browserFails = true;
    await _pumpPairing(tester, gateway, v2: true);
    await _startV2(tester);
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.awaiting);
    expect(
      find.text('The browser could not be opened. Open this address yourself:'),
      findsOneWidget,
    );
    await _approveV2(tester, gateway);
    expect(_mood(tester), OnboardingMood.awaiting);

    gateway.codeReply = apiError(409, 'conflict', 'Too many devices');
    await _sendCode(tester, '123456');
    _expectFailed(
      tester,
      'This account already has 10 paired devices. Remove one in a browser, then send the code again.',
    );
    expect(_v2Code, findsOneWidget);

    gateway
      ..codeReply = null
      ..throwClaimOnCode = true;
    await _sendCode(tester, '123456');
    _expectFailed(tester, 'The Gateway could not be reached.');
    expect(_v2Code, findsOneWidget);
  });

  appTest('v2 wrong code exhaustion, denied, expired and failed map to failed '
      'with their existing text', (tester) async {
    final wrong = _Gateway()..maxWrong = 5;
    await _pumpPairing(tester, wrong, v2: true);
    await _startV2(tester);
    await tester.pumpAndSettle();
    await _approveV2(tester, wrong);
    for (var i = 0; i < 5; i++) {
      await _sendCode(tester, '000000');
    }
    _expectFailed(
      tester,
      'Too many wrong codes ended this request. Start again to make a new one.',
    );
    expect(_v2Code, findsNothing);
    await disposeApp(tester);

    final denied = _Gateway();
    await _pumpPairing(tester, denied, v2: true);
    await _startV2(tester);
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.awaiting);
    denied.ended = apiError(410, 'pairing_ended');
    await tester.pump(_poll);
    await tester.pumpAndSettle();
    _expectFailed(
      tester,
      'The request was denied in the browser. Start again to make a new one.',
    );
    await _tapVisible(tester, find.byKey(const Key('pairing-v2-restart')));
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.idle);
    await disposeApp(tester);

    final expired = _Gateway()..ttl = const Duration(seconds: 2);
    await _pumpPairing(tester, expired, v2: true);
    await _startV2(tester);
    await tester.pumpAndSettle();
    expect(_mood(tester), OnboardingMood.awaiting);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    _expectFailed(
      tester,
      'The request expired. Start again to make a new one.',
    );
    await disposeApp(tester);

    final failed = _Gateway()..createReply = apiError(429, 'too_many_requests');
    await _pumpPairing(tester, failed, v2: true);
    await _startV2(tester);
    await tester.pumpAndSettle();
    _expectFailed(
      tester,
      'Too many pairing requests are open on the Gateway. Try again in a few minutes.',
    );
  });

  appTest('saved v2 pairing maps offline to failed with its retry and only '
      'succeeds after online', (tester) async {
    final gateway = _Gateway()
      ..failCapabilities = true
      ..failFrom = 1;
    await _pumpPairing(tester, gateway, v2: true);
    await _startV2(tester);
    await tester.pumpAndSettle();
    await _approveV2(tester, gateway);
    await _sendCode(tester, '123456');
    expect(find.byKey(const Key('pairing-v2-paired')), findsOneWidget);
    _expectFailed(tester, 'The Gateway could not be reached.');
    expect(find.byKey(const Key('pairing-v2-retry')), findsOneWidget);
    expect(find.byKey(const Key('pairing-success')), findsNothing);
    expect(gateway.created, hasLength(1));
    final claimsBefore = gateway.claims.length;

    gateway.failCapabilities = false;
    await _tapVisible(tester, find.byKey(const Key('pairing-v2-retry')));
    await tester.pumpAndSettle();
    expect(gateway.capabilitiesCalls, 2);
    expect(gateway.created, hasLength(1));
    expect(gateway.claims, hasLength(claimsBefore));
    _expectPairingSuccessToast(tester);
  });

  appTest('v2 paired state is thinking while credentials save, then success '
      'only after online', (tester) async {
    final hold = Completer<void>();
    final secrets = _HeldSecrets(hold);
    final gateway = _Gateway();
    await _pumpPairing(tester, gateway, v2: true, secrets: secrets);
    await _startV2(tester);
    await tester.pumpAndSettle();
    await _approveV2(tester, gateway);
    await _sendCode(tester, '123456', settle: false);
    await _pumpUntil(
      tester,
      () =>
          gateway.claims.length == 2 &&
          find.byKey(const Key('pairing-v2-paired')).evaluate().isNotEmpty,
    );
    await tester.pump();
    expect(_mood(tester), OnboardingMood.thinking);
    expect(find.text('Checking…'), findsOneWidget);
    expect(find.byKey(const Key('pairing-success')), findsNothing);

    hold.complete();
    await tester.pumpAndSettle();
    expect(secrets.values[deviceTokenKey], 'pirc_dev_v2');
    _expectPairingSuccessToast(tester);
  });

  appTest('saved v1 credentials map offline to failed with retry and success '
      'only after online', (tester) async {
    final gateway = _Gateway()
      ..failCapabilities = true
      ..failFrom = 2;
    await _pumpPairing(tester, gateway);
    await openPairingLink(tester);
    await tester.enterText(find.byKey(const Key('pairing-link')), _link);
    await _tapVisible(tester, find.byKey(const Key('pairing-submit')));
    await tester.pumpAndSettle();
    expect(gateway.capabilitiesCalls, 2);
    _expectFailed(tester, 'The Gateway could not be reached.');
    final retry = find.byKey(const Key('pairing-retry'));
    expect(tester.widget(retry), isA<FilledButton>());
    expect(find.byKey(const Key('pairing-success')), findsNothing);

    gateway.failCapabilities = false;
    await _tapVisible(tester, retry);
    await tester.pumpAndSettle();
    expect(gateway.capabilitiesCalls, 3);
    _expectPairingSuccessToast(tester);
  });

  appTest('default full motion renders awaiting and thinking with bounded '
      'pumps and never reports premature success', (tester) async {
    final hold = Completer<void>();
    final gateway = _Gateway()..holds[1] = hold;
    final links = FakeAppLinks();
    final saved = Saved.unpaired();
    final container = await _pumpPairing(
      tester,
      gateway,
      saved: saved,
      links: links,
      reduceMotion: false,
      settle: false,
    );
    await _pumpUntil(
      tester,
      () => find.byType(OnboardingAvatar).evaluate().isNotEmpty,
    );
    expect(_mood(tester), OnboardingMood.idle);
    expect(
      PircMotionPolicy.of(tester.element(find.byType(OnboardingAvatar))).isFull,
      isTrue,
    );
    final before = tester.element(_avatar);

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
    expect(identical(before, tester.element(_avatar)), isTrue);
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
    expect(identical(before, tester.element(_avatar)), isTrue);
    expect(find.text('Checking…'), findsOneWidget);
    expect(find.byKey(const Key('pairing-success')), findsNothing);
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
    expect(saved.secrets.values[deviceTokenKey], 'new-token');
    _expectPairingSuccessToast(tester);
    expect(tester.takeException(), isNull);
  });
}
