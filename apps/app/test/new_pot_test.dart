import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/pot_draft.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

const _rigorous =
    'Precise and careful. Checks facts before answering, says when unsure, '
    'and prefers correctness over speed.';
const _concise =
    'Brief and direct. Answers in as few words as possible and skips '
    'pleasantries.';

Map<String, Object?> _model(
  String provider,
  String id,
  String name, [
  List<String> levels = const [],
]) => {
  'provider': provider,
  'id': id,
  'name': name,
  'reasoning': levels.isNotEmpty,
  'thinkingLevels': levels,
};

/// The chat fixture with the models, the picture upload and the create
/// route; [created] records each create body.
class _NewPot {
  final fixture = ChatFixture();
  final created = <Object?>[];
  final uploads = <ApiRequest>[];

  /// Answers the create with this instead of the new pot.
  ApiResponse? refuse;

  /// The Gateway takes a form's creation ID.
  bool takesCreationId = false;

  Map<String, Object?> models = {
    'models': [
      _model('anthropic', 'claude-sonnet', 'Claude Sonnet', [
        'low',
        'medium',
        'high',
        'max',
      ]),
      _model('anthropic', 'claude-opus', 'Claude Opus', [
        'low',
        'medium',
        'high',
        'xhigh',
        'max',
      ]),
      _model('openai', 'gpt-5', 'GPT-5', ['minimal', 'low', 'high']),
      _model('ollama', 'qwen3', 'qwen3'),
    ],
    'defaultModel': {
      'provider': 'anthropic',
      'id': 'claude-sonnet',
      'thinking': 'high',
    },
  };

  FakeGateway install() {
    final g = fixture.install();
    if (takesCreationId) {
      g.capabilities = capabilitiesJson(potCreationId: true);
    }
    g.json['GET /api/models'] = (_) => models;
    g.json['POST /api/images'] = (request) {
      uploads.add(request);
      return {'imageId': 'img-1'};
    };
    g.json['POST /api/pots'] = (request) {
      created.add(jsonDecode(jsonEncode(request.json)));
      if (refuse != null) return refuse;
      return {
        'pot': {...potJson('p-new', 'Researcher', color: 3), 'revision': 1},
      };
    };
    return g;
  }
}

final _picture = Uint8List.fromList([137, 80, 78, 71, 1, 2, 3]);

Future<(FakeGateway, _NewPot, ProviderContainer)> _pump(
  WidgetTester tester, {
  _NewPot? newPot,
  double width = 375,
  double height = 812,
  bool reduceMotion = true,
  PircMotionPreference? motion,
}) async {
  final n = newPot ?? _NewPot();
  final gateway = n.install();
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: '/chat?open=new-pot',
    saved: motion == null
        ? null
        : Saved(
            prefs: {
              PrefKeys.gatewayUrl: 'https://gateway.test/',
              PrefKeys.motion: motion.name,
            },
          ),
    reduceMotion: reduceMotion,
    overrides: [
      clockProvider.overrideWithValue(() => fixedNow),
      avatarPicturePickerProvider.overrideWithValue((_) async => _picture),
    ],
  );
  return (gateway, n, container);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String key, String text) async {
  final field = find.byKey(ValueKey(key));
  await tester.ensureVisible(field);
  await tester.enterText(field, text);
  await tester.pumpAndSettle();
}

Future<void> _next(WidgetTester tester) =>
    _tap(tester, find.byKey(const ValueKey('pot-next')));

Future<void> _back(WidgetTester tester) =>
    _tap(tester, find.byKey(const ValueKey('pot-back')));

Finder _step(int n) => find.textContaining('$n / 4 ·');

String _location(ProviderContainer container) => container
    .read(routerProvider)
    .routeInformationProvider
    .value
    .uri
    .toString();

Future<void> _unfocus(WidgetTester tester) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
}

Future<void> _addResponsibility(
  WidgetTester tester,
  String title, [
  String detail = '',
]) async {
  await _tap(tester, find.byKey(const ValueKey('add-responsibility')));
  await tester.enterText(
    find.byKey(const ValueKey('responsibility-title')),
    title,
  );
  if (detail.isNotEmpty) {
    await tester.enterText(
      find.byKey(const ValueKey('responsibility-detail')),
      detail,
    );
  }
  await tester.pump();
  await _tap(tester, find.byKey(const ValueKey('responsibility-save')));
}

/// Every step left at its defaults, with only a name: the settled defaults
/// of a new pot.
Map<String, Object?> _defaults({String name = 'Researcher'}) => {
  'profile': {'name': name, 'avatarColor': 1, 'personality': _rigorous},
  'work': {'intro': '', 'description': '', 'responsibilities': <Object?>[]},
  'permissions': {
    'reach': 'answer',
    'observe': <Object?>[],
    'dm': {
      'send': 'all',
      'receive': 'all',
      'sendTo': <Object?>[],
      'receiveFrom': <Object?>[],
    },
    'workLocations': <Object?>[],
    'maxConcurrentWorks': 2,
    'budgetMoneyMonthMicros': 20000000,
    'budgetTokensDay': 5000000,
  },
  'models': {
    'main': {'provider': 'anthropic', 'model': 'claude-sonnet'},
    'fallbacks': <Object?>[],
    'thinking': 'medium',
    'thinkingAuto': false,
    'workModels': <Object?>[],
  },
  'autonomy': {'intervalS': null},
  'trust': {
    'preset': 'standard',
    'outboundAllowlist': <Object?>[],
    'keepBrowserLogins': false,
  },
};

