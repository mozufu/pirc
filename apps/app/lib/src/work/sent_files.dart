import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../cache/snapshot_reads.dart';
import '../composer/attachment_strip.dart';
import '../files/save_button.dart';
import '../files/saves.dart';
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
class SentFiles extends ConsumerWidget {
  const SentFiles({super.key, required this.files});

  final List<SentFile> files;

  static const _width = 280.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = PircColorTokens.of(context);
    final session = WorkSessionScope.maybeOf(context);
    final saves = ref.watch(
      knownCapabilitiesProvider.select((c) => c?.takesLargeFiles ?? false),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: PircSpacing.stackXs,
      children: [
        for (final (index, file) in files.indexed)
          Container(
            key: ValueKey('sent-file-$index'),
            constraints: const BoxConstraints(
              maxWidth: _width,
              minHeight: PircSize.touchTargetPreferred,
            ),
            padding: const EdgeInsets.only(left: PircSpacing.stackMd),
            decoration: BoxDecoration(
              color: colors['surface.layer'],
              borderRadius: BorderRadius.circular(PircRadius.md),
              border: Border.all(color: colors['line.default']),
            ),
            child: Row(
              children: [
                Icon(
                  fileTypeIcon(mimeTypeOf(file.name)),
                  size: PircSize.iconBar,
                  color: colors['text.secondary'],
                ),
                const SizedBox(width: PircSpacing.stackSm),
                Expanded(
                  child: Semantics(
                    label: file.name,
                    child: ExcludeSemantics(
                      child: MiddleEllipsis(
                        file.name,
                        maxLines: 1,
                        style:
                            (Theme.of(context).textTheme.bodySmall ??
                                    const TextStyle())
                                .copyWith(color: colors['text.primary']),
                      ),
                    ),
                  ),
                ),
                if (session != null && saves)
                  SaveButton(
                    item: SaveItem.sent(session, file.upload, name: file.name),
                  )
                else
                  const SizedBox(width: PircSpacing.stackMd),
              ],
            ),
          ),
      ],
    );
  }
}
