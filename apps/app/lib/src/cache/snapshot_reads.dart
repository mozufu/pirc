import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pirc_client/pirc_client.dart';

import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/storage.dart';
import '../diagnostics/diagnostics.dart';
import '../format.dart' show clockProvider;
import '../settings/settings_widgets.dart' show appVersion;
import 'snapshot_backend.dart';
import 'snapshot_store.dart';

// Saved answers of the Gateway (plans/client.md, "Cached first paint"). A list
// that reads through [snapshotRead] shows its last good answer at once, while
// the connection is still coming up, and the answer of the Gateway replaces it
// in place. A saved answer is only ever shown: every action reads what it acts
// on again (the sheets and forms read their item, the Gateway checks the
// version), and the places that would offer a deadline or a single-use button
// on saved data are switched off until the answer arrives.

/// The preference holding the Gateway and account the saved answers belong to,
/// so a start can show them before the first connection says who the user is.
/// Holds no secret.
const snapshotIdentityKey = 'snapshotIdentity';

/// The persistent backend, opened by `main` before the first frame; `null`
/// keeps the snapshots in memory (tests, and a browser without IndexedDB).
final persistentSnapshotBackendProvider = Provider<SnapshotBackend?>(
  (ref) => null,
);

/// Opens the persistent backend of this platform for `main`.
Future<SnapshotBackend?> openSnapshotBackend() =>
    openPersistentSnapshotBackend();

/// Whether the Web build keeps nothing on this device ("This is a shared
/// computer"). Native builds always keep their snapshots.
final sharedComputerProvider = NotifierProvider<SharedComputerNotifier, bool>(
  SharedComputerNotifier.new,
);

class SharedComputerNotifier extends Notifier<bool> {
  @override
  bool build() {
    final shared =
        ref.read(isWebProvider) &&
        ref.read(sharedPreferencesProvider).getBool(PrefKeys.sharedComputer) ==
            true;
    if (shared) purgeStoredDrafts(ref.read(sharedPreferencesProvider));
    return shared;
  }

  void select(bool value) {
    if (!ref.read(isWebProvider)) return;
    final prefs = ref.read(sharedPreferencesProvider);
    if (value) purgeStoredDrafts(prefs);
    state = value;
    prefs.setBool(PrefKeys.sharedComputer, value);
  }

  /// Takes over what another tab chose.
  void follow() {
    if (!ref.read(isWebProvider)) return;
    final prefs = ref.read(sharedPreferencesProvider);
    final shared = prefs.getBool(PrefKeys.sharedComputer) == true;
    if (shared) purgeStoredDrafts(prefs);
    state = shared;
  }
}

/// The last store that used a persistent backend. The next user of the backend
/// waits for it, so a deletion comes after everything it wrote.
final _lastStore = Expando<SnapshotStore>('snapshot store');

/// The store of saved answers. On a shared computer it lives in memory only,
/// and what an earlier visit left on the device is deleted.
final snapshotStoreProvider = Provider<SnapshotStore>((ref) {
  final shared = ref.watch(sharedComputerProvider);
  final persistent = ref.watch(persistentSnapshotBackendProvider);
  final clock = ref.watch(clockProvider);
  final SnapshotStore store;
  if (shared || persistent == null) {
    store = SnapshotStore.memory(appVersion: appVersion, clock: clock);
    if (shared && persistent != null) {
      final written = _lastStore[persistent]?.close() ?? Future<void>.value();
      unawaited(
        written
            .then((_) => persistent.clear())
            .then((_) => _erased(ref))
            .catchError((Object _) {}),
      );
    }
  } else {
    store = SnapshotStore(persistent, appVersion: appVersion, clock: clock);
    _lastStore[persistent] = store;
    if (_prefsOf(ref)?.getBool(PrefKeys.eraseSnapshots) == true) {
      // The app stopped while it deleted the answers of a sign-in that ended.
      unawaited(store.clearAll().then((_) => _erased(ref)));
    }
  }
  ref.onDispose(store.close);
  return store;
});

void _erased(Ref ref) {
  if (ref.mounted) _prefsOf(ref)?.remove(PrefKeys.eraseSnapshots);
}

