import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/app.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/hints.dart' show appHintKinds;
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/connection/told_connection.dart';
import 'package:pirc_app/src/platform/app_icon.dart';
import 'package:pirc_app/src/platform/refresh_rate.dart';
import 'package:pirc_app/src/platform/files.dart';
import 'package:pirc_app/src/platform/links.dart';
import 'package:pirc_app/src/platform/media.dart';
import 'package:pirc_app/src/platform/network_hint.dart';
import 'package:pirc_app/src/platform/notifications.dart';
import 'package:pirc_app/src/platform/push.dart';
import 'package:pirc_app/src/platform/scanner.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A JSON reply.
ApiResponse reply(int status, [Object? json]) => ApiResponse(
  status,
  json == null ? const [] : utf8.encode(jsonEncode(json)),
);

ApiResponse apiError(int status, String code, [String message = 'm']) =>
    reply(status, {
      'error': {'code': code, 'message': message},
    });

Map<String, Object?> capabilitiesJson({
  int apiVersion = 2,
  bool environmentSwitching = true,

  /// The Gateway lists the nodes that went offline (`features.offlineNodes`).
  bool offlineNodes = false,

  /// The Gateway runs verification checks (`features.runChecks`, version 1).
  bool runChecks = false,

  /// The Gateway keeps the owner's agent preferences
  /// (`features.agentPreferences`, version 1).
  bool agentPreferences = false,

  /// The Gateway also keeps the share of the context window to compact at
  /// (`features.agentPreferences`, version 2).
  bool compactionPercent = false,

  /// The Gateway also keeps each user's language of replies
  /// (`features.agentPreferences`, version 3).
  bool replyLanguage = false,

  /// A pot has a length for its answers (`features.potAnswerLength`).
  bool potAnswerLength = false,

  /// Both of a pot's limits may be turned off (`features.potNoLimits`).
  bool potNoLimits = false,

  /// `features.pairing.clientAddress`: whether each device's address reaches
  /// the Gateway. Null sends no `pairing` entry, as an older Gateway.
  bool? pairingClientAddress,

  /// Creating a pot or a group takes a form's creation ID
  /// (`features.potCreationId`).
  bool potCreationId = false,

  /// Pots, groups and the user may have any colour
  /// (`features.customColors`, version 1).
  bool customColors = false,

  /// The Gateway shows the folders of a host (`features.hostFolders`,
  /// version 1).
  bool hostFolders = false,

  /// What is deleted stays in the trash for a time (`features.trash`,
  /// version 1).
  bool trash = false,
  bool workspaceRemoval = false,

  /// Files of Work travel in pieces and can be saved (`features.largeFiles`,
  /// version 1), up to this many bytes. Null leaves the feature out.
  int? largeFiles,

  /// Messages of Chat carry files (`features.chatFiles`, version 1).
  bool chatFiles = false,

  /// Every file is listed in Settings (`features.filesPage`, version 1).
  bool filesPage = false,

  /// The Gateway keeps command domains (`features.potCommandDomains`,
  /// version 1).
  bool potCommandDomains = false,

  /// The Gateway has Claude Code conversations (`features.claudeCode`,
  /// version 1); the switch itself is `GET /api/claude-code`.
  bool claudeCode = false,

  /// The Gateway has Antigravity conversations (`features.antigravity`,
  /// version 1); the switch itself is `GET /api/antigravity`.
  bool antigravity = false,

  /// The Gateway lists its waiting confirmations
  /// (`features.pendingProposals`, version 1).
  bool pendingProposals = false,

  /// The Gateway can go on without a missing transcript
  /// (`features.transcriptRecovery`, version 1).
  bool transcriptRecovery = false,

  /// The Gateway serves the notes of each repository
  /// (`features.projectMemory`, version 1).
  bool projectMemory = false,

  /// A provider takes `noEndEvent` (`features.providerNoEndEvent`).
  bool providerNoEndEvent = false,

  /// A provider takes a price on each model (`features.providerModelPrices`).
  bool providerModelPrices = false,

  /// Usage is asked for in the device's offset (`features.usageZoneOffset`).
  bool usageZoneOffset = false,

  /// The Gateway sends keepalives on its event sockets
  /// (`features.socketKeepalive`, version 1).
  bool socketKeepalive = false,

  /// `null` leaves the field out, as a Gateway older than it does.
  Set<String>? hintKinds = appHintKinds,
}) => {
  'apiVersion': apiVersion,
  'server': {'version': '2.0.0-test'},
  'account': {'user': 'ana'},
  if (hintKinds != null) 'hintKinds': hintKinds.toList(),
  'features': {
    'queueActions': {'supported': true, 'enabled': true, 'version': 1},
    'firstSend': {
      'supported': true,
      'enabled': true,
      'version': 2,
      'attachmentRetentionDays': 7,
    },
    'pots': {'supported': true, 'enabled': true, 'version': 1},
    if (largeFiles != null)
      'largeFiles': {
        'supported': true,
        'enabled': true,
        'version': 1,
        'maxBytes': largeFiles,
        'pieceBytes': 1024 * 1024,
        'folderMaxBytes': 1024 * 1024 * 1024,
      },
    if (chatFiles)
      'chatFiles': {
        'supported': true,
        'enabled': true,
        'version': 1,
        'maxBytes': 100 * 1024 * 1024,
        'pieceBytes': 1024 * 1024,
        'maxFiles': 16,
      },
    if (filesPage)
      'filesPage': {
        'supported': true,
        'enabled': true,
        'version': 1,
        'minBytes': 1024 * 1024 * 1024,
        'maxBytes': 1024 * 1024 * 1024 * 1024,
      },
    if (potAnswerLength)
      'potAnswerLength': {'supported': true, 'enabled': true, 'version': 1},
    if (agentPreferences || compactionPercent || replyLanguage)
      'agentPreferences': {
        'supported': true,
        'enabled': true,
        'version': replyLanguage
            ? 3
            : compactionPercent
            ? 2
            : 1,
      },
    if (claudeCode)
      'claudeCode': {'supported': true, 'enabled': false, 'version': 1},
    if (antigravity)
      'antigravity': {'supported': true, 'enabled': false, 'version': 1},
    if (pendingProposals)
      'pendingProposals': {'supported': true, 'enabled': true, 'version': 1},
    if (transcriptRecovery)
      'transcriptRecovery': {'supported': true, 'enabled': true, 'version': 1},
    if (socketKeepalive)
      'socketKeepalive': {'supported': true, 'enabled': true, 'version': 1},
    'environmentSwitching': {
      'supported': true,
      'enabled': environmentSwitching,
      'version': 1,
    },
    if (offlineNodes)
      'offlineNodes': {'supported': true, 'enabled': true, 'version': 1},
    if (runChecks)
      'runChecks': {'supported': true, 'enabled': true, 'version': 1},
    if (usageZoneOffset)
      'usageZoneOffset': {'supported': true, 'enabled': true, 'version': 1},
    if (providerModelPrices)
      'providerModelPrices': {'supported': true, 'enabled': true, 'version': 1},
    if (providerNoEndEvent)
      'providerNoEndEvent': {'supported': true, 'enabled': true, 'version': 1},
    if (potNoLimits)
      'potNoLimits': {'supported': true, 'enabled': true, 'version': 1},
    if (pairingClientAddress != null)
      'pairing': {
        'supported': true,
        'enabled': true,
        'version': 1,
        'clientAddress': pairingClientAddress,
      },
    if (potCommandDomains)
      'potCommandDomains': {'supported': true, 'enabled': true, 'version': 1},
    if (customColors)
      'customColors': {'supported': true, 'enabled': true, 'version': 1},
    if (hostFolders)
      'hostFolders': {'supported': true, 'enabled': true, 'version': 1},
    if (trash) 'trash': {'supported': true, 'enabled': true, 'version': 1},
    if (workspaceRemoval)
      'workspaceRemoval': {'supported': true, 'enabled': true, 'version': 1},
    if (potCreationId)
      'potCreationId': {'supported': true, 'enabled': true, 'version': 1},
    if (projectMemory)
      'projectMemory': {'supported': true, 'enabled': true, 'version': 1},
  },
};

