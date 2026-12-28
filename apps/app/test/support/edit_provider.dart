// The providers page with a provider or an account to change, for the widget
// and golden tests of the dialogs that do it.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/settings/management_access.dart';

import 'add_provider.dart';
import 'harness.dart';

const providerPath = '/api/providers/router';

/// A model as the providers list shows it.
Map<String, Object?> savedModel(String id, {String? name}) => {
  'id': id,
  'name': ?name,
  'contextWindow': 1000000,
  'maxTokens': 128000,
  'reasoning': true,
  'input': ['text', 'image'],
  // Derived by the Gateway, which an edit refuses.
  'thinkingLevelMap': {'max': 'max'},
  'compat': {'pircRouteFingerprint': 'f0'},
};

/// [savedModel] as an edit sends it back.
Map<String, Object?> keptModel(String id, {String? name}) => {
  'id': id,
  'name': ?name,
  'contextWindow': 1000000,
  'maxTokens': 128000,
  'reasoning': true,
  'input': ['text', 'image'],
};

/// A provider added from a preset, as the providers list shows it.
Map<String, Object?> routerRow(
  List<Map<String, Object?>> models, {
  String baseUrl = 'https://openrouter.test/api/v1',
}) => {
  'id': 'router',
  'name': 'router',
  'source': 'ui',
  'readOnly': false,
  'api': 'openai-completions',
  'opencodeGo': false,
  'baseUrl': baseUrl,
  'preset': 'openrouter',
  'hasApiKey': true,
  'models': models,
};

/// What the fake Gateway holds, to be changed while a dialog is open.
class ProvidersState {
  ProvidersState({
    this.row,
    this.defaultModel,
    this.accounts = const [],
    this.listed = const [],
  });

  /// The one provider, or none.
  Map<String, Object?>? row;
  Map<String, Object?>? defaultModel;
  List<Map<String, Object?>> accounts;

  /// The models the provider's address lists.
  List<Map<String, Object?>> listed;

  Map<String, Object?> get snapshot => {
    'providers': [?row],
    'oauthProviders': accounts,
    'defaultModel': ?defaultModel,
  };
}

/// Opens the providers page against [state]. [routes] answers more requests,
/// before what [state] answers.
Future<FakeGateway> openProviders(
  WidgetTester tester,
  ProvidersState state, {
  void Function(FakeGateway g)? routes,
  double width = 1300,
  double height = 900,
  String language = 'en',
  ThemeMode mode = ThemeMode.light,
  bool web = false,
  bool reduceMotion = false,
  Map<String, Object?>? capabilities,
}) async {
  final gateway = FakeGateway(capabilities: capabilities);
  gateway.json['GET /api/providers'] = (_) => state.snapshot;
  gateway.json['POST /api/providers/discover'] = (_) => {
    'models': state.listed,
  };
  gateway.json['PUT $providerPath'] = (request) => state.snapshot;
  gateway.json['GET /api/pots/settings/reader-model'] = (_) => {'revision': 1};
  routes?.call(gateway);
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: '/settings/providers',
    web: web,
    saved: Saved(
      prefs: {
        PrefKeys.gatewayUrl: 'https://gateway.test/',
        PrefKeys.language: language,
      },
    ),
    overrides: [managementAccessProvider.overrideWith(GrantedProviders.new)],
    reduceMotion: reduceMotion,
  );
  if (mode != ThemeMode.light) {
    container.read(themeModeProvider.notifier).select(mode);
    await tester.pumpAndSettle();
  }
  return gateway;
}

/// Opens the menu of the provider and picks [action].
Future<void> pickProviderAction(WidgetTester tester, String action) async {
  final menu = find.byKey(const ValueKey('provider-actions-router'));
  await tester.ensureVisible(menu);
  await tester.pumpAndSettle();
  await tester.tap(menu);
  await tester.pumpAndSettle();
  await tester.tap(find.text(action));
  await tester.pumpAndSettle();
}