void main() {
  appTest('a screen reader can choose work models and how each is reached', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, height: 1600);
    await _goldenState(tester, 4);
    final row = find.byKey(const ValueKey('work-model-anthropic-claude-opus'));
    // Chosen by the steps above, and switched to "ask you" by them.
    expect(
      tester.getSemantics(row),
      isSemantics(isChecked: true, hasTapAction: true),
    );
    final access = find.semantics.byLabel(RegExp('^Use:'));
    expect(access, findsExactly(2));
    final before = tester.getSemantics(row).label;
    tester.semantics.tap(access.first);
    await tester.pumpAndSettle();
    expect(find.semantics.byLabel(RegExp('^Use:')), findsExactly(2));
    expect(tester.getSemantics(row).label, before);
    tester.semantics.tap(
      find.semantics.byPredicate((node) => node.label == before),
    );
    await tester.pumpAndSettle();
    expect(tester.getSemantics(row), isSemantics(isChecked: false));
    semantics.dispose();
  });

  group('the draft', () {
    test('thinking follows the model: kept, nearest lower, lowest, off', () {
      expect(fitThinking('medium', ['low', 'medium', 'high']), 'medium');
      expect(fitThinking('medium', ['minimal', 'low', 'high']), 'low');
      expect(fitThinking('xhigh', ['low', 'medium', 'high', 'max']), 'high');
      expect(fitThinking('minimal', ['medium', 'high']), 'medium');
      expect(fitThinking('high', const []), 'off');
      expect(fitThinking('off', ['low', 'medium', 'max']), 'medium');
      expect(fitThinking('off', ['high', 'max']), 'high');
    });

    test('the review default follows the reach until it is picked', () {
      expect(defaultReviewIntervalS('answer'), isNull);
      expect(defaultReviewIntervalS('observe'), 172800);
      expect(defaultReviewIntervalS('work'), 172800);
      var draft = const PotDraft();
      expect(draft.reviewIntervalS, isNull);
      draft = draft.withReach('work');
      expect(draft.reviewIntervalS, 172800);
      expect(draft.withReach('answer').reviewIntervalS, isNull);
      draft = draft.withReview(86400).withReach('answer');
      expect(draft.reviewIntervalS, 86400);
      draft = draft.withReview(null).withReach('work');
      expect(draft.reviewIntervalS, isNull);
    });

    test('a saved pot keeps its stored review when its reach is edited', () {
      for (final (reach, interval) in [('answer', 172800), ('work', null)]) {
        final pot = Pot.fromJson({
          ...fullPotJson(potJson('p-x', 'X'), reach: reach),
          'autonomy': {'intervalS': interval},
        });
        final draft = PotDraft.fromPot(pot);
        expect(draft.reviewIntervalS, interval);
        for (final other in ['answer', 'observe', 'work']) {
          expect(draft.withReach(other).reviewIntervalS, interval);
        }
      }
    });

    test('a 400 is placed on the step it concerns', () {
      int? step(String message, {String code = 'invalid_input'}) =>
          potErrorStep(ApiError(400, code, message));
      expect(step('name must be 1 to 40 characters'), PotStep.look);
      expect(step('avatarColor must be 1 to 5'), PotStep.look);
      expect(step('personality must be 0 to 8000 characters'), PotStep.look);
      expect(step('Upload the picture first'), PotStep.look);
      expect(step('intro must be 0 to 200 characters'), PotStep.work);
      expect(step('description must be 0 to 8000 characters'), PotStep.work);
      expect(
        step('responsibility title must be 1 to 200 characters'),
        PotStep.work,
      );
      expect(step('Too many responsibilities'), PotStep.work);
      expect(step('maxConcurrentWorks must be 0 to 16'), PotStep.reach);
      expect(
        step('Turn off at most one limit: tokens or money must apply'),
        PotStep.reach,
      );
      expect(step('A pot that only answers observes nothing'), PotStep.reach);
      expect(step('Message peers must be your other pots'), PotStep.reach);
      expect(step('An observed session must be one of yours'), PotStep.reach);
      expect(
        step('The autonomy interval is 1 hour to 1 year, or off'),
        PotStep.reach,
      );
      expect(step('Work locations must be your workspaces'), PotStep.reach);
      expect(
        potErrorStep(const ApiError(404, 'not_found', 'Workspace not found')),
        PotStep.reach,
      );
      expect(step('Unknown thinking level'), PotStep.models);
      expect(step('Too many models'), PotStep.models);
      expect(
        step('x/y is not a model this Gateway serves', code: 'unknown_model'),
        PotStep.models,
      );
      expect(step('Something else'), isNull);
      expect(
        potErrorStep(
          const ApiError(409, 'limit_reached', 'You have the most pots'),
        ),
        isNull,
      );
    });

    test('lengths count characters after trimming, as the Gateway does', () {
      expect(potTextLength('  ab  '), 2);
      expect(potTextLength('😀' * 40), 40);
      expect(
        PotDraft(name: '😀' * 40).issues(PotStep.look),
        isNot(contains(PotIssue.nameTooLong)),
      );
      expect(
        PotDraft(name: '😀' * 41).issues(PotStep.look),
        contains(PotIssue.nameTooLong),
      );
    });
  });

  group('the steps', () {
    appTest('an untouched pot is created with the settled defaults', (
      tester,
    ) async {
      final (gateway, n, container) = await _pump(tester);
      expect(find.text('New pot'), findsOneWidget);
      expect(_step(1), findsOneWidget);
      await _type(tester, 'pot-name', '  Researcher ');
      await _next(tester);
      expect(_step(2), findsOneWidget);
      await _next(tester);
      expect(_step(3), findsOneWidget);
      await _next(tester);
      expect(_step(4), findsOneWidget);
      expect(find.text('Create Researcher'), findsOneWidget);
      final potReads = gateway.sent('GET', '/api/pots').length;
      await _next(tester);
      expect(n.created, [_defaults()]);
      expect(gateway.sent('GET', '/api/pots').length, greaterThan(potReads));
      expect(_location(container), '/chat?open=pot%3Ap-new');
    });

    appTest('step ① needs a name of 1 to 40 characters', (tester) async {
      final (_, n, _) = await _pump(tester);
      await _next(tester);
      expect(find.text('Give it a name'), findsOneWidget);
      expect(_step(1), findsOneWidget);
      await _type(tester, 'pot-name', 'x' * 41);
      expect(find.text('At most 40 characters'), findsOneWidget);
      await _next(tester);
      expect(_step(1), findsOneWidget);
      await _type(tester, 'pot-name', 'x' * 40);
      expect(find.text('At most 40 characters'), findsNothing);
      await _next(tester);
      expect(_step(2), findsOneWidget);
      expect(n.created, isEmpty);
    });

    appTest('templates fill the personality; Custom empties it', (
      tester,
    ) async {
      await _pump(tester);
      String personality() => tester
          .widget<TextField>(find.byKey(const ValueKey('pot-personality')))
          .controller!
          .text;
      expect(personality(), _rigorous);
      expect(find.textContaining('Found it: with the iPad'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('template-concise')));
      expect(personality(), _concise);
      expect(find.text('Floating keyboard: viewInsets is 0.'), findsOneWidget);
      await _type(tester, 'pot-personality', '$_concise Uses lists.');
      expect(personality(), '$_concise Uses lists.');
      await _tap(tester, find.byKey(const ValueKey('template-custom')));
      expect(personality(), '');
      expect(find.text('Preview, not a real reply'), findsOneWidget);
    });

    appTest('a pot answers briefly until another length is chosen', (
      tester,
    ) async {
      final (gateway, _, _) = await _pump(tester);
      // A Gateway without the setting has no such choice.
      expect(find.text('Answers'), findsNothing);
      gateway.capabilities = capabilitiesJson(potAnswerLength: true);
      await disposeApp(tester);
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        location: '/chat?open=new-pot',
        reduceMotion: true,
      );
      bool chosen(String length) => tester
          .widget<PillChip>(find.byKey(ValueKey('answers-$length')))
          .selected;
      expect(chosen('short'), isTrue);
      await _tap(tester, find.byKey(const ValueKey('answers-detailed')));
      expect((chosen('short'), chosen('detailed')), (false, true));
      expect(
        find.text(
          'The result, then reasons, alternatives and what to watch for.',
        ),
        findsOneWidget,
      );
    });

    test('a draft keeps the length of a saved pot and sends a chosen one', () {
      expect(
        const PotDraft(
          name: 'Ada',
        ).profile.toJson().containsKey('answerLength'),
        isFalse,
      );
      final json = potJson('p-1', 'Ada');
      (json['profile']! as Map)['answerLength'] = 'normal';
      final draft = PotDraft.fromPot(Pot.fromJson(json));
      expect(draft.profile.answerLength, PotAnswerLength.normal);
      final changed = draft.copyWith(answerLength: PotAnswerLength.detailed);
      expect(changed.profile.toJson()['answerLength'], 'detailed');
    });

    appTest('a picked picture is uploaded at once; the colour stays', (
      tester,
    ) async {
      final (_, n, _) = await _pump(tester);
      await _tap(tester, find.byKey(const ValueKey('swatch-4')));
      await _tap(tester, find.byKey(const ValueKey('swatch-upload')));
      expect(n.uploads, hasLength(1));
      expect(n.uploads.single.bytes, _picture);
      expect(n.uploads.single.contentType, 'image/png');
      await _tap(tester, find.byKey(const ValueKey('swatch-upload')));
      await _tap(tester, find.text('Remove the picture'));
      await _tap(tester, find.byKey(const ValueKey('swatch-upload')));
      expect(n.uploads, hasLength(2));
    });

    appTest('step ② checks lengths and edits responsibilities', (tester) async {
      await _pump(tester);
      await _type(tester, 'pot-name', 'Researcher');
      await _next(tester);
      await _type(tester, 'pot-intro', 'i' * 201);
      await _next(tester);
      expect(find.text('At most 200 characters'), findsOneWidget);
      expect(_step(2), findsOneWidget);
      await _type(tester, 'pot-intro', 'Looks things up');
      await _type(tester, 'pot-description', 'd' * 8001);
      expect(find.text('At most 8000 characters'), findsOneWidget);
      await _type(tester, 'pot-description', 'Reads the docs first.');
      await _addResponsibility(tester, 'Answer questions', 'When asked');
      await _addResponsibility(tester, 'Weekly Flutter news');
      await _addResponsibility(tester, 'Drop me');
      expect(find.text('Answer questions'), findsOneWidget);
      expect(find.text('When asked'), findsOneWidget);
      // Move the second one up, then remove the third.
      await _tap(tester, find.text('Weekly Flutter news'));
      await _tap(tester, find.text('Move up'));
      await _tap(tester, find.text('Drop me'));
      await _tap(tester, find.text('Remove'));
      expect(find.text('Drop me'), findsNothing);
      // Edit the first one.
      await _tap(tester, find.text('Weekly Flutter news'));
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('responsibility-save')),
            )
            .onPressed,
        isNotNull,
      );
      await tester.enterText(
        find.byKey(const ValueKey('responsibility-title')),
        '',
      );
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('responsibility-save')),
            )
            .onPressed,
        isNull,
        reason: 'a title is needed',
      );
      await tester.enterText(
        find.byKey(const ValueKey('responsibility-title')),
        'Flutter news on Mondays',
      );
      await tester.pump();
      await _tap(tester, find.byKey(const ValueKey('responsibility-save')));
      final titles = [
        for (var i = 0; i < 2; i++)
          tester
              .widget<GroupedRow>(find.byKey(ValueKey('responsibility-$i')))
              .title,
      ];
      expect(titles, ['Flutter news on Mondays', 'Answer questions']);
      await _next(tester);
      expect(_step(3), findsOneWidget);
    });

    appTest('step ③ shows what the reach allows', (tester) async {
      await _pump(tester);
      await _type(tester, 'pot-name', 'Researcher');
      await _next(tester);
      await _next(tester);
      // Only answer: nothing to observe, no work section; reviews start
      // off and can be turned on.
      expect(find.byKey(const ValueKey('observe-off')), findsOneWidget);
      expect(find.byKey(const ValueKey('observe-calendar')), findsNothing);
      expect(find.text('Budget'), findsNothing);
      expect(
        find.byKey(const ValueKey('review'), skipOffstage: false),
        findsOneWidget,
      );
      await _tap(tester, find.byKey(const ValueKey('reach-observe')));
      expect(find.byKey(const ValueKey('observe-calendar')), findsOneWidget);
      expect(find.byKey(const ValueKey('observe-add')), findsOneWidget);
      expect(find.text('Budget'), findsNothing);
      expect(find.byKey(const ValueKey('location-add')), findsNothing);
      await _tap(tester, find.byKey(const ValueKey('reach-work')));
      expect(find.byKey(const ValueKey('location-add')), findsOneWidget);
      expect(find.text('Budget'), findsOneWidget);
      expect(find.byKey(const ValueKey('review')), findsOneWidget);
      expect(find.text('At most 2'), findsOneWidget);
      // DMs to selected pots pick from the other pots.
      await _tap(tester, find.text('Selected').first);
      expect(find.byKey(const ValueKey('dm-send-p-butler')), findsOneWidget);
      expect(find.byKey(const ValueKey('dm-send-p-old')), findsNothing);
    });

    int? review(WidgetTester tester) => tester
        .widget<Segmented<int?>>(find.byKey(const ValueKey('review')))
        .selected;

    Future<void> pickReview(WidgetTester tester, String label) => _tap(
      tester,
      find.descendant(
        of: find.byKey(const ValueKey('review')),
        matching: find.text(label),
      ),
    );

    Future<void> toReach(WidgetTester tester) async {
      await _type(tester, 'pot-name', 'Researcher');
      await _next(tester);
      await _next(tester);
    }

    appTest('the review starts off for a pot that only answers', (
      tester,
    ) async {
      final (_, n, _) = await _pump(tester);
      await toReach(tester);
      expect(review(tester), isNull);
      // Nothing about reviews or the capability combination to read yet.
      expect(find.byKey(const ValueKey('review-note')), findsNothing);
      expect(find.byKey(const ValueKey('combination-warning')), findsNothing);
      expect(find.text('Budget'), findsNothing);
      await _next(tester);
      await _next(tester);
      expect(find.byKey(const ValueKey('combination-warning')), findsNothing);
      expect(n.created, [_defaults()]);
      expect((n.created.single as Map)['autonomy'], {'intervalS': null});
    });

    appTest('the review default follows the reach until it is picked', (
      tester,
    ) async {
      final (_, n, _) = await _pump(tester);
      await toReach(tester);
      await _tap(tester, find.byKey(const ValueKey('reach-observe')));
      expect(review(tester), 172800);
      expect(find.byKey(const ValueKey('review-note')), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('reach-work')));
      expect(review(tester), 172800);
      await _tap(tester, find.byKey(const ValueKey('reach-answer')));
      expect(review(tester), isNull);
      expect(find.byKey(const ValueKey('review-note')), findsNothing);
      await _tap(tester, find.byKey(const ValueKey('reach-observe')));
      expect(review(tester), 172800);
      // A pick sticks: 1 week survives every later reach change.
      await pickReview(tester, '1 week');
      for (final reach in ['answer', 'work', 'answer', 'observe']) {
        await _tap(tester, find.byKey(ValueKey('reach-$reach')));
        expect(review(tester), 604800, reason: reach);
      }
      await _tap(tester, find.byKey(const ValueKey('reach-answer')));
      await _next(tester);
      await _next(tester);
      expect((n.created.single as Map)['autonomy'], {'intervalS': 604800});
    });

    appTest(
      'an explicit Off or an explicit review for an answer-only pot sticks',
      (tester) async {
        final (_, n, _) = await _pump(tester);
        await toReach(tester);
        // On for a pot that only answers is allowed.
        await pickReview(tester, '1 day');
        expect(review(tester), 86400);
        expect(find.byKey(const ValueKey('review-note')), findsOneWidget);
        await _tap(tester, find.byKey(const ValueKey('reach-work')));
        expect(review(tester), 86400);
        // An explicit Off on a work pot stays off after the reach changes.
        await pickReview(tester, 'Off');
        await _tap(tester, find.byKey(const ValueKey('reach-observe')));
        expect(review(tester), isNull);
        await _tap(tester, find.byKey(const ValueKey('reach-answer')));
        await pickReview(tester, '1 day');
        await _next(tester);
        await _next(tester);
        expect((n.created.single as Map)['autonomy'], {'intervalS': 86400});
      },
    );

    appTest('the last budget limit on cannot be turned off', (tester) async {
      await _pump(tester);
      await _type(tester, 'pot-name', 'Researcher');
      await _next(tester);
      await _next(tester);
      await _tap(tester, find.byKey(const ValueKey('reach-work')));
      final money = find.byKey(const ValueKey('budget-money-switch'));
      final tokens = find.byKey(const ValueKey('budget-tokens-switch'));
      await _tap(tester, money);
      expect(find.byKey(const ValueKey('budget-money')), findsNothing);
      await _tap(tester, tokens);
      expect(
        find.byKey(const ValueKey('budget-tokens')),
        findsOneWidget,
        reason: 'the token limit stays on',
      );
      await _tap(tester, money);
      await _tap(tester, tokens);
      expect(find.byKey(const ValueKey('budget-tokens')), findsNothing);
      await _type(tester, 'budget-money', '0');
      await _next(tester);
      expect(find.text('Enter a number above 0'), findsOneWidget);
      expect(_step(3), findsOneWidget);
      await _type(tester, 'budget-money', '12.5');
      await _next(tester);
      expect(_step(4), findsOneWidget);
    });

    appTest('step ④ lists the model\'s levels and the work models', (
      tester,
    ) async {
      await _pump(tester);
      await _type(tester, 'pot-name', 'Researcher');
      for (var i = 0; i < 3; i++) {
        await _next(tester);
      }
      expect(find.text('Anthropic · Claude Sonnet'), findsOneWidget);
      for (final level in ['Low', 'Medium', 'High', 'Max']) {
        expect(find.text(level), findsOneWidget);
      }
      expect(find.text('Extra high'), findsNothing);
      expect(find.byKey(const ValueKey('work-models-off')), findsOneWidget);
      expect(
        find.textContaining('In the last step you chose “Only answer you”'),
        findsOneWidget,
      );
      // A model without thinking disables the row.
      await _tap(tester, find.byKey(const ValueKey('main-model')));
      await _tap(tester, find.byKey(const ValueKey('pick-ollama-qwen3')));
      expect(find.byKey(const ValueKey('thinking-none')), findsOneWidget);
      expect(find.byKey(const ValueKey('thinking')), findsNothing);
      // Back to a thinking model: Medium again.
      await _tap(tester, find.byKey(const ValueKey('main-model')));
      await _tap(
        tester,
        find.byKey(const ValueKey('pick-anthropic-claude-opus')),
      );
      expect(find.text('Extra high'), findsOneWidget);
      expect(
        find.text('Always “Medium”; it doesn\'t change it by itself.'),
        findsOneWidget,
      );
      // Work models appear when it may start work.
      await _back(tester);
      await _tap(tester, find.byKey(const ValueKey('reach-work')));
      await _next(tester);
      expect(find.byKey(const ValueKey('work-models-off')), findsNothing);
      expect(
        find.byKey(const ValueKey('work-model-openai-gpt-5')),
        findsOneWidget,
      );
    });

    appTest('step ④ with an empty model catalog refuses to create', (
      tester,
    ) async {
      final n = _NewPot()..models = {'models': <Object?>[]};
      final (gateway, _, _) = await _pump(tester, newPot: n);
      await _type(tester, 'pot-name', 'Researcher');
      for (var i = 0; i < 3; i++) {
        await _next(tester);
      }
      expect(_step(4), findsOneWidget);
      expect(find.text('The Gateway serves no models yet.'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('pot-next')));
      expect(_step(4), findsOneWidget, reason: 'no model, no Create');
      expect(find.text('The Gateway serves no models yet.'), findsOneWidget);
      expect(gateway.sent('POST', '/api/pots'), isEmpty);
    });

    appTest('a full create sends every step once', (tester) async {
      final (gateway, n, container) = await _pump(tester);
      // ①
      await _tap(tester, find.byKey(const ValueKey('swatch-3')));
      await _tap(tester, find.byKey(const ValueKey('swatch-upload')));
      await _type(tester, 'pot-name', 'Researcher');
      await _tap(tester, find.byKey(const ValueKey('template-concise')));
      await _next(tester);
      // ②
      await _type(tester, 'pot-intro', 'Looks things up ');
      await _type(tester, 'pot-description', 'Reads the docs first.');
      await _addResponsibility(tester, 'Answer questions', 'When asked');
      await _next(tester);
      // ③
      await _tap(tester, find.byKey(const ValueKey('reach-work')));
      await _tap(tester, find.byKey(const ValueKey('observe-add')));
      await _tap(
        tester,
        find.byKey(const ValueKey('observe-workspace-laptop:pirc')),
      );
      await _tap(tester, find.byKey(const ValueKey('observe-add')));
      await _tap(tester, find.byKey(const ValueKey('observe-session-s-fix')));
      await _tap(
        tester,
        find.descendant(
          of: find.byKey(const ValueKey('observe-calendar')),
          matching: find.byType(PircSwitch),
        ),
      );
      await _tap(
        tester,
        find.descendant(
          of: find.byKey(const ValueKey('dm-receive')),
          matching: find.text('Selected'),
        ),
      );
      await _tap(tester, find.byKey(const ValueKey('dm-receive-p-butler')));
      await _tap(tester, find.byKey(const ValueKey('dm-receive-p-tester')));
      await _tap(
        tester,
        find.descendant(
          of: find.byKey(const ValueKey('dm-send')),
          matching: find.text('Off'),
        ),
      );
      await _tap(tester, find.byKey(const ValueKey('location-add')));
      await _tap(tester, find.byKey(const ValueKey('location-ci:pirc')));
      await _tap(tester, find.byKey(const ValueKey('access-ci:pirc')));
      await _tap(tester, find.byKey(const ValueKey('max-works-more')));
      await _tap(tester, find.byKey(const ValueKey('budget-money-switch')));
      await _type(tester, 'budget-tokens', '500000');
      await _tap(
        tester,
        find.descendant(
          of: find.byKey(const ValueKey('review')),
          matching: find.text('1 week'),
        ),
      );
      await _tap(tester, find.byKey(const ValueKey('trust-strict')));
      await _next(tester);
      // ④
      await _tap(tester, find.byKey(const ValueKey('main-model')));
      await _tap(tester, find.byKey(const ValueKey('pick-openai-gpt-5')));
      await _tap(tester, find.byKey(const ValueKey('add-fallback')));
      await _tap(
        tester,
        find.byKey(const ValueKey('pick-anthropic-claude-opus')),
      );
      await _tap(tester, find.byKey(const ValueKey('thinking-auto')));
      await _tap(
        tester,
        find.byKey(const ValueKey('work-model-anthropic-claude-sonnet')),
      );
      await _tap(
        tester,
        find.byKey(const ValueKey('work-model-anthropic-claude-opus')),
      );
      await _tap(
        tester,
        find.descendant(
          of: find.byKey(const ValueKey('work-model-anthropic-claude-opus')),
          matching: find.text('Direct'),
        ),
      );
      expect(find.text('Create Researcher'), findsOneWidget);
      await _next(tester);
      expect(gateway.sent('POST', '/api/pots'), hasLength(1));
      expect(n.created.single, {
        'profile': {
          'name': 'Researcher',
          'avatarColor': 3,
          'personality': _concise,
          'avatarImage': 'img-1',
        },
        'work': {
          'intro': 'Looks things up',
          'description': 'Reads the docs first.',
          'responsibilities': [
            {'title': 'Answer questions', 'detail': 'When asked'},
          ],
        },
        'permissions': {
          'reach': 'work',
          'observe': [
            {'kind': 'workspace', 'ref': 'laptop:pirc', 'lead': false},
            {'kind': 'session', 'ref': 's-fix', 'lead': false},
            {'kind': 'calendar', 'ref': '', 'lead': false},
          ],
          'dm': {
            'send': 'off',
            'receive': 'selected',
            'sendTo': <Object?>[],
            'receiveFrom': ['p-butler', 'p-tester'],
          },
          'workLocations': [
            {'workspaceId': 'ci:pirc', 'access': 'write'},
          ],
          'maxConcurrentWorks': 3,
          'budgetMoneyMonthMicros': null,
          'budgetTokensDay': 500000,
        },
        'models': {
          'main': {'provider': 'openai', 'model': 'gpt-5'},
          'fallbacks': [
            {'provider': 'anthropic', 'model': 'claude-opus'},
          ],
          'thinking': 'low',
          'thinkingAuto': true,
          'workModels': [
            {
              'provider': 'anthropic',
              'model': 'claude-sonnet',
              'mode': 'direct',
            },
            {'provider': 'anthropic', 'model': 'claude-opus', 'mode': 'ask'},
          ],
        },
        'autonomy': {'intervalS': 604800},
        'trust': {
          'preset': 'strict',
          'outboundAllowlist': <Object?>[],
          'keepBrowserLogins': false,
        },
      });
      expect(_location(container), '/chat?open=pot%3Ap-new');
    });

    appTest('choices kept for a wider reach are not sent with a smaller one', (
      tester,
    ) async {
      final (_, n, _) = await _pump(tester);
      await _type(tester, 'pot-name', 'Researcher');
      await _next(tester);
      await _next(tester);
      await _tap(tester, find.byKey(const ValueKey('reach-work')));
      await _tap(tester, find.byKey(const ValueKey('location-add')));
      await _tap(tester, find.byKey(const ValueKey('location-ci:pirc')));
      await _tap(
        tester,
        find.descendant(
          of: find.byKey(const ValueKey('observe-calendar')),
          matching: find.byType(PircSwitch),
        ),
      );
      await _tap(tester, find.byKey(const ValueKey('reach-answer')));
      await _next(tester);
      await _next(tester);
      expect(n.created, [_defaults()]);
    });
  });

  group('refusals', () {
    appTest('a 400 opens its step with the message; Back keeps the input', (
      tester,
    ) async {
      final n = _NewPot()
        ..refuse = apiError(
          400,
          'invalid_input',
          'intro must be 0 to 200 characters',
        );
      final (_, _, container) = await _pump(tester, newPot: n);
      await _type(tester, 'pot-name', 'Researcher');
      await _tap(tester, find.byKey(const ValueKey('swatch-2')));
      await _next(tester);
      await _type(tester, 'pot-intro', 'Looks things up');
      await _next(tester);
      await _tap(tester, find.byKey(const ValueKey('reach-observe')));
      await _next(tester);
      await _next(tester);
      expect(n.created, hasLength(1));
      expect(_step(2), findsOneWidget);
      expect(find.text('intro must be 0 to 200 characters'), findsOneWidget);
      expect(find.text('Looks things up'), findsOneWidget);
      await _back(tester);
      expect(_step(1), findsOneWidget);
      expect(find.text('Researcher'), findsOneWidget);
      await _next(tester);
      await _next(tester);
      expect(
        tester
            .widget<RadioRow>(find.byKey(const ValueKey('reach-observe')))
            .selected,
        isTrue,
      );
      await _next(tester);
      n.refuse = null;
      await _next(tester);
      expect(n.created, hasLength(2));
      expect(
        (n.created.last! as Map)['work'],
        containsPair('intro', 'Looks things up'),
      );
      expect(((n.created.last! as Map)['profile'] as Map)['avatarColor'], 2);
      expect(_location(container), '/chat?open=pot%3Ap-new');
    });

    for (final takesId in [true, false]) {
      appTest(
        'a lost answer says so; creationId ${takesId ? 'sent' : 'absent'}',
        (tester) async {
          final n = _NewPot()..takesCreationId = takesId;
          final (gateway, _, container) = await _pump(tester, newPot: n);
          // The first answer is lost after the pot was made.
          final answer = gateway.json['POST /api/pots']!;
          final made = <Object?, Object?>{};
          var lose = true;
          gateway.json['POST /api/pots'] = (request) {
            final body = request.json! as Map;
            final reply = made.putIfAbsent(
              body['creationId'] ?? made.length,
              () => answer(request),
            );
            if (lose) {
              lose = false;
              throw const TransportException('Connection closed before reply');
            }
            return reply;
          };
          await _type(tester, 'pot-name', 'Researcher');
          for (var i = 0; i < 4; i++) {
            await _next(tester);
          }
          expect(
            find.text(
              takesId
                  ? 'No answer came back. Press Create again; nothing is made '
                        'twice.'
                  : 'No answer came back. Look in the list before you press '
                        'Create again.',
            ),
            findsOneWidget,
          );
          expect(find.textContaining('Connection closed'), findsNothing);
          if (!takesId) {
            expect(
              (n.created.single! as Map).containsKey('creationId'),
              isFalse,
            );
            return;
          }
          await _next(tester);
          expect(made, hasLength(1));
          expect(_location(container), '/chat?open=pot%3Ap-new');
        },
      );
    }

    appTest('the pot limit shows the Gateway\'s message as is', (tester) async {
      final n = _NewPot()
        ..refuse = apiError(
          409,
          'limit_reached',
          'You have the most pots allowed',
        );
      final (_, _, container) = await _pump(tester, newPot: n);
      await _type(tester, 'pot-name', 'Researcher');
      for (var i = 0; i < 4; i++) {
        await _next(tester);
      }
      expect(_step(4), findsOneWidget);
      expect(find.text('You have the most pots allowed'), findsOneWidget);
      expect(_location(container), '/chat?open=new-pot');
    });

    appTest('a create refused for the combination shows the warning; Create '
        'waits for "I understand" and confirms it', (tester) async {
      final n = _NewPot()..refuse = combinationRefusal();
      final (_, _, container) = await _pump(tester, newPot: n);
      await _type(tester, 'pot-name', 'Researcher');
      for (var i = 0; i < 4; i++) {
        await _next(tester);
      }
      expect(n.created, hasLength(1));
      expect(
        (n.created.single! as Map).containsKey('confirmCombination'),
        isFalse,
      );
      expect(_step(4), findsOneWidget);
      expect(find.byKey(const ValueKey('combination-warning')), findsOneWidget);
      expect(find.byKey(const ValueKey('pot-error')), findsNothing);
      FilledButton create() =>
          tester.widget<FilledButton>(find.byKey(const ValueKey('pot-next')));
      expect(create().onPressed, isNull);
      n.refuse = null;
      await _tap(tester, find.byKey(const ValueKey('combination-confirm')));
      expect(create().onPressed, isNotNull);
      await _next(tester);
      expect(n.created, hasLength(2));
      expect((n.created.last! as Map)['confirmCombination'], isTrue);
      expect(_location(container), '/chat?open=pot%3Ap-new');
    });

    appTest('going back clears the combination warning; a change of step ④ '
        'keeps it', (tester) async {
      final n = _NewPot()..refuse = combinationRefusal();
      await _pump(tester, newPot: n);
      await _type(tester, 'pot-name', 'Researcher');
      for (var i = 0; i < 4; i++) {
        await _next(tester);
      }
      expect(find.byKey(const ValueKey('combination-warning')), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('combination-confirm')));
      await _back(tester);
      await _next(tester);
      expect(find.byKey(const ValueKey('combination-warning')), findsNothing);
      await _next(tester);
      expect(n.created, hasLength(2));
      expect(
        (n.created.last! as Map).containsKey('confirmCombination'),
        isFalse,
      );
      expect(find.byKey(const ValueKey('combination-warning')), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('combination-confirm')));
      await _tap(tester, find.byKey(const ValueKey('thinking-auto')));
      expect(find.byKey(const ValueKey('combination-warning')), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('pot-next')))
            .onPressed,
        isNotNull,
      );
    });

    appTest('Cancel returns to the Chat tab', (tester) async {
      final (_, _, container) = await _pump(tester);
      await _tap(tester, find.byKey(const ValueKey('pot-cancel')));
      expect(_location(container), '/chat');
    });
  });

  group('step motion', () {
    double dx(WidgetTester tester, String step) =>
        tester.getTopLeft(find.byKey(ValueKey('pot-step-$step'))).dx;
    double opacity(WidgetTester tester, String step) => tester
        .widgetList<Opacity>(
          find.ancestor(
            of: find.byKey(ValueKey('pot-step-$step')),
            matching: find.byType(Opacity),
          ),
        )
        .first
        .opacity;

    Future<void> tapNoSettle(WidgetTester tester, Finder finder) async {
      await tester.tap(finder);
      await tester.pump();
    }

    appTest('forward and back slide with standard in the travel direction', (
      tester,
    ) async {
      await _pump(tester, reduceMotion: false);
      await _type(tester, 'pot-name', 'Researcher');
      await tapNoSettle(tester, find.byKey(const ValueKey('pot-next')));
      expect(find.byKey(const ValueKey('pot-step-look')), findsOneWidget);
      expect(find.byKey(const ValueKey('pot-step-work')), findsOneWidget);
      expect(dx(tester, 'work'), greaterThan(0));
      expect(dx(tester, 'look'), closeTo(0, 0.01));
      await tester.pump(PircMotion.standard ~/ 2);
      expect(dx(tester, 'work'), inExclusiveRange(0, PircSpacing.stackXl));
      expect(dx(tester, 'look'), inExclusiveRange(-PircSpacing.stackXl, 0));
      expect(opacity(tester, 'work'), inExclusiveRange(0, 1));
      expect(opacity(tester, 'look'), inExclusiveRange(0, 1));
      // The exiting form blocks taps and focus while it slides out.
      expect(
        tester
            .widget<IgnorePointer>(
              find
                  .ancestor(
                    of: find.byKey(const ValueKey('pot-step-look')),
                    matching: find.byType(IgnorePointer),
                  )
                  .first,
            )
            .ignoring,
        isTrue,
      );
      expect(
        tester
            .widget<ExcludeFocus>(
              find
                  .ancestor(
                    of: find.byKey(const ValueKey('pot-step-look')),
                    matching: find.byType(ExcludeFocus),
                  )
                  .first,
            )
            .excluding,
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pot-step-look')), findsNothing);
      expect(dx(tester, 'work'), closeTo(0, 0.01));

      // Back slides the other way and keeps the draft.
      await tapNoSettle(tester, find.byKey(const ValueKey('pot-back')));
      expect(dx(tester, 'look'), lessThan(0));
      expect(dx(tester, 'work'), closeTo(0, 0.01));
      await tester.pump(PircMotion.standard ~/ 2);
      expect(dx(tester, 'look'), inExclusiveRange(-PircSpacing.stackXl, 0));
      expect(dx(tester, 'work'), inExclusiveRange(0, PircSpacing.stackXl));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pot-step-work')), findsNothing);
      expect(find.text('Researcher'), findsOneWidget);
    });

    appTest('reduced motion fades only over fast and off jumps directly', (
      tester,
    ) async {
      final (_, _, container) = await _pump(
        tester,
        reduceMotion: false,
        motion: PircMotionPreference.reduced,
      );
      await _type(tester, 'pot-name', 'Researcher');
      await tapNoSettle(tester, find.byKey(const ValueKey('pot-next')));
      expect(dx(tester, 'work'), 0);
      expect(dx(tester, 'look'), 0);
      expect(opacity(tester, 'work'), lessThan(0.2));
      await tester.pump(PircMotion.fast ~/ 2);
      expect(dx(tester, 'work'), 0);
      expect(dx(tester, 'look'), 0);
      expect(opacity(tester, 'work'), closeTo(0.5, 0.1));
      expect(opacity(tester, 'look'), closeTo(0.5, 0.1));
      await tester.pump(PircMotion.fast ~/ 2);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pot-step-look')), findsNothing);

      // Off puts the new step directly in place, with no old layer.
      container
          .read(motionPreferenceProvider.notifier)
          .select(PircMotionPreference.off);
      await tester.pumpAndSettle();
      final next = find.byKey(const ValueKey('pot-next'));
      await tester.ensureVisible(next);
      await tester.pumpAndSettle();
      await tapNoSettle(tester, next);
      expect(find.byKey(const ValueKey('pot-step-work')), findsNothing);
      expect(find.byKey(const ValueKey('pot-step-reach')), findsOneWidget);
      expect(dx(tester, 'reach'), 0);
      expect(opacity(tester, 'reach'), 1);
    });

    appTest('a preference change midway finishes at the new step', (
      tester,
    ) async {
      final (_, _, container) = await _pump(tester, reduceMotion: false);
      await _type(tester, 'pot-name', 'Researcher');
      await tapNoSettle(tester, find.byKey(const ValueKey('pot-next')));
      await tester.pump(PircMotion.standard ~/ 2);
      expect(find.byKey(const ValueKey('pot-step-look')), findsOneWidget);
      container
          .read(motionPreferenceProvider.notifier)
          .select(PircMotionPreference.reduced);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('pot-step-look')), findsNothing);
      expect(find.byKey(const ValueKey('pot-step-work')), findsOneWidget);
      expect(dx(tester, 'work'), 0);
      expect(opacity(tester, 'work'), 1);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    appTest('moving steps scrolls back to the top and keeps the draft', (
      tester,
    ) async {
      await _pump(tester, reduceMotion: false, height: 420);
      await _type(tester, 'pot-name', 'Researcher');
      await _next(tester);
      await _type(tester, 'pot-intro', 'Looks things up');
      final scrollable = find
          .descendant(
            of: find.byKey(const ValueKey('pot-scroll')),
            matching: find.byType(Scrollable),
          )
          .first;
      final position = tester.state<ScrollableState>(scrollable).position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(0));
      await _next(tester);
      await tester.pumpAndSettle();
      expect(position.pixels, 0);
      await _back(tester);
      await tester.pumpAndSettle();
      expect(find.text('Looks things up'), findsOneWidget);
    });

    appTest('a refused create slides back to the step with the message', (
      tester,
    ) async {
      final n = _NewPot()
        ..refuse = apiError(400, 'invalid_input', 'Unknown thinking level');
      await _pump(tester, newPot: n, reduceMotion: false);
      await _type(tester, 'pot-name', 'Researcher');
      for (var i = 0; i < 3; i++) {
        await _next(tester);
      }
      expect(_step(4), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('pot-next')));
      // Wait for the refused create to settle back on step ④.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 10));
      await tester.pumpAndSettle();
      expect(_step(4), findsOneWidget);
      expect(find.text('Unknown thinking level'), findsOneWidget);
      expect(find.byKey(const ValueKey('pot-error')), findsOneWidget);
    });
  });

  group('scroll motion', () {
    ScrollPosition scroll(WidgetTester tester) => tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byKey(const ValueKey('pot-scroll')),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;

    Future<ScrollPosition> toWarning(
      WidgetTester tester, {
      PircMotionPreference? motion,
    }) async {
      final n = _NewPot()..refuse = combinationRefusal();
      await _pump(
        tester,
        newPot: n,
        height: 420,
        reduceMotion: false,
        motion: motion,
      );
      await _type(tester, 'pot-name', 'Researcher');
      for (var i = 0; i < 3; i++) {
        await _next(tester);
      }
      expect(_step(4), findsOneWidget);
      expect(find.byKey(const ValueKey('combination-warning')), findsNothing);
      scroll(tester).jumpTo(0);
      await tester.pumpAndSettle();
      expect(scroll(tester).pixels, 0);
      await tester.tap(find.byKey(const ValueKey('pot-next')));
      await tester.pump();
      for (
        var i = 0;
        i < 20 &&
            find
                .byKey(const ValueKey('combination-warning'))
                .evaluate()
                .isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(find.byKey(const ValueKey('combination-warning')), findsOneWidget);
      return scroll(tester);
    }

    appTest('the combination warning scrolls into view with standard ease', (
      tester,
    ) async {
      final position = await toWarning(tester);
      await tester.pump();
      await tester.pump();
      expect(position.pixels, lessThan(200));
      final start = position.pixels;
      await tester.pump(PircMotion.standard ~/ 2);
      final half = position.pixels;
      expect(half, greaterThan(start));
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(half));
      final target = tester.getRect(
        find.byKey(const ValueKey('combination-warning')),
      );
      expect(target.top, greaterThanOrEqualTo(0));
      expect(target.top, lessThan(420));
      expect(position.pixels, lessThanOrEqualTo(position.maxScrollExtent));
    });

    appTest('reduced motion scrolls over fast linear and off jumps', (
      tester,
    ) async {
      var position = await toWarning(
        tester,
        motion: PircMotionPreference.reduced,
      );
      await tester.pump();
      await tester.pump();
      final start = position.pixels;
      await tester.pump(PircMotion.fast ~/ 2);
      final half = position.pixels;
      expect(half, greaterThan(start));
      await tester.pump(PircMotion.fast ~/ 2);
      expect(position.pixels, greaterThan(half));
      await tester.pumpAndSettle();

      position = await toWarning(tester, motion: PircMotionPreference.off);
      await tester.pump();
      await tester.pump();
      final jumped = position.pixels;
      expect(jumped, greaterThan(0));
      await tester.pump(PircMotion.standard);
      expect(position.pixels, jumped);
      expect(position.maxScrollExtent, greaterThan(0));
    });
  });

  group('wide layouts', () {
    appTest('desktop keeps the steps 720 wide beside the list', (tester) async {
      await _pump(tester, width: 1300);
      expect(find.byKey(const ValueKey('pot-cancel')), findsNothing);
      final next = tester.getSize(find.byKey(const ValueKey('pot-next')));
      expect(next.width, lessThanOrEqualTo(720 - 32));
      await _type(tester, 'pot-name', 'Researcher');
      await _next(tester);
      expect(find.byKey(const ValueKey('pot-back')), findsOneWidget);
    });
  });

  appTest('new pot fields and errors stay usable at 375 with large text', (
    tester,
  ) async {
    final (_, _, container) = await _pump(tester, width: 375, height: 1600);
    container.read(textScaleProvider.notifier).select(1.3);
    await tester.pumpAndSettle();
    await _next(tester);
    expect(tester.takeException(), isNull);
    final field = find.byKey(const ValueKey('pot-name'));
    expect(field, findsOneWidget);
    expect(tester.getRect(field).right, lessThanOrEqualTo(375));
    expect(find.text('Give it a name'), findsOneWidget);
  });

  group('golden images', () {
    // ③'s trust presets (security.md, Step 3), scrolled into view.
    for (final width in goldenWidths) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        testWidgets('new pot trust ${width.toInt()} ${mode.name}', (
          tester,
        ) async {
          await tester.runAsync(loadGoldenFonts);
          final (_, _, container) = await _pump(
            tester,
            width: width,
            height: goldenHeight(width),
          );
          container.read(themeModeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
          await _type(tester, 'pot-name', 'Researcher');
          await _next(tester);
          await _next(tester);
          await _tap(tester, find.byKey(const ValueKey('trust-strict')));
          await _unfocus(tester);
          await Scrollable.ensureVisible(
            tester.element(find.byKey(const ValueKey('trust-presets'))),
            alignment: 0.3,
          );
          await tester.pumpAndSettle();
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile(
              'goldens/new_pot_trust_${width.toInt()}_${mode.name}.png',
            ),
          );
          await disposeApp(tester);
        }, tags: ['golden']);
      }
    }
    // The capability combination warning after a refused create
    // (security.md, Step 5).
    for (final width in goldenWidths) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        testWidgets('new pot combination ${width.toInt()} ${mode.name}', (
          tester,
        ) async {
          await tester.runAsync(loadGoldenFonts);
          final n = _NewPot()..refuse = combinationRefusal();
          final (_, _, container) = await _pump(
            tester,
            newPot: n,
            width: width,
            height: goldenHeight(width),
          );
          container.read(themeModeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
          await _type(tester, 'pot-name', 'Researcher');
          for (var i = 0; i < 4; i++) {
            await _next(tester);
          }
          await _unfocus(tester);
          await Scrollable.ensureVisible(
            tester.element(find.byKey(const ValueKey('combination-warning'))),
            alignment: 0.5,
          );
          await tester.pumpAndSettle();
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile(
              'goldens/new_pot_combination_${width.toInt()}_${mode.name}.png',
            ),
          );
          await disposeApp(tester);
        }, tags: ['golden']);
      }
    }
    for (final step in [1, 2, 3, 4]) {
      for (final width in goldenWidths) {
        for (final mode in [ThemeMode.light, ThemeMode.dark]) {
          testWidgets('new pot $step ${width.toInt()} ${mode.name}', (
            tester,
          ) async {
            await tester.runAsync(loadGoldenFonts);
            final (_, _, container) = await _pump(
              tester,
              width: width,
              height: goldenHeight(width),
            );
            container.read(themeModeProvider.notifier).select(mode);
            await tester.pumpAndSettle();
            await _goldenState(tester, step);
            await _unfocus(tester);
            await tester.pumpAndSettle();
            await expectLater(
              find.byType(MaterialApp),
              matchesGoldenFile(
                'goldens/new_pot_${step}_${width.toInt()}_${mode.name}.png',
              ),
            );
            await disposeApp(tester);
          }, tags: ['golden']);
        }
      }
    }
  });
}

