@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/settings/management_access.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/claude_code.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/sign_in.dart';

/// Width, theme and language: both of each, in four pictures.
const _looks = [
  (375.0, ThemeMode.light, 'zh-TW'),
  (375.0, ThemeMode.dark, 'en'),
  (1300.0, ThemeMode.light, 'en'),
  (1300.0, ThemeMode.dark, 'zh-TW'),
];

String _name(String state, (double, ThemeMode, String) look) =>
    'goldens/settings_${state}_${look.$3.split('-').first}_'
    '${look.$1.toInt()}_${look.$2.name}.png';

/// A settings page at [path] with [gateway], in one look.
Future<ProviderContainer> _page(
  WidgetTester tester,
  FakeGateway gateway,
  String path,
  (double, ThemeMode, String) look, {
  List<Object> overrides = const [],
}) async {
  final (width, mode, language) = look;
  await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: goldenHeight(width),
    location: path,
    saved: Saved(
      prefs: {
        PrefKeys.gatewayUrl: 'https://gateway.test/',
        PrefKeys.language: language,
        PrefKeys.chatGptPlanExplained: true,
      },
    ),
    overrides: overrides,
    reduceMotion: true,
  );
  container.read(themeModeProvider.notifier).select(mode);
  await tester.pumpAndSettle();
  return container;
}

Future<void> _picture(String name) =>
    expectLater(find.byType(MaterialApp), matchesGoldenFile(name));

void main() {
  setUp(() => debugRequestIds = () => 'k3f9x2m7q1ab');
  tearDown(() => debugRequestIds = null);

  // The sign-in dialog after its sign-in ended some way.
  for (final state in [
    'sign_in_gone',
    'sign_in_access_ended',
    'sign_in_unreachable',
    'sign_in_cancelled',
    'sign_in_expired',
  ]) {
    for (final look in _looks) {
      appTest(_name(state, look), (tester) async {
        final s = SignInGateway();
        await _page(
          tester,
          s.gateway,
          '/settings/providers',
          look,
          overrides: [
            managementAccessProvider.overrideWith(GrantedProviders.new),
          ],
        );
        final account = find.byKey(const ValueKey('account-openai-codex'));
        await tester.ensureVisible(account);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(of: account, matching: find.byType(TextButton)),
        );
        await tester.pumpAndSettle();
        await startSignIn(tester);
        switch (state) {
          case 'sign_in_gone':
            s.readError = apiError(404, 'not_found');
          case 'sign_in_access_ended':
            s.readError = apiError(403, 'forbidden');
          case 'sign_in_unreachable':
            s.readError = apiError(502, 'node_error');
          case 'sign_in_cancelled':
            s.status = 'cancelled';
          case 'sign_in_expired':
            s.status = 'expired';
        }
        await waitSeconds(tester, 1);
        await tester.pump(const Duration(milliseconds: 300));
        await _picture(_name(state, look));
      });
    }
  }

  // The access card after an approval or a grant ended some way.
  for (final state in ['access_refused', 'access_retrying', 'access_limited']) {
    for (final look in _looks) {
      appTest(_name(state, look), (tester) async {
        final gateway = FakeGateway();
        var refuse = false;
        gateway.json['GET /api/devices'] = (_) => refuse
            ? apiError(403, 'forbidden')
            : {'devices': <Object?>[], 'pendingRevocations': <Object?>[]};
        Map<String, Object?> request(String status) => {
          'id': 'req1',
          'status': status,
          'expiresAt': 300000,
          'serverNow': 0,
          'deviceName': 'Pixel',
          'capabilities': ['devices:read', 'devices:revoke'],
        };
        gateway.json['POST /api/native-management/requests'] = (_) =>
            state == 'access_limited'
            ? apiError(429, 'too_many_requests')
            : reply(201, {
                ...request('pending'),
                'verificationPath': '/?nativeManagement=req1',
              });
        gateway.json['GET /api/native-management/requests/req1'] = (_) =>
            request('approved');
        gateway.json['POST /api/native-management/requests/req1/claim'] = (_) =>
            state == 'access_retrying'
            ? apiError(502, 'node_error')
            : {
                'token': 'grant',
                'expiresAt': 900000,
                'serverNow': 0,
                'capabilities': ['devices:read', 'devices:revoke'],
              };
        final container = await _page(
          tester,
          gateway,
          '/settings/devices',
          look,
          overrides: [
            accessPollIntervalProvider.overrideWithValue(
              const Duration(seconds: 1),
            ),
          ],
        );
        await container.read(managementAccessProvider.notifier).request([
          'devices:read',
          'devices:revoke',
        ]);
        await waitSeconds(tester, 2);
        if (state == 'access_refused') {
          final grant = container.read(managementGrantProvider)!;
          refuse = true;
          container
              .read(managementGrantProvider.notifier)
              .refused(grant, 'k3f9x2m7q1ab');
        }
        await tester.pump(const Duration(milliseconds: 300));
        await _picture(_name(state, look));
        // End the waiting request's timer.
        await container.read(managementAccessProvider.notifier).cancel();
      });
    }
  }

  // A switch that could not be saved.
  for (final look in _looks) {
    appTest(_name('switch_not_saved', look), (tester) async {
      final gateway = FakeGateway(
        capabilities: capabilitiesJson(claudeCode: true),
      );
      gateway.json['GET /api/providers'] = (_) => {
        'providers': <Object?>[],
        'oauthProviders': <Object?>[],
      };
      installClaudeCode(gateway, enabled: false);
      gateway.json['PUT /api/claude-code'] = (_) => apiError(500, 'node_error');
      await _page(
        tester,
        gateway,
        '/settings/providers',
        look,
        overrides: [
          managementAccessProvider.overrideWith(GrantedProviders.new),
        ],
      );
      final control = find.byKey(const ValueKey('claude-code-switch'));
      await tester.ensureVisible(control);
      await tester.pumpAndSettle();
      await tester.tap(control);
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('claude-code-save-error')),
      );
      await tester.pumpAndSettle();
      await _picture(_name('switch_not_saved', look));
    });
  }
}
