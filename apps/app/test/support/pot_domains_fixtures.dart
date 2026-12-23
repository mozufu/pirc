import 'package:pirc_client/pirc_client.dart';

import '../settings_pots_test.dart' show PotsSettingsFixture;
import 'harness.dart';

const domainsPath = '/api/pots/settings/command-domains';

/// The pots settings of a Gateway that keeps command domains: two entries
/// of the owner's and a few built-in hosts.
class PotDomainsFixture extends PotsSettingsFixture {
  List<String> domains = ['docs.example.com', '*.packages.example.org'];
  int domainsRevision = 3;
  int maximum = 100;
  List<String> builtIn = [
    'crates.io',
    'files.pythonhosted.org',
    'github.com',
    'index.crates.io',
    'pypi.org',
    'registry.npmjs.org',
    'static.crates.io',
  ];

  /// The machines that may not hold the current list.
  List<Map<String, Object?>> nodes = [];

  /// The next PUT is answered 400 with this code.
  String? refuse;

  /// The next PUT is answered 409 after another device added an entry.
  bool domainsConflictNext = false;

  Map<String, Object?> get document => {
    'domains': domains,
    'revision': domainsRevision,
    'builtIn': builtIn,
    'maximum': maximum,
    'nodes': nodes,
  };

  @override
  FakeGateway install([FakeGateway? gateway]) {
    final g = super.install(gateway);
    g.capabilities = capabilitiesJson(potCommandDomains: true);
    g.json['GET $domainsPath'] = (_) => document;
    g.json['PUT $domainsPath'] = put;
    return g;
  }

  Object? put(ApiRequest request) {
    final body = request.json! as Map;
    if (domainsConflictNext) {
      domainsConflictNext = false;
      domains = [...domains, 'other.example.net'];
      domainsRevision++;
      return apiError(409, 'revision_conflict');
    }
    if (refuse case final code?) {
      refuse = null;
      return apiError(400, code);
    }
    if (body['revision'] != domainsRevision) {
      return apiError(409, 'revision_conflict');
    }
    // As the Gateway does: a name is kept in lower case, without a dot at
    // the end.
    domains = [
      for (final entry in body['domains'] as List)
        (entry as String).toLowerCase().replaceFirst(RegExp(r'\.$'), ''),
    ];
    domainsRevision++;
    return document;
  }
}
