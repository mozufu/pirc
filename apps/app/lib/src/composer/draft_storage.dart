import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../cache/snapshot_reads.dart';
import '../connection/storage.dart';

/// The Work drafts and first-send journal kept between launches.
///
/// On the Web build's "This is a shared computer" choice nothing is kept:
/// reads find nothing, writes are ignored, and what the browser already held
/// is deleted. Drafts already in memory for this session stay there.
final draftStorageProvider = Provider<DraftStorage>((ref) {
  final shared = ref.watch(sharedComputerProvider);
  final prefs = ref.watch(sharedPreferencesProvider);
  if (shared) purgeStoredDrafts(prefs);
  return DraftStorage(prefs, shared: shared);
});

/// Persisted draft access for one reading of the shared-computer choice.
///
/// Use [draftStorageProvider] at the moment of each read or write, so a
/// choice made mid-session and a changed account take effect at once.
class DraftStorage {
  const DraftStorage(this._prefs, {required this.shared});

  final SharedPreferences _prefs;

  /// Whether this device keeps nothing for later visits.
  final bool shared;

  /// The saved value of [key], or null when nothing may be kept.
  String? read(String key) =>
      shared ? null : typedDraft(_prefs, key) ?? _prefs.getString(key);

  /// Saves [value] under [key], or removes the entry when [value] is empty.
  /// Writes are dropped on a shared computer.
  void write(String key, String value) {
    if (shared) return;
    dropTypedDraft(_prefs, key);
    if (value.isEmpty) {
      unawaited(_prefs.remove(key));
    } else {
      unawaited(_prefs.setString(key, value));
    }
  }

  /// Saves a draft being typed: written [draftWriteDelay] after the last key.
  /// An emptied draft is removed at once.
  void writeTyped(String key, String value) {
    if (shared) return;
    if (value.isEmpty) {
      write(key, value);
    } else {
      keepTypedDraft(_prefs, key, value);
    }
  }

  /// Writes what is still being typed: something is about to be done with it.
  void flush() => flushTypedDrafts(_prefs);

  /// Deletes [key]. Removal is safe also on a shared computer.
  void remove(String key) {
    dropTypedDraft(_prefs, key);
    unawaited(_prefs.remove(key));
  }

  /// The open first-send operation, when it may be kept.
  String? get firstSendJournal =>
      shared ? null : _prefs.getString(PrefKeys.firstSendJournal);

  /// Saves [value] as the open first-send operation, or removes the journal
  /// when [value] is null. Writes are dropped on a shared computer.
  void writeFirstSendJournal(String? value) {
    if (shared) return;
    // The journal is read back against the draft it was made from.
    flush();
    if (value == null) {
      unawaited(_prefs.remove(PrefKeys.firstSendJournal));
    } else {
      unawaited(_prefs.setString(PrefKeys.firstSendJournal, value));
    }
  }
}
