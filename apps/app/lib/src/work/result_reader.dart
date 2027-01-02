import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../conversation_card_layout.dart';
import '../message_share.dart';
import '../open_link.dart';
import '../scripts_note.dart';
import 'artifacts.dart';
import 'session_controller.dart';
import 'timeline.dart';
import 'work_side.dart';
import 'labels.dart';
import '../copy.dart';

/// The `side` query value that opens result [id] beside its conversation.
String resultSide(String id) => 'result:$id';

/// Where each reader is: the selected version (state) and the reading
/// position of every version (kept aside: scrolling rebuilds nothing),
/// while the app runs (P1, 3A).
final readerMemoryProvider =
    NotifierProvider<ReaderMemoryNotifier, Map<String, int>>(
      ReaderMemoryNotifier.new,
    );

class ReaderMemoryNotifier extends Notifier<Map<String, int>> {
  /// `<session>:<artifact>:<version>` → scroll offset.
  final offsets = <String, double>{};

  /// `<session>:<artifact>` → selected version.
  @override
  Map<String, int> build() => const {};

  void select(String key, int version) => state = {...state, key: version};
}

/// An assistant message with result blocks: its prose, then a card per
/// result.
MessageBuilder artifactEntry(String sessionId) => (context, message) {
  final artifacts = messageArtifacts(message);
  if (artifacts.isEmpty) return null;
  final prose = artifactProse(message);
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (prose.isNotEmpty || message.tools.isNotEmpty)
        AssistantMessage(message: message.copyWith(content: prose)),
      for (final artifact in artifacts)
        Padding(
          padding: const EdgeInsets.only(top: PircSpacing.stackMd),
          child: ResultCard(sessionId: sessionId, artifact: artifact),
        ),
    ],
  );
};

/// `ResultCard`: kind, version, state, title, summary; copy, share, open.
class ResultCard extends StatelessWidget {
  const ResultCard({
    super.key,
    required this.sessionId,
    required this.artifact,
  });