/// The E7–E10 screenshots' state: Researcher in colour 3 with Rigorous;
/// an intro, a description and two responsibilities; may start work,
/// watching one project and taking DMs from two pots; Sonnet with two
/// fallbacks, Medium, adjusting by itself, two work models.
Future<void> _goldenState(WidgetTester tester, int step) async {
  await _tap(tester, find.byKey(const ValueKey('swatch-3')));
  await _type(tester, 'pot-name', 'Researcher');
  if (step == 1) return _scrollTop(tester);
  await _next(tester);
  await _type(tester, 'pot-intro', 'Looks things up and answers with sources');
  await _type(
    tester,
    'pot-description',
    'Starts with the project docs and the official docs; lists the '
        'differences between sources. Doesn\'t edit files: hands that to '
        'Tester or asks you to open a work. Replies in lists, with sources '
        'at the end.',
  );
  await _addResponsibility(
    tester,
    'Answer technical questions with sources',
    'When you or a group asks',
  );
  await _addResponsibility(
    tester,
    'Sum up Flutter news every Monday',
    'Mondays 09:00 · in the calendar',
  );
  if (step == 2) return _scrollTop(tester);
  await _next(tester);
  await _tap(tester, find.byKey(const ValueKey('reach-work')));
  await _tap(tester, find.byKey(const ValueKey('observe-add')));
  await _tap(
    tester,
    find.byKey(const ValueKey('observe-workspace-laptop:pirc')),
  );
  await _tap(
    tester,
    find.descendant(
      of: find.byKey(const ValueKey('dm-receive')),
      matching: find.text('Selected'),
    ),
  );
  await _tap(tester, find.byKey(const ValueKey('dm-receive-p-butler')));
  await _tap(tester, find.byKey(const ValueKey('dm-receive-p-tester')));
  if (step == 3) return _scrollTop(tester);
  await _next(tester);
  await _tap(tester, find.byKey(const ValueKey('add-fallback')));
  await _tap(tester, find.byKey(const ValueKey('pick-openai-gpt-5')));
  await _tap(tester, find.byKey(const ValueKey('add-fallback')));
  await _tap(tester, find.byKey(const ValueKey('pick-ollama-qwen3')));
  await _tap(tester, find.byKey(const ValueKey('thinking-auto')));
  await _tap(
    tester,
    find.byKey(const ValueKey('work-model-anthropic-claude-sonnet')),
  );
  await _tap(
    tester,
    find.byKey(const ValueKey('work-model-anthropic-claude-opus')),
  );
  await _tap(
    tester,
    find.descendant(
      of: find.byKey(const ValueKey('work-model-anthropic-claude-opus')),
      matching: find.text('Direct'),
    ),
  );
  return _scrollTop(tester);
}

Future<void> _scrollTop(WidgetTester tester) async {
  final scrollable = find
      .descendant(
        of: find.byKey(const ValueKey('pot-scroll')),
        matching: find.byType(Scrollable),
      )
      .first;
  final position = tester.state<ScrollableState>(scrollable).position;
  position.jumpTo(0);
  await tester.pumpAndSettle();
}
