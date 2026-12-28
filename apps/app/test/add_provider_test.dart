import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/add_provider.dart';
import 'support/harness.dart';

const _search = Key('provider-model-search');
const _url = Key('provider-base-url');
const _apiKey = Key('provider-api-key');
const _idField = Key('provider-id');
const _note = ValueKey('provider-models-note');

TextButton _textButton(WidgetTester tester, String key) =>
    tester.widget(find.byKey(ValueKey(key)));

FilledButton _primary(WidgetTester tester, String label) =>
    tester.widget(find.widgetWithText(FilledButton, label));

PircOptionRow _row(WidgetTester tester, String id) =>
    tester.widget(find.byKey(ValueKey('provider-model-$id')));

String _text(WidgetTester tester, Key field) =>
    tester.widget<TextField>(find.byKey(field)).controller!.text;

String? _noteText(WidgetTester tester) => find.byKey(_note).evaluate().isEmpty
    ? null
    : tester.widget<Text>(find.byKey(_note)).data;

List<String> _sentIds(FakeGateway g) => [
  for (final m
      in (g.sent('POST', '/api/providers').single.json! as Map)['models']
          as List)
    '${(m as Map)['id']}',
];

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Picks the preset [name] and lists its models.
Future<void> _find(WidgetTester tester, [String name = 'OpenRouter']) async {
  await pickPreset(tester, name);
  await _tap(tester, find.widgetWithText(FilledButton, 'Find models'));
}

/// Back from the choice of models to the preset, address and key.
Future<void> _change(WidgetTester tester) =>
    _tap(tester, find.byKey(const ValueKey('add-provider-change')));