  final String sessionId;
  final Artifact artifact;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final state = switch (artifact.status) {
      'generating' => l10n.resultGenerating,
      'failed' => l10n.resultFailed,
      _ => null,
    };
    return ConversationCardFrame(
      child: Container(
        key: const ValueKey('result-card-surface'),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        decoration: BoxDecoration(
          color: colors['surface.layer'],
          borderRadius: BorderRadius.circular(PircRadius.lg),
          border: Border.all(
            color: colors['line.default'],
            width: PircSize.strokeBorder,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  LucideIcons.fileText,
                  size: PircSize.iconRow,
                  color: colors['accent.default'],
                ),
                const SizedBox(width: PircSpacing.stackSm),
                Expanded(
                  child: Text(
                    '${l10n.resultKind(artifact.kind)} · v${artifact.version}',
                    style: text.labelSmall,
                  ),
                ),
                if (state != null)
                  Text(
                    state,
                    style: text.labelSmall?.copyWith(
                      color: artifact.status == 'failed'
                          ? colors['status.danger']
                          : colors['text.secondary'],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(artifact.title, style: text.titleMedium),
            if (artifact.summary.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: PircSpacing.stackXs),
                child: Text(
                  artifact.summary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall,
                ),
              ),
            const SizedBox(height: PircSpacing.stackXs),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 2,
                runSpacing: PircSpacing.stackXs,
                children: [
                  _CopyShare(artifact: artifact),
                  _OpenButton(
                    label: artifact.status == 'generating'
                        ? l10n.resultReadSoFar
                        : l10n.resultOpen,
                    onPressed: () => context.go(
                      workLocation(
                        sessionId,
                        side: resultSide(artifact.id),
                        context: context,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OpenButton extends StatelessWidget {
  const _OpenButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    style: TextButton.styleFrom(
      minimumSize: const Size(0, PircSize.touchTargetMin),
      padding: const EdgeInsets.symmetric(horizontal: PircSpacing.stackMd),
    ),
    onPressed: onPressed,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(LucideIcons.arrowUpRight, size: 18),
        const SizedBox(width: 6),
        Flexible(child: Text(label, textAlign: TextAlign.center)),
      ],
    ),
  );
}

class _CopyShare extends ConsumerWidget {
  const _CopyShare({required this.artifact});
  final Artifact artifact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: l10n.copy,
          icon: const Icon(LucideIcons.copy, size: 18),
          onPressed: () => copyText(context, artifact.shareText),
        ),
        IconButton(
          tooltip: l10n.share,
          icon: const Icon(LucideIcons.share2, size: 18),
          onPressed: () => shareMessage(
            context,
            ref,
            artifact.shareText,
            subject: artifact.title,
          ),
        ),
      ],
    );
  }
}

/// The versions of a result, equal while none of them changed.
@immutable
class _Versions {
  _Versions(this.list)
    : _content = [for (final a in list) (a.messageId, jsonEncode(a.data))];

  final List<Artifact> list;
  final List<(String, String)> _content;

  @override
  bool operator ==(Object other) =>
      other is _Versions && listEquals(other._content, _content);

  @override
  int get hashCode => Object.hashAll(_content);
}

/// `ResultReader`: one result, by version. A newer version shows a note
/// with "Switch to vN"; the reader never switches by itself, and each
/// version keeps its own reading position.
class ResultReader extends ConsumerStatefulWidget {
  const ResultReader({
    super.key,
    required this.sessionId,
    required this.artifactId,
    required this.onClose,
  });

  final String sessionId;
  final String artifactId;
  final VoidCallback onClose;

  @override
  ConsumerState<ResultReader> createState() => _ResultReaderState();
}

class _ResultReaderState extends ConsumerState<ResultReader> {
  ScrollController? _scroll;
  int? _scrollVersion;

  String get _key => '${widget.sessionId}:${widget.artifactId}';

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  /// A controller per version, starting at that version's saved position
  /// and saving it as the reader scrolls.
  ScrollController _controllerFor(int version) {
    if (_scrollVersion == version && _scroll != null) return _scroll!;
    final offsets = ref.read(readerMemoryProvider.notifier).offsets;
    final key = '$_key:$version';
    _scroll?.dispose();
    _scrollVersion = version;
    final scroll = ScrollController(initialScrollOffset: offsets[key] ?? 0);
    scroll.addListener(() => offsets[key] = scroll.offset);
    return _scroll = scroll;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final versions = ref
        .watch(
          sessionControllerProvider(widget.sessionId).select(
            (view) => _Versions(
              artifactVersions(
                view.state?.messages ?? const <Message>[],
                widget.artifactId,
              ),
            ),
          ),
        )
        .list;
    if (versions.isEmpty) {
      return Scaffold(
        appBar: PircTopBar.appBar(
          leading: IconButton(
            tooltip: l10n.close,
            icon: const Icon(LucideIcons.x),
            onPressed: widget.onClose,
          ),
        ),
        body: Center(child: Text(l10n.resultMissing)),
      );
    }
    final memory = ref.watch(readerMemoryProvider);
    final latest = versions.last;
    // The first time: the latest, or the last good one when it failed.
    final remembered = memory[_key];
    final selected =
        versions.where((a) => a.version == remembered).firstOrNull ??
        (latest.status == 'failed'
            ? versions.lastWhere(
                (a) => a.status == 'complete',
                orElse: () => latest,
              )
            : latest);
    if (remembered == null) {
      Future.microtask(
        () => ref
            .read(readerMemoryProvider.notifier)
            .select(_key, selected.version),
      );
    }
    final newer = latest.version > selected.version ? latest : null;
    void select(Artifact a) {
      ref.read(readerMemoryProvider.notifier).select(_key, a.version);
    }

    return Scaffold(
      appBar: PircTopBar.appBar(
        leading: IconButton(
          tooltip: l10n.close,
          icon: const Icon(LucideIcons.x),
          onPressed: widget.onClose,
        ),
        title: '${selected.title} · v${selected.version}',
        actions: [
          if (versions.length > 1)
            PircActionMenu<int>(
              tooltip: l10n.resultVersions,
              icon: LucideIcons.history,
              value: selected.version,
              selectionGroup: true,
              items: [
                for (final a in versions)
                  PircSelectOption(value: a.version, label: 'v${a.version}'),
              ],
              onSelected: (v) =>
                  select(versions.firstWhere((a) => a.version == v)),
            ),
          _CopyShare(artifact: selected),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (newer != null)
            Material(
              color: colors['accent.soft'],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.resultNewer(newer.version),
                        style: text.bodySmall,
                      ),
                    ),
                    TextButton(
                      onPressed: () => select(newer),
                      child: Text(l10n.resultSwitch(newer.version)),
                    ),
                  ],
                ),
              ),
            ),
          if (selected.status == 'generating')
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                l10n.resultGenerating,
                textAlign: TextAlign.center,
                style: text.bodySmall,
              ),
            ),
          if (latest.status == 'failed' && selected.version != latest.version)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                l10n.resultFailedShowingLast(latest.version),
                textAlign: TextAlign.center,
                style: text.bodySmall?.copyWith(color: colors['status.danger']),
              ),
            ),
          Expanded(
            child: ListView(
              key: ValueKey('reader-${selected.version}'),
              controller: _controllerFor(selected.version),
              padding: const EdgeInsets.all(PircSpacing.stackXl),
              children: [_Body(artifact: selected)],
            ),
          ),
        ],
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.artifact});
  final Artifact artifact;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    switch (artifact.kind) {
      case 'markdown':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (NativeMarkdown.holdsScripts(artifact.content))
              const ScriptsNote(),
            NativeMarkdown(
              source: artifact.content,
              streaming: artifact.status == 'generating',
              onLink: (href) => askToOpenLink(context, href),
            ),
          ],
        );
      case 'code':
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: PircSelectableText(
            artifact.content,
            style: PircType.monoCode.style(color: colors['code.text']),
          ),
        );
      case 'table':
        final columns = artifact.columns;
        if (columns.isEmpty) return Text(l10n.resultNoColumns);
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            columns: [for (final c in columns) DataColumn(label: Text(c))],
            rows: [
              for (final row in artifact.rows)
                DataRow(
                  cells: [
                    for (var i = 0; i < columns.length; i++)
                      DataCell(
                        PircSelectableText(i < row.length ? row[i] : ''),
                      ),
                  ],
                ),
            ],
          ),
        );
      default:
        // Not supported here: the summary (or the text) as Markdown.
        final shown = artifact.summary.isNotEmpty
            ? artifact.summary
            : artifact.content;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.resultUnsupported,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            // Also when the summary stands for a document with scripts.
            if (NativeMarkdown.holdsScripts(artifact.content) ||
                NativeMarkdown.holdsScripts(artifact.summary))
              const ScriptsNote(),
            NativeMarkdown(
              source: shown,
              onLink: (href) => askToOpenLink(context, href),
            ),
          ],
        );
    }
  }
}
