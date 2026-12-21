import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cache/snapshot_reads.dart';
import '../work/composer/attachments.dart';

/// In-memory composer work for one signed-in Gateway account.
///
/// Values are plain data (text with its cursor, selection and IME
/// composition, staged attachments and small per-composer extras). No session
/// controller or provider is retained, so a draft outlives the screen that
/// showed it without keeping a live session alive.
///
/// The store is cleared whenever the Gateway/account identity changes, so one
/// account's unsaved input is never shown to another.
class ComposerDrafts extends ChangeNotifier {
  final _text = <String, TextEditingValue>{};
  final _attachments = <String, List<PendingAttachment>>{};
  final _extra = <String, Object?>{};
  int _epoch = 0;

  /// Bumped whenever the account scope ends and all drafts are dropped.
  int get epoch => _epoch;

  TextEditingValue? text(String key) => _text[key];

  void setText(String key, TextEditingValue value) {
    if (value.text.isEmpty &&
        value.selection == TextSelection.collapsed(offset: -1) &&
        value.composing == TextRange.empty) {
      _text.remove(key);
      return;
    }
    _text[key] = value;
  }

  List<PendingAttachment>? attachments(String key) {
    final value = _attachments[key];
    return value == null ? null : List.unmodifiable(value);
  }

  void setAttachments(String key, List<PendingAttachment> value) {
    if (value.isEmpty) {
      _attachments.remove(key);
    } else {
      _attachments[key] = List.of(value);
    }
  }

  Object? extra(String key, String name) => _extra['$key\u0000$name'];

  void setExtra(String key, String name, Object? value) {
    final slot = '$key\u0000$name';
    if (value == null) {
      _extra.remove(slot);
    } else {
      _extra[slot] = value;
    }
  }

  /// Drops everything remembered for one composer (for example after its new
  /// conversation was created).
  void remove(String key) {
    _text.remove(key);
    _attachments.remove(key);
    _extra.removeWhere((slot, _) => slot.startsWith('$key\u0000'));
  }

  void clearAll() {
    _epoch++;
    _text.clear();
    _attachments.clear();
    _extra.clear();
    notifyListeners();
  }
}

/// One account-scoped [ComposerDrafts] for the app session.
///
/// [SnapshotIdentity] changes only when a connection succeeds as another
/// account or Gateway, or when the pairing/sign-in ends. Offline retries of
/// the same account keep the identity, so their in-memory drafts survive.
final composerDraftsProvider = Provider<ComposerDrafts>((ref) {
  final drafts = ComposerDrafts();
  ref.listen<Object?>(snapshotIdentityProvider, (previous, next) {
    if (previous != next) drafts.clearAll();
  });
  ref.onDispose(drafts.dispose);
  return drafts;
});