/// The preferences, or none in a container that has not loaded them (a unit
/// test of a provider): nothing is remembered then.
SharedPreferences? _prefsOf(Ref ref) {
  try {
    return ref.read(sharedPreferencesProvider);
  } catch (_) {
    // Riverpod wraps the provider's own UnimplementedError.
    return null;
  }
}

/// The Gateway and account the app last connected to: what a saved answer is
/// filed under. Restored from the preferences at start; set by every
/// connection, and cleared when the sign-in or pairing ends.
final snapshotIdentityProvider =
    NotifierProvider<SnapshotIdentity, SnapshotScope?>(SnapshotIdentity.new);

class SnapshotIdentity extends Notifier<SnapshotScope?> {
  SharedPreferences? get _prefs => _prefsOf(ref);

  @override
  SnapshotScope? build() {
    // A shared computer keeps nothing on the device, not even whose lists
    // these were.
    ref.listen(sharedComputerProvider, (_, shared) {
      final scope = state;
      if (shared) {
        _prefs?.remove(snapshotIdentityKey);
      } else if (scope != null) {
        // Kept again from now on: the end of the sign-in has to know whose
        // answers to delete, also after the page was loaded again.
        unawaited(_remember(scope));
      }
    });
    if (ref.read(sharedComputerProvider)) return null;
    return _saved();
  }

  Future<void> _remember(SnapshotScope scope) async {
    await _prefs?.setString(
      snapshotIdentityKey,
      jsonEncode({'gateway': scope.gateway, 'account': scope.account}),
    );
  }

  SnapshotScope? _saved() {
    final saved = _prefs?.getString(snapshotIdentityKey);
    if (saved == null) return null;
    try {
      final json = jsonDecode(saved);
      if (json is Map && json['gateway'] is String) {
        return SnapshotScope(
          gateway: json['gateway'] as String,
          account: json['account'] is String ? json['account'] as String : '',
        );
      }
    } on FormatException {
      // Unreadable: treated as none.
    }
    return null;
  }

  /// A connection to [scope] was made. What any other account or Gateway had
  /// saved is dropped; its drafts are put aside.
  Future<void> connected(SnapshotScope scope) async {
    final previous = state;
    if (previous == scope) return;
    final store = ref.read(snapshotStoreProvider);
    if (previous != null) {
      if (ref.read(isWebProvider)) {
        purgeStoredDrafts(ref.read(sharedPreferencesProvider));
      }
      // Another account or Gateway: the diagnostic record goes too.
      unawaited(ref.read(diagnosticsProvider).clear());
    }
    final prefs = _prefs;
    final shared = ref.read(sharedComputerProvider);
    if (prefs != null && !shared) {
      switchStoredDrafts(prefs, SnapshotStore.owner(scope));
    }
    unawaited(store.keepOnly(scope));
    state = scope;
    if (!shared) await _remember(scope);
  }

  /// Another tab of this browser signed out, or signed in as someone else:
  /// this tab stops keeping the previous account's answers.
  Future<void> follow() async {
    final previous = state;
    if (previous == null) return;
    final now = _saved();
    if (now == previous) return;
    final store = ref.read(snapshotStoreProvider);
    state = null;
    if (now == null) {
      final prefs = _prefs;
      if (prefs != null) purgeStoredDrafts(prefs);
      await store.clearGateway(previous.gateway);
    } else {
      await store.clearScope(previous);
    }
  }

  /// The sign-in or pairing ended (sign-out, unpair, a refused token): what
  /// was saved for that Gateway goes, and so does the identity.
  Future<void> ended() async {
    // The diagnostic record goes with the saved content.
    unawaited(ref.read(diagnosticsProvider).clear());
    final previous = state;
    final prefs = _prefs;
    if (prefs != null && ref.read(isWebProvider)) {
      purgeStoredDrafts(prefs);
    }
    state = null;
    if (previous == null) {
      await prefs?.remove(snapshotIdentityKey);
      return;
    }
    final store = ref.read(snapshotStoreProvider);
    // Noted first, so that a start after an interrupted deletion finishes it.
    await prefs?.setBool(PrefKeys.eraseSnapshots, true);
    await prefs?.remove(snapshotIdentityKey);
    await store.clearGateway(previous.gateway);
    await prefs?.remove(PrefKeys.eraseSnapshots);
  }
}

