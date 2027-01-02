import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cache/snapshot_reads.dart';
import '../connection/storage.dart';
import '../work/composer/attachments.dart';
import 'draft_storage.dart';

/// Identifies one draft value inside one account epoch.
///
/// An in-flight send captures the version it sent and clears the stored draft
/// only if the same version is still current, so a late success never drops a
/// newer edit or another account's draft after [ComposerDrafts.clearAll].
@immutable
class ComposerDraftVersion {
  const ComposerDraftVersion(this.epoch, this.revision);

  /// The account scope when the draft was captured.
  final int epoch;

  /// The content revision within [epoch]; 0 means the slot was empty.
  final int revision;

  @override
  bool operator ==(Object other) =>
      other is ComposerDraftVersion &&
      other.epoch == epoch &&
      other.revision == revision;

  @override
  int get hashCode => Object.hash(epoch, revision);

  @override
  String toString() => 'ComposerDraftVersion($epoch, $revision)';
}

/// Composer work for one signed-in Gateway account, held in memory; the text
/// of a chat's draft is also kept on the device.
///
/// Values are plain data (text with its cursor and selection, staged
/// attachments and small per-composer extras). An input method's composition is
/// not kept: a field that left the screen has ended it. No session
/// controller or provider is retained, so a draft outlives the screen that
/// showed it without keeping a live session alive.
///
/// The store is cleared whenever the Gateway/account identity changes, so one
/// account's unsaved input is never shown to another.
class ComposerDrafts extends ChangeNotifier {
  ComposerDrafts({this.readKept, this.keep});

  /// The text kept on the device for a key, or null.
  final String? Function(String key)? readKept;

  /// Keeps a key's text on the device; empty removes it. Not called when
  /// the account scope ends: what is kept then belongs to that account and
  /// is put aside or deleted by the sign-in's own rules.
  final void Function(String key, String text)? keep;

  final _text = <String, TextEditingValue>{};
  final _textRevision = <String, int>{};
  final _attachments = <String, List<PendingAttachment>>{};
  final _extra = <String, Object?>{};
  final _extraRevision = <String, int>{};
  int _epoch = 0;
  int _revision = 0;
  bool _ended = false;

  @override
  void dispose() {
    _ended = true;
    super.dispose();
  }

  /// A file on its way ends after the app has: nobody listens then.
  @override
  void notifyListeners() {
    if (!_ended) super.notifyListeners();
  }

  /// Bumped whenever the account scope ends and all drafts are dropped.
  int get epoch => _epoch;

  TextEditingValue? text(String key) => _text[key] ?? _restore(key);

  TextEditingValue? _restore(String key) {
    final kept = readKept?.call(key);
    if (kept == null || kept.isEmpty) return null;
    _textRevision[key] = ++_revision;
    return _text[key] = TextEditingValue(
      text: kept,
      selection: TextSelection.collapsed(offset: kept.length),
    );
  }

  /// The current version of [key]'s text draft in this account epoch.
  ComposerDraftVersion textVersion(String key) =>
      ComposerDraftVersion(_epoch, _textRevision[key] ?? 0);

  void setText(String key, TextEditingValue typed) {
    final value = typed.copyWith(composing: TextRange.empty);
    if (value.text.isEmpty) {
      if (_text.remove(key) != null) keep?.call(key, '');
      _textRevision.remove(key);
      return;
    }
    final previous = _text[key];
    if (previous == null || previous.text != value.text) {
      _textRevision[key] = ++_revision;
    }
    if (previous?.text != value.text) keep?.call(key, value.text);
    _text[key] = value;
  }

  /// Clears [key]'s text draft only if it still matches [version]; returns
  /// whether the draft was cleared or already absent at that version.
  bool clearTextIfVersion(String key, ComposerDraftVersion version) {
    if (version.epoch != _epoch ||
        (_textRevision[key] ?? 0) != version.revision) {
      return false;
    }
    final removed = _text.remove(key) != null;
    _textRevision.remove(key);
    if (removed) {
      keep?.call(key, '');
      notifyListeners();
    }
    return true;
  }

