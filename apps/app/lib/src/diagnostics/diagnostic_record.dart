import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../cache/snapshot_store.dart' show SnapshotBackend;
import 'diagnostic_event.dart';

/// The most events the record keeps.
const diagnosticMaxEvents = 2000;

/// The most they may take, as the lines of the exported file.
const diagnosticMaxBytes = 1000 * 1000;

/// How long an event is kept.
const diagnosticMaxAge = Duration(days: 7);

/// How long new events wait to be written together.
const diagnosticWriteDelay = Duration(seconds: 2);

/// How many events one stored piece holds; a write rewrites one piece.
const _pieceEvents = 100;

/// A start that finds more stored pieces than this joins them again.
const _piecesBeforeJoin = 40;

class _Entry {
  _Entry(this.event)
    : bytes = utf8.encode(jsonEncode(event.toJson())).length + 1;

  final DiagnosticEvent event;
  final int bytes;
}

class _Piece {
  _Piece(this.id);

  final String id;
  final entries = Queue<_Entry>();
  bool dirty = false;

  /// Read from storage: new events start another piece.
  bool closed = false;
}

/// The recent events, in memory and, when storage is given, on the device.
///
/// Bounded by count, size and age, whichever comes first. Adding an event
/// never waits and never fails: writes are batched and a storage that fails
/// loses what it was given, without telling anyone.
class DiagnosticRecord {
  DiagnosticRecord({
    DateTime Function()? now,
    this.maxEvents = diagnosticMaxEvents,
    this.maxBytes = diagnosticMaxBytes,
    this.maxAge = diagnosticMaxAge,
    this.writeDelay = diagnosticWriteDelay,
    Random? random,
  }) : _now = now ?? DateTime.now,
       _random = random ?? Random();

  final DateTime Function() _now;
  final Random _random;
  final int maxEvents;
  final int maxBytes;
  final Duration maxAge;
  final Duration writeDelay;

  final _pieces = <_Piece>[];
  final _emptied = <String>{};
  int _count = 0;
  int _bytes = 0;
  int _serial = 0;
  int _epoch = 0;
  SnapshotBackend? _storage;
  Future<void> _turn = Future<void>.value();
  Timer? _timer;
  bool _disposed = false;

  /// Whether there is anything to export; it changes after the event that
  /// changed it, never while a frame is being built.
  final ValueNotifier<bool> hasEvents = ValueNotifier(false);
  bool _telling = false;

  int get bytes => _bytes;

  /// The events kept now, oldest first.
  List<DiagnosticEvent> get events {
    _prune();
    return [
      for (final piece in _pieces)
        for (final entry in piece.entries) entry.event,
    ];
  }

  void add(DiagnosticEvent event) {
    if (_disposed) return;
    var piece = _pieces.lastOrNull;
    if (piece == null || piece.closed || piece.entries.length >= _pieceEvents) {
      piece = _newPiece();
      _pieces.add(piece);
    }
    _append(piece, _Entry(event));
    _prune();
    _schedule();
    _changed();
  }

  void _append(_Piece piece, _Entry entry) {
    piece.entries.add(entry);
    piece.dirty = true;
    _count++;
    _bytes += entry.bytes;
  }

  _Piece _newPiece() => _Piece(
    'events/p${_now().millisecondsSinceEpoch}'
    'r${_random.nextInt(1 << 30)}n${_serial++}',
  );

  /// Drops what is over a bound, oldest first.
  void _prune() {
    final oldest = _now().subtract(maxAge).millisecondsSinceEpoch;
    var dropped = false;
    while (_pieces.isNotEmpty) {
      final piece = _pieces.first;
      final entry = piece.entries.firstOrNull;
      if (entry != null &&
          _count <= maxEvents &&
          _bytes <= maxBytes &&
          entry.event.time >= oldest) {
        break;
      }
      if (entry != null) {
        piece.entries.removeFirst();
        piece.dirty = true;
        _count--;
        _bytes -= entry.bytes;
        dropped = true;
      }
      if (piece.entries.isEmpty) {
        _pieces.removeAt(0);
        _emptied.add(piece.id);
      }
    }
    if (dropped) _changed();
  }

  /// Keeps the record in [storage] from now on (null: in memory only), adding
  /// what it already holds. [erase] is a storage to empty, for a computer that
  /// must keep nothing.
  void use(SnapshotBackend? storage, {SnapshotBackend? erase}) {
    if (erase != null) unawaited(_run(erase.clear));
    if (identical(storage, _storage)) return;
    _storage = storage;
    _timer?.cancel();
    _timer = null;
    if (storage == null) return;
    for (final piece in _pieces) {
      piece.dirty = true;
    }
    // Taken now: a clear asked before the read runs must still win.
    final epoch = _epoch;
    unawaited(_run(() => _load(storage, epoch)));
  }

