// The providers page with one account to sign in to, and a Gateway whose
// sign-in session the test moves along.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/settings/management_access.dart';
import 'package:pirc_client/pirc_client.dart';

import 'harness.dart';

const signInSessions = '/api/provider-auth/sessions';
const signInSession = '$signInSessions/s1';

class GrantedProviders extends ManagementAccess {
  @override
  AccessState build() => AccessState(
    phase: AccessPhase.granted,
    capabilities: const ['providers'],
  );

  /// The grant ran out while something was open.
  void runOut() => state = const AccessState(phase: AccessPhase.expired);
}

/// One sign-in. [status], [prompt] and [errorCode] are what the Gateway has
/// now; a test changes them between reads.
class SignInGateway {
  SignInGateway() {
    gateway.json['GET /api/providers'] = (_) => {
      'providers': const [],
      'oauthProviders': [
        {
          'id': 'openai-codex',
          'name': 'ChatGPT',
          'providerId': 'oauth:openai-codex',
          'connected': false,
          'requiresPolicyConsent': false,
          'officialSignIn': true,
        },
      ],
    };
    gateway.routes.add((request) async {
      final path = request.path;
      if (path == signInSessions && request.method == 'POST') {
        final refuse = startError;
        if (refuse != null) {
          startError = null;
          return refuse;
        }
        await holdStart?.future;
        return reply(201, view());
      }
      if (path == signInSession && request.method == 'GET') {
        reads++;
        final answer = readError ?? reply(200, view());
        await holdRead?.future;
        return answer;
      }
      if (path == signInSession && request.method == 'DELETE') {
        status = 'cancelled';
        return reply(200, view());
      }
      if (path == '$signInSession/input') {
        final refused = answerError;
        if (refused != null) return refused;
        answers.add((request.json! as Map)['value'] as String);
        return reply(200, view());
      }
      return null;
    });
  }

  final gateway = FakeGateway();
  String status = 'pending';
  bool prompt = true;
  String? errorCode;
  int reads = 0;
  final answers = <String>[];
  ApiResponse? startError;
  ApiResponse? readError;
  ApiResponse? answerError;
  Completer<void>? holdStart;
  Completer<void>? holdRead;

  Map<String, Object?> view() => {
    'id': 's1',
    'providerId': 'openai-codex',
    'status': status,
    'errorCode': ?errorCode,
    if (status == 'failed') 'error': 'Authorization failed. Please retry.',
    if (status == 'pending') 'auth': {'url': 'https://auth.example/authorize'},
    'prompts': [
      if (status == 'pending' && prompt)
        {'id': 'p1', 'kind': 'manual', 'message': 'Paste the address'},
    ],
  };

  int get cancels => gateway.sent('DELETE', signInSession).length;
}

Future<SignInGateway> openSignInPage(
  WidgetTester tester, {
  String language = 'en',
  double width = 1300,
}) async {
  final s = SignInGateway();
  await pumpApp(
    tester,
    gateway: s.gateway,
    width: width,
    location: '/settings/providers',
    saved: Saved(
      prefs: {
        PrefKeys.gatewayUrl: 'https://gateway.test/',
        PrefKeys.language: language,
        PrefKeys.chatGptPlanExplained: true,
      },
    ),
    overrides: [managementAccessProvider.overrideWith(GrantedProviders.new)],
  );
  await tester.tap(
    find.descendant(
      of: find.byKey(const ValueKey('account-openai-codex')),
      matching: find.byType(TextButton),
    ),
  );
  await tester.pumpAndSettle();
  return s;
}

/// Lets the dialog's own reads run for [count] seconds.
Future<void> waitSeconds(WidgetTester tester, int count) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
  }
}

/// Presses the dialog's primary button and lets the reply arrive. The dialog
/// polls, so it never settles while it waits.
Future<void> startSignIn(WidgetTester tester) async {
  await tester.tap(
    find.descendant(
      of: find.byKey(const ValueKey('sign-in')),
      matching: find.byType(FilledButton),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}
