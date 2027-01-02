import 'package:meta/meta.dart';

import '../json.dart';
import 'cursor.dart';
import 'session.dart';

/// The top level of `GET /api/sessions/{id}/snapshot`. The timeline parts
/// (history, partial message, interactions, …) are read by `snapshotState`
/// from [raw]; this type keeps what transport and commands need.
@immutable
class SessionSnapshot {
  const SessionSnapshot({
    required this.session,
    required this.watermark,
    this.partialOutputLost = false,
    this.transcriptMissing,
    this.workFolderMissing,
    required this.raw,
  });

  factory SessionSnapshot.fromJson(Object? json) => SessionSnapshot(
    session: Session.fromJson(field(json, 'session')),
    watermark: Cursor.fromJson(field(json, 'watermark')) ?? const Cursor(0, 0),
    partialOutputLost: field(json, 'partialOutputLost') == true,
    transcriptMissing: switch (field(json, 'transcriptMissing')) {
      final String path => path,
      _ => null,
    },
    workFolderMissing: switch (field(json, 'workFolderMissing')) {
      final String path => path,
      _ => null,
    },
    raw: object(json) ?? const {},
  );

  final Session session;

  /// Where the event stream resumes after this snapshot.
  final Cursor watermark;
  final bool partialOutputLost;

  /// The path of the conversation's transcript on its host when it is gone:
  /// nothing runs until `POST /api/sessions/{id}/transcript`.
  final String? transcriptMissing;

  /// The folder of Work without a project when it is gone from its host:
  /// nothing runs until `POST /api/sessions/{id}/work-folder`.
  final String? workFolderMissing;
  final Map<String, Object?> raw;
}
