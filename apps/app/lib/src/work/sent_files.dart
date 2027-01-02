import 'package:flutter/material.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../files/shared_files.dart';
import 'composer/attachments.dart';

/// A file that went with a message.
@immutable
class SentFile {
  const SentFile(this.upload, this.name);

  /// Its ID on the host.
  final String upload;
  final String name;

  @override
  bool operator ==(Object other) =>
      other is SentFile && other.upload == upload && other.name == name;

  @override
  int get hashCode => Object.hash(upload, name);
}

final _note = RegExp(
  r'(?:^|\n\n)Attached file\(s\) available to read from the workspace:'
  r'((?:\n- [^\n]+)+)\s*$',
);
final _path = RegExp(r'^- (?:.*/)?(upload_[0-9a-f-]{36})-(.+)$');

/// What the user wrote in [content], and the files that went with it. The host
/// tells the agent where they are in a note at the end of the message
/// (`build_rpc` in `crates/pirc-node/src/runner/mod.rs`); a note that reads
/// differently stays text.
(String text, List<SentFile> files) sentFilesOf(String content) {
  final note = _note.firstMatch(content);
  if (note == null) return (content, const []);
  final files = <SentFile>[];
  for (final line in note[1]!.trim().split('\n')) {
    final path = _path.firstMatch(line);
    if (path == null) return (content, const []);
    files.add(SentFile(path[1]!, path[2]!));
  }
  return (content.substring(0, note.start), files);
}

/// The conversation the messages below belong to.
class WorkSessionScope extends InheritedWidget {
  const WorkSessionScope({
    super.key,
    required this.sessionId,
    required super.child,
  });

  final String sessionId;

  static String? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WorkSessionScope>()?.sessionId;

  @override
  bool updateShouldNotify(WorkSessionScope old) => old.sessionId != sessionId;
}

/// The files of a message, each with Save.
class SentFiles extends StatelessWidget {
  const SentFiles({super.key, required this.files});

  final List<SentFile> files;

  @override
  Widget build(BuildContext context) {
    final session = WorkSessionScope.maybeOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: PircSpacing.stackXs,
      children: [
        for (final (index, sent) in files.indexed)
          () {
            final file = SharedFile(
              id: sent.upload,
              name: sent.name,
              mimeType: mimeTypeOf(sent.name),
            );
            return FileCard(
              key: ValueKey('sent-file-$index'),
              file: file,
              placed: session == null ? null : PlacedFile.work(session, file),
            );
          }(),
      ],
    );
  }
}

/// The files an agent handed over with `send_file`: the pictures as one
/// album, then a card for each other file.
class HandedFiles extends StatelessWidget {
  const HandedFiles({super.key, required this.tools});

  final List<ToolCall> tools;

  @override
  Widget build(BuildContext context) {
    final session = WorkSessionScope.maybeOf(context);
    final files = [
      for (final tool in tools)
        for (final call in [tool, ...tool.operations])
          if (call.status == 'succeeded') ?call.file,
    ];
    if (files.isEmpty) return const SizedBox.shrink();
    final pictures = [
      if (session != null)
        for (final file in files)
          if (file.isPicture) PlacedFile.work(session, file),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: PircSpacing.stackSm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: PircSpacing.stackXs,
        children: [
          if (pictures.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: SharedPictures(
                files: pictures,
                borderRadius: BorderRadius.circular(PircRadius.md),
              ),
            ),
          for (final file in files)
            if (session == null || !file.isPicture)
              FileCard(
                file: file,
                placed: session == null ? null : PlacedFile.work(session, file),
              ),
        ],
      ),
    );
  }
}
