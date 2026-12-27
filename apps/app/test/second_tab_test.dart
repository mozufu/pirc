// two clients take turns on one session.
//
// The Gateway double keeps the control lease by the rules of the real one:
// `acquire_lease`, `validate_lease`, `heartbeat_lease` and `release_lease` in
// crates/pirc-node/src/store/mod.rs, and `command`, `control`, `acquire`,
// `heartbeat` and `release` in crates/pirc-gateway/src/routes.rs. A command or
// a heartbeat names a client and a generation, and both must be current.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/work/session_controller.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';

const _me = 'this-app';

const _base = '/api/sessions/s2';

class FakeLease {
  FakeLease(this.clientId, this.generation, this.expiresAt);
  final String clientId;
  final int generation;
  int expiresAt;
}

/// One session behind a Gateway that enforces its lease.
class LeasedSession {
  LeasedSession(this.tester) {
    (session.snapshot['session']! as Map)['binding'] = {
      'version': 1,
      'membership': {'revision': 3, 'legacyWorkspaceId': 'm3air:notes'},
      'execution': {
        'generation': 7,
        'workspaceId': 'm3air:notes',
        'nodeId': null,
        'modeId': 'default',
      },
    };
    gateway = session.install();
    gateway.json['GET $_base/control'] = (_) {
      final held = lease;
      return {
        'lease': held == null
            ? null
            : {
                'clientId': held.clientId,
                'generation': held.generation,
                'expiresAt': held.expiresAt,
                'expired': held.expiresAt <= now,
                'holder': _holder(held.clientId),
              },
      };
    };
    gateway.json['POST $_base/control/acquire'] = (request) {
      if (dropNextAcquireReply) {
        dropNextAcquireReply = false;
        final body = request.json! as Map;
        acquire(body['clientId'] as String, force: body['force'] == true);
        throw const TransportException('connection reset');
      }
      final body = request.json! as Map;
      final taken = acquire(
        body['clientId'] as String,
        force: body['force'] == true,
      );
      return taken == null ? _lost() : {'lease': _json(taken)};
    };
    gateway.json['POST $_base/control/heartbeat'] = (request) {
      final body = request.json! as Map;
      return heartbeat(body['clientId'] as String, body['generation'] as int)
          ? {'lease': _json(lease!)}
          : _lost();
    };
    gateway.json['POST $_base/control/release'] = (request) {
      final body = request.json! as Map;
      return release(body['clientId'] as String, body['generation'] as int)
          ? reply(204)
          : _lost();
    };
    gateway.json['POST $_base/commands'] = (request) {
      final body = request.json! as Map;
      final payload = body['payload'] as Map;
      final plainStop = payload['type'] == 'stop' && body['generation'] == null;
      if (!plainStop &&
          !_valid(body['clientId'] as String, body['generation'] as int)) {
        refused.add(body);
        return _lost();
      }
      actedAt[body['clientId'] as String] = now;
      accepted.add(body);
      return reply(202, {
        'command': {
          'id': body['commandId'],
          'sessionId': 's2',
          'status': 'accepted',
        },
      });
    };
  }

  final WidgetTester tester;
  final session = FixtureSession('joined-mid-stream.json');
  late final FakeGateway gateway;

  static const ttl = 30000;
  FakeLease? lease;
  bool dropNextAcquireReply = false;
  final actedAt = <String, int>{};
  final accepted = <Map>[];
  final refused = <Map>[];
  int _sequence = 10;

  int get now => tester.binding.clock.now().millisecondsSinceEpoch;

  Map<String, Object?> _json(FakeLease lease) => {
    'clientId': lease.clientId,
    'generation': lease.generation,
    'expiresAt': lease.expiresAt,
  };

  Map<String, Object?> _holder(String clientId) => {
    'name': clientId == _me ? 'Firefox' : 'Pixel 9',
    'kind': clientId == _me ? 'browser' : 'device',
    'lastActionAt': actedAt[clientId],
  };

  static ApiResponse _lost() => apiError(
    409,
    'lost_control',
    'Control lease is missing, expired, or superseded',
  );

  bool _valid(String clientId, int generation) {
    final held = lease;
    return held != null &&
        held.clientId == clientId &&
        held.generation == generation &&
        held.expiresAt > now;
  }

  FakeLease? acquire(String clientId, {bool force = false}) {
    final held = lease;
    if (held != null &&
        held.expiresAt > now &&
        held.clientId != clientId &&
        !force) {
      return null;
    }
    final taken = lease = FakeLease(
      clientId,
      (held?.generation ?? 0) + 1,
      now + ttl,
    );
    _publish(clientId);
    return taken;
  }

  bool heartbeat(String clientId, int generation) {
    if (!_valid(clientId, generation)) return false;
    lease!.expiresAt = now + ttl;
    return true;
  }

  bool release(String clientId, int generation) {
    if (!_valid(clientId, generation)) return false;
    lease = null;
    _publish(null);
    return true;
  }

  void _publish(String? clientId) =>
      gateway.socket('/api/events')?.push(<String, Object?>{
        'sessionId': 's2',
        'epoch': 1,
        'sequence': ++_sequence,
        'type': 'control_changed',
        'timestamp': now,
        'data': {
          'clientId': clientId,
          'holder': clientId == null ? null : _holder(clientId),
        },
      });

  late final ProviderContainer container;

