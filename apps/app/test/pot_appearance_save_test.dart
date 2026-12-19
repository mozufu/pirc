import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/pot_draft.dart';
import 'package:pirc_app/src/chat/pot_form.dart';
import 'package:pirc_app/src/chat/pot_image_editor.dart';
import 'package:pirc_app/src/chat/pot_look.dart';
import 'package:pirc_app/src/chat/pot_settings_screen.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';

const _settings = '/chat?open=settings:p-butler';
const _personality =
    'Brief, conclusion first. Reminds you without pushing. Asks you when '
    'unsure instead of guessing.';

Map<String, Object?> _caps({int? potsVersion = 2}) {
  final base = capabilitiesJson();
  final features = Map<String, Object?>.from(base['features']! as Map);
  if (potsVersion == null) {
    features.remove('pots');
  } else {
    features['pots'] = {
      'supported': true,
      'enabled': true,
      'version': potsVersion,
    };
  }
  return {...base, 'features': features};
}

Map<String, Object?> _model(String provider, String id, String name) => {
  'provider': provider,
  'id': id,
  'name': name,
  'reasoning': true,
  'thinkingLevels': ['low', 'medium', 'high'],
};

class _CreateFixture {
  _CreateFixture({int? potsVersion = 2})
    : gateway = FakeGateway(capabilities: _caps(potsVersion: potsVersion));

  final ChatFixture fixture = ChatFixture();
  final FakeGateway gateway;
  final created = <Map<String, Object?>>[];
  final uploads = <ApiRequest>[];

  /// Answers the upload at [index] with this error (0-based).
  final uploadFailures = <int, ApiResponse>{};

  void install() {
    fixture.install(gateway);
    gateway.json['GET /api/models'] = (_) => {
      'models': [
        _model('anthropic', 'claude-sonnet', 'Claude Sonnet'),
        _model('openai', 'gpt-5', 'GPT-5'),
      ],
      'defaultModel': {
        'provider': 'anthropic',
        'id': 'claude-sonnet',
        'thinking': 'medium',
      },
    };
    gateway.json['POST /api/images'] = (request) {
      final index = uploads.length;
      uploads.add(request);
      final failure = uploadFailures[index];
      if (failure != null) return failure;
      final role = request.query['role'] ?? 'avatar';
      return {'imageId': 'img-$role-${index + 1}'};
    };
    gateway.json['POST /api/pots'] = (request) {
      created.add((request.json! as Map).cast<String, Object?>());
      return {
        'pot': {...potJson('p-new', 'Researcher'), 'revision': 1},
      };
    };
  }
}

Future<FakeGateway> _pumpCreate(
  WidgetTester tester,
  _CreateFixture create,
) async {
  create.install();
  await pumpApp(
    tester,
    gateway: create.gateway,
    width: 375,
    height: 812,
    location: '/chat?open=new-pot',
    reduceMotion: true,
  );
  return create.gateway;
}