/// Which saved answers are on screen now, and when each was saved. A key is
/// here from the moment its list shows a saved answer until the Gateway's own
/// answer replaces it.
final snapshotMarksProvider =
    NotifierProvider<SnapshotMarks, Map<String, DateTime>>(SnapshotMarks.new);

class SnapshotMarks extends Notifier<Map<String, DateTime>> {
  @override
  Map<String, DateTime> build() => const {};

  void cached(String key, DateTime savedAt) {
    if (state[key] == savedAt) return;
    state = {...state, key: savedAt};
  }

  void fresh(String key) {
    if (!state.containsKey(key)) return;
    state = {...state}..remove(key);
  }

  /// Forgets [keys], whose lists went away.
  void dropAll(Iterable<String> keys) {
    if (!ref.mounted || !keys.any(state.containsKey)) return;
    state = {...state}..removeWhere((key, _) => keys.contains(key));
  }
}

/// Whether the content behind [key] is a saved answer the Gateway has not
/// confirmed yet.
final snapshotStaleProvider = Provider.family<bool, String>(
  (ref, key) => ref.watch(
    snapshotMarksProvider.select((marks) => marks.containsKey(key)),
  ),
);

/// Whether any of [keys] is still a saved answer.
final snapshotAnyStaleProvider = Provider.family<bool, List<String>>(
  (ref, keys) => ref.watch(
    snapshotMarksProvider.select((marks) => keys.any(marks.containsKey)),
  ),
);

/// When the oldest saved answer on screen was saved; null when every list
/// shows the Gateway's own answer.
final savedContentTimeProvider = Provider<DateTime?>((ref) {
  final marks = ref.watch(snapshotMarksProvider);
  if (marks.isEmpty) return null;
  return marks.values.reduce((a, b) => a.isBefore(b) ? a : b);
});

/// The capability answer the last connection saved, for a start that has
/// none yet.
final savedCapabilitiesProvider = FutureProvider<Capabilities?>((ref) async {
  if (ref.watch(snapshotIdentityProvider) == null) return null;
  return readSaved(
    ref,
    SnapshotKeys.capabilities,
    (api) => api.capabilities(),
    mark: false,
  );
});

/// The Gateway's capabilities: the connection's own, else the saved ones.
final knownCapabilitiesProvider = Provider<Capabilities?>(
  (ref) =>
      ref.watch(
        connectionProvider.select((status) => status.connection?.capabilities),
      ) ??
      ref.watch(savedCapabilitiesProvider).value,
);

/// The keys the Work list shows (its rows come from all of them).
const workListKeys = [
  SnapshotKeys.sessions,
  SnapshotKeys.workspaces,
  SnapshotKeys.potWorks,
  SnapshotKeys.pendingApprovals,
  SnapshotKeys.pendingEffectApprovals,
];

/// The names the lists are saved under.
abstract final class SnapshotKeys {
  static const threads = 'threads';
  static const pots = 'pots';
  static const nodes = 'nodes';
  static const workspaces = 'workspaces';
  static const sessions = 'sessions';
  static const potWorks = 'pot-works';
  static const pendingApprovals = 'approvals-pending';
  static const pendingEffectApprovals = 'effect-approvals-pending';
  static const notifications = 'notifications';
  static const capabilities = 'capabilities';
  static String thread(String chatKey) => 'thread:$chatKey';
  static String image(String id) => 'image:$id';
  static String activity(String? potId, List<String> kinds) =>
      'activity:${potId ?? ''}:${kinds.join(',')}';
  static String calendar(int from, int to, String zone) =>
      'calendar:$zone:$from:$to';
}

/// How many conversations keep their newest page.
const savedThreadCount = 20;

/// How many activity feeds (by pot and filter) stay saved.
const savedActivityFeeds = 6;

/// How many calendar ranges stay saved.
const savedCalendarRanges = 6;

/// The most a saved picture may take; a bigger one is fetched each time.
const _savedImageMax = 1024 * 1024;