  Future<void> open() async {
    container = await pumpApp(
      tester,
      gateway: gateway,
      location: '/work?open=s2',
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.clientId: _me,
        },
      ),
      overrides: [
        clockProvider.overrideWithValue(() => tester.binding.clock.now()),
      ],
    );
  }

  /// The other client's window stays open: it renews its lease every 10 s.
  Future<void> elapse(Duration time, {FakeLease? otherHolds}) async {
    const step = Duration(seconds: 1);
    for (var second = 1; second <= time.inSeconds; second++) {
      await tester.pump(step);
      if (otherHolds != null && second % 10 == 0) {
        expect(heartbeat(otherHolds.clientId, otherHolds.generation), isTrue);
      }
    }
    await tester.pumpAndSettle();
  }

  Future<void> type(String text) async {
    await tester.enterText(find.byKey(const Key('composer-field')), text);
    await tester.pump();
  }

  Future<void> send() async {
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
  }

  String get draft => tester
      .widget<TextField>(find.byKey(const Key('composer-field')))
      .controller!
      .text;

  SessionView get view => container.read(sessionControllerProvider('s2'));

  List<Object?> get acceptedTexts => [
    for (final body in accepted) (body['payload'] as Map)['message'],
  ];
}

/// Every sentence the screen shows, to see whether a refusal is told at all.
Set<String> visibleText(WidgetTester tester) => {
  for (final text in tester.widgetList<Text>(find.byType(Text)))
    text.data ?? text.textSpan?.toPlainText() ?? '',
};

void main() {
  group('a second window of the same browser', () {
    // The rule: "Sending takes control: a device without it takes it when it
    // sends" (plans/roadmap.md, M4 step 13).
    appTest('a send from the first window takes control back', (tester) async {
      final s = LeasedSession(tester);
      await s.open();
      expect(s.lease!.generation, 1);

      // The second window of this browser opens the same session. It has the
      // same client ID, because the browser keeps one per origin.
      final second = s.acquire(_me)!;
      expect(second.generation, 2);
      await s.elapse(const Duration(seconds: 20), otherHolds: second);

      await s.type('Continue from the first window');
      final before = visibleText(tester);
      for (var attempt = 0; attempt < 3; attempt++) {
        if (s.accepted.isNotEmpty) break;
        await s.send();
        await s.elapse(const Duration(seconds: 10), otherHolds: s.lease);
      }
      final told = visibleText(tester).difference(before);
      expect(
        s.acceptedTexts,
        ['Continue from the first window'],
        reason:
            'refused generations '
            '${[for (final body in s.refused) body['generation']]}, '
            'current generation ${s.lease!.generation}, '
            'control shown as ${s.view.control.name}, '
            'draft "${s.draft}", new text on the screen: $told',
      );
    });

    appTest('control: another device at the same moment is taken over', (
      tester,
    ) async {
      final s = LeasedSession(tester);
      await s.open();
      expect(s.lease!.generation, 1);

      final second = s.acquire('other-phone', force: true)!;
      expect(second.generation, 2);
      await s.elapse(const Duration(seconds: 20), otherHolds: second);

      await s.type('Continue from the first window');
      await s.send();
      expect(s.acceptedTexts, ['Continue from the first window']);
      expect(s.refused, isEmpty);
      expect(s.lease!.clientId, _me);
      expect(s.draft, isEmpty);
    });

    appTest('control: once the second window is closed the first can send', (
      tester,
    ) async {
      final s = LeasedSession(tester);
      await s.open();
      final second = s.acquire(_me)!;
      await s.elapse(const Duration(seconds: 20), otherHolds: second);
      expect(s.release(_me, second.generation), isTrue);
      await tester.pumpAndSettle();

      await s.type('Continue from the first window');
      await s.send();
      expect(s.acceptedTexts, ['Continue from the first window']);
      expect(s.refused, isEmpty);
    });
  });

  group('the quick-reply overlay of the same phone', () {
    // Android's overlay answers a question without the app: it takes control
    // with `force` and with the app's client ID when another device holds it,
    // and nothing renews that lease (OverlayController.kt `send`,
    // BackgroundClient.kt `takeControl`). The same request is made here.
    Future<LeasedSession> desktopTookControl(WidgetTester tester) async {
      final s = LeasedSession(tester);
      await s.open();
      expect(s.lease!.generation, 1);
      s.acquire('desktop', force: true);
      await tester.pumpAndSettle();
      expect(s.view.control, ControlState.other);
      return s;
    }

    /// Presses Send every 5 s until the message is accepted.
    Future<void> firstPressSends(WidgetTester tester, LeasedSession s) async {
      await s.type('Now from the app');
      final before = visibleText(tester);
      var presses = 0;
      while (s.accepted.isEmpty && presses < 12) {
        presses++;
        await s.send();
        if (s.accepted.isEmpty) await s.elapse(const Duration(seconds: 5));
      }
      final told = visibleText(tester).difference(before);
      expect(
        (presses, s.refused.length),
        (1, 0),
        reason:
            'overlay: accepted ${s.acceptedTexts} at press $presses (one '
            'every 5 s), refused generations '
            '${[for (final body in s.refused) body['generation']]}, '
            'new text on the screen: $told',
      );
    }

    appTest('the app sends right after an answer from the overlay', (
      tester,
    ) async {
      final s = await desktopTookControl(tester);
      expect(s.acquire(_me, force: true)!.generation, 3);
      await tester.pumpAndSettle();
      await firstPressSends(tester, s);
    });

    appTest('control: the app sends when the overlay was not used', (
      tester,
    ) async {
      final s = await desktopTookControl(tester);
      await firstPressSends(tester, s);
    });
  });
}
