import 'package:meta/meta.dart';

import '../api_client.dart';
import '../json.dart';

/// Why a machine may not hold the current list of command domains.
enum CommandDomainNodeState {
  /// It is offline and takes the list when it reconnects.
  offline,

  /// It runs a version without the list.
  outdated,

  /// It has not confirmed the list.
  unconfirmed,
}

/// A machine that may not hold the current list.
@immutable
class CommandDomainNode {
  const CommandDomainNode(this.id, this.state);

  final String id;
  final CommandDomainNodeState state;
}

/// The domains the owner lets the shell commands of pots and their work
/// reach (`/api/pots/settings/command-domains`): one list for all pots, with
/// its own revision.
@immutable
class CommandDomains {
  const CommandDomains({
    this.domains = const [],
    required this.revision,
    this.builtIn = const [],
    this.maximum = 0,
    this.nodes = const [],
  });

  factory CommandDomains.fromJson(Object? json) {
    List<String> strings(String key) => [
      for (final item in array(field(json, key)) ?? const <Object?>[])
        if (item is String) item,
    ];
    return CommandDomains(
      domains: strings('domains'),
      revision: number(field(json, 'revision')) ?? 0,
      builtIn: strings('builtIn'),
      maximum: number(field(json, 'maximum')) ?? 0,
      nodes: [
        for (final node in array(field(json, 'nodes')) ?? const <Object?>[])
          if (str(field(node, 'id')) case final id?)
            CommandDomainNode(
              id,
              CommandDomainNodeState.values.asNameMap()[str(
                    field(node, 'reason'),
                  )] ??
                  CommandDomainNodeState.unconfirmed,
            ),
      ],
    );
  }

  /// The owner's own entries, such as `example.com` or `*.example.com`;
  /// each is reached on port 443 only.
  final List<String> domains;

  final int revision;

  /// The hosts a pot's work reaches without any entry. A pot's own commands
  /// do not reach them.
  final List<String> builtIn;

  /// How many entries the list holds at most.
  final int maximum;

  final List<CommandDomainNode> nodes;
}

class CommandDomainsApi {
  const CommandDomainsApi(this.api);

  static const path = '/api/pots/settings/command-domains';

  final ApiClient api;

  Future<CommandDomains> get() async =>
      CommandDomains.fromJson(await api.get(path));

  /// Replaces the list. A stale [revision] is answered 409
  /// `revision_conflict`; an entry that is refused, 400 with a `domain_*`
  /// code.
  Future<CommandDomains> set(
    List<String> domains, {
    required int revision,
  }) async => CommandDomains.fromJson(
    await api.put(path, {'domains': domains, 'revision': revision}),
  );
}