  List<PendingAttachment>? attachments(String key) {
    final value = _attachments[key];
    return value == null ? null : List.unmodifiable(value);
  }

  /// The IDs of the files of a draft, which are part of what it says.
  List<String> attachmentIds(String key) => [
    for (final file in _attachments[key] ?? const <PendingAttachment>[])
      file.id,
  ];

  /// The attachments of every draft.
  Iterable<PendingAttachment> get allAttachments =>
      _attachments.values.expand((files) => files);

  void setAttachments(String key, List<PendingAttachment> value) {
    if (value.isEmpty) {
      _attachments.remove(key);
    } else {
      _attachments[key] = List.of(value);
    }
  }

  Object? extra(String key, String name) => _extra['$key\u0000$name'];

  /// The current version of one extra slot in this account epoch.
  ComposerDraftVersion extraVersion(String key, String name) {
    final slot = '$key\u0000$name';
    return ComposerDraftVersion(_epoch, _extraRevision[slot] ?? 0);
  }

  void setExtra(String key, String name, Object? value) {
    final slot = '$key\u0000$name';
    final had = _extra.containsKey(slot);
    final previous = _extra[slot];
    if (value == null) {
      _extra.remove(slot);
      _extraRevision.remove(slot);
      if (had) notifyListeners();
      return;
    }
    _extraRevision[slot] = ++_revision;
    _extra[slot] = value;
    if (!had || previous != value) notifyListeners();
  }

  /// Clears one extra slot only if it still matches [version]; returns
  /// whether the slot was cleared or already absent at that version.
  bool clearExtraIfVersion(
    String key,
    String name,
    ComposerDraftVersion version,
  ) {
    final slot = '$key\u0000$name';
    if (version.epoch != _epoch ||
        (_extraRevision[slot] ?? 0) != version.revision) {
      return false;
    }
    final removed = _extra.remove(slot) != null;
    _extraRevision.remove(slot);
    if (removed) notifyListeners();
    return true;
  }

  /// Drops everything remembered for one composer (for example after its new
  /// conversation was created).
  void remove(String key) {
    if (_text.remove(key) != null) keep?.call(key, '');
    _textRevision.remove(key);
    _attachments.remove(key);
    _extra.removeWhere((slot, _) => slot.startsWith('$key\u0000'));
    _extraRevision.removeWhere((slot, _) => slot.startsWith('$key\u0000'));
  }

  void clearAll() {
    _epoch++;
    _text.clear();
    _textRevision.clear();
    _attachments.clear();
    _extra.clear();
    _extraRevision.clear();
    notifyListeners();
  }
}

/// One account-scoped [ComposerDrafts] for the app session.
///
/// [SnapshotIdentity] changes only when a connection succeeds as another
/// account or Gateway, or when the pairing/sign-in ends. Offline retries of
/// the same account keep the identity, so their in-memory drafts survive.
final composerDraftsProvider = Provider<ComposerDrafts>((ref) {
  // Work drafts are kept by their composer (`DraftStorage`); the drafts of
  // pot conversations and groups are kept here.
  bool chat(String key) => key.startsWith('pot:') || key.startsWith('group:');
  String stored(String key) => '${PrefKeys.draftPrefix}$key';
  final drafts = ComposerDrafts(
    readKept: (key) =>
        chat(key) ? ref.read(draftStorageProvider).read(stored(key)) : null,
    keep: (key, text) {
      if (chat(key)) {
        ref.read(draftStorageProvider).writeTyped(stored(key), text);
      }
    },
  );
  ref.listen<Object?>(snapshotIdentityProvider, (previous, next) {
    if (previous != next) drafts.clearAll();
  });
  ref.onDispose(drafts.dispose);
  return drafts;
});