/// Records the answers of the Gateway to the GET requests it sees, so they can
/// be saved and later answered again by a [ReplayTransport].
class RecordingTransport implements Transport {
  RecordingTransport(this.inner);

  final Transport inner;

  /// Each answer by the name of its request, as the JSON it is saved as.
  final _reads = <String, List<int>>{};
  var _recordable = true;

  /// Whether every read of this recording can be saved (none was too big or
  /// not a plain answer).
  bool get complete => _recordable && _reads.isNotEmpty;

  /// What was seen, as the JSON a [ReplayTransport] takes. A JSON answer goes
  /// in as it arrived, without being read and written again.
  EncodedSnapshot toSnapshot() {
    final out = BytesBuilder(copy: false)..add(utf8.encode('{"reads":{'));
    var first = true;
    for (final MapEntry(:key, :value) in _reads.entries) {
      out
        ..add(utf8.encode('${first ? '' : ','}${jsonEncode(key)}:'))
        ..add(value);
      first = false;
    }
    out.add(utf8.encode('}}'));
    return EncodedSnapshot(out.takeBytes());
  }

  @override
  TransportConfig get config => inner.config;

  @override
  Future<ApiResponse> send(ApiRequest request) async {
    final response = await inner.send(request);
    if (request.method == 'GET' && response.ok) {
      final key = readKey(request);
      final type = response.headers['content-type'] ?? '';
      if (type.contains('json') || response.body.isEmpty) {
        _reads[key] = _jsonAnswer(response.body);
      } else if (response.body.length <= _savedImageMax) {
        _reads[key] = utf8.encode(
          jsonEncode({'type': type, 'bytes': base64Encode(response.body)}),
        );
      } else {
        _recordable = false;
      }
    }
    return response;
  }

  @override
  Future<EventSocket> connectEvents(Uri target) => inner.connectEvents(target);

  @override
  void close() {}
}

List<int> _jsonAnswer(List<int> body) {
  // A byte order mark may start a document, not sit inside one.
  final start =
      body.length >= 3 && body[0] == 0xEF && body[1] == 0xBB && body[2] == 0xBF
      ? 3
      : 0;
  return [
    ...'{"json":'.codeUnits,
    if (body.length == start) ...'null'.codeUnits else ...body.skip(start),
    0x7D,
  ];
}

/// A saved answer, already decoded: it is not written out to be read again.
class _SavedResponse extends ApiResponse {
  const _SavedResponse(this._json, {super.requestId})
    : super(200, const [], headers: const {'content-type': 'application/json'});
  final Object? _json;

  @override
  ApiResponse withRequestId(String id) => _SavedResponse(_json, requestId: id);

  @override
  Object? json() => _json;
}

/// Answers GET requests from what a [RecordingTransport] saw; a request it
/// has no answer for fails as not connected.
class ReplayTransport implements Transport {
  ReplayTransport(Object? saved, this._config)
    : _reads = saved is Map && saved['reads'] is Map
          ? (saved['reads'] as Map).cast<String, Object?>()
          : const {};

  final Map<String, Object?> _reads;
  final TransportConfig _config;

  @override
  TransportConfig get config => _config;

  @override
  Future<ApiResponse> send(ApiRequest request) async {
    final saved = request.method == 'GET' ? _reads[readKey(request)] : null;
    if (saved is! Map) throw const NotConnected();
    if (saved['bytes'] is String) {
      return ApiResponse(
        200,
        base64Decode(saved['bytes'] as String),
        headers: {'content-type': '${saved['type'] ?? ''}'},
      );
    }
    return _SavedResponse(saved['json']);
  }

  @override
  Future<EventSocket> connectEvents(Uri target) => throw const NotConnected();

  @override
  void close() {}
}

/// The name a request is saved under: its method, path and sorted query.
String readKey(ApiRequest request) {
  final names = request.query.keys.toList()..sort();
  final query = [
    for (final name in names)
      '${Uri.encodeQueryComponent(name)}=${Uri.encodeQueryComponent(request.query[name]!)}',
  ].join('&');
  return query.isEmpty
      ? '${request.method} ${request.path}'
      : '${request.method} ${request.path}?$query';
}

