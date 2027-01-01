import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/settings/management_access.dart';
import 'package:pirc_app/src/settings/providers_page.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';

const _menuKey = ValueKey<String>('pirc-select-menu');
const _sheetKey = ValueKey<String>('pirc-select-sheet');

class _Granted extends ManagementAccess {
  _Granted(this.capabilities);
  final List<String> capabilities;

  @override
  AccessState build() =>
      AccessState(phase: AccessPhase.granted, capabilities: capabilities);
}

Future<FakeGateway> _page(
  WidgetTester tester,
  void Function(FakeGateway g) routes, {
  double width = 1300,
  double height = 900,
  Saved? saved,
  List<String> granted = const ['providers'],
}) async {
  final gateway = FakeGateway();
  routes(gateway);
  await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: '/settings/providers',
    saved: saved,
    overrides: [managementAccessProvider.overrideWith(() => _Granted(granted))],
  );
  return gateway;
}

Saved _chinese() => Saved(
  prefs: {
    PrefKeys.gatewayUrl: 'https://gateway.test/',
    PrefKeys.language: 'zh-TW',
  },
);

Map<String, Object?> _provider(
  String id,
  String name, {
  List<Map<String, Object?>>? models,
  bool readOnly = false,
  String source = 'ui',
}) => {
  'id': id,
  'name': name,
  'source': source,
  'readOnly': readOnly,
  'api': 'openai-chat',
  'baseUrl': 'https://openrouter.ai/api/v1',
  'hasApiKey': true,
  'models':
      models ??
      [
        {'id': 'm1', 'name': 'Model one'},
        {'id': 'm2', 'name': 'Model two'},
      ],
};

Map<String, Object?> _snapshot({
  List<Map<String, Object?>>? models,
  Map<String, Object?>? defaultModel,
  bool accountConnected = true,
  bool consent = false,
  List<Map<String, Object?>>? providers,
}) => {
  'providers':
      providers ?? [_provider('openrouter', 'OpenRouter', models: models)],
  'oauthProviders': [
    {
      'id': 'openai-codex',
      'name': 'ChatGPT',
      'providerId': 'oauth:openai-codex',
      'connected': accountConnected,
      'requiresPolicyConsent': consent,
    },
  ],
  'defaultModel': defaultModel ?? {'provider': 'openrouter', 'id': 'm1'},
};

Map<String, Object?> _codexSnapshot({
  String? level = 'low',
  bool connected = true,
}) => {
  ..._snapshot(),
  'oauthProviders': [
    {
      'id': 'openai-codex',
      'name': 'ChatGPT',
      'providerId': 'oauth:openai-codex',
      'connected': connected,
      'requiresPolicyConsent': false,
      'textVerbosity': ?level,
    },
  ],
};

const _detailRow = ValueKey('reply-detail-oauth:openai-codex');
const _detailSelect = ValueKey('reply-detail-select-oauth:openai-codex');
const _codexPath = '/api/providers/oauth%3Aopenai-codex';

PircSelectField<String> _detail(WidgetTester tester) =>
    tester.widget(find.byKey(_detailSelect));

List<Map<String, Object?>> _manyModels() => [
  for (var i = 1; i <= 10; i++) {'id': 'm$i', 'name': '模型 $i'},
];

List<String> _barrierLabels(WidgetTester tester) => tester
    .widgetList<ModalBarrier>(find.byType(ModalBarrier))
    .map((barrier) => barrier.semanticsLabel)
    .whereType<String>()
    .toList();

void _expectDangerStyle(
  WidgetTester tester,
  Finder button,
  Brightness brightness,
) {
  final widget = tester.widget<FilledButton>(button);
  final expected = dangerButtonStyle(tester.element(button));
  final colors = PircTheme.colors(brightness);
  final background = widget.style?.backgroundColor?.resolve({});
  final foreground = widget.style?.foregroundColor?.resolve({});
  expect(background, expected.backgroundColor?.resolve({}));
  expect(foreground, expected.foregroundColor?.resolve({}));
  expect(background, colors['status.dangerSoft']);
  expect(foreground, colors['status.danger']);
}

/// A model as the providers list shows it: the six fields an edit accepts,
/// and what the Gateway derives, which an edit refuses.
Map<String, Object?> _listedModel(String id, {String? name, String? api}) => {
  'api': ?api,
  'thinkingLevelMap': {'minimal': null, 'max': 'max'},
  'id': id,
  'name': ?name,
  'contextWindow': 1000000,
  'maxTokens': 384000,
  'reasoning': true,
  'input': ['text', 'image'],
  'compat': {'pircRouteFingerprint': 'f0'},
};

/// What an edit sends back for [_listedModel].
Map<String, Object?> _editedModel(String id, {String? name}) => {
  'id': id,
  'name': ?name,
  'contextWindow': 1000000,
  'maxTokens': 384000,
  'reasoning': true,
  'input': ['text', 'image'],
};

Map<String, Object?> _row(
  String id, {
  required String api,
  required String baseUrl,
  required List<Map<String, Object?>> models,
  String? preset,
  bool opencodeGo = false,
  bool hasApiKey = true,
}) => {
  'id': id,
  'name': id,
  'source': 'ui',
  'readOnly': false,
  'api': api,
  'opencodeGo': opencodeGo,
  'baseUrl': baseUrl,
  'preset': ?preset,
  'hasApiKey': hasApiKey,
  'models': models,
};

/// A preset as `/api/providers/presets` lists it.
Map<String, Object?> _preset(
  String id,
  String name, {
  required bool catalog,
  bool keyless = false,
}) => {
  'id': id,
  'name': name,
  'api': 'openai-completions',
  'baseUrl': keyless ? 'http://localhost:11434/v1' : 'https://$id.test/v1',
  if (keyless) 'keyless': true,
  'catalog': catalog,
  'models': <Object?>[],
};

/// Opens the Add provider dialog against a Gateway that lists [presets] and
/// finds the models [found].
Future<FakeGateway> _openAddProvider(
  WidgetTester tester, {
  required List<Map<String, Object?>> presets,
  required List<Map<String, Object?>> found,
}) async {
  final g = await _page(tester, (g) {
    g.json['GET /api/providers'] = (_) => _snapshot(providers: const []);
    g.json['GET /api/providers/presets'] = (_) => {'presets': presets};
    g.json['POST /api/providers/discover'] = (_) => {'models': found};
    g.json['POST /api/providers'] = (_) => _snapshot(providers: const []);
  });
  await tester.tap(find.text('Add a provider'));
  await tester.pumpAndSettle();
  return g;
}

