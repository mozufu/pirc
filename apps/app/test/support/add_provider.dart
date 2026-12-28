// The providers page with the Add provider dialog open, for its widget and
// golden tests.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/settings/management_access.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'harness.dart';

class GrantedProviders extends ManagementAccess {
  @override
  AccessState build() => AccessState(
    phase: AccessPhase.granted,
    capabilities: const ['providers'],
  );
}

/// The model the OpenRouter preset's catalog lists first.
const defaultModelId = 'maker/the-default';

String numberedId(int i) => 'maker/model-${'$i'.padLeft(4, '0')}';

List<Map<String, Object?>> numberedModels(int count) => [
  for (var i = 1; i <= count; i++) {'id': numberedId(i)},
];

Map<String, Object?> _preset(
  String id,
  String name, {
  required String baseUrl,
  bool local = false,
  List<Map<String, Object?>> models = const [],
}) => {
  'id': id,
  'name': name,
  'api': 'openai-completions',
  'baseUrl': baseUrl,
  if (local) 'keyless': true,
  'catalog': !local,
  'models': models,
};

final _presets = [
  _preset(
    'openrouter',
    'OpenRouter',
    baseUrl: 'https://openrouter.test/api/v1',
    models: [
      {'id': defaultModelId},
    ],
  ),
  _preset('xai', 'xAI', baseUrl: 'https://xai.test/v1'),
  _preset(
    'ollama',
    'Ollama (local)',
    baseUrl: 'http://localhost:11434/v1',
    local: true,
  ),
];

Map<String, Object?> providersSnapshot(List<String> ids) => {
  'providers': [
    for (final id in ids)
      {
        'id': id,
        'name': id,
        'source': 'ui',
        'api': 'openai-completions',
        'models': [
          {'id': 'm1'},
        ],
      },
  ],
  'oauthProviders': <Object?>[],
};

/// Opens the Add provider dialog against a Gateway that lists [found] at any
/// address, or answers with [discover], and has the providers [existing].
/// [save] answers the save, given the snapshot it would return.
Future<FakeGateway> openAddProvider(
  WidgetTester tester, {
  required List<Map<String, Object?>> found,
  Future<ApiResponse> Function()? discover,
  FutureOr<Object?> Function(Map<String, Object?> snapshot)? save,
  List<String> existing = const [],
  double width = 1300,
  double height = 900,
  String language = 'en',
  ThemeMode mode = ThemeMode.light,
  bool reduceMotion = false,
  Map<String, Object?>? capabilities,
}) async {
  final gateway = FakeGateway(capabilities: capabilities);
  final snapshot = providersSnapshot(existing);
  gateway.json['GET /api/providers'] = (_) => snapshot;
  gateway.json['GET /api/providers/presets'] = (_) => {'presets': _presets};
  gateway.routes.add((request) async {
    final path = '${request.method} ${request.path}';
    if (path == 'POST /api/providers/discover') {
      return discover == null ? reply(200, {'models': found}) : discover();
    }
    if (path == 'POST /api/providers') {
      final answer = save == null ? snapshot : await save(snapshot);
      return answer is ApiResponse ? answer : reply(200, answer);
    }
    return null;
  });
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: '/settings/providers',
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
  final add = find.text(language == 'en' ? 'Add a provider' : '新增供應商');
  await tester.ensureVisible(add);
  await tester.pumpAndSettle();
  await tester.tap(add);
  await tester.pumpAndSettle();
  return gateway;
}

Future<void> pickPreset(WidgetTester tester, String name) async {
  final field = find.byKey(const Key('provider-preset'));
  await tester.ensureVisible(field);
  await tester.pumpAndSettle();
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(PircOptionRow, name));
  await tester.pumpAndSettle();
}