class FakeEventSocket implements EventSocket {
  FakeEventSocket(this.target);

  final Uri target;
  final _controller = StreamController<Object?>();
  int? _closeCode;
  bool closedByClient = false;
  final sent = <Object?>[];

  void push(Object? frame) => _controller.add(frame);

  void serverClose(int code) {
    _closeCode = code;
    unawaited(_controller.close());
  }

  @override
  Stream<Object?> get messages => _controller.stream;

  @override
  int? get closeCode => _closeCode;

  @override
  String? get closeReason => null;

  @override
  void send(Object? message) => sent.add(message);

  @override
  Future<void> close([int? code, String? reason]) async {
    closedByClient = true;
    _closeCode ??= code ?? 1005;
    if (!_controller.isClosed) await _controller.close();
  }
}

typedef Route = FutureOr<ApiResponse?> Function(ApiRequest request);

/// A Gateway for widget tests: answers by method and path, records every
/// request and opens [FakeEventSocket]s.
class FakeGateway {
  FakeGateway({Map<String, Object?>? capabilities})
    : capabilities = capabilities ?? capabilitiesJson();

  Map<String, Object?> capabilities;

  /// `"GET /api/sessions"` → reply. Checked before [routes].
  final Map<String, Object? Function(ApiRequest request)> json = {};

