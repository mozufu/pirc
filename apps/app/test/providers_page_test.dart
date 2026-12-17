import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/settings/management_access.dart';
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
  Saved? saved,
  List<String> granted = const ['providers'],
}) async {
  final gateway = FakeGateway();
  routes(gateway);
  await pumpApp(
    tester,
    gateway: gateway,
    width: width,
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

Map<String, Object?> _snapshot({
  List<Map<String, Object?>>? models,
  Map<String, Object?>? defaultModel,
  bool accountConnected = true,
  bool consent = false,
}) => {
  'providers': [
    {
      'id': 'openrouter',
      'name': 'OpenRouter',
      'source': 'ui',
      'readOnly': false,
      'api': 'openai-chat',
      'baseUrl': 'https://openrouter.ai/api/v1',
      'hasApiKey': true,
      'models':
          models ??
          [
            {'id': 'm1', 'name': 'Model one'},
            {'id': 'm2', 'name': 'Model two'},
          ],
    },
  ],
  'oauthProviders': [
    {
      'id': 'anthropic',
      'name': 'Anthropic',
      'providerId': 'oauth:anthropic',
      'connected': accountConnected,
      'requiresPolicyConsent': consent,
    },
  ],
  'defaultModel': defaultModel ?? {'provider': 'openrouter', 'id': 'm1'},
};

List<Map<String, Object?>> _manyModels() => [
  for (var i = 1; i <= 10; i++) {'id': 'm$i', 'name': '模型 $i'},
];

List<String> _barrierLabels(WidgetTester tester) => tester
    .widgetList<ModalBarrier>(find.byType(ModalBarrier))
    .map((barrier) => barrier.semanticsLabel)
    .whereType<String>()
    .toList();

void main() {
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
        await tester.tap(find.text('儲存'));
        await tester.pumpAndSettle();
        expect(g.sent('PUT', '/api/providers/openrouter'), hasLength(1));
        expect(g.sent('PUT', '/api/providers/openrouter').single.json, {
          'api': 'openai-chat',
          'baseUrl': 'https://openrouter.ai/api/v1',
          'models': [
            {'id': 'm1'},
            {'id': 'm2'},
          ],
          'apiKey': 'new-key',
        });

        await open();
        await tester.tap(find.text('移除'));
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(g.sent('DELETE', '/api/providers/openrouter'), hasLength(1));
        expect(g.sent('PUT', '/api/providers/openrouter'), hasLength(1));
      },
    );

    appTest('failed provider action reports it and the menu opens again', (
      tester,
    ) async {
      final g = await _page(tester, (g) {
        g.json['GET /api/providers'] = (_) => _snapshot();
        g.json['DELETE /api/providers/openrouter'] = (_) =>
            apiError(500, 'internal');
      });
      final trigger = find.byTooltip('More actions');
      await tester.tap(trigger);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(g.sent('DELETE', '/api/providers/openrouter'), hasLength(1));
      expect(find.text('That did not work: m'), findsOneWidget);
      expect(find.byKey(_menuKey), findsNothing);

      await tester.tap(trigger);
      await tester.pumpAndSettle();
      expect(find.byKey(_menuKey), findsOneWidget);
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(find.byKey(_menuKey), findsNothing);
      expect(g.sent('DELETE', '/api/providers/openrouter'), hasLength(1));
    });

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
          },
          {
            'id': 'local',
            'name': 'Local server',
            'api': 'openai-chat',
            'baseUrl': 'http://localhost:8080/v1',
            'keyless': true,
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
        expect(find.byType(AlertDialog), findsOneWidget);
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
                of: find.byType(AlertDialog),
                matching: find.byType(TextField),
              ),
            )
            .toList();
        expect(fields, hasLength(2));
        expect(fields.first.controller!.text, 'openrouter');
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
          find
              .descendant(
                of: find.byType(AlertDialog),
                matching: find.byType(TextField),
              )
              .last,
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
        expect(find.text('1 models found'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await tester.pumpAndSettle();
        expect(g.sent('POST', '/api/providers'), hasLength(1));
        expect(g.sent('POST', '/api/providers').single.json, {
          'api': 'openai-chat',
          'baseUrl': 'https://openrouter.ai/api/v1',
          'preset': 'openrouter',
          'apiKey': 'sk-test',
          'id': 'openrouter',
          'models': [
            {'id': 'm1', 'name': 'Model one'},
          ],
        });
        expect(find.byType(AlertDialog), findsNothing);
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
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.text('Provider'), findsNothing);
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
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
            of: find.byType(AlertDialog),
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
      expect(find.text('登入 Anthropic'), findsOneWidget);
      final tile = find.byType(CheckboxListTile);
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
      expect(tester.widget<CheckboxListTile>(tile).value, isTrue);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '登入'))
            .onPressed,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