/// Scrolls the dialog until the row of [id] is built and in view.
Future<Finder> _reveal(WidgetTester tester, String id) async {
  final row = find.byKey(ValueKey('provider-model-$id'));
  await tester.scrollUntilVisible(
    row,
    100,
    scrollable: find
        .descendant(
          of: find.byKey(const ValueKey('pirc-form-scroll')),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
  return row;
}

Future<void> _save(WidgetTester tester) =>
    _tap(tester, find.widgetWithText(FilledButton, 'Save'));

void main() {
  appTest('an address with more models than were read says so', (tester) async {
    await openAddProvider(
      tester,
      found: numberedModels(3),
      discover: () async =>
          reply(200, {'models': numberedModels(3), 'more': true}),
    );
    await _find(tester, 'Ollama (local)');
    expect(
      find.text(
        'This address has more models than the 3 listed. '
        'Add others in models.json.',
      ),
      findsOneWidget,
    );
  });

  group('a price', () {
    Future<void> type(WidgetTester tester, String rate, String value) async {
      await tester.enterText(find.byKey(ValueKey('model-price-$rate')), value);
      await tester.pumpAndSettle();
    }

    appTest('of a model at the user\'s own address is saved', (tester) async {
      final g = await openAddProvider(
        tester,
        found: numberedModels(2),
        capabilities: capabilitiesJson(providerModelPrices: true),
      );
      await _find(tester, 'Ollama (local)');
      final id = numberedId(1);
      await _tap(tester, find.byKey(ValueKey('provider-model-price-$id')));
      final dialog = find.byKey(const ValueKey('model-price'));
      final save = find.descendant(
        of: dialog,
        matching: find.widgetWithText(FilledButton, 'Save'),
      );
      // Input and output go together.
      await type(tester, 'input', '1.5');
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await type(tester, 'output', 'six');
      expect(find.text('Enter a number, zero or more.'), findsOneWidget);
      await type(tester, 'output', '6');
      await _tap(tester, save);
      expect(find.textContaining('US\$1.5 in, US\$6 out'), findsOneWidget);
      await _save(tester);
      final sent = g.sent('POST', '/api/providers').single.json! as Map;
      final models = (sent['models'] as List).cast<Map>();
      expect(models.first['cost'], {
        'input': 1.5,
        'output': 6,
        'cacheRead': 1.5,
        'cacheWrite': 0,
      });
      expect(models.last.containsKey('cost'), isFalse);
    });

    appTest('is not asked for a known service or on an older Gateway', (
      tester,
    ) async {
      await openAddProvider(tester, found: numberedModels(1));
      await _find(tester, 'Ollama (local)');
      expect(find.byType(IconButton), findsNothing);
    });
  });

  group('a server without an end signal', () {
    const row = ValueKey('provider-no-end-event');
    appTest('is said for an address of the user\'s, and saved', (tester) async {
      final g = await openAddProvider(
        tester,
        found: numberedModels(1),
        capabilities: capabilitiesJson(providerNoEndEvent: true),
      );
      await pickPreset(tester, 'OpenRouter');
      expect(find.byKey(row), findsNothing);
      await pickPreset(tester, 'Ollama (local)');
      await _tap(tester, find.byKey(row));
      await _tap(tester, find.widgetWithText(FilledButton, 'Find models'));
      await _save(tester);
      final sent = g.sent('POST', '/api/providers').single.json! as Map;
      expect(sent['noEndEvent'], isTrue);
    });

    appTest('is not offered by an older Gateway', (tester) async {
      await openAddProvider(tester, found: numberedModels(1));
      await pickPreset(tester, 'Ollama (local)');
      expect(find.byKey(row), findsNothing);
    });
  });

  group('choosing models', () {
    appTest('200 found are all chosen and saved in the listed order', (
      tester,
    ) async {
      final found = numberedModels(200);
      final g = await openAddProvider(tester, found: found);
      await _find(tester);
      expect(find.text('200 of 200 models chosen'), findsOneWidget);
      expect(_noteText(tester), isNull);
      await _save(tester);
      expect(_sentIds(g), [for (final m in found) m['id']]);
    });

    appTest('of more than 200, the default model alone is chosen', (
      tester,
    ) async {
      // The Gateway lists the preset's default first.
      final found = [
        {'id': defaultModelId, 'name': 'The default'},
        ...numberedModels(451),
      ];
      final g = await openAddProvider(tester, found: found);
      await _find(tester);
      expect(find.text('1 of 452 models chosen'), findsOneWidget);
      expect(_noteText(tester), 'You can add up to 200 models.');
      expect(_row(tester, defaultModelId).checked, isTrue);
      expect(_row(tester, 'maker/model-0001').checked, isFalse);
      await _save(tester);
      expect(_sentIds(g), [defaultModelId]);
    });

    appTest('without the default in the list, nothing is chosen for the user', (
      tester,
    ) async {
      final g = await openAddProvider(tester, found: numberedModels(201));
      await _find(tester);
      expect(find.text('0 of 201 models chosen'), findsOneWidget);
      expect(_noteText(tester), 'Choose at least one model.');
      expect(_primary(tester, 'Save').onPressed, isNull);
      expect(_textButton(tester, 'provider-models-clear').onPressed, isNull);

      await _tap(
        tester,
        find.byKey(const ValueKey('provider-model-maker/model-0002')),
      );
      expect(_primary(tester, 'Save').onPressed, isNotNull);
      await _save(tester);
      expect(_sentIds(g), ['maker/model-0002']);
    });

    appTest('no more than 200 can be chosen', (tester) async {
      final g = await openAddProvider(tester, found: numberedModels(452));
      await _find(tester);
      await _tap(tester, find.byKey(const ValueKey('provider-models-select')));
      expect(find.text('200 of 452 models chosen'), findsOneWidget);
      expect(
        _noteText(tester),
        'That is the most you can add: 200 models. Clear one to choose '
        'another.',
      );
      expect(_textButton(tester, 'provider-models-select').onPressed, isNull);
      expect(_row(tester, 'maker/model-0001').enabled, isTrue);

      // A model past the limit cannot be added, by touch or by search.
      await tester.enterText(find.byKey(_search), 'model-0300');
      await tester.pumpAndSettle();
      expect(_row(tester, 'maker/model-0300').enabled, isFalse);
      await tester.tap(
        find.byKey(const ValueKey('provider-model-maker/model-0300')),
      );
      await tester.pumpAndSettle();
      expect(find.text('200 of 452 models chosen'), findsOneWidget);
      expect(_textButton(tester, 'provider-models-select').onPressed, isNull);

      // Clearing one makes room for it.
      await tester.enterText(find.byKey(_search), 'model-0001');
      await tester.pumpAndSettle();
      await _tap(
        tester,
        find.byKey(const ValueKey('provider-model-maker/model-0001')),
      );
      expect(find.text('199 of 452 models chosen'), findsOneWidget);
      await tester.enterText(find.byKey(_search), 'model-0300');
      await tester.pumpAndSettle();
      await _tap(
        tester,
        find.byKey(const ValueKey('provider-model-maker/model-0300')),
      );
      expect(find.text('200 of 452 models chosen'), findsOneWidget);
      await _save(tester);
      expect(_sentIds(g), [
        for (var i = 2; i <= 200; i++) numberedId(i),
        numberedId(300),
      ]);
    });

    appTest('search finds names and IDs; select and clear keep to it', (
      tester,
    ) async {
      final g = await openAddProvider(
        tester,
        found: [
          {'id': 'alpha/one', 'name': 'Fast One'},
          {'id': 'alpha/two'},
          {'id': 'beta/fast', 'name': 'Two'},
          {'id': 'beta/slow', 'name': 'Slow'},
        ],
      );
      await _find(tester);
      expect(find.text('Select all'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('provider-models-clear')));
      expect(find.text('0 of 4 models chosen'), findsOneWidget);
      expect(_primary(tester, 'Save').onPressed, isNull);

      await tester.enterText(find.byKey(_search), '  FAST ');
      await tester.pumpAndSettle();
      expect(find.byType(PircOptionRow), findsNWidgets(2));
      expect(find.text('Select shown'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('provider-models-select')));
      expect(find.text('2 of 4 models chosen'), findsOneWidget);

      await tester.enterText(find.byKey(_search), 'two');
      await tester.pumpAndSettle();
      expect(find.byType(PircOptionRow), findsNWidgets(2));
      await _tap(
        tester,
        find.byKey(const ValueKey('provider-model-alpha/two')),
      );
      await _tap(tester, find.byKey(const ValueKey('provider-models-clear')));
      // Only the shown two are cleared: `alpha/one` stays.
      expect(find.text('1 of 4 models chosen'), findsOneWidget);

      await tester.enterText(find.byKey(_search), 'nothing');
      await tester.pumpAndSettle();
      expect(find.byType(PircOptionRow), findsNothing);
      expect(find.text('No models match your search.'), findsOneWidget);
      expect(_textButton(tester, 'provider-models-select').onPressed, isNull);
      expect(_textButton(tester, 'provider-models-clear').onPressed, isNull);

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.byType(PircOptionRow), findsNWidgets(4));
      await _tap(
        tester,
        find.byKey(const ValueKey('provider-model-beta/slow')),
      );
      await _tap(
        tester,
        find.byKey(const ValueKey('provider-model-alpha/two')),
      );
      await _save(tester);
      // The list's order, not the order of choosing.
      expect(_sentIds(g), ['alpha/one', 'alpha/two', 'beta/slow']);
    });

    appTest('an address that lists nothing can be tried again', (tester) async {
      final g = await openAddProvider(tester, found: const []);
      await _find(tester);
      expect(find.text('This address listed no models.'), findsOneWidget);
      expect(find.byKey(_search), findsNothing);
      await _tap(tester, find.widgetWithText(FilledButton, 'Find models'));
      expect(g.sent('POST', '/api/providers/discover'), hasLength(2));
    });

    appTest('1000 models are built as they scroll, under the search', (
      tester,
    ) async {
      await openAddProvider(tester, found: numberedModels(1000));
      await _find(tester);
      expect(find.byType(PircOptionRow).evaluate().length, lessThan(40));
      final searchTop = tester.getTopLeft(find.byKey(_search)).dy;

      final position = Scrollable.of(
        tester.element(find.byType(PircOptionRow).first),
      ).position;
      for (
        var i = 0;
        i < 100 && position.pixels < position.maxScrollExtent;
        i++
      ) {
        position.jumpTo(position.maxScrollExtent);
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text(numberedId(1000)), findsOneWidget);
      expect(find.byType(PircOptionRow).evaluate().length, lessThan(40));
      // The search stays where it can be typed in.
      expect(find.byKey(_search).hitTestable(), findsOneWidget);
      expect(
        tester.getTopLeft(find.byKey(_search)).dy,
        lessThan(searchTop + 1),
      );

      // A search from far down starts at its first match.
      await tester.enterText(find.byKey(_search), 'model-00');
      await tester.pumpAndSettle();
      expect(find.text(numberedId(1)).hitTestable(), findsOneWidget);
    });

    for (final (size, scale) in [
      (const Size(360, 640), 1.0),
      (const Size(360, 640), 2.0),
      (const Size(640, 360), 1.0),
      (const Size(1300, 900), 2.0),
    ]) {
      appTest('long names fit ${size.width.toInt()}x${size.height.toInt()} at '
          'text scale $scale', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final long = 'maker/${'a-very-long-model-identifier-' * 5}';
        final g = await openAddProvider(
          tester,
          width: size.width,
          height: size.height,
          found: [
            {'id': long, 'name': 'A model with a very long name ' * 5},
            {'id': '${long}b'},
            ...numberedModels(250),
          ],
        );
        await _find(tester);
        expect(tester.takeException(), isNull);
        final row = await _reveal(tester, long);
        await tester.tapAt(tester.getTopLeft(row) + const Offset(30, 20));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await _save(tester);
        expect(_sentIds(g), [long]);
      });
    }

    appTest('the keyboard chooses a model and a screen reader hears it', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await openAddProvider(
        tester,
        found: [
          {'id': 'maker/a', 'name': 'Model A'},
          {'id': 'maker/b'},
        ],
      );
      await _find(tester);
      final row = find.byKey(const ValueKey('provider-model-maker/a'));
      expect(
        tester.getSemantics(row),
        isSemantics(
          label: 'Model A, maker/a',
          hasCheckedState: true,
          isChecked: true,
          hasEnabledState: true,
          isEnabled: true,
          hasTapAction: true,
          isButton: false,
        ),
      );

      // From the search, Tab reaches the two actions and then the first row.
      await tester.tap(find.byKey(_search));
      await tester.pumpAndSettle();
      for (var i = 0; i < 10 && !_focusedIn(tester, row); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(_focusedIn(tester, row), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(row),
        isSemantics(hasCheckedState: true, isChecked: false),
      );
      expect(find.text('1 of 2 models chosen'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('2 of 2 models chosen'), findsOneWidget);
      semantics.dispose();
    });

    appTest('the search stays above a phone keyboard', (tester) async {
      await openAddProvider(
        tester,
        width: 360,
        height: 740,
        found: numberedModels(30),
      );
      await _find(tester);
      await tester.ensureVisible(find.byKey(_search));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_search));
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getBottomLeft(find.byKey(_search)).dy, lessThan(740 - 320));
      expect(find.byKey(_search).hitTestable(), findsOneWidget);
      expect(
        tester.testTextInput.isVisible,
        isTrue,
        reason: 'the search keeps the focus',
      );
    });
  });

  group('the base URL', () {
    appTest(
      'is the preset’s until edited, and editing it discards the models',
      (tester) async {
        final g = await openAddProvider(tester, found: numberedModels(2));
        expect(find.byKey(_url), findsNothing);
        await pickPreset(tester, 'OpenRouter');
        expect(_text(tester, _url), 'https://openrouter.test/api/v1');
        await tester.enterText(find.byKey(_apiKey), 'made-up-key');
        await _tap(tester, find.widgetWithText(FilledButton, 'Find models'));
        expect(find.byType(PircOptionRow), findsNWidgets(2));
        expect(
          find.text('OpenRouter · https://openrouter.test/api/v1'),
          findsOneWidget,
        );
        await _tap(
          tester,
          find.byKey(const ValueKey('provider-model-maker/model-0001')),
        );

        // Looking at the connection changes nothing, and the choices stay.
        await _change(tester);
        expect(_text(tester, _apiKey), 'made-up-key');
        await _tap(tester, find.widgetWithText(FilledButton, 'Find models'));
        expect(find.text('1 of 2 models chosen'), findsOneWidget);

        await _change(tester);
        await tester.ensureVisible(find.byKey(_url));
        await tester.enterText(find.byKey(_url), ' https://proxy.test/v1 ');
        await tester.pumpAndSettle();
        await _tap(tester, find.widgetWithText(FilledButton, 'Find models'));
        expect(g.sent('POST', '/api/providers/discover').last.json, {
          'api': 'openai-completions',
          'baseUrl': 'https://proxy.test/v1',
          'preset': 'openrouter',
          'apiKey': 'made-up-key',
        });
        // Another address, other models: the earlier choices are gone.
        expect(find.text('2 of 2 models chosen'), findsOneWidget);
        await _save(tester);
        final body = g.sent('POST', '/api/providers').single.json! as Map;
        expect(body['baseUrl'], 'https://proxy.test/v1');
        expect(body['preset'], 'openrouter');
      },
    );

    appTest('follows a new preset, which takes neither key nor models', (
      tester,
    ) async {
      final g = await openAddProvider(tester, found: numberedModels(2));
      await pickPreset(tester, 'OpenRouter');
      await tester.enterText(find.byKey(_apiKey), 'made-up-key');
      await _tap(tester, find.widgetWithText(FilledButton, 'Find models'));
      await _change(tester);
      await pickPreset(tester, 'xAI');
      expect(_text(tester, _url), 'https://xai.test/v1');
      expect(_text(tester, _idField), 'xai');
      expect(_text(tester, _apiKey), isEmpty);
      expect(find.byType(PircOptionRow), findsNothing);
      await _tap(tester, find.widgetWithText(FilledButton, 'Find models'));
      expect(g.sent('POST', '/api/providers/discover').last.json, {
        'api': 'openai-completions',
        'baseUrl': 'https://xai.test/v1',
        'preset': 'xai',
      });
    });

    appTest('takes a local server on another host, under the typed name', (
      tester,
    ) async {
      final g = await openAddProvider(
        tester,
        found: [
          {'id': 'llama3:8b'},
        ],
      );
      await pickPreset(tester, 'Ollama (local)');
      expect(find.byKey(_apiKey), findsNothing);
      expect(
        find.text(
          "As seen from the Gateway: localhost is the Gateway's own computer "
          'or container.',
        ),
        findsOneWidget,
      );
      await tester.enterText(find.byKey(_idField), 'lan-ollama');
      await tester.enterText(find.byKey(_url), 'http://192.0.2.7:11434/v1');
      await tester.pumpAndSettle();
      await _tap(tester, find.widgetWithText(FilledButton, 'Find models'));
      await _save(tester);
      expect(g.sent('POST', '/api/providers').single.json, {
        'api': 'openai-completions',
        'baseUrl': 'http://192.0.2.7:11434/v1',
        'id': 'lan-ollama',
        'models': [
          {'id': 'llama3:8b'},
        ],
      });
    });

    appTest('one the Gateway would refuse cannot be looked up', (tester) async {
      final g = await openAddProvider(tester, found: numberedModels(1));
      await pickPreset(tester, 'Ollama (local)');
      for (final url in [
        '',
        '192.0.2.7:11434/v1',
        'localhost:11434/v1',
        'ftp://host/v1',
        'http://user:pass@host/v1',
        'http://host/v1?key=1',
        'http://host/v1#a',
        'http://ho st/v1',
      ]) {
        await tester.enterText(find.byKey(_url), url);
        await tester.pumpAndSettle();
        expect(_primary(tester, 'Find models').onPressed, isNull, reason: url);
        expect(
          find.textContaining('Enter an address that starts with'),
          findsOneWidget,
          reason: url,
        );
      }
      expect(g.sent('POST', '/api/providers/discover'), isEmpty);
    });

    appTest('a reply for an address since changed is dropped', (tester) async {
      final replies = <Completer<ApiResponse>>[];
      final g = await openAddProvider(
        tester,
        found: const [],
        discover: () {
          replies.add(Completer<ApiResponse>());
          return replies.last.future;
        },
      );
      await pickPreset(tester, 'Ollama (local)');
      await tester.tap(find.widgetWithText(FilledButton, 'Find models'));
      await tester.pump();
      expect(find.byType(PircProgress), findsOneWidget);
      await tester.enterText(find.byKey(_url), 'http://192.0.2.7:11434/v1');
      await tester.pump();
      expect(find.byType(PircProgress), findsNothing);
      replies.single.complete(reply(200, {'models': numberedModels(3)}));
      await tester.pumpAndSettle();
      expect(find.byType(PircOptionRow), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Save'), findsNothing);
      expect(g.sent('POST', '/api/providers/discover'), hasLength(1));
    });

    appTest('the Gateway’s reason for refusing a list is shown', (
      tester,
    ) async {
      await openAddProvider(
        tester,
        found: const [],
        discover: () => Future.value(
          apiError(
            502,
            'node_error',
            'Cannot reach the endpoint from the gateway. Check the base URL.',
          ),
        ),
      );
      await _find(tester, 'Ollama (local)');
      expect(
        find.text(
          'Cannot reach the endpoint from the gateway. Check the base URL.',
        ),
        findsOneWidget,
      );
    });
  });

  group('the two steps', () {
    appTest('Back leaves the models for the connection, then closes', (
      tester,
    ) async {
      final g = await openAddProvider(tester, found: numberedModels(2));
      await _find(tester);
      expect(find.byKey(_url), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(_url), findsOneWidget);
      expect(find.byType(PircOptionRow), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(PircFormDialog), findsNothing);
      expect(g.sent('POST', '/api/providers'), isEmpty);
    });

    appTest('Cancel closes from the models', (tester) async {
      final g = await openAddProvider(tester, found: numberedModels(2));
      await _find(tester);
      await _tap(tester, find.widgetWithText(TextButton, 'Cancel'));
      expect(find.byType(PircFormDialog), findsNothing);
      expect(g.sent('POST', '/api/providers'), isEmpty);
    });
  });

  group('saving', () {
    appTest('a name in use or one the Gateway refuses cannot be saved', (
      tester,
    ) async {
      await openAddProvider(
        tester,
        found: numberedModels(1),
        existing: ['ollama', 'ollama-2'],
      );
      await pickPreset(tester, 'Ollama (local)');
      expect(_text(tester, _idField), 'ollama-3');
      expect(_primary(tester, 'Find models').onPressed, isNotNull);
      for (final (name, error) in [
        ('ollama', 'Another provider already has this name.'),
        ('a b', 'Use up to 80'),
        ('-a', 'Use up to 80'),
        ('default-model', 'Use up to 80'),
        ('', 'Use up to 80'),
      ]) {
        await tester.enterText(find.byKey(_idField), name);
        await tester.pumpAndSettle();
        expect(_primary(tester, 'Find models').onPressed, isNull, reason: name);
        expect(find.textContaining(error), findsOneWidget, reason: name);
      }
    });

    appTest('a refusal stays in the dialog with the choices kept', (
      tester,
    ) async {
      var refuse = true;
      final g = await openAddProvider(
        tester,
        found: numberedModels(3),
        save: (snapshot) => refuse
            ? apiError(409, 'conflict', 'Backend ID already exists')
            : reply(200, snapshot),
      );
      await _find(tester);
      await _tap(
        tester,
        find.byKey(const ValueKey('provider-model-maker/model-0002')),
      );
      await _save(tester);
      expect(find.byType(PircFormDialog), findsOneWidget);
      expect(
        find.text('Not saved: Backend ID already exists').hitTestable(),
        findsOneWidget,
      );
      expect(find.text('2 of 3 models chosen'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('providers-action-error')),
        findsNothing,
      );

      refuse = false;
      await _save(tester);
      expect(find.byType(PircFormDialog), findsNothing);
      expect(g.sent('POST', '/api/providers'), hasLength(2));
    });

    appTest('nothing closes the dialog while the save is on its way', (
      tester,
    ) async {
      final answer = Completer<ApiResponse>();
      final g = await openAddProvider(
        tester,
        found: numberedModels(2),
        save: (_) => answer.future,
      );
      await _find(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pump();
      expect(_primary(tester, 'Save').onPressed, isNull);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Cancel'))
            .onPressed,
        isNull,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.binding.handlePopRoute();
      await tester.tapAt(const Offset(10, 10));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(PircFormDialog), findsOneWidget);
      answer.complete(reply(200, <String, Object?>{}));
      await tester.pumpAndSettle();
      expect(find.byType(PircFormDialog), findsNothing);
      expect(g.sent('POST', '/api/providers'), hasLength(1));
    });

    for (final saved in [true, false]) {
      appTest('a lost answer is checked, not sent again: saved $saved', (
        tester,
      ) async {
        final g = await openAddProvider(
          tester,
          found: numberedModels(2),
          save: (_) => throw const TransportException('response lost'),
        );
        await _find(tester);
        await _save(tester);
        expect(find.byType(PircFormDialog), findsOneWidget);
        expect(
          find.text('Not sure the Gateway saved this provider.'),
          findsOneWidget,
        );
        expect(_primary(tester, 'Save').onPressed, isNull);

        if (saved) {
          g.json['GET /api/providers'] = (_) =>
              providersSnapshot(['openrouter']);
        }
        await _tap(tester, find.byKey(const ValueKey('add-provider-check')));
        expect(g.sent('POST', '/api/providers'), hasLength(1));
        if (saved) {
          expect(find.byType(PircFormDialog), findsNothing);
          expect(
            find.byKey(const ValueKey('provider-openrouter')),
            findsOneWidget,
          );
        } else {
          expect(
            find.text('The provider was not saved. You can try again.'),
            findsOneWidget,
          );
          expect(find.text('2 of 2 models chosen'), findsOneWidget);
          expect(_primary(tester, 'Save').onPressed, isNotNull);
        }
      });
    }

    appTest('closing after a lost answer leaves the page saying so', (
      tester,
    ) async {
      final g = await openAddProvider(
        tester,
        found: numberedModels(2),
        save: (_) => throw const TransportException('response lost'),
      );
      await _find(tester);
      await _save(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(PircFormDialog), findsNothing);
      expect(
        find.byKey(const ValueKey('providers-action-error')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('providers-action-check')),
        findsOneWidget,
      );
      expect(g.sent('POST', '/api/providers'), hasLength(1));
    });
  });
}

bool _focusedIn(WidgetTester tester, Finder row) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  final target = tester.element(row);
  var found = false;
  context.visitAncestorElements((element) {
    found = element == target;
    return !found;
  });
  return found;
}