  /// Fallback handlers, in order; the first non-null reply wins.
  final List<Route> routes = [];

  final requests = <ApiRequest>[];
  final sockets = <FakeEventSocket>[];
  final configs = <TransportConfig>[];
  final tokens = <TokenStore?>[];

  /// When set, connects fail with it.
  Object? connectError;

  /// While set, a connect does not answer until it completes.
  Completer<void>? connectGate;

  /// Socket paths whose connects fail with the given error.
  final connectErrors = <String, Object>{};

  /// When set, every request fails with it.
  Object? sendError;

  Iterable<ApiRequest> sent(String method, String path) => requests.where(
    (request) => request.method == method && request.path == path,
  );

  FakeEventSocket? socket(String path) {
    for (final socket in sockets.reversed) {
      if (socket.target.path == path) return socket;
    }
    return null;
  }

  Transport transport(TransportConfig config, TokenStore? tokens) {
    configs.add(config);
    this.tokens.add(tokens);
    return _Transport(this, config);
  }

  Future<ApiResponse> answer(ApiRequest request) async {
    requests.add(request);
    if (sendError != null) throw sendError!;
    if (request.method == 'GET' && request.path == '/api/capabilities') {
      return reply(200, capabilities);
    }
    final handler = json['${request.method} ${request.path}'];
    if (handler != null) {
      final value = handler(request);
      return value is ApiResponse ? value : reply(200, value);
    }
    for (final route in routes) {
      final value = await route(request);
      if (value != null) return value;
    }
    return apiError(404, 'not_found', '${request.method} ${request.path}');
  }
}

class _Transport implements Transport {
  _Transport(this.gateway, this.config);

  final FakeGateway gateway;
  @override
  final TransportConfig config;

  @override
  Future<ApiResponse> send(ApiRequest request) => gateway.answer(request);

  @override
  Future<EventSocket> connectEvents(Uri target) async {
    if (gateway.connectError != null) throw gateway.connectError!;
    final refused = gateway.connectErrors[target.path];
    if (refused != null) throw refused;
    final socket = FakeEventSocket(target);
    gateway.sockets.add(socket);
    await gateway.connectGate?.future;
    return socket;
  }

