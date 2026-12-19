import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

(ApiClient, FakeTransport) _answering(Object? json, {int status = 200}) {
  final transport = FakeTransport(onSend: (_) async => reply(status, json));
  return (ApiClient(transport), transport);
}

Map<String, Object?> _imageJson({double scale = 1.5}) => {
  'original': 'img-o',
  'thumbnail': 'img-t',
  'centerX': 0.25,
  'centerY': 0.75,
  'scale': scale,
  'brightness': -20,
};

Map<String, Object?> _potJson(Map<String, Object?> profile) => {
  'id': 'pot1',
  'state': 'active',
  'revision': 2,
  'profile': {'name': 'Ada', 'personality': 'Precise.', ...profile},
  'work': {'intro': 'Hi'},
  'permissions': {
    'reach': 'answer',
    'dm': {'send': 'all', 'receive': 'all'},
    'maxConcurrentWorks': 1,
    'budgetTokensDay': 1000,
  },
  'models': {
    'main': {'provider': 'p', 'model': 'm'},
  },
};

Capabilities _withPots(Object? pots) => Capabilities.fromJson({
  'apiVersion': 2,
  'features': {'pots': pots},
});

PotInput _input(PotProfile profile) => PotInput(
  profile: profile,
  work: const PotWorkSection(),
  permissions: const PotPermissions(),
  models: const PotModels(
    main: PotModelChoice(provider: 'p', model: 'm'),
  ),
);

const _legacyLook = PotProfile(
  name: 'Ada',
  avatarColor: 3,
  avatarImage: 'img-legacy',
  appearance: PotAppearance.creature(swatch: 3, shape: 'pot'),
);

const _legacyJson = {
  'name': 'Ada',
  'avatarColor': 3,
  'personality': '',
  'avatarImage': 'img-legacy',
};