Future<FakeGateway> _pumpSettings(
  WidgetTester tester,
  PotProfileFixture fixture, {
  double height = 2400,
}) async {
  final gateway = fixture.install(
    FakeGateway(capabilities: _caps(potsVersion: 2)),
  );
  await pumpApp(
    tester,
    gateway: gateway,
    width: 375,
    height: height,
    location: _settings,
    reduceMotion: true,
  );
  return gateway;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _tapKey(WidgetTester tester, String key) =>
    _tap(tester, find.byKey(ValueKey(key)));

Future<void> _next(WidgetTester tester) =>
    _tap(tester, find.byKey(const ValueKey('pot-next')));

PotDraft _formDraft(WidgetTester tester) =>
    tester.widget<PotLookForm>(find.byType(PotLookForm)).draft;

Future<void> _setLook(WidgetTester tester, PotLook look) async {
  final form = tester.widget<PotLookForm>(find.byType(PotLookForm));
  form.onChanged(form.draft.copyWith(look: look));
  await tester.pumpAndSettle();
}

Future<void> _createWithName(WidgetTester tester, String name) async {
  await tester.enterText(find.byKey(const ValueKey('pot-name')), name);
  await tester.pumpAndSettle();
  for (var i = 0; i < 4; i++) {
    await _next(tester);
  }
}

PotImageAppearance _composition({
  String original = '',
  String thumbnail = '',
}) => PotImageAppearance(
  original: original,
  thumbnail: thumbnail,
  centerX: 0.25,
  centerY: 0.75,
  scale: 1.5,
  brightness: -20,
);

PotImageEdit _edit({Uint8List? original, Uint8List? thumbnail}) => PotImageEdit(
  original: original ?? Uint8List.fromList([1, 2, 3, 4]),
  thumbnail: thumbnail ?? Uint8List.fromList([5, 6, 7]),
  contentType: 'image/jpeg',
  composition: _composition(),
);

PotProfileFixture _appearanceFixture() {
  final fixture = PotProfileFixture();
  fixture.pot = {
    ...fixture.pot,
    'profile': {
      ...(fixture.pot['profile']! as Map<String, Object?>),
      'avatarColor': 1,
      'appearance': {'kind': 'creature', 'swatch': 1, 'shape': 'blob'},
    },
  };
  return fixture;
}

PotSummary _summary(String id, PotAppearance? appearance) =>
    PotSummary.fromJson({
      'id': id,
      'profile': {
        'name': id,
        'avatarColor': 1,
        if (appearance != null) 'appearance': appearance.toJson(),
      },
    });

void main() {
  group('the draft look', () {
    test('maps every appearance kind and writes the derived colour', () {
      Pot potWith(Map<String, Object?> profile) => Pot.fromJson({
        ...fullPotJson(potJson('p-x', 'X')),
        'profile': {'name': 'X', 'personality': '', ...profile},
      });

      final creature = PotDraft.fromPot(
        potWith({
          'avatarColor': 3,
          'appearance': {'kind': 'creature', 'swatch': 7, 'shape': 'cat'},
        }),
      );
      expect(creature.look?.kind, PotAppearance.creatureKind);
      expect(
        creature.look?.appearance,
        const PotAppearance.creature(swatch: 7, shape: 'cat'),
      );
      expect(creature.profile.toJson(), {
        'name': 'X',
        'avatarColor': 3,
        'personality': '',
        'appearance': {'kind': 'creature', 'swatch': 7, 'shape': 'cat'},
      });

      final random = PotDraft.fromPot(
        potWith({
          'appearance': {
            'kind': 'creature',
            'swatch': 2,
            'shape': 'random',
            'seed': 48,
          },
        }),
      );
      expect(random.look?.creature.seed, 48);
      expect(random.profile.appearance?.toJson(), {
        'kind': 'creature',
        'swatch': 2,
        'shape': 'random',
        'seed': 48,
      });

      final color = PotDraft.fromPot(
        potWith({
          'appearance': {'kind': 'color', 'swatch': 4},
        }),
      );
      expect(color.look?.kind, PotAppearance.colorKind);
      expect(color.look?.color, 4);
      expect(color.profile.appearance, const PotAppearance.color(4));
      expect(color.profile.avatarColor, 4);

      final image = PotDraft.fromPot(
        potWith({
          'appearance': {
            'kind': 'image',
            'image': {
              'original': 'o',
              'thumbnail': 't',
              'centerX': 0.2,
              'centerY': 0.8,
              'scale': 2,
              'brightness': 15,
            },
          },
        }),
      );
      expect(image.look?.kind, PotAppearance.imageKind);
      expect(
        image.look?.image,
        const PotImageAppearance(
          original: 'o',
          thumbnail: 't',
          centerX: 0.2,
          centerY: 0.8,
          scale: 2,
          brightness: 15,
        ),
      );
      expect(image.profile.toJson(), {
        'name': 'X',
        'avatarColor': 1,
        'personality': '',
        'appearance': {
          'kind': 'image',
          'image': {
            'original': 'o',
            'thumbnail': 't',
            'centerX': 0.2,
            'centerY': 0.8,
            'scale': 2.0,
            'brightness': 15,
          },
        },
      });
      expect(image.profile.toJson().containsKey('avatarImage'), isFalse);
    });

    test('keeps the legacy avatar for an older pot and copies the look', () {
      final old = PotDraft.fromPot(
        Pot.fromJson(
          fullPotJson(potJson('p-x', 'X', color: 3, avatarImage: 'old-img')),
        ),
      );
      expect(old.look, isNull);
      expect(old.profile.toJson(), {
        'name': 'X',
        'avatarColor': 3,
        'personality': '',
        'avatarImage': 'old-img',
      });

      var draft = old.copyWith(
        look: const PotLook(
          creature: PotAppearance.creature(swatch: 2, shape: 'circle'),
        ),
      );
      expect(draft.profile.appearance, isNotNull);
      draft = draft.copyWith(look: null);
      expect(draft.look, isNull);
      expect(draft.profile.appearance, isNull);
    });

    test('a pending image edit is dirty and survives section copies', () {
      final base = PotDraft.fromPot(
        Pot.fromJson({
          ...fullPotJson(potJson('p-x', 'X')),
          'profile': {
            'name': 'X',
            'personality': '',
            'appearance': {
              'kind': 'image',
              'image': _composition(original: 'o', thumbnail: 't').toJson(),
            },
          },
        }),
      );
      final edit = _edit();
      final edited = base.copyWith(
        look: PotLook(
          creature: defaultPotLook().creature,
          kind: PotAppearance.imageKind,
          image: base.look!.image,
          edit: edit,
        ),
      );
      expect(edited.sameSection(PotStep.look, base), isFalse);
      final merged = base.withSectionFrom(PotStep.look, edited);
      expect(merged.sameSection(PotStep.look, edited), isTrue);
      expect(identical(merged.look?.edit, edit), isTrue);
    });

    test('staggers colours first and then shapes from existing pots', () {
      expect(
        nextPotLook(const []).appearance,
        const PotAppearance.creature(swatch: 1, shape: 'blob'),
      );
      expect(
        nextPotLook([
          _summary('a', const PotAppearance.creature(swatch: 1, shape: 'blob')),
          _summary('b', const PotAppearance.color(1)),
          _summary('c', const PotAppearance.randomCreature(swatch: 1, seed: 2)),
        ]).appearance,
        const PotAppearance.creature(swatch: 2, shape: 'blob'),
      );
      // A gap is filled in colour order.
      expect(
        nextPotLook([
          _summary('a', const PotAppearance.creature(swatch: 1, shape: 'blob')),
          _summary('b', const PotAppearance.creature(swatch: 3, shape: 'blob')),
        ]).appearance,
        const PotAppearance.creature(swatch: 2, shape: 'blob'),
      );
      // All eight blob colours: the next shape starts at colour 1.
      expect(
        nextPotLook([
          for (var swatch = 1; swatch <= 8; swatch++)
            _summary(
              'b$swatch',
              PotAppearance.creature(swatch: swatch, shape: 'blob'),
            ),
        ]).appearance,
        const PotAppearance.creature(swatch: 1, shape: 'circle'),
      );
      // After all 160 combinations, the least worn earliest one is reused.
      final all = <PotSummary>[];
      for (final shape in PircPotGeometry.shapes) {
        for (var swatch = 1; swatch <= 8; swatch++) {
          all.add(
            _summary(
              '${shape.id}-$swatch',
              PotAppearance.creature(swatch: swatch, shape: shape.id),
            ),
          );
        }
      }
      expect(
        nextPotLook(all).appearance,
        const PotAppearance.creature(swatch: 1, shape: 'blob'),
      );
      all.add(
        _summary(
          'extra',
          const PotAppearance.creature(swatch: 1, shape: 'blob'),
        ),
      );
      expect(
        nextPotLook(all).appearance,
        const PotAppearance.creature(swatch: 2, shape: 'blob'),
      );
    });

    test(
      'uploads a pending picture only with the two roles and caches it',
      () async {
        final gateway = FakeGateway();
        final uploads = <ApiRequest>[];
        gateway.json['POST /api/images'] = (request) {
          uploads.add(request);
          return {'imageId': 'img-${uploads.length}'};
        };
        final api = ApiClient(
          gateway.transport(
            TransportConfig(baseUri: Uri.parse('https://gateway.test/')),
            null,
          ),
        );
        final edit = _edit();
        final look = PotLook(
          creature: defaultPotLook().creature,
          kind: PotAppearance.imageKind,
          edit: edit,
        );
        final cache = PotLookUploads();
        final once = await uploadPotLook(look, api: api, uploads: cache);
        expect(uploads, hasLength(2));
        expect(uploads[0].query, {'role': 'original'});
        expect(uploads[0].contentType, 'image/jpeg');
        expect(uploads[0].bytes, edit.original);
        expect(uploads[1].query, {'role': 'thumbnail'});
        expect(uploads[1].contentType, 'image/png');
        expect(uploads[1].bytes, edit.thumbnail);
        expect(once.edit, isNull);
        expect(
          once.appearance,
          PotAppearance.picture(
            _composition(original: 'img-1', thumbnail: 'img-2'),
          ),
        );

        // The same edit saves again without another upload.
        final twice = await uploadPotLook(look, api: api, uploads: cache);
        expect(uploads, hasLength(2));
        expect(twice.appearance, once.appearance);
        // A creature source never uploads, even with an edit kept from a
        // previous image source.
        final creature = look.copyWith(kind: PotAppearance.creatureKind);
        final same = await uploadPotLook(creature, api: api, uploads: cache);
        expect(identical(same, creature), isTrue);
        expect(uploads, hasLength(2));
      },
    );
  });

  group('creating with appearance', () {
    appTest('the editor keeps a pairing local until Create', (tester) async {
      final create = _CreateFixture();
      final gateway = await _pumpCreate(tester, create);
      final before = _formDraft(tester).look;
      await _tapKey(tester, 'pot-edit-look');
      await _tapKey(tester, 'pot-look-randomize');
      await _tapKey(tester, 'pot-look-cancel');
      expect(_formDraft(tester).look, before);
      await _tapKey(tester, 'pot-edit-look');
      await _tapKey(tester, 'pot-look-color-8');
      await _tapKey(tester, 'pot-look-more-shapes');
      await _tapKey(tester, 'pot-look-sheet-shape-cat');
      await _tapKey(tester, 'pot-look-done');
      expect(gateway.sent('POST', '/api/pots'), isEmpty);
      await _createWithName(tester, 'Milo');
      final body = gateway.sent('POST', '/api/pots').single.json as Map;
      expect((body['profile'] as Map)['appearance'], {
        'kind': 'creature',
        'shape': 'cat',
        'swatch': 8,
      });
    });
    appTest(
      'staggers from existing pots, edits the look and sends appearance',
      (tester) async {
        final create = _CreateFixture();
        create.fixture.pots[0]['profile'] = {
          ...(create.fixture.pots[0]['profile']! as Map<String, Object?>),
          'appearance': {'kind': 'creature', 'swatch': 1, 'shape': 'blob'},
        };
        await _pumpCreate(tester, create);
        expect(
          _formDraft(tester).look?.appearance,
          const PotAppearance.creature(swatch: 2, shape: 'blob'),
        );

        await _setLook(
          tester,
          const PotLook(
            creature: PotAppearance.creature(swatch: 5, shape: 'cat'),
          ),
        );
        await _createWithName(tester, 'Researcher');
        expect(create.uploads, isEmpty);
        expect(create.created.single['profile'], {
          'name': 'Researcher',
          'avatarColor': 5,
          'personality':
              'Precise and careful. Checks facts before answering, says when '
              'unsure, and prefers correctness over speed.',
          'appearance': {'kind': 'creature', 'swatch': 5, 'shape': 'cat'},
        });
      },
    );

    appTest('a picked picture uploads only on Create; a failed thumbnail '
        'keeps the edit and retries from the cached original', (tester) async {
      final create = _CreateFixture();
      final edit = _edit();
      create.uploadFailures[1] = apiError(500, 'internal', 'Upload failed');
      await _pumpCreate(tester, create);
      await _setLook(
        tester,
        PotLook(
          creature: defaultPotLook().creature,
          kind: PotAppearance.imageKind,
          edit: edit,
        ),
      );
      await tester.enterText(
        find.byKey(const ValueKey('pot-name')),
        'Researcher',
      );
      await tester.pumpAndSettle();
      await _next(tester);
      await _next(tester);
      await _next(tester);
      expect(create.uploads, isEmpty, reason: 'nothing uploaded before Create');
      expect(create.created, isEmpty);

      // Create: the original upload succeeds, the thumbnail fails.
      await _next(tester);
      expect(create.uploads, hasLength(2));
      expect(create.uploads[0].query, {'role': 'original'});
      expect(create.uploads[1].query, {'role': 'thumbnail'});
      expect(create.uploads[1].contentType, 'image/png');
      expect(create.created, isEmpty);
      expect(find.text('Upload failed'), findsOneWidget);
      expect(find.byKey(const ValueKey('pot-name')), findsOneWidget);
      final kept = _formDraft(tester).look;
      expect(kept?.kind, PotAppearance.imageKind);
      expect(identical(kept?.edit, edit), isTrue);

      // Retry through the last step: only the thumbnail is uploaded again.
      for (var i = 0; i < 4; i++) {
        await _next(tester);
      }
      expect(create.uploads, hasLength(3));
      expect(create.uploads[2].query, {'role': 'thumbnail'});
      expect(create.uploads[2].bytes, edit.thumbnail);
      expect(create.created.single['profile'], {
        'name': 'Researcher',
        'avatarColor': 1,
        'personality':
            'Precise and careful. Checks facts before answering, says when '
            'unsure, and prefers correctness over speed.',
        'appearance': {
          'kind': 'image',
          'image': {
            'original': 'img-original-1',
            'thumbnail': 'img-thumbnail-3',
            'centerX': 0.25,
            'centerY': 0.75,
            'scale': 1.5,
            'brightness': -20,
          },
        },
      });
    });

    appTest('Create is busy while the picture uploads', (tester) async {
      final create = _CreateFixture();
      final original = Completer<ApiResponse>();
      create.fixture.install(create.gateway);
      create.gateway.json['GET /api/models'] = (_) => {
        'models': [_model('anthropic', 'claude-sonnet', 'Claude Sonnet')],
        'defaultModel': {
          'provider': 'anthropic',
          'id': 'claude-sonnet',
          'thinking': 'medium',
        },
      };
      create.gateway.json['POST /api/pots'] = (request) {
        create.created.add((request.json! as Map).cast<String, Object?>());
        return {
          'pot': {...potJson('p-new', 'Researcher'), 'revision': 1},
        };
      };
      var uploads = 0;
      create.gateway.routes.add((request) async {
        if (request.method != 'POST' || request.path != '/api/images') {
          return null;
        }
        uploads++;
        final role = request.query['role'];
        if (role == 'original') return await original.future;
        return reply(200, {'imageId': 'img-thumbnail'});
      });
      await pumpApp(
        tester,
        gateway: create.gateway,
        width: 375,
        height: 812,
        location: '/chat?open=new-pot',
        reduceMotion: true,
      );
      await _setLook(
        tester,
        PotLook(
          creature: defaultPotLook().creature,
          kind: PotAppearance.imageKind,
          edit: _edit(),
        ),
      );
      await tester.enterText(
        find.byKey(const ValueKey('pot-name')),
        'Researcher',
      );
      await tester.pumpAndSettle();
      for (var i = 0; i < 3; i++) {
        await _next(tester);
      }
      await tester.tap(find.byKey(const ValueKey('pot-next')));
      await tester.pump();
      expect(uploads, 1);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('pot-next')))
            .onPressed,
        isNull,
      );
      await tester.tap(find.byKey(const ValueKey('pot-next')));
      await tester.pump();
      expect(uploads, 1);
      original.complete(reply(200, {'imageId': 'img-original'}));
      await tester.pumpAndSettle();
      expect(uploads, 2);
      expect(create.created, hasLength(1));
    });

    for (final version in [1, null]) {
      appTest('version $version sends no appearance and no role uploads', (
        tester,
      ) async {
        final create = _CreateFixture(potsVersion: version);
        await _pumpCreate(tester, create);
        expect(_formDraft(tester).look, isNull);
        await _createWithName(tester, 'Researcher');
        expect(
          (create.created.single['profile']! as Map).containsKey('appearance'),
          isFalse,
        );
        expect(create.uploads, isEmpty);
      });
    }
  });

  group('settings with appearance', () {
    appTest('saves the new look with the revision and the derived colour', (
      tester,
    ) async {
      final fixture = _appearanceFixture();
      final gateway = await _pumpSettings(tester, fixture);
      expect(find.byType(PotSettingsScreen), findsOneWidget);
      await _setLook(
        tester,
        const PotLook(
          creature: PotAppearance.creature(swatch: 4, shape: 'cat'),
        ),
      );
      await _tapKey(tester, 'save-look');
      expect(fixture.patches.single, {
        'revision': 7,
        'profile': {
          'name': 'Butler',
          'avatarColor': 4,
          'personality': _personality,
          'appearance': {'kind': 'creature', 'swatch': 4, 'shape': 'cat'},
        },
      });
      expect(find.byKey(const ValueKey('saved-look')), findsOneWidget);
      expect(
        gateway.sent('POST', '/api/images'),
        isEmpty,
        reason: 'a creature needs no upload',
      );
    });

    appTest('a picture uploads on Save, keeps the edit on failure and retries '
        'without uploading the original again', (tester) async {
      final fixture = _appearanceFixture();
      final gateway = await _pumpSettings(tester, fixture);
      final uploads = <ApiRequest>[];
      var failThumbnail = true;
      gateway.json['POST /api/images'] = (request) {
        uploads.add(request);
        if (request.query['role'] == 'thumbnail' && failThumbnail) {
          failThumbnail = false;
          return apiError(500, 'internal', 'Upload failed');
        }
        return {'imageId': request.query['role'] == 'original' ? 'o1' : 't1'};
      };
      final edit = _edit();
      await _setLook(
        tester,
        PotLook(
          creature: defaultPotLook().creature,
          kind: PotAppearance.imageKind,
          edit: edit,
        ),
      );
      expect(uploads, isEmpty);
      await _tapKey(tester, 'save-look');
      expect(uploads, hasLength(2));
      expect(uploads[0].query, {'role': 'original'});
      expect(uploads[1].query, {'role': 'thumbnail'});
      expect(fixture.patches, isEmpty);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('section-look')),
          matching: find.text('Upload failed'),
        ),
        findsOneWidget,
      );
      final kept = _formDraft(tester).look;
      expect(identical(kept?.edit, edit), isTrue);
      expect(kept?.kind, PotAppearance.imageKind);

      await _tapKey(tester, 'save-look');
      expect(uploads, hasLength(3));
      expect(uploads[2].query, {'role': 'thumbnail'});
      expect(fixture.patches.single, {
        'revision': 7,
        'profile': {
          'name': 'Butler',
          'avatarColor': 1,
          'personality': _personality,
          'appearance': {
            'kind': 'image',
            'image': {
              'original': 'o1',
              'thumbnail': 't1',
              'centerX': 0.25,
              'centerY': 0.75,
              'scale': 1.5,
              'brightness': -20,
            },
          },
        },
      });
      expect(find.byKey(const ValueKey('saved-look')), findsOneWidget);
    });

    appTest('a 409 after the upload fetches again, keeps the edit and saves '
        'with the new revision without uploading again', (tester) async {
      final fixture = _appearanceFixture()..conflictOnce = true;
      final gateway = await _pumpSettings(tester, fixture);
      final uploads = <ApiRequest>[];
      gateway.json['POST /api/images'] = (request) {
        uploads.add(request);
        return {'imageId': request.query['role'] == 'original' ? 'o1' : 't1'};
      };
      final edit = _edit();
      await _setLook(
        tester,
        PotLook(
          creature: defaultPotLook().creature,
          kind: PotAppearance.imageKind,
          edit: edit,
        ),
      );
      await _tapKey(tester, 'save-look');
      expect(uploads, hasLength(2));
      expect(fixture.patches, hasLength(1));
      expect(find.byKey(const ValueKey('conflict-look')), findsOneWidget);
      expect(identical(_formDraft(tester).look?.edit, edit), isTrue);
      expect(gateway.sent('GET', '/api/pots/p-butler').length, greaterThan(1));

      await _tapKey(tester, 'save-look');
      expect(uploads, hasLength(2), reason: 'the uploaded IDs are reused');
      expect(fixture.patches, hasLength(2));
      expect(fixture.patches.last['revision'], 8);
      expect((fixture.patches.last['profile']! as Map)['appearance'], {
        'kind': 'image',
        'image': {
          'original': 'o1',
          'thumbnail': 't1',
          'centerX': 0.25,
          'centerY': 0.75,
          'scale': 1.5,
          'brightness': -20,
        },
      });
      expect(find.byKey(const ValueKey('saved-look')), findsOneWidget);
    });

    appTest('Save is busy while the upload runs', (tester) async {
      final fixture = _appearanceFixture();
      final gateway = fixture.install(
        FakeGateway(capabilities: _caps(potsVersion: 2)),
      );
      final original = Completer<ApiResponse>();
      var uploads = 0;
      gateway.routes.add((request) async {
        if (request.method != 'POST' || request.path != '/api/images') {
          return null;
        }
        uploads++;
        if (request.query['role'] == 'original') return await original.future;
        return reply(200, {'imageId': 't1'});
      });
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 2400,
        location: _settings,
        reduceMotion: true,
      );
      await _setLook(
        tester,
        PotLook(
          creature: defaultPotLook().creature,
          kind: PotAppearance.imageKind,
          edit: _edit(),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('save-look')));
      await tester.pump();
      expect(uploads, 1);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('save-look')))
            .onPressed,
        isNull,
      );
      await tester.tap(find.byKey(const ValueKey('save-look')));
      await tester.pump();
      expect(uploads, 1);
      expect(fixture.patches, isEmpty);
      // An editor result arriving while the request is in flight must not
      // be replaced by the earlier image once its upload finishes.
      const newer = PotLook(
        creature: PotAppearance.creature(swatch: 8, shape: 'cat'),
      );
      final form = tester.widget<PotLookForm>(find.byType(PotLookForm));
      form.onChanged(form.draft.copyWith(look: newer));
      await tester.pump();
      original.complete(reply(200, {'imageId': 'o1'}));
      await tester.pumpAndSettle();
      expect(uploads, 2);
      expect(fixture.patches, hasLength(1));
      expect(_formDraft(tester).look?.appearance, newer.appearance);
      await _tapKey(tester, 'save-look');
      expect(fixture.patches.last['revision'], 8);
      expect(
        (fixture.patches.last['profile'] as Map)['appearance'],
        newer.appearance.toJson(),
      );
      expect(uploads, 2);
    });

    appTest('an older Gateway strips appearance and never uses role uploads', (
      tester,
    ) async {
      final fixture = PotProfileFixture();
      final gateway = fixture.install(
        FakeGateway(capabilities: _caps(potsVersion: 1)),
      );
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 2400,
        location: _settings,
        reduceMotion: true,
      );
      expect(_formDraft(tester).look, isNull);
      final form = tester.widget<PotLookForm>(find.byType(PotLookForm));
      form.onChanged(form.draft.copyWith(avatarColor: 3));
      await tester.pumpAndSettle();
      await _tapKey(tester, 'save-look');
      expect(
        (fixture.patches.single['profile']! as Map).containsKey('appearance'),
        isFalse,
      );
      expect(fixture.patches.single['profile'], {
        'name': 'Butler',
        'avatarColor': 3,
        'personality': _personality,
      });
      expect(gateway.sent('POST', '/api/images'), isEmpty);
    });
  });
}