  @override
  void close() {}
}

/// What the device says about its network, by hand. Online until [set] says
/// otherwise.
class FakeNetworkHint implements NetworkHint {
  FakeNetworkHint({this.online = true});

  bool online;
  final _changes = StreamController<bool>.broadcast();

  void set(bool value) {
    online = value;
    _changes.add(value);
  }

  @override
  Future<bool> current() async => online;

  @override
  Stream<bool> get changes => _changes.stream;
}

/// Saved state for [pumpApp].
class Saved {
  Saved({Map<String, Object>? prefs, Map<String, String>? secrets})
    : prefs = prefs ?? {PrefKeys.gatewayUrl: 'https://gateway.test/'},
      secrets = MemorySecretStore(secrets ?? {deviceTokenKey: 'device-token'});

  /// Nothing saved: the device is not paired, but the first-run welcome was
  /// already seen, so the app opens the pairing page directly.
  Saved.unpaired()
    : prefs = {PrefKeys.firstRunSeen: true},
      secrets = MemorySecretStore();

  /// A clean native install: no pairing, no local data and no first-run
  /// marker, so the welcome gate runs.
  Saved.fresh() : prefs = {}, secrets = MemorySecretStore();

  final Map<String, Object> prefs;
  final MemorySecretStore secrets;
}

final _containers = <ProviderContainer>[];

/// Unmounts the app and disposes its providers, so their timers (lease
/// heartbeats, socket backoff) stop before the test ends.
Future<void> disposeApp(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  for (final container in _containers) {
    container.dispose();
  }
  _containers.clear();
  await tester.pump();
}

/// Serves pairing on [gateway]: a request the browser has approved, whose
/// code is `123456` and whose claim gives [token].
void servePairing(FakeGateway gateway, {String token = 'new-token'}) {
  final now = DateTime.now();
  final expiresAt = now.add(const Duration(minutes: 10)).millisecondsSinceEpoch;
  final serverNow = now.millisecondsSinceEpoch;
  gateway.json['POST /api/pairing/requests'] = (_) => reply(201, {
    'id': 'p1',
    'expiresAt': expiresAt,
    'serverNow': serverNow,
    'approvePath': '/?pair=p1',
  });
  gateway.json['POST /api/pairing/requests/p1/claim'] = (request) =>
      (request.json! as Map)['code'] == '123456'
      ? reply(200, {
          'device': {'id': 'd1', 'name': 'Phone'},
          'token': token,
        })
      : reply(202, {
          'status': 'approved',
          'expiresAt': expiresAt,
          'serverNow': serverNow,
        });
}