void main() {
  group('pot appearance', () {
    test('a creature, a random creature, a colour and a picture parse', () {
      final creature = PotAppearance.fromJson({
        'kind': 'creature',
        'swatch': 7,
        'shape': 'ghost',
      });
      expect(creature, const PotAppearance.creature(swatch: 7, shape: 'ghost'));
      expect(creature!.seed, isNull);
      expect(creature.image, isNull);

      final random = PotAppearance.fromJson({
        'kind': 'creature',
        'swatch': 2,
        'shape': 'random',
        'seed': 4294967295,
      });
      expect(
        random,
        const PotAppearance.randomCreature(swatch: 2, seed: 4294967295),
      );

      expect(
        PotAppearance.fromJson({'kind': 'color', 'swatch': 5}),
        const PotAppearance.color(5),
      );

      final picture = PotAppearance.fromJson({
        'kind': 'image',
        'image': _imageJson(),
      })!;
      expect(picture.kind, PotAppearance.imageKind);
      expect(picture.swatch, isNull);
      expect(
        picture.image,
        const PotImageAppearance(
          original: 'img-o',
          thumbnail: 'img-t',
          centerX: 0.25,
          centerY: 0.75,
          scale: 1.5,
          brightness: -20,
        ),
      );
    });

    test('fractions survive and whole numbers read as numbers', () {
      // The server writes 1.0 as 1.0 and a whole zoom as 2; both read.
      for (final scale in [2, 2.0]) {
        final image = PotImageAppearance.fromJson({
          ..._imageJson(),
          'scale': scale,
          'centerX': 1,
        })!;
        expect(image.scale, 2.0);
        expect(image.centerX, 1.0);
        expect(image.centerY, 0.75);
      }
    });

    test('what is missing or unknown does not break the parse', () {
      expect(PotAppearance.fromJson(null), isNull);
      expect(PotAppearance.fromJson({'swatch': 1}), isNull);
      expect(PotAppearance.fromJson('creature'), isNull);
      // A kind a newer Gateway adds is kept as it is.
      expect(PotAppearance.fromJson({'kind': 'sticker'})?.kind, 'sticker');
      // A picture without both IDs is no picture.
      expect(PotImageAppearance.fromJson({'original': 'a'}), isNull);
      expect(PotImageAppearance.fromJson(null), isNull);
      expect(
        PotAppearance.fromJson({
          'kind': 'image',
          'image': {'original': 'a'},
        })?.image,
        isNull,
      );
    });

    test('only the set fields are written', () {
      expect(const PotAppearance.creature(swatch: 3, shape: 'cat').toJson(), {
        'kind': 'creature',
        'swatch': 3,
        'shape': 'cat',
      });
      expect(const PotAppearance.randomCreature(swatch: 1, seed: 0).toJson(), {
        'kind': 'creature',
        'swatch': 1,
        'shape': 'random',
        'seed': 0,
      });
      expect(const PotAppearance.color(4).toJson(), {
        'kind': 'color',
        'swatch': 4,
      });
      expect(
        PotAppearance.picture(
          PotImageAppearance.fromJson(_imageJson())!,
        ).toJson(),
        {'kind': 'image', 'image': _imageJson()},
      );
      // What is written reads back as it was.
      for (final look in [
        const PotAppearance.creature(swatch: 8, shape: 'blob'),
        const PotAppearance.randomCreature(swatch: 2, seed: 48),
        const PotAppearance.color(1),
        PotAppearance.picture(PotImageAppearance.fromJson(_imageJson())!),
      ]) {
        expect(PotAppearance.fromJson(look.toJson()), look);
        expect(PotAppearance.fromJson(look.toJson()).hashCode, look.hashCode);
      }
      expect(const PotAppearance.color(1), isNot(const PotAppearance.color(2)));
    });
  });

  group('pots carry an appearance', () {
    test('a pot and a summary read it, and the derived colour stays', () async {
      final json = _potJson({
        'avatarColor': 3,
        'appearance': {'kind': 'creature', 'swatch': 3, 'shape': 'pot'},
      });
      final (api, _) = _answering({'pot': json});
      final pot = await PotsApi(api).read('pot1');
      expect(
        pot.profile.appearance,
        const PotAppearance.creature(swatch: 3, shape: 'pot'),
      );
      expect(pot.profile.avatarColor, 3);
      expect(pot.profile.avatarImage, isNull);

      final summary = PotSummary.fromJson(json);
      expect(
        summary.appearance,
        const PotAppearance.creature(swatch: 3, shape: 'pot'),
      );
      expect(summary.avatarColor, 3);
      expect(summary.name, 'Ada');
      expect(summary.intro, 'Hi');
    });

    test('a picture reads its thumbnail as the image ID', () {
      final json = _potJson({
        'avatarColor': 1,
        'appearance': {'kind': 'image', 'image': _imageJson()},
      });
      expect(PotProfile.fromJson(json['profile']).avatarImage, 'img-t');
      expect(PotSummary.fromJson(json).avatarImage, 'img-t');
      // An older Gateway's own image ID wins.
      final legacy = _potJson({'avatarImage': 'img-legacy'});
      expect(PotProfile.fromJson(legacy['profile']).avatarImage, 'img-legacy');
    });

    test('a Gateway without appearances reads as before', () {
      final json = _potJson({'avatarColor': 4});
      final profile = PotProfile.fromJson(json['profile']);
      expect(profile.appearance, isNull);
      expect(profile.avatarColor, 4);
      expect(PotSummary.fromJson(json).appearance, isNull);
      expect(PotSummary.fromJson(json).avatarColor, 4);
    });

    test('a write sends the appearance only when there is one', () {
      const plain = PotProfile(name: 'Ada', avatarColor: 2);
      expect(plain.toJson().containsKey('appearance'), isFalse);
      const look = PotProfile(
        name: 'Ada',
        appearance: PotAppearance.randomCreature(swatch: 6, seed: 11),
      );
      expect(look.toJson(), {
        'name': 'Ada',
        'avatarColor': 1,
        'personality': '',
        'appearance': {
          'kind': 'creature',
          'swatch': 6,
          'shape': 'random',
          'seed': 11,
        },
      });
    });

    test('supportsPotAppearance needs a well-formed version 2 or later', () {
      expect(
        _withPots({
          'supported': true,
          'enabled': true,
          'version': 2,
        }).supportsPotAppearance,
        isTrue,
      );
      expect(_withPots({'version': 3}).supportsPotAppearance, isTrue);
      expect(_withPots({'version': 2.0}).supportsPotAppearance, isTrue);
      for (final feature in <Object?>[
        {'supported': true, 'enabled': true, 'version': 1},
        {'supported': true, 'enabled': true, 'version': 0},
        {'version': -1},
        {'supported': true, 'enabled': true},
        {'version': null},
        {'version': '2'},
        {'version': true},
        {'version': 2.5},
        'pots',
        <String, Object?>{},
        null,
      ]) {
        expect(
          _withPots(feature).supportsPotAppearance,
          isFalse,
          reason: '$feature',
        );
      }
      expect(
        Capabilities.fromJson({'apiVersion': 2}).supportsPotAppearance,
        isFalse,
      );
      expect(
        Capabilities.fromJson({
          'apiVersion': 2,
          'features': 'broken',
        }).supportsPotAppearance,
        isFalse,
      );
    });

    test('create sends the appearance at features.pots.version 2', () async {
      final (api, transport) = _answering({
        'pot': _potJson({
          'appearance': {'kind': 'color', 'swatch': 5},
          'avatarColor': 5,
        }),
      }, status: 201);
      await PotsApi(
        api,
        capabilities: _withPots({
          'supported': true,
          'enabled': true,
          'version': 2,
        }),
      ).create(
        _input(
          const PotProfile(
            name: 'Ada',
            avatarColor: 2,
            avatarImage: 'img-legacy',
            appearance: PotAppearance.randomCreature(swatch: 6, seed: 11),
          ),
        ),
      );
      final request = transport.requests.single;
      expect(request.method, 'POST');
      expect(request.path, '/api/pots');
      expect((request.json! as Map)['profile'], {
        'name': 'Ada',
        'avatarColor': 2,
        'personality': '',
        'avatarImage': 'img-legacy',
        'appearance': {
          'kind': 'creature',
          'swatch': 6,
          'shape': 'random',
          'seed': 11,
        },
      });
    });

    test('update sends the new appearance with the revision', () async {
      final (api, transport) = _answering({
        'pot': _potJson({
          'appearance': {'kind': 'color', 'swatch': 5},
          'avatarColor': 5,
        }),
      });
      final pot =
          await PotsApi(
            api,
            capabilities: _withPots({
              'supported': true,
              'enabled': true,
              'version': 2,
            }),
          ).update(
            'pot1',
            revision: 2,
            profile: const PotProfile(
              name: 'Ada',
              appearance: PotAppearance.color(5),
            ),
          );
      final request = transport.requests.single;
      expect(request.method, 'PATCH');
      expect(request.path, '/api/pots/pot1');
      expect(request.json, {
        'revision': 2,
        'profile': {
          'name': 'Ada',
          'avatarColor': 1,
          'personality': '',
          'appearance': {'kind': 'color', 'swatch': 5},
        },
      });
      expect(pot.profile.appearance, const PotAppearance.color(5));
      expect(pot.profile.avatarColor, 5);
    });

    test('create and update omit the appearance without version 2', () async {
      final unsupported = <String, Capabilities?>{
        'no capabilities': null,
        'no pots feature': Capabilities.fromJson({'apiVersion': 2}),
        'version 1': _withPots({
          'supported': true,
          'enabled': true,
          'version': 1,
        }),
        'missing version': _withPots({'supported': true, 'enabled': true}),
        'malformed feature': _withPots('pots'),
        'malformed version': _withPots({'version': '2'}),
        'fractional version': _withPots({'version': 2.5}),
      };
      for (final entry in unsupported.entries) {
        final (createApi, createTransport) = _answering({
          'pot': _potJson(const {}),
        }, status: 201);
        await PotsApi(
          createApi,
          capabilities: entry.value,
        ).create(_input(_legacyLook));
        final createRequest = createTransport.requests.single;
        expect(createRequest.method, 'POST', reason: entry.key);
        expect(createRequest.path, '/api/pots', reason: entry.key);
        final createBody = createRequest.json! as Map;
        expect(createBody['profile'], _legacyJson, reason: entry.key);
        expect(
          (createBody['profile']! as Map).containsKey('appearance'),
          isFalse,
          reason: entry.key,
        );

        final (updateApi, updateTransport) = _answering({
          'pot': _potJson(const {}),
        });
        await PotsApi(
          updateApi,
          capabilities: entry.value,
        ).update('pot1', revision: 2, profile: _legacyLook);
        final updateRequest = updateTransport.requests.single;
        expect(updateRequest.method, 'PATCH', reason: entry.key);
        expect(updateRequest.path, '/api/pots/pot1', reason: entry.key);
        expect(updateRequest.json, {
          'revision': 2,
          'profile': _legacyJson,
        }, reason: entry.key);
        expect(
          ((updateRequest.json! as Map)['profile']! as Map).containsKey(
            'appearance',
          ),
          isFalse,
          reason: entry.key,
        );
      }
    });

    test(
      'a refused look is the Gateways reason and a stale one a conflict',
      () async {
        final (api, _) = _answering({
          'error': {
            'code': 'invalid_input',
            'message': 'appearance.swatch must be 1 to 8 for a creature',
          },
        }, status: 400);
        await expectLater(
          PotsApi(api).update(
            'pot1',
            revision: 2,
            profile: const PotProfile(
              name: 'Ada',
              appearance: PotAppearance.creature(swatch: 9, shape: 'blob'),
            ),
          ),
          throwsA(
            isA<ApiError>()
                .having((e) => e.status, 'status', 400)
                .having(
                  (e) => e.message,
                  'message',
                  contains('swatch must be 1 to 8'),
                ),
          ),
        );
        final (stale, _) = _answering({
          'error': {'code': 'revision_conflict', 'message': 'The pot changed'},
        }, status: 409);
        await expectLater(
          PotsApi(
            stale,
          ).update('pot1', revision: 1, profile: const PotProfile(name: 'Ada')),
          throwsA(isA<ApiError>().having((e) => e.status, 'status', 409)),
        );
      },
    );
  });

  group('what outlives a pot keeps its look', () {
    test('activity snapshots the whole look and the derived colour', () {
      final entry = ActivityEntry.fromJson({
        'id': 'a1',
        'kind': 'deleted',
        'potId': null,
        'potName': 'Ada',
        'potAvatarColor': 3,
        'potAppearance': {'kind': 'creature', 'swatch': 7, 'shape': 'cat'},
        'at': 5,
      });
      expect(
        entry.potAppearance,
        const PotAppearance.creature(swatch: 7, shape: 'cat'),
      );
      expect(entry.potAvatarColor, 3);
      expect(
        ActivityEntry.fromJson({'id': 'a2', 'kind': 'x'}).potAppearance,
        isNull,
      );
    });

    test('messages, the last message and the direct thread carry it', () {
      final look = {'kind': 'color', 'swatch': 2};
      final message = ThreadMessage.fromJson({
        'id': 'm1',
        'threadId': 't1',
        'seq': 1,
        'authorKind': 'pot',
        'authorId': 'pot1',
        'authorName': 'Ada',
        'authorAppearance': look,
        'body': 'Hi',
      });
      expect(message.authorDeleted, isTrue);
      expect(message.authorAppearance, const PotAppearance.color(2));
      final live = ThreadMessage.fromJson({
        'id': 'm2',
        'threadId': 't1',
        'seq': 2,
        'authorKind': 'pot',
        'authorId': 'pot1',
        'body': 'Hi',
      });
      expect(live.authorAppearance, isNull);

      final thread = PotThread.fromJson({
        'id': 't1',
        'kind': 'direct',
        'name': 'Ada',
        'deletedPotAppearance': look,
        'lastMessage': {
          'authorKind': 'pot',
          'authorId': 'pot1',
          'authorName': 'Ada',
          'authorAppearance': look,
          'body': 'Hi\nthere',
        },
      });
      expect(thread.deletedPotAppearance, const PotAppearance.color(2));
      expect(
        thread.lastMessage?.authorAppearance,
        const PotAppearance.color(2),
      );
      expect(thread.lastMessage?.firstLine, 'Hi');
      expect(
        PotThread.fromJson({'id': 't2', 'kind': 'direct'}).deletedPotAppearance,
        isNull,
      );
    });
  });

  group('images are uploaded by role', () {
    test('no role is the avatar upload of old', () async {
      final (api, transport) = _answering({'imageId': 'img1'});
      expect(
        await ImagesApi(api).upload([1, 2, 3], contentType: 'image/png'),
        'img1',
      );
      final request = transport.requests.single;
      expect(request.method, 'POST');
      expect(request.path, '/api/images');
      expect(request.query, isEmpty);
      expect(request.bytes, [1, 2, 3]);
      expect(request.contentType, 'image/png');
    });

    test('an original and a thumbnail name their role', () async {
      final (api, transport) = _answering({'imageId': 'img2'});
      final images = ImagesApi(api);
      await images.upload([1], role: ImageRole.original);
      await images.upload([2], role: ImageRole.thumbnail);
      expect(
        [for (final r in transport.requests) r.query],
        [
          {'role': 'original'},
          {'role': 'thumbnail'},
        ],
      );
    });

    test('a refused upload is the typed error', () async {
      final (api, _) = _answering({
        'error': {
          'code': 'payload_too_large',
          'message': 'An original picture is at most 8 MiB',
        },
      }, status: 413);
      await expectLater(
        ImagesApi(api).upload([1], role: ImageRole.original),
        throwsA(isA<ApiError>().having((e) => e.status, 'status', 413)),
      );
    });
  });
}