  Future<List<(String, List<DiagnosticEvent>)>> _read(
    SnapshotBackend storage, {
    Set<String> skip = const {},
  }) async {
    final read = <(String, List<DiagnosticEvent>)>[];
    for (final info in await storage.list()) {
      if (skip.contains(info.id)) continue;
      final bytes = await storage.read(info.id);
      if (bytes == null) continue;
      final events = <DiagnosticEvent>[];
      for (final line in const LineSplitter().convert(
        utf8.decode(bytes, allowMalformed: true),
      )) {
        try {
          final event = DiagnosticEvent.fromJson(jsonDecode(line));
          if (event != null) events.add(event);
        } on FormatException {
          // A half-written line is lost, the rest is read.
        }
      }
      read.add((info.id, events));
    }
    return read;
  }

  Future<void> _load(SnapshotBackend storage, int epoch) async {
    final stored = await _read(
      storage,
      skip: {for (final piece in _pieces) piece.id},
    );
    // Cleared while reading: what was read is gone.
    if (epoch != _epoch || stored.isEmpty) return;
    final oldest = _now().subtract(maxAge).millisecondsSinceEpoch;
    final loaded = <_Piece>[];
    for (final (id, events) in stored) {
      final piece = _Piece(id)..closed = true;
      for (final event in events) {
        if (event.time < oldest) {
          piece.dirty = true;
          continue;
        }
        piece.entries.add(_Entry(event));
        _count++;
        _bytes += piece.entries.last.bytes;
      }
      if (piece.entries.isEmpty) {
        _emptied.add(id);
      } else {
        loaded.add(piece);
      }
    }
    loaded.sort(
      (a, b) =>
          a.entries.first.event.time.compareTo(b.entries.first.event.time),
    );
    if (loaded.length > _piecesBeforeJoin) {
      final entries = [for (final piece in loaded) ...piece.entries];
      _emptied.addAll([for (final piece in loaded) piece.id]);
      loaded.clear();
      for (var start = 0; start < entries.length; start += _pieceEvents) {
        final piece = _newPiece()..closed = true;
        piece.entries.addAll(entries.skip(start).take(_pieceEvents));
        piece.dirty = true;
        loaded.add(piece);
      }
    }
    _pieces.insertAll(0, loaded);
    _prune();
    _schedule();
    _changed();
  }

  /// Writes what is waiting now.
  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    return _run(() async {
      final storage = _storage;
      if (storage == null) return;
      if (_emptied.isNotEmpty) {
        final gone = _emptied.toList();
        _emptied.clear();
        await storage.delete(gone);
      }
      for (final piece in List.of(_pieces)) {
        if (!piece.dirty || piece.entries.isEmpty) continue;
        piece.dirty = false;
        final text = [
          for (final entry in piece.entries)
            '${jsonEncode(entry.event.toJson())}\n',
        ].join();
        await storage.write(
          piece.id,
          utf8.encode(text),
          usedAt: _now().millisecondsSinceEpoch,
        );
      }
    });
  }

  /// Everything kept, also what another tab of the same browser wrote.
  Future<List<DiagnosticEvent>> readAll() async {
    await flush();
    var others = const <(String, List<DiagnosticEvent>)>[];
    await _run(() async {
      final storage = _storage;
      if (storage == null) return;
      others = await _read(
        storage,
        skip: {for (final piece in _pieces) piece.id, ..._emptied},
      );
    });
    final oldest = _now().subtract(maxAge).millisecondsSinceEpoch;
    final all = [
      for (final (_, events) in others)
        for (final event in events)
          if (event.time >= oldest) event,
      ...events,
    ];
    // A stable order by time: events of one millisecond stay as they came.
    mergeSort<DiagnosticEvent>(all, compare: (a, b) => a.time - b.time);
    return all.length > maxEvents ? all.sublist(all.length - maxEvents) : all;
  }

  /// Forgets every event, in memory and on the device.
  Future<void> clear() {
    _epoch++;
    _timer?.cancel();
    _timer = null;
    _pieces.clear();
    _emptied.clear();
    _count = 0;
    _bytes = 0;
    _changed();
    return _run(() async => _storage?.clear());
  }

  /// Runs [action] after what was asked before it. A storage that fails ends
  /// here.
  Future<void> _run(Future<void> Function() action) =>
      _turn = _turn.then((_) => action()).catchError((Object _) {});

  void _schedule() {
    if (_storage == null || _timer != null || _disposed) return;
    _timer = Timer(writeDelay, () => unawaited(flush()));
  }

  void _changed() {
    if (_telling || _disposed) return;
    _telling = true;
    scheduleMicrotask(() {
      _telling = false;
      if (!_disposed) hasEvents.value = _count > 0;
    });
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    hasEvents.dispose();
  }
}