/// From the pairing page's first screen, without a scanner, to the press of
/// Pair with the code. The caller pumps from there: the token is saved and
/// the app connects with it.
Future<void> pairDevice(
  WidgetTester tester,
  FakeGateway gateway, {
  String token = 'new-token',
}) async {
  servePairing(gateway, token: token);
  await tester.enterText(
    find.byKey(const Key('pairing-v2-address')),
    'https://gateway.test',
  );
  await tester.ensureVisible(find.byKey(const Key('pairing-v2-start')));
  await tester.tap(find.byKey(const Key('pairing-v2-start')));
  // Bounded: the avatar of a waiting request keeps moving with full motion.
  final code = find.byKey(const Key('pairing-v2-code'));
  for (var i = 0; i < 40 && code.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  await tester.ensureVisible(code);
  await tester.enterText(code, '123456');
  await tester.ensureVisible(find.byKey(const Key('pairing-v2-claim')));
  await tester.pump();
  await tester.tap(find.byKey(const Key('pairing-v2-claim')));
}

/// A widget test that disposes the app at its end ([disposeApp]).
void appTest(
  String description,
  Future<void> Function(WidgetTester tester) body, {
  Object? tags,
  bool? skip,
  TestVariant<Object?> variant = const DefaultTestVariant(),
}) => testWidgets(
  description,
  (tester) async {
    await body(tester);
    await disposeApp(tester);
  },
  tags: tags,
  skip: skip,
  variant: variant,
);

/// Pumps the whole app at [width] against [gateway]. [webOrigin] is the Web
/// build's page origin. [reduceMotion] asks
/// for less motion, as the system setting does. [platformSecrets] keeps the
/// platform's secret store instead of [Saved.secrets]. [media] stands in for
/// the Android media channel ([FakeMediaPlayers]); without it the app has no
/// in-app player, as on Web and macOS. [scanner] and [links] stand in for
/// the scanner and links channels; without them the app has neither, as on
/// Web and macOS. [push] and [notifications] stand in for the push and
/// notifications channels (Android), likewise, and [files] for the files
/// channel (without it the app uses `file_selector` and `share_plus`), and
/// [appIcon] for the app icon channel (without it the app cannot switch its
/// icon and Settings does not offer the choice, as on Web), and [refreshRate]
/// likewise for the refresh rate channel (Android).
Future<ProviderContainer> pumpApp(
  WidgetTester tester, {
  required FakeGateway gateway,
  double width = 1300,
  double height = 900,
  String? location,
  Saved? saved,
  bool web = false,
  Uri? webOrigin,
  List overrides = const [],
  Duration openingPatience = Duration.zero,
  bool settle = true,
  bool reduceMotion = false,
  bool platformSecrets = false,
  MediaPlayers? media,
  Scanner? scanner,
  AppLinks? links,
  PushPlatform? push,
  NotificationsPlatform? notifications,
  FilesPlatform? files,
  AppIconPlatform? appIcon,
  RefreshRatePlatform? refreshRate,
  FakeNetworkHint? network,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
  if (reduceMotion) {
    // Endless motion (a working pot's pulsing dots) stops, so the app
    // settles.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  final state = saved ?? Saved();
  SharedPreferences.setMockInitialValues(state.prefs);
  final preferences = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    retry: noRetry,
    overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      if (!platformSecrets)
        secretStoreProvider.overrideWithValue(state.secrets),
      transportFactoryProvider.overrideWithValue(gateway.transport),
      isWebProvider.overrideWithValue(web),
      mediaPlayersProvider.overrideWithValue(media),
      scannerProvider.overrideWithValue(scanner),
      appLinksProvider.overrideWithValue(links),
      pushPlatformProvider.overrideWithValue(push),
      notificationsPlatformProvider.overrideWithValue(notifications),
      filesPlatformProvider.overrideWithValue(files),
      appIconPlatformProvider.overrideWithValue(appIcon),
      refreshRatePlatformProvider.overrideWithValue(refreshRate),
      networkHintProvider.overrideWithValue(network ?? FakeNetworkHint()),
      webOriginProvider.overrideWithValue(
        webOrigin ?? Uri.parse('https://gateway.test/'),
      ),
      if (location != null) initialLocationProvider.overrideWithValue(location),
      // Told at once at the start, unless the test is about that wait.
      connectionPatienceProvider.overrideWithValue((
        opening: openingPatience,
        open: const Duration(seconds: 3),
      )),
      ...overrides.cast(),
    ],
  );
  _containers.add(container);
  addTearDown(() {
    if (_containers.remove(container)) container.dispose();
  });
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const PircApp()),
  );
  if (settle) await tester.pumpAndSettle();
  return container;
}

/// The tile of the attachment named [name] that is waiting to be sent: a file
/// card or a picture, found through its remove button.
Finder attachmentTile(String name) => find.ancestor(
  of: find.byTooltip('Remove $name'),
  matching: find.byWidgetPredicate((w) {
    final key = w.key;
    return key is ValueKey<String> &&
        key.value.startsWith('attachment-') &&
        !key.value.startsWith('attachment-remove-');
  }),
);
