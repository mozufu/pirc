import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

(ApiClient, FakeTransport) _answering(Object? json) {
  final transport = FakeTransport(onSend: (_) async => reply(200, json));
  return (ApiClient(transport), transport);
}

void main() {
  test('features.customColors tells whether any colour can be sent', () {
    bool supported(Object? feature) => Capabilities.fromJson({
      'apiVersion': 2,
      'features': {'customColors': feature},
    }).supportsCustomColors;
    expect(supported(null), isFalse);
    expect(
      supported({'supported': true, 'enabled': true, 'version': 1}),
      isTrue,
    );
    expect(
      supported({'supported': true, 'enabled': false, 'version': 1}),
      isFalse,
    );
  });

  test('a pot keeps its own colour through a read and a write', () {
    for (final json in [
      {
        'kind': 'creature',
        'swatch': 3,
        'customColor': '#12AB9F',
        'shape': 'cloud',
      },
      {
        'kind': 'creature',
        'swatch': 3,
        'customColor': '#12AB9F',
        'shape': 'random',
        'seed': 9,
      },
      {'kind': 'color', 'swatch': 2, 'customColor': '#12AB9F'},
    ]) {
      expect(PotAppearance.fromJson(json)!.toJson(), json);
    }
    expect(
      const PotAppearance.color(2, customColor: '#12AB9F'),
      isNot(const PotAppearance.color(2)),
    );
    expect(
      const PotAppearance.color(2).toJson(),
      isNot(contains('customColor')),
      reason: 'an older Gateway is not sent the field',
    );
  });

  test('the user has an own colour beside the nearest given one', () async {
    final profile = {
      'displayName': 'Ice',
      'avatarColor': 3,
      'avatarCustomColor': '#12AB9F',
      'revision': 2,
    };
    final (api, transport) = _answering({'profile': profile});
    final me = MeApi(api);
    expect((await me.read()).avatarCustomColor, '#12AB9F');
    await me.update(revision: 1, avatarColor: 3, avatarCustomColor: '#12AB9F');
    expect(transport.requests.last.json, {
      'revision': 1,
      'avatarColor': 3,
      'avatarCustomColor': '#12AB9F',
    });
    await me.update(revision: 2, avatarColor: 4);
    expect(transport.requests.last.json, {'revision': 2, 'avatarColor': 4});
  });

  test('a group has an own colour beside the nearest given one', () async {
    final (api, transport) = _answering({
      'thread': {
        'id': 't1',
        'kind': 'group',
        'name': 'Painters',
        'avatarColor': 3,
        'avatarCustomColor': '#12AB9F',
        'revision': 2,
      },
    });
    final threads = ThreadsApi(api);
    final made = await threads.createGroup(
      name: 'Painters',
      hostPotId: 'p1',
      memberPotIds: const ['p1', 'p2'],
      avatarColor: 3,
      avatarCustomColor: '#12AB9F',
    );
    expect(made.avatarCustomColor, '#12AB9F');
    expect(
      (transport.requests.last.json! as Map)['avatarCustomColor'],
      '#12AB9F',
    );
    await threads.update('t1', revision: 2, avatarColor: 4);
    expect(transport.requests.last.json, {'revision': 2, 'avatarColor': 4});
  });
}