Future<void> _findAndSave(WidgetTester tester) async {
  await tester.tap(find.text('Find models'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Save'));
  await tester.pumpAndSettle();
}

Future<void> _pickPreset(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(const Key('provider-preset')));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(PircOptionRow, name));
  await tester.pumpAndSettle();
}

void main() {
  group('adding a provider', () {
    appTest('saves every model field discovery found', (tester) async {
      final g = await _openAddProvider(
        tester,
        presets: [_preset('openrouter', 'OpenRouter', catalog: true)],
        found: [
          {
            'id': 'maker/listed',
            'name': 'Listed',
            'contextWindow': 1000000,
            'maxTokens': 128000,
            'reasoning': true,
            'input': ['text', 'image'],
            'known': true,
          },
          {'id': 'maker/unlisted', 'known': false},
        ],
      );
      await _pickPreset(tester, 'OpenRouter');
      await _findAndSave(tester);
      final body = g.sent('POST', '/api/providers').single.json! as Map;
      expect(body['preset'], 'openrouter');
      expect(body['models'], [
        {
          'id': 'maker/listed',
          'name': 'Listed',
          'contextWindow': 1000000,
          'maxTokens': 128000,
          'reasoning': true,
          'input': ['text', 'image'],
        },
        {'id': 'maker/unlisted'},
      ]);
    });

    // A Work session sets the output limit aside from the context window, so
    // a model saved with no room left could not answer at all.
    appTest('saves an output limit that leaves room for the request', (
      tester,
    ) async {
      final g = await _openAddProvider(
        tester,
        presets: [_preset('xai', 'xAI', catalog: true)],
        found: [
          {'id': 'whole', 'contextWindow': 500000, 'maxTokens': 500000},
          {'id': 'half', 'contextWindow': 131072, 'maxTokens': 65536},
          {'id': 'most', 'contextWindow': 131072, 'maxTokens': 128000},
          // No output limit: the Gateway would give it 32,000 tokens.
          {'id': 'small', 'contextWindow': 8192},
          {'id': 'medium', 'contextWindow': 64000},
          // No context window: the Gateway gives it 200,000 tokens.
          {'id': 'no-window', 'maxTokens': 200000},
          // Larger than a saved output limit may be.
          {'id': 'huge', 'contextWindow': 100000000, 'maxTokens': 20000000},
        ],
      );
      await _pickPreset(tester, 'xAI');
      await _findAndSave(tester);
      final body = g.sent('POST', '/api/providers').single.json! as Map;
      expect(body['models'], [
        {'id': 'whole', 'contextWindow': 500000, 'maxTokens': 32000},
        {'id': 'half', 'contextWindow': 131072, 'maxTokens': 65536},
        {'id': 'most', 'contextWindow': 131072, 'maxTokens': 32000},
        {'id': 'small', 'contextWindow': 8192, 'maxTokens': 2048},
        {'id': 'medium', 'contextWindow': 64000},
        {'id': 'no-window', 'maxTokens': 32000},
        {'id': 'huge', 'contextWindow': 100000000, 'maxTokens': 32000},
      ]);
    });

    // The Gateway takes a preset only from its built-in catalog, which local
    // servers are not in.
    appTest('adds a local server without its preset or a key', (tester) async {
      final g = await _openAddProvider(
        tester,
        presets: [
          _preset('openai', 'OpenAI', catalog: true),
          _preset('ollama', 'Ollama (local)', catalog: false, keyless: true),
        ],
        found: [
          {'id': 'llama3:8b', 'known': false},
        ],
      );
      // A key typed for another provider stays out of the local server's form.
      await _pickPreset(tester, 'OpenAI');
      await tester.enterText(
        find.widgetWithText(TextField, 'API key'),
        'typed-for-openai',
      );
      await _pickPreset(tester, 'Ollama (local)');
      expect(find.widgetWithText(TextField, 'API key'), findsNothing);
      await _findAndSave(tester);

      const connection = {
        'api': 'openai-completions',
        'baseUrl': 'http://localhost:11434/v1',
      };
      expect(g.sent('POST', '/api/providers/discover').single.json, connection);
      expect(g.sent('POST', '/api/providers').single.json, {
        ...connection,
        'id': 'ollama',
        'models': [
          {'id': 'llama3:8b'},
        ],
      });
    });
  });

  group('replacing a key', () {
    final cases = {
      'a preset provider': (
        row: _row(
          'go',
          api: 'openai-completions',
          baseUrl: 'https://opencode.ai/inference/go/openai/v1',
          preset: 'opencode-go',
          models: [
            _listedModel('deepseek', name: 'DeepSeek'),
            _listedModel('claude', api: 'anthropic-messages'),
          ],
        ),
        body: <String, Object?>{
          'api': 'openai-completions',
          'baseUrl': 'https://opencode.ai/inference/go/openai/v1',
          'preset': 'opencode-go',
          'models': [
            _editedModel('deepseek', name: 'DeepSeek'),
            _editedModel('claude'),
          ],
          'apiKey': 'new-key',
        },
      ),
      'a custom endpoint': (
        row: _row(
          'proxy',
          api: 'anthropic-messages',
          baseUrl: 'https://proxy.example/v1',
          opencodeGo: true,
          models: [_listedModel('glm', name: 'GLM')],
        ),
        body: <String, Object?>{
          'api': 'anthropic-messages',
          'baseUrl': 'https://proxy.example/v1',
          'opencodeGo': true,
          'models': [_editedModel('glm', name: 'GLM')],
          'apiKey': 'new-key',
        },
      ),
      'a local server': (
        row: _row(
          'lan',
          api: 'openai-completions',
          baseUrl: 'http://localhost:11434/v1',
          hasApiKey: false,
          models: [_listedModel('llama3:8b')],
        ),
        body: <String, Object?>{
          'api': 'openai-completions',
          'baseUrl': 'http://localhost:11434/v1',
          'models': [_editedModel('llama3:8b')],
          'apiKey': 'new-key',
        },
      ),
    };
    for (final MapEntry(key: kind, value: (:row, :body)) in cases.entries) {
      appTest('of $kind sends everything else back as listed', (tester) async {
        final id = '${row['id']}';
        final snapshot = _snapshot(providers: [row]);
        final g = await _page(tester, (g) {
          g.json['GET /api/providers'] = (_) => snapshot;
          g.json['PUT /api/providers/$id'] = (_) => snapshot;
        });
        await tester.tap(find.byKey(ValueKey('provider-actions-$id')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Replace the API key'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'new-key');
        await tester.pump();
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(g.sent('PUT', '/api/providers/$id').single.json, body);
      });
    }
  });

  group('providers page shared select and menus', () {
    appTest(
      'default model select opens, cancels without writing and selects once',
      (tester) async {
        var current = _snapshot();
        final g = await _page(tester, (g) {
          g.json['GET /api/providers'] = (_) => current;
          g.json['PUT /api/providers/default-model'] = (_) {
            current = _snapshot(
              defaultModel: {'provider': 'openrouter', 'id': 'm2'},
            );
            return current;
          };
        });
        final field = find.byKey(const Key('default-model'));
        expect(field, findsOneWidget);
        expect(find.text('Model one'), findsOneWidget);
        expect(find.byType(DropdownButton<String?>), findsNothing);

        Future<void> open() async {
          await tester.tap(field);
          await tester.pumpAndSettle();
          expect(find.byKey(_menuKey), findsOneWidget);
          expect(find.byKey(_sheetKey), findsNothing);
        }

        await open();
        expect(find.byType(PircOptionRow), findsNWidgets(2));
        await tester.tapAt(const Offset(20, 20));
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(g.sent('PUT', '/api/providers/default-model'), isEmpty);

        await open();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(g.sent('PUT', '/api/providers/default-model'), isEmpty);

        await open();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(g.sent('PUT', '/api/providers/default-model'), isEmpty);
        expect(find.text('Model one'), findsOneWidget);

        await open();
        await tester.tap(
          find.descendant(
            of: find.byKey(_menuKey),
            matching: find.text('Model two'),
          ),
        );
        await tester.pumpAndSettle();
        expect(g.sent('PUT', '/api/providers/default-model'), hasLength(1));
        expect(g.sent('PUT', '/api/providers/default-model').single.json, {
          'provider': 'openrouter',
          'id': 'm2',
        });
        expect(find.byKey(_menuKey), findsNothing);
        expect(find.text('Model two'), findsOneWidget);
        expect(find.text('Model one'), findsNothing);
      },
    );

    appTest(
      'default model long list uses the localized sheet on a narrow window',
      (tester) async {
        final models = _manyModels();
        var current = _snapshot(
          models: models,
          defaultModel: {'provider': 'openrouter', 'id': 'm8'},
        );
        final puts = <Object?>[];
        await _page(
          tester,
          (g) {
            g.json['GET /api/providers'] = (_) => current;
            g.json['PUT /api/providers/default-model'] = (request) {
              puts.add(request.json);
              current = _snapshot(
                models: models,
                defaultModel: {'provider': 'openrouter', 'id': 'm9'},
              );
              return current;
            };
          },
          width: 375,
          saved: _chinese(),
        );
        final field = find.byKey(const Key('default-model'));
        expect(field, findsOneWidget);
        final fieldWidget = tester.widget<PircSelectField<String?>>(field);
        expect(fieldWidget.hint, '預設模型');
        expect(fieldWidget.title, '預設模型');
        expect(fieldWidget.closeLabel, '關閉');
        expect(fieldWidget.barrierLabel, '關閉');
        expect(find.text('Default model'), findsNothing);
        expect(find.text('預設模型'), findsWidgets);

        await tester.tap(field);
        await tester.pumpAndSettle();
        expect(find.byKey(_sheetKey), findsOneWidget);
        expect(find.byKey(_menuKey), findsNothing);
        expect(find.byTooltip('關閉'), findsOneWidget);
        expect(find.byType(PircOptionRow), findsNWidgets(10));
        expect(
          find.descendant(
            of: find.byKey(_sheetKey),
            matching: find.text('模型 8'),
          ),
          findsOneWidget,
        );
        final barriers = _barrierLabels(tester);
        expect(barriers, contains('關閉'));
        expect(barriers, isNot(contains('Dismiss')));
        expect(find.text('Close'), findsNothing);

        await tester.tap(find.byTooltip('關閉'));
        await tester.pumpAndSettle();
        expect(find.byKey(_sheetKey), findsNothing);
        expect(puts, isEmpty);
        expect(find.text('模型 8'), findsOneWidget);

        await tester.tap(field);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byKey(_sheetKey),
            matching: find.text('模型 9'),
          ),
        );
        await tester.pumpAndSettle();
        expect(puts, [
          {'provider': 'openrouter', 'id': 'm9'},
        ]);
        expect(find.byKey(_sheetKey), findsNothing);
        expect(find.text('模型 9'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    appTest(
      'provider action menu uses localized labels, danger and one write',
      (tester) async {
        var current = _snapshot();
        final g = await _page(tester, (g) {
          g.json['GET /api/providers'] = (_) => current;
          g.json['PUT /api/providers/openrouter'] = (_) => current;
          g.json['DELETE /api/providers/openrouter'] = (_) => current;
        }, saved: _chinese());
        final trigger = find.byTooltip('更多動作');
        expect(trigger, findsOneWidget);
        expect(find.byType(PopupMenuButton<String>), findsNothing);

        Future<void> open() async {
          await tester.tap(trigger);
          await tester.pumpAndSettle();
          expect(find.byKey(_menuKey), findsOneWidget);
        }

        await open();
        expect(find.text('更換 API key'), findsOneWidget);
        expect(find.text('移除'), findsOneWidget);
        expect(find.byType(PircMenuDivider), findsOneWidget);
        final removeRow = find.ancestor(
          of: find.text('移除'),
          matching: find.byType(PircOptionRow),
        );
        expect(tester.widget<PircOptionRow>(removeRow).danger, isTrue);
        expect(
          tester.widget<Text>(find.text('移除')).style?.color,
          PircTheme.colors(Brightness.light)['status.danger'],
        );
        final barriers = _barrierLabels(tester);
        expect(barriers, contains('關閉'));
        expect(barriers, isNot(contains('Dismiss')));

        await tester.tapAt(const Offset(20, 20));
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(g.sent('DELETE', '/api/providers/openrouter'), isEmpty);
        expect(g.sent('PUT', '/api/providers/openrouter'), isEmpty);

        await open();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(g.sent('DELETE', '/api/providers/openrouter'), isEmpty);

        await open();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(g.sent('DELETE', '/api/providers/openrouter'), isEmpty);

        await open();
        await tester.tap(find.text('更換 API key'));
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(find.text('更換 API key'), findsWidgets);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(g.sent('PUT', '/api/providers/openrouter'), isEmpty);

        await open();
        await tester.tap(find.text('更換 API key'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'new-key');
        await tester.pump();
        await tester.tap(find.text('儲存'));
        await tester.pumpAndSettle();
        expect(g.sent('PUT', '/api/providers/openrouter'), hasLength(1));
        expect(g.sent('PUT', '/api/providers/openrouter').single.json, {
          'api': 'openai-chat',
          'baseUrl': 'https://openrouter.ai/api/v1',
          'models': [
            {'id': 'm1', 'name': 'Model one'},
            {'id': 'm2', 'name': 'Model two'},
          ],
          'apiKey': 'new-key',
        });

        await open();
        await tester.tap(find.text('移除'));
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(g.sent('DELETE', '/api/providers/openrouter'), isEmpty);
        final confirm = find.byKey(const ValueKey('provider-remove-confirm'));
        expect(confirm, findsOneWidget);
        expect(find.text('移除 OpenRouter（openrouter）？'), findsOneWidget);
        expect(find.text('它儲存的 API key 和模型會從這個 Gateway 移除。'), findsOneWidget);
        expect(find.widgetWithText(FilledButton, '取消'), findsOneWidget);
        _expectDangerStyle(
          tester,
          find.byKey(const ValueKey('provider-remove-confirm-yes')),
          Brightness.light,
        );
        expect(
          find.descendant(of: confirm, matching: find.text('移除')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('provider-remove-confirm-yes')),
        );
        await tester.pumpAndSettle();
        expect(confirm, findsNothing);
        expect(g.sent('DELETE', '/api/providers/openrouter'), hasLength(1));
        expect(g.sent('PUT', '/api/providers/openrouter'), hasLength(1));
      },
    );

    appTest('provider remove confirmation dismisses without writing', (
      tester,
    ) async {
      final g = await _page(tester, (g) {
        g.json['GET /api/providers'] = (_) => _snapshot();
        g.json['DELETE /api/providers/openrouter'] = (_) => _snapshot();
      });
      final trigger = find.byTooltip('More actions');
      final confirm = find.byKey(const ValueKey('provider-remove-confirm'));
      Future<void> openRemove() async {
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsOneWidget);
        await tester.tap(find.text('Remove'));
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(confirm, findsOneWidget);
        expect(find.text('Remove OpenRouter (openrouter)?'), findsOneWidget);
        expect(
          find.text(
            'Its saved API key and models are removed from this Gateway.',
          ),
          findsOneWidget,
        );
        expect(find.widgetWithText(FilledButton, 'Cancel'), findsOneWidget);
        expect(find.widgetWithText(FilledButton, 'Remove'), findsOneWidget);
        expect(g.sent('DELETE', '/api/providers/openrouter'), isEmpty);
      }

      await openRemove();
      await tester.tap(find.widgetWithText(FilledButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(confirm, findsNothing);
      expect(find.byKey(const ValueKey('provider-openrouter')), findsOneWidget);

      await openRemove();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(confirm, findsNothing);

      await openRemove();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(confirm, findsNothing);

      await openRemove();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(confirm, findsNothing);
      expect(g.sent('DELETE', '/api/providers/openrouter'), isEmpty);
      expect(find.byKey(const ValueKey('provider-openrouter')), findsOneWidget);
    });

    appTest('remove confirmation uses shared danger style in dark mode', (
      tester,
    ) async {
      final g = await _page(
        tester,
        (g) {
          g.json['GET /api/providers'] = (_) => _snapshot();
          g.json['DELETE /api/providers/openrouter'] = (_) => _snapshot();
        },
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.appearance: 'dark',
          },
        ),
      );
      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('provider-remove-confirm-yes'));
      expect(Theme.of(tester.element(button)).brightness, Brightness.dark);
      _expectDangerStyle(tester, button, Brightness.dark);
      expect(g.sent('DELETE', '/api/providers/openrouter'), isEmpty);
    });

    final staleCases = <String, Map<String, Object?> Function()>{
      'removed': () => _snapshot(providers: const []),
      'read-only': () => _snapshot(
        providers: [_provider('openrouter', 'OpenRouter', readOnly: true)],
      ),
      'oauth': () => _snapshot(
        providers: [_provider('openrouter', 'OpenRouter', source: 'oauth')],
      ),
    };
    for (final entry in staleCases.entries) {
      appTest(
        'confirmation skips DELETE when the provider became ${entry.key} while open',
        (tester) async {
          var current = _snapshot();
          final gateway = FakeGateway();
          gateway.json['GET /api/providers'] = (_) => current;
          gateway.json['DELETE /api/providers/openrouter'] = (_) => current;
          final container = await pumpApp(
            tester,
            gateway: gateway,
            location: '/settings/providers',
            overrides: [
              managementAccessProvider.overrideWith(
                () => _Granted(const ['providers']),
              ),
            ],
          );
          await tester.tap(find.byTooltip('More actions'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Remove'));
          await tester.pumpAndSettle();
          final confirm = find.byKey(const ValueKey('provider-remove-confirm'));
          expect(confirm, findsOneWidget);

          current = entry.value();
          container.invalidate(providersProvider);
          await tester.pumpAndSettle();
          expect(confirm, findsOneWidget);
          await tester.tap(
            find.byKey(const ValueKey('provider-remove-confirm-yes')),
          );
          await tester.pumpAndSettle();
          expect(confirm, findsNothing);
          expect(gateway.sent('DELETE', '/api/providers/openrouter'), isEmpty);
          expect(find.text('That did not work: m'), findsNothing);
        },
      );
    }

    appTest(
      'failed provider remove reports it and can be reopened and retried',
      (tester) async {
        var fail = true;
        var current = _snapshot();
        final g = await _page(tester, (g) {
          g.json['GET /api/providers'] = (_) => current;
          g.json['DELETE /api/providers/openrouter'] = (_) {
            if (fail) return apiError(500, 'internal');
            current = _snapshot(providers: const []);
            return current;
          };
        });
        final trigger = find.byTooltip('More actions');
        Future<void> openRemove() async {
          await tester.tap(trigger);
          await tester.pumpAndSettle();
          expect(find.byKey(_menuKey), findsOneWidget);
        }

        Future<void> confirmRemove() async {
          final before = g.sent('DELETE', '/api/providers/openrouter').length;
          await tester.tap(find.text('Remove'));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('provider-remove-confirm')),
            findsOneWidget,
          );
          expect(g.sent('DELETE', '/api/providers/openrouter').length, before);
          await tester.tap(
            find.byKey(const ValueKey('provider-remove-confirm-yes')),
          );
          await tester.pumpAndSettle();
        }

        await openRemove();
        await confirmRemove();
        expect(g.sent('DELETE', '/api/providers/openrouter'), hasLength(1));
        expect(
          find.byKey(const ValueKey('providers-action-error')),
          findsOneWidget,
        );
        expect(
          find.text(
            'The provider change did not go through. Check the current '
            'providers and try again.',
          ),
          findsOneWidget,
        );
        expect(find.byType(SnackBar), findsNothing);
        expect(find.byKey(_menuKey), findsNothing);
        expect(
          find.byKey(const ValueKey('provider-remove-confirm')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('provider-openrouter')),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('providers-action-error')),
          findsOneWidget,
          reason: 'the failure stays readable in place',
        );

        fail = false;
        await openRemove();
        await confirmRemove();
        expect(g.sent('DELETE', '/api/providers/openrouter'), hasLength(2));
        expect(
          find.byKey(const ValueKey('providers-action-error')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('provider-openrouter')), findsNothing);
      },
    );

    appTest(
      'an unknown provider change says so, only checks and never resends',
      (tester) async {
        final g = await _page(tester, (g) {
          g.json['GET /api/providers'] = (_) => _snapshot();
          g.json['DELETE /api/providers/openrouter'] = (_) =>
              throw const TransportException('response lost');
        }, granted: const ['providers']);
        await tester.tap(find.byTooltip('More actions'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Remove'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('provider-remove-confirm-yes')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('providers-action-error')),
          findsOneWidget,
        );
        expect(
          find.text(
            'Not sure the provider change reached the Gateway. The current '
            'providers were read again.',
          ),
          findsOneWidget,
        );
        expect(find.text('Check status'), findsOneWidget);
        expect(find.text('Try again'), findsNothing);
        expect(find.byType(SnackBar), findsNothing);
        final deletes = g.sent('DELETE', '/api/providers/openrouter').length;
        expect(deletes, 1);
        final reads = g.sent('GET', '/api/providers').length;
        await tester.tap(find.byKey(const ValueKey('providers-action-check')));
        await tester.pumpAndSettle();
        expect(g.sent('GET', '/api/providers').length, greaterThan(reads));
        expect(g.sent('DELETE', '/api/providers/openrouter').length, deletes);
        expect(
          find.byKey(const ValueKey('providers-action-error')),
          findsNothing,
        );
      },
    );

    appTest(
      'an unknown provider change keeps its notice while a delayed or failed check resolves',
      (tester) async {
        Completer<ApiResponse?>? heldRead;
        final g = await _page(tester, (g) {
          g.routes.insert(0, (request) {
            if (request.method == 'GET' && request.path == '/api/providers') {
              final held = heldRead;
              return held != null ? held.future : reply(200, _snapshot());
            }
            return null;
          });
          g.json['DELETE /api/providers/openrouter'] = (_) =>
              throw const TransportException('response lost');
        });
        await tester.tap(find.byTooltip('More actions'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Remove'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('provider-remove-confirm-yes')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('providers-action-error')),
          findsOneWidget,
        );
        final deletes = g.sent('DELETE', '/api/providers/openrouter').length;
        expect(deletes, 1);
        final reads = g.sent('GET', '/api/providers').length;

        // A delayed check keeps the warning, disables the check and leaves
        // the writes disabled until the read resolves.
        final pending = Completer<ApiResponse?>();
        heldRead = pending;
        await tester.tap(find.byKey(const ValueKey('providers-action-check')));
        await tester.pump();
        expect(g.sent('GET', '/api/providers').length, reads + 1);
        expect(
          find.byKey(const ValueKey('providers-action-error')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('providers-action-check')),
              )
              .onPressed,
          isNull,
          reason: 'a check in flight is not started again',
        );
        expect(
          tester
              .widget<PircSelectField<String?>>(
                find.byKey(const Key('default-model')),
              )
              .enabled,
          isFalse,
        );
        expect(
          tester
              .widget<PircActionMenu<String>>(
                find.byKey(const ValueKey('provider-actions-openrouter')),
              )
              .enabled,
          isFalse,
        );
        await tester.tap(
          find.byKey(const ValueKey('providers-action-check')),
          warnIfMissed: false,
        );
        await tester.pump();
        expect(g.sent('GET', '/api/providers').length, reads + 1);
        expect(g.sent('DELETE', '/api/providers/openrouter').length, deletes);

        // A failed check keeps the warning and its action.
        final failed = pending;
        heldRead = null;
        failed.completeError(const TransportException('still lost'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('providers-action-error')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('providers-action-check')),
              )
              .onPressed,
          isNotNull,
        );
        expect(g.sent('DELETE', '/api/providers/openrouter').length, deletes);

        // A successful read clears the warning without sending a write.
        await tester.tap(find.byKey(const ValueKey('providers-action-check')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('providers-action-error')),
          findsNothing,
        );
        expect(g.sent('DELETE', '/api/providers/openrouter').length, deletes);
        expect(g.sent('GET', '/api/providers').length, greaterThan(reads));
      },
    );

    for (final fails in [false, true]) {
      appTest('a provider change disposed while pending ignores the '
          '${fails ? 'failure' : 'success'} safely', (tester) async {
        final pending = Completer<ApiResponse?>();
        final g = await _page(tester, (g) {
          g.json['GET /api/providers'] = (_) => _snapshot();
          g.routes.insert(0, (request) {
            if (request.method == 'DELETE' &&
                request.path == '/api/providers/openrouter') {
              return pending.future;
            }
            return null;
          });
        });
        await tester.tap(find.byTooltip('More actions'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Remove'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('provider-remove-confirm-yes')),
        );
        await tester.pump();
        expect(g.sent('DELETE', '/api/providers/openrouter'), hasLength(1));
        await disposeApp(tester);
        if (fails) {
          pending.completeError(const TransportException('response lost'));
        } else {
          pending.complete(reply(200, _snapshot()));
        }
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(g.sent('DELETE', '/api/providers/openrouter'), hasLength(1));
      });
    }

    appTest(
      'a provider check disposed while reading leaves no pending update',
      (tester) async {
        Completer<ApiResponse?>? heldRead;
        final g = await _page(tester, (g) {
          g.routes.insert(0, (request) {
            if (request.method == 'GET' && request.path == '/api/providers') {
              final held = heldRead;
              return held != null ? held.future : reply(200, _snapshot());
            }
            return null;
          });
          g.json['DELETE /api/providers/openrouter'] = (_) =>
              throw const TransportException('response lost');
        });
        await tester.tap(find.byTooltip('More actions'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Remove'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('provider-remove-confirm-yes')),
        );
        await tester.pumpAndSettle();
        final pending = Completer<ApiResponse?>();
        heldRead = pending;
        await tester.tap(find.byKey(const ValueKey('providers-action-check')));
        await tester.pump();
        await disposeApp(tester);
        heldRead = null;
        pending.completeError(const TransportException('still lost'));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(g.sent('DELETE', '/api/providers/openrouter'), hasLength(1));
      },
    );

    appTest(
      'reordering providers while the menu is open removes the named one',
      (tester) async {
        final alpha = _provider('alpha', 'Alpha');
        final beta = _provider('beta', 'Beta');
        var current = _snapshot(
          providers: [alpha, beta],
          defaultModel: {'provider': 'alpha', 'id': 'm1'},
        );
        final gateway = FakeGateway();
        gateway.json['GET /api/providers'] = (_) => current;
        gateway.json['DELETE /api/providers/alpha'] = (_) {
          current = _snapshot(
            providers: [beta],
            defaultModel: {'provider': 'beta', 'id': 'm1'},
          );
          return current;
        };
        gateway.json['DELETE /api/providers/beta'] = (_) => current;
        final container = await pumpApp(
          tester,
          gateway: gateway,
          location: '/settings/providers',
          overrides: [
            managementAccessProvider.overrideWith(
              () => _Granted(const ['providers']),
            ),
          ],
        );
        final alphaTile = find.byKey(const ValueKey('provider-alpha'));
        final alphaTrigger = find.descendant(
          of: alphaTile,
          matching: find.byTooltip('More actions'),
        );
        await tester.tap(alphaTrigger);
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsOneWidget);

        current = _snapshot(
          providers: [beta, alpha],
          defaultModel: {'provider': 'alpha', 'id': 'm1'},
        );
        container.invalidate(providersProvider);
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsOneWidget);
        expect(
          tester.getRect(alphaTile).top,
          greaterThan(
            tester.getRect(find.byKey(const ValueKey('provider-beta'))).top,
          ),
        );

        await tester.tap(
          find.descendant(
            of: find.byKey(_menuKey),
            matching: find.text('Remove'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Remove Alpha (alpha)?'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('provider-remove-confirm-yes')),
        );
        await tester.pumpAndSettle();
        expect(gateway.sent('DELETE', '/api/providers/alpha'), hasLength(1));
        expect(gateway.sent('DELETE', '/api/providers/beta'), isEmpty);
      },
    );

    appTest(
      'default model long name keeps its title readable at 320px and 200% text',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        const longName =
            'A very long default model name that must not squeeze the row title out of the narrow card';
        await _page(tester, (g) {
          g.json['GET /api/providers'] = (_) => _snapshot(
            models: [
              {'id': 'm1', 'name': longName},
            ],
          );
        }, width: 320);
        final row = find.byKey(const ValueKey('default-model-row'));
        expect(row, findsOneWidget);
        final title = find.descendant(
          of: row,
          matching: find.text('Default model'),
        );
        expect(title, findsOneWidget);
        final titleWidget = tester.widget<Text>(title);
        expect(titleWidget.maxLines, isNull);
        final titleRect = tester.getRect(title);
        final fieldRect = tester.getRect(
          find.byKey(const Key('default-model')),
        );
        expect(titleRect.width, greaterThan(120));
        expect(titleRect.left, greaterThanOrEqualTo(16));
        expect(titleRect.right, lessThanOrEqualTo(320 - 16));
        expect(titleRect.overlaps(fieldRect), isFalse);
        expect(fieldRect.width, lessThanOrEqualTo(256));
        expect(fieldRect.right, lessThanOrEqualTo(320 - 16));
        expect(
          find.descendant(of: row, matching: find.text(longName)),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    appTest(
      'long provider name and id keep confirmation actions reachable at 320px and 200% text',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final id = 'provider-${'x' * 48}';
        final name = '非常長的供應商名稱 ' * 8;
        var current = _snapshot(
          providers: [
            _provider(
              id,
              name,
              models: [
                {'id': 'm1', 'name': 'Model one'},
              ],
            ),
          ],
          defaultModel: {'provider': id, 'id': 'm1'},
        );
        final g = await _page(
          tester,
          (g) {
            g.json['GET /api/providers'] = (_) => current;
            g.json['DELETE /api/providers/$id'] = (_) {
              current = _snapshot(providers: const []);
              return current;
            };
          },
          width: 320,
          height: 568,
        );
        final tile = find.byKey(ValueKey('provider-$id'));
        await tester.scrollUntilVisible(tile, 200);
        await tester.pumpAndSettle();
        final trigger = find.descendant(
          of: tile,
          matching: find.byTooltip('More actions'),
        );
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        final remove = find.descendant(
          of: find.byKey(_menuKey),
          matching: find.text('Remove'),
        );
        await tester.ensureVisible(remove);
        await tester.pumpAndSettle();
        await tester.tap(remove);
        await tester.pumpAndSettle();
        final confirm = find.byKey(const ValueKey('provider-remove-confirm'));
        expect(confirm, findsOneWidget);
        expect(find.byKey(const ValueKey('pirc-sheet')), findsOneWidget);
        expect(find.text('Remove $name ($id)?'), findsOneWidget);
        expect(
          find.ancestor(
            of: confirm,
            matching: find.byKey(const ValueKey('pirc-sheet-scroll')),
          ),
          findsOneWidget,
        );
        final cancel = find.widgetWithText(FilledButton, 'Cancel');
        final yes = find.byKey(const ValueKey('provider-remove-confirm-yes'));
        await tester.ensureVisible(cancel);
        await tester.pumpAndSettle();
        expect(tester.getRect(cancel).bottom, lessThanOrEqualTo(568));
        expect(tester.getRect(yes).bottom, lessThanOrEqualTo(568));
        await tester.tap(cancel);
        await tester.pumpAndSettle();
        expect(confirm, findsNothing);
        expect(g.sent('DELETE', '/api/providers/$id'), isEmpty);

        await tester.tap(trigger);
        await tester.pumpAndSettle();
        await tester.ensureVisible(remove);
        await tester.pumpAndSettle();
        await tester.tap(remove);
        await tester.pumpAndSettle();
        await tester.ensureVisible(yes);
        await tester.pumpAndSettle();
        await tester.tap(yes);
        await tester.pumpAndSettle();
        expect(confirm, findsNothing);
        expect(g.sent('DELETE', '/api/providers/$id'), hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );

    appTest(
      'add provider preset selects, validates, discovers and saves once',
      (tester) async {
        final presets = [
          {
            'id': 'openrouter',
            'name': 'OpenRouter',
            'api': 'openai-chat',
            'baseUrl': 'https://openrouter.ai/api/v1',
            'keyless': false,
            'catalog': true,
          },
          {
            'id': 'local',
            'name': 'Local server',
            'api': 'openai-chat',
            'baseUrl': 'http://localhost:8080/v1',
            'keyless': true,
            'catalog': false,
          },
        ];
        final g = await _page(tester, (g) {
          g.json['GET /api/providers'] = (_) => _snapshot();
          g.json['GET /api/providers/presets'] = (_) => {'presets': presets};
          g.json['POST /api/providers/discover'] = (_) => {
            'models': [
              {'id': 'm1', 'name': 'Model one'},
            ],
          };
          g.json['POST /api/providers'] = (_) => _snapshot();
        });
        await tester.tap(find.text('Add a provider'));
        await tester.pumpAndSettle();
        expect(find.byType(PircFormDialog), findsOneWidget);
        final preset = find.byKey(const Key('provider-preset'));
        expect(preset, findsOneWidget);
        expect(find.text('Provider'), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Find models'),
              )
              .onPressed,
          isNull,
        );

        Future<void> openPreset() async {
          await tester.tap(preset);
          await tester.pumpAndSettle();
          expect(find.byKey(_menuKey), findsOneWidget);
        }

        await openPreset();
        expect(find.text('OpenRouter'), findsWidgets);
        expect(find.text('Local server'), findsOneWidget);
        await tester.tapAt(const Offset(20, 20));
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(find.text('Provider'), findsOneWidget);
        expect(g.sent('POST', '/api/providers/discover'), isEmpty);

        await openPreset();
        await tester.tap(
          find.descendant(
            of: find.byKey(_menuKey),
            matching: find.text('OpenRouter'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(find.text('OpenRouter'), findsWidgets);
        expect(find.text('Provider'), findsNothing);
        final fields = tester
            .widgetList<TextField>(
              find.descendant(
                of: find.byType(PircFormDialog),
                matching: find.byType(TextField),
              ),
            )
            .toList();
        expect(fields, hasLength(3));
        // The Gateway has an `openrouter` already.
        expect(fields.first.controller!.text, 'openrouter-2');
        expect(g.sent('POST', '/api/providers/discover'), isEmpty);
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Find models'),
              )
              .onPressed,
          isNotNull,
        );

        await tester.enterText(
          find.byKey(const Key('provider-api-key')),
          'sk-test',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Find models'));
        await tester.pumpAndSettle();
        expect(g.sent('POST', '/api/providers/discover'), hasLength(1));
        expect(g.sent('POST', '/api/providers/discover').single.json, {
          'api': 'openai-chat',
          'baseUrl': 'https://openrouter.ai/api/v1',
          'preset': 'openrouter',
          'apiKey': 'sk-test',
        });
        expect(find.text('1 of 1 models chosen'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await tester.pumpAndSettle();
        expect(g.sent('POST', '/api/providers'), hasLength(1));
        expect(g.sent('POST', '/api/providers').single.json, {
          'api': 'openai-chat',
          'baseUrl': 'https://openrouter.ai/api/v1',
          'preset': 'openrouter',
          'apiKey': 'sk-test',
          'id': 'openrouter-2',
          'models': [
            {'id': 'm1', 'name': 'Model one'},
          ],
        });
        expect(find.byType(PircFormDialog), findsNothing);
      },
    );

    appTest(
      'add provider long preset list uses the localized sheet on a narrow window',
      (tester) async {
        final presets = [
          for (var i = 1; i <= 9; i++)
            {
              'id': 'p$i',
              'name': '供應商 $i 的長名稱',
              'api': 'openai-chat',
              'baseUrl': 'https://example.test/$i/v1',
              'keyless': true,
            },
        ];
        await _page(
          tester,
          (g) {
            g.json['GET /api/providers'] = (_) => _snapshot();
            g.json['GET /api/providers/presets'] = (_) => {'presets': presets};
          },
          width: 375,
          saved: _chinese(),
        );
        await tester.tap(find.text('新增供應商'));
        await tester.pumpAndSettle();
        expect(find.byType(PircFormDialog), findsOneWidget);
        expect(find.text('Provider'), findsNothing);
        expect(
          find.descendant(
            of: find.byType(PircFormDialog),
            matching: find.text('供應商'),
          ),
          findsOneWidget,
        );
        final preset = find.byKey(const Key('provider-preset'));
        final presetWidget = tester
            .widget<PircSelectField<Map<String, Object?>>>(preset);
        expect(presetWidget.hint, '供應商');
        expect(presetWidget.title, '供應商');
        expect(presetWidget.closeLabel, '關閉');
        expect(presetWidget.barrierLabel, '關閉');
        await tester.tap(preset);
        await tester.pumpAndSettle();
        expect(find.byKey(_sheetKey), findsOneWidget);
        expect(find.byKey(_menuKey), findsNothing);
        expect(find.byTooltip('關閉'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(_sheetKey),
            matching: find.text('供應商 5 的長名稱'),
          ),
          findsOneWidget,
        );
        final barriers = _barrierLabels(tester);
        expect(barriers, contains('關閉'));
        expect(barriers, isNot(contains('Dismiss')));
        await tester.tap(find.byTooltip('關閉'));
        await tester.pumpAndSettle();
        expect(find.byKey(_sheetKey), findsNothing);
        expect(
          find.descendant(
            of: find.byType(PircFormDialog),
            matching: find.text('供應商'),
          ),
          findsOneWidget,
        );

        await tester.tap(preset);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byKey(_sheetKey),
            matching: find.text('供應商 5 的長名稱'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(_sheetKey), findsNothing);
        expect(find.text('供應商 5 的長名稱'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    appTest('sign-in consent checkbox keeps its themed style when wrapping', (
      tester,
    ) async {
      await _page(
        tester,
        (g) {
          g.json['GET /api/providers'] = (_) =>
              _snapshot(accountConnected: false, consent: true);
        },
        width: 375,
        saved: _chinese(),
      );
      await tester.tap(find.text('登入'));
      await tester.pumpAndSettle();
      expect(find.text('登入 ChatGPT'), findsOneWidget);
      final tile = find.byKey(const ValueKey('sign-in-consent'));
      expect(tile, findsOneWidget);
      expect(find.text('我同意這個供應商透過 pirc 使用的條款。'), findsOneWidget);
      final context = tester.element(tile);
      final theme = Theme.of(context);
      final colors = PircTheme.colors(Brightness.light);
      expect(
        theme.checkboxTheme.fillColor!.resolve({WidgetState.selected}),
        colors['accent.default'],
      );
      expect(theme.checkboxTheme.fillColor!.resolve({}), Colors.transparent);
      expect(theme.checkboxTheme.checkColor!.resolve({}), colors['accent.on']);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '登入'))
            .onPressed,
        isNull,
      );
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(tester.widget<PircOptionRow>(tile).checked, isTrue);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '登入'))
            .onPressed,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('reply detail of the ChatGPT account', () {
    appTest('is shown only when the gateway sends a level', (tester) async {
      await _page(tester, (g) {
        g.json['GET /api/providers'] = (_) => _codexSnapshot(level: null);
      });
      expect(find.text('OpenAI (ChatGPT subscription)'), findsOneWidget);
      expect(find.byKey(_detailRow), findsNothing);
      expect(find.text('Reply detail'), findsNothing);
    });

    appTest('the plan has one name, and nobody has to know "codex"', (
      tester,
    ) async {
      await _page(tester, (g) {
        g.json['GET /api/providers'] = (_) => {
          ..._codexSnapshot(),
          'providers': [
            {
              ..._provider('oauth:openai-codex', 'ChatGPT', source: 'oauth'),
              'api': 'openai-codex-responses',
            },
            _provider('openrouter', 'OpenRouter'),
          ],
          'defaultModel': {'provider': 'oauth:openai-codex', 'id': 'm1'},
        };
      });
      // The account and the provider.
      expect(find.text('OpenAI (ChatGPT subscription)'), findsWidgets);
      expect(find.textContaining('OpenAI Responses'), findsOneWidget);
      expect(find.textContaining('OpenAI Chat Completions'), findsOneWidget);
      expect(
        find.textContaining(RegExp('codex', caseSensitive: false)),
        findsNothing,
      );
    });

    appTest('saves the chosen level and shows it', (tester) async {
      var level = 'low';
      final pending = Completer<ApiResponse?>();
      final g = await _page(tester, (g) {
        g.json['GET /api/providers'] = (_) => _codexSnapshot(level: level);
        g.routes.add((request) {
          if (request.method != 'PUT' || request.path != _codexPath) {
            return null;
          }
          return pending.future;
        });
      });
      expect(_detail(tester).value, 'low');
      expect(_detail(tester).semanticLabel, 'Reply detail');
      await tester.tap(find.byKey(_detailSelect));
      await tester.pumpAndSettle();
      for (final label in ['Low', 'Medium', 'High']) {
        expect(
          find.descendant(of: find.byKey(_menuKey), matching: find.text(label)),
          findsOneWidget,
        );
      }
      await tester.tap(
        find.descendant(of: find.byKey(_menuKey), matching: find.text('High')),
      );
      await tester.pump();
      // While it saves, the page's writes are off.
      expect(_detail(tester).enabled, isFalse);
      expect(g.sent('PUT', _codexPath).single.json, {'textVerbosity': 'high'});
      level = 'high';
      pending.complete(reply(200, _codexSnapshot(level: level)));
      await tester.pumpAndSettle();
      expect(_detail(tester).enabled, isTrue);
      expect(_detail(tester).value, 'high');

      // Choosing the current level again sends nothing.
      await tester.tap(find.byKey(_detailSelect));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: find.byKey(_menuKey), matching: find.text('High')),
      );
      await tester.pumpAndSettle();
      expect(g.sent('PUT', _codexPath), hasLength(1));
    });

    appTest('keeps the saved level when the change is refused', (tester) async {
      await _page(tester, (g) {
        g.json['GET /api/providers'] = (_) => _codexSnapshot();
        g.json['PUT $_codexPath'] = (_) =>
            apiError(400, 'invalid_request', 'Invalid backend ID');
      });
      await tester.tap(find.byKey(_detailSelect));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(_menuKey),
          matching: find.text('Medium'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('providers-action-error')),
        findsOneWidget,
      );
      expect(_detail(tester).value, 'low');
      expect(_detail(tester).enabled, isTrue);
    });

    appTest('opens as a named menu from the keyboard in Chinese', (
      tester,
    ) async {
      final g = await _page(
        tester,
        (g) {
          g.json['GET /api/providers'] = (_) => _codexSnapshot();
          g.json['PUT $_codexPath'] = (_) => _codexSnapshot(level: 'medium');
        },
        width: 375,
        saved: _chinese(),
      );
      expect(find.text('回覆詳細程度'), findsOneWidget);
      expect(find.text('ChatGPT 帳號的回覆。從下一次請求起套用。'), findsOneWidget);
      bool onSelect() {
        var inside = false;
        final target = tester.element(find.byKey(_detailSelect));
        FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
          if (e == target) inside = true;
          return !inside;
        });
        return inside;
      }

      for (var i = 0; i < 20 && !onSelect(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(onSelect(), isTrue, reason: 'Tab reaches the select');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      for (final label in ['低', '中', '高']) {
        expect(find.text(label), findsWidgets);
      }
      await tester.tap(find.text('中').last);
      await tester.pumpAndSettle();
      expect(g.sent('PUT', _codexPath).single.json, {
        'textVerbosity': 'medium',
      });
      expect(tester.takeException(), isNull);
    });
  });
}
