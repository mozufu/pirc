import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../../l10n/app_localizations.dart';
import '../../format.dart';
import 'panel_common.dart';
import '../session_controller.dart';

/// The one or two reads of an open difference.
final _diffProvider = FutureProvider.autoDispose
    .family<List<Map>, ({PanelKey first, PanelKey? second})>((ref, keys) async {
      final reads = [
        ref.watch(panelReadProvider(keys.first).future),
        if (keys.second case final second?)
          ref.watch(panelReadProvider(second).future),
      ];
      return [for (final read in await Future.wait(reads)) read! as Map];
    });

/// 10a. Git (read only): `git/status` and `git/diff` for changes,
/// `git/log` and `git/commits/:sha` for history.
class GitPanel extends ConsumerStatefulWidget {
  const GitPanel({super.key, required this.sessionId});
  final String sessionId;

  @override
  ConsumerState<GitPanel> createState() => _GitPanelState();
}

class _GitPanelState extends ConsumerState<GitPanel> {
  bool _history = false;

  /// The open diff: a changed file (its staged part first, when it also
  /// changed since) or a commit.
  List<({String? heading, PanelKey key})>? _detail;
  String? _detailTitle;
  int? _generation;

  void _open(List<({String? heading, PanelKey key})> parts, String title) =>
      setState(() {
        _detail = parts;
        _detailTitle = title;
      });

  Widget _diff(
    BuildContext context,
    List<({String? heading, PanelKey key})> detail,
  ) {
    final l10n = AppLocalizations.of(context);
    final both = (
      first: detail.first.key,
      second: detail.length > 1 ? detail.last.key : null,
    );
    void reload() {
      for (final part in detail) {
        ref.invalidate(panelReadProvider(part.key));
      }
    }

    return PanelBody<List<Map>>(
      value: ref.watch(_diffProvider(both)),
      onRetry: reload,
      emptyText: l10n.gitNoDiff,
      isEmpty: (data) => data.every((d) => '${d['diff'] ?? ''}'.isEmpty),
      builder: (data) => DiffView(
        message: data.first['message'] as String?,
        parts: [
          for (final (i, d) in data.indexed)
            (
              heading: detail[i].heading,
              diff: '${d['diff']}',
              truncated: d['truncated'] == true,
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final id = widget.sessionId;
    final generation = bindingGeneration(ref, id);
    // Another folder since the last build: an open diff belongs to the old one.
    if (_generation != null && _generation != generation) _detail = null;
    _generation = generation;
    final detail = _detail;
    if (detail != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            dense: true,
            leading: IconButton(
              tooltip: l10n.back,
              icon: const Icon(LucideIcons.chevronLeft),
              onPressed: () => setState(() => _detail = null),
            ),
            title: Text(_detailTitle ?? ''),
          ),
          Expanded(child: _diff(context, detail)),
        ],
      );
    }
    final key = _history
        ? panelKey(
            id,
            'git/log',
            query: {'limit': '50'},
            sections: const [anyPanelChange],
            generation: generation,
          )
        : panelKey(
            id,
            'git/status',
            sections: const [anyPanelChange],
            generation: generation,
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              Expanded(
                child: Segmented<bool>(
                  key: const ValueKey('git-view-switch'),
                  items: [
                    SegmentedItem(false, l10n.gitChanges),
                    SegmentedItem(true, l10n.gitHistory),
                  ],
                  selected: _history,
                  onSelected: (v) => setState(() => _history = v),
                ),
              ),
              IconButton(
                tooltip: l10n.refresh,
                icon: const Icon(LucideIcons.refreshCw, size: 18),
                onPressed: () => ref.invalidate(panelReadProvider(key)),
              ),
            ],
          ),
        ),
        Expanded(
          child: PanelBody<Object?>(
            value: ref.watch(panelReadProvider(key)),
            onRetry: () => ref.invalidate(panelReadProvider(key)),
            emptyText: _history ? l10n.gitNoCommits : l10n.gitClean,
            isEmpty: (d) {
              final data = d as Map?;
              return _history
                  ? (data?['commits'] as List?)?.isEmpty ?? true
                  : data?['repo'] == true &&
                        ((data?['files'] as List?)?.isEmpty ?? true);
            },
            builder: (d) {
              final data = d! as Map;
              if (!_history && data['repo'] != true) {
                return PanelNote(
                  text: l10n.gitNotRepo,
                  icon: LucideIcons.gitBranch,
                );
              }
              return _history
                  ? _Log(
                      data: data,
                      onOpen: (sha, subject) => _open([
                        (
                          heading: null,
                          key: panelKey(
                            id,
                            'git/commits/$sha',
                            generation: generation,
                          ),
                        ),
                      ], subject),
                    )
                  : _Status(
                      data: data,
                      onOpen: (file) {
                        final index = '${file['index']}';
                        final worktree = '${file['worktree']}';
                        PanelKey diff([Map<String, String> flags = const {}]) =>
                            panelKey(
                              id,
                              'git/diff',
                              generation: generation,
                              query: {'path': '${file['path']}', ...flags},
                            );
                        final staged = index != '?' && index != ' ';
                        _open([
                          if (index == '?')
                            (heading: null, key: diff(const {'untracked': '1'}))
                          else if (staged && worktree == ' ')
                            (heading: null, key: diff(const {'staged': '1'}))
                          else if (staged) ...[
                            (
                              heading: l10n.gitStaged,
                              key: diff(const {'staged': '1'}),
                            ),
                            (heading: l10n.gitNotStaged, key: diff()),
                          ] else
                            (heading: null, key: diff()),
                        ], '${file['path']}');
                      },
                    );
            },
          ),
        ),
      ],
    );
  }
}

class _Status extends StatelessWidget {
  const _Status({required this.data, required this.onOpen});
  final Map data;
  final ValueChanged<Map> onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final files = (data['files'] as List? ?? const []).cast<Map>();
    return ListView(
      children: [
        ListTile(
          leading: const Icon(LucideIcons.gitBranch, size: 18),
          title: Text('${data['branch'] ?? l10n.gitDetached}'),
          subtitle: data['upstream'] == null
              ? null
              : Text(
                  l10n.gitAheadBehind(
                    '${data['upstream']}',
                    (data['ahead'] as num?)?.toInt() ?? 0,
                    (data['behind'] as num?)?.toInt() ?? 0,
                  ),
                ),
        ),
        for (final file in files)
          ListTile(
            dense: true,
            leading: Text(
              '${file['index']}${file['worktree']}',
              style: const TextStyle(fontFamily: 'monospace'),
            ),
            title: Text('${file['path']}'),
            onTap: () => onOpen(file),
          ),
        if (data['truncated'] == true)
          ListTile(dense: true, title: Text(l10n.gitStatusTruncated)),
      ],
    );
  }
}

class _Log extends ConsumerWidget {
  const _Log({required this.data, required this.onOpen});
  final Map data;
  final void Function(String sha, String subject) onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final commits = (data['commits'] as List? ?? const []).cast<Map>();
    return ListView(
      children: [
        for (final commit in commits)
          ListTile(
            dense: true,
            title: Text('${commit['subject']}'),
            subtitle: Text(
              '${commit['short']} · ${commit['author']} · '
              '${listTime(context, (commit['time'] as num?)?.toInt() ?? 0, now: ref.read(clockProvider)())}',
            ),
            onTap: () => onOpen('${commit['sha']}', '${commit['subject']}'),
          ),
        if (data['more'] == true)
          ListTile(
            dense: true,
            title: Text(l10n.gitOlderCommits(commits.length)),
          ),
      ],
    );
  }
}
