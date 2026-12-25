// The diagnostic record: its bounds, what survives a restart, and clearing.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/cache/snapshot_store.dart';
import 'package:pirc_app/src/diagnostics/diagnostic_event.dart';
import 'package:pirc_app/src/diagnostics/diagnostic_record.dart';

var _now = DateTime.utc(2026, 12, 20, 12);

DiagnosticRecord _record({
  int? maxEvents,
  int? maxBytes,
  SnapshotBackend? storage,
}) {
  final record = DiagnosticRecord(
    now: () => _now,
    maxEvents: maxEvents ?? diagnosticMaxEvents,
    maxBytes: maxBytes ?? diagnosticMaxBytes,
  );
  if (storage != null) record.use(storage);
  return record;
}

DiagnosticEvent _event(int n, {DateTime? at}) => DiagnosticEvent(
  DiagnosticType.requestFailed,
  time: (at ?? _now).millisecondsSinceEpoch,
  method: 'GET',
  route: '/api/pots',
  status: 500,
  requestId: 'aaaaaaaaaaaa',
  durationMs: n,
);

List<int?> _numbers(Iterable<DiagnosticEvent> events) => [
  for (final event in events) event.durationMs,
];

/// Storage that fails at everything.
class _BrokenBackend implements SnapshotBackend {
  @override
  Future<List<SnapshotInfo>> list() async => throw StateError('broken');
  @override
  Future<Uint8List?> read(String id) async => throw StateError('broken');
  @override
  Future<void> write(String id, Uint8List bytes, {required int usedAt}) async =>
      throw StateError('broken');
  @override
  Future<void> touch(String id, int usedAt) async => throw StateError('broken');
  @override
  Future<void> delete(Iterable<String> ids) async => throw StateError('broken');
  @override
  Future<void> clear() async => throw StateError('broken');
  @override
  Future<String?> readMarker() async => throw StateError('broken');
  @override
  Future<void> writeMarker(String marker) async => throw StateError('broken');
}

/// Counts writes, to see that events are written together.
class _CountingBackend extends MemorySnapshotBackend {
  var writes = 0;

  @override
  Future<void> write(String id, Uint8List bytes, {required int usedAt}) {
    writes++;
    return super.write(id, bytes, usedAt: usedAt);
  }
}