/// An [ApiClient] that answers from [saved], for the parsers of the API
/// classes to read a saved list exactly as they read the Gateway's.
ApiClient replayApi(Object? saved, TransportConfig config) =>
    // What is replayed was never asked of the Gateway: it is not recorded.
    ApiClient(ReplayTransport(saved, config.unobserved));

/// The saved answer of [key] read through [read], marked as saved; null when
/// there is none or it does not fit what [read] asks now. [api] is the
/// connection when there is one (its address is what the parsers see).
Future<T?> readSaved<T>(
  Ref ref,
  String key,
  Future<T> Function(ApiClient api) read, {
  bool mark = true,
}) async {
  final scope = ref.read(snapshotIdentityProvider);
  if (scope == null) return null;
  final store = ref.read(snapshotStoreProvider);
  final snapshot = await store.read(scope, key);
  if (snapshot == null) return null;
  final config = ref.read(apiProvider)?.transport.config ?? _offlineConfig;
  final T value;
  try {
    value = await read(replayApi(snapshot.data, config));
  } on NotConnected {
    // Saved for another form of the question (a start that does not know the
    // Gateway's features yet asks for less): kept for when that one is asked.
    return null;
  } on Object {
    // A saved answer that does not fit what the screen asks now.
    await store.remove(scope, key);
    return null;
  }
  if (mark && ref.mounted) {
    ref.read(snapshotMarksProvider.notifier).cached(key, snapshot.savedAt);
  }
  return value;
}

/// Reads [key] from the Gateway through [read], saves the answer and marks
/// the key as no longer a saved answer. With [keep], only that many entries
/// of the key's group stay saved.
Future<T> readAndSave<T>(
  Ref ref,
  String key,
  ApiClient api,
  Future<T> Function(ApiClient api) read, {
  int? keep,
}) async {
  final scope = ref.read(snapshotIdentityProvider);
  final store = ref.read(snapshotStoreProvider);
  final recording = RecordingTransport(api.transport);
  final value = await read(
    ApiClient(recording, timeout: api.timeout, onFatal: api.onFatal),
  );
  if (ref.mounted) {
    ref.read(snapshotMarksProvider.notifier).fresh(key);
    if (scope != null && recording.complete) {
      unawaited(store.write(scope, key, recording.toSnapshot(), keep: keep));
    }
  }
  return value;
}

/// Whether [error] is not an answer of the Gateway about what was asked, so
/// that the saved copy stays on screen: nothing arrived, or a proxy, sign-in
/// page or captive portal answered.
bool keepsSaved(PircException error) =>
    error is TransportException ||
    error is ApiError && error.code == 'redirect_refused';

/// Reads [key] through [read]: the Gateway's answer when it is connected, the
/// saved answer when it is not (or while the Gateway fails to answer). Meant
/// for a provider body, which is rebuilt when the connection or the account
/// changes. With [immutable] a saved answer is used without asking the
/// Gateway (a picture is replaced by a new ID, never changed).
Future<T> snapshotRead<T>(
  Ref ref, {
  required String key,
  required Future<T> Function(ApiClient api) read,
  int? keep,
  bool immutable = false,
}) async {
  ref.watch(snapshotIdentityProvider);
  final api = ref.watch(apiProvider);
  if (api == null) {
    final value = await readSaved(ref, key, read);
    if (value == null) throw const NotConnected();
    return value;
  }
  if (immutable) {
    // A picture never changes under its ID: it is not "saved, not yet
    // confirmed".
    final value = await readSaved(ref, key, read, mark: false);
    if (value != null) return value;
  }
  try {
    return await readAndSave(ref, key, api, read, keep: keep);
  } on PircException catch (error) {
    if (!keepsSaved(error)) rethrow;
    // The Gateway does not answer: show what was saved, marked as such.
    final value = await readSaved(ref, key, read);
    if (value == null) rethrow;
    return value;
  }
}

/// What a replay answers with where the connection has none: an address that
/// is never used.
final TransportConfig _offlineConfig = TransportConfig(
  baseUri: Uri.parse('https://saved.invalid/'),
);
