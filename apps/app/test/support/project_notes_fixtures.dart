import 'harness.dart';

const projectPath = '/api/memory/projects/n1/0123456789abcdef';
const projectLocation = '/settings/memory/n1/0123456789abcdef?name=pirc';

/// A Gateway with one repository's notes, in [state].
class ProjectNotesFixture {
  ProjectNotesFixture({this.state = 'active', this.shared = false});

  String state;

  /// Whether other people have notes in the repository too.
  bool shared;

  FakeGateway install({bool offered = true}) {
    final gateway = FakeGateway(
      capabilities: capabilitiesJson(projectMemory: offered),
    );
    gateway.json['GET /api/memory'] = (_) => {
      'proposals': <Object?>[],
      'user': <Object?>[],
      'notes': <Object?>[],
      'removed': <Object?>[],
    };
    gateway.json['GET /api/memory/projects'] = (_) => {
      'projects': [
        {
          'nodeId': 'n1',
          'ledgerKey': '0123456789abcdef',
          'name': 'pirc on laptop',
          'notes': 2,
          'online': state != 'node_offline',
        },
      ],
    };
    gateway.json['GET $projectPath'] = (_) => {
      'state': state,
      'shared': shared,
      'total': 2,
      'omitted': state == 'active' ? 12 : 0,
      'cursor': null,
      'notes': [
        {
          'id': 'a1',
          'content': 'Repository state is kept in SQLite.',
          'replaced': false,
        },
        {'id': 'a2', 'content': 'Deploys run on Fridays.', 'replaced': true},
      ],
      'skipped': [
        if (state == 'active') {'reason': 'too_large'},
      ],
    };
    for (final action in ['forget', 'clear', 'restore']) {
      gateway.json['POST $projectPath/$action'] = (_) => {'done': true};
    }
    return gateway;
  }
}