void main() {
  setUp(() => _now = DateTime.utc(2026, 12, 20, 12));

  test('keeps at most the newest events, in order', () {
    final record = _record(maxEvents: 5);
    for (var i = 0; i < 260; i++) {
      record.add(_event(i));
    }
    expect(_numbers(record.events), [255, 256, 257, 258, 259]);
  });

  test('the shipped bounds are 2000 events, about 1 MB and 7 days', () {
    expect(diagnosticMaxEvents, 2000);
    expect(diagnosticMaxBytes, 1000 * 1000);
    expect(diagnosticMaxAge, const Duration(days: 7));
  });

  test('keeps at most the given bytes, oldest dropped first', () {
    final line = utf8.encode(jsonEncode(_event(0).toJson())).length + 1;
    final record = _record(maxBytes: line * 3 + 2);
    for (var i = 0; i < 10; i++) {
      record.add(_event(i));
    }
    expect(record.bytes, lessThanOrEqualTo(line * 3 + 2));
    expect(_numbers(record.events), [7, 8, 9]);
  });

  test('drops events older than seven days', () {
    final record = _record();
    record.add(_event(1, at: _now.subtract(const Duration(days: 8))));
    record.add(_event(2, at: _now.subtract(const Duration(days: 6))));
    record.add(_event(3));
    expect(_numbers(record.events), [2, 3]);
    _now = _now.add(const Duration(days: 2));
    expect(_numbers(record.events), [3]);
  });

  test('survives a restart', () async {
    final storage = MemorySnapshotBackend();
    final first = _record(storage: storage);
    for (var i = 0; i < 250; i++) {
      first.add(_event(i));
    }
    await first.flush();
    first.dispose();

    final second = _record(storage: storage);
    second.add(_event(250));
    final events = await second.readAll();
    expect(_numbers(events), [for (var i = 0; i <= 250; i++) i]);
    // The next start reads the same.
    await second.flush();
    expect((await _record(storage: storage).readAll()).length, 251);
  });

  test('a restart drops what is over the bounds, on the device too', () async {
    final storage = MemorySnapshotBackend();
    final first = _record(storage: storage);
    for (var i = 0; i < 250; i++) {
      first.add(_event(i));
    }
    await first.flush();

    final second = _record(maxEvents: 20, storage: storage);
    await second.flush();
    expect((await second.readAll()).length, 20);
    final third = await _record(storage: storage).readAll();
    expect(third.length, lessThanOrEqualTo(100));
    expect(third.last.durationMs, 249);
  });

  test('many short runs are joined into fewer pieces', () async {
    final storage = MemorySnapshotBackend();
    for (var i = 0; i < 45; i++) {
      final run = _record(storage: storage);
      _now = _now.add(const Duration(seconds: 1));
      await run.readAll();
      run.add(_event(i));
      await run.flush();
      run.dispose();
    }
    final last = _record(storage: storage);
    final events = await last.readAll();
    expect(_numbers(events), [for (var i = 0; i < 45; i++) i]);
    expect((await storage.list()).length, lessThan(10));
  });

  testWidgets('events are written together, after a moment', (tester) async {
    final storage = _CountingBackend();
    final record = _record(storage: storage);
    for (var i = 0; i < 30; i++) {
      record.add(_event(i));
    }
    expect(storage.writes, 0);
    await tester.pump(diagnosticWriteDelay);
    await tester.pump();
    expect(storage.writes, 1);
    record.dispose();
  });

  test('clear removes the events from memory and the device', () async {
    final storage = MemorySnapshotBackend();
    final record = _record(storage: storage);
    record.add(_event(1));
    await record.flush();
    final cleared = record.clear();
    record.add(_event(2));
    await cleared;
    expect(_numbers(record.events), [2]);
    expect(_numbers(await _record(storage: storage).readAll()), isEmpty);
    await record.flush();
    expect(_numbers(await _record(storage: storage).readAll()), [2]);
  });

  test('a clear while the start is reading wins', () async {
    final storage = MemorySnapshotBackend();
    final first = _record(storage: storage);
    first.add(_event(1));
    await first.flush();

    final second = _record(storage: storage);
    await second.clear();
    expect(await second.readAll(), isEmpty);
    expect(await storage.list(), isEmpty);
  });

  test('a shared computer keeps memory only and empties the device', () async {
    final storage = MemorySnapshotBackend();
    final record = _record(storage: storage);
    record.add(_event(1));
    await record.flush();

    record.use(null, erase: storage);
    record.add(_event(2));
    await record.flush();
    expect(await storage.list(), isEmpty);
    expect(_numbers(record.events), [1, 2]);

    // Choosing otherwise again writes what this session holds.
    record.use(storage);
    await record.flush();
    expect(_numbers(await _record(storage: storage).readAll()), [1, 2]);
  });

  test('a broken storage never shows', () async {
    final record = _record(storage: _BrokenBackend());
    record.add(_event(1));
    await record.flush();
    await record.clear();
    record.add(_event(2));
    expect(_numbers(await record.readAll()), [2]);
  });

  test('a stored line is checked as a new event is', () async {
    final storage = MemorySnapshotBackend();
    await storage.write(
      'events/p1',
      utf8.encode(
        [
          jsonEncode({
            'time': _now.millisecondsSinceEpoch,
            'type': 'request_failed',
            'route': '/api/sessions/MARKER/files',
            'code': 'MARKER text',
            'message': 'MARKER',
            'requestId': 'MARKER',
          }),
          jsonEncode({'time': 1, 'type': 'MARKER'}),
          'MARKER half a li',
        ].join('\n'),
      ),
      usedAt: 0,
    );
    final events = await _record(storage: storage).readAll();
    expect(events, hasLength(1));
    expect(events.single.route, '/api/sessions/:id/files');
    expect(events.single.code, 'other');
    expect(jsonEncode(events.single.toJson()), isNot(contains('MARKER')));
  });
}
