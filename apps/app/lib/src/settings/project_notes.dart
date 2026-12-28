import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../diagnostics/shown_error.dart';
import 'settings_widgets.dart';

/// Whether the Gateway serves the notes of each repository.
bool _offered(WidgetRef ref) => ref.watch(
  connectionProvider.select(
    (s) => s.connection?.capabilities.projectMemory.usable ?? false,
  ),
);

final _projectsProvider = FutureProvider.autoDispose<List<Map>>((ref) async {
  watchHint(ref, 'memory_changed');
  final answer = await MemoryApi(requireApi(ref)).projects();
  return (answer['projects'] as List? ?? const []).cast<Map>();
});

/// One project's page with all of its notes.
final _projectProvider = FutureProvider.autoDispose
    .family<Map<String, Object?>, (String, String)>((ref, at) async {
      watchHint(ref, 'memory_changed');
      final api = MemoryApi(requireApi(ref));
      final first = await api.project(at.$1, at.$2);
      final notes = <Object?>[...first['notes'] as List? ?? const []];
      var cursor = first['cursor'];
      while (cursor is Map) {
        final next = await api.project(at.$1, at.$2, cursor: cursor);
        notes.addAll(next['notes'] as List? ?? const []);
        cursor = next['cursor'];
      }
      return {...first, 'notes': notes};
    });

/// The "Project notes" group of the memory page: one row for each repository
/// with notes. Nothing where there are none.
class ProjectNotesGroup extends ConsumerWidget {
  const ProjectNotesGroup({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!_offered(ref)) return const SizedBox.shrink();
    final projects = ref.watch(_projectsProvider).value ?? const [];
    if (projects.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupLabel(l10n.projectNotes),
        GroupedList(
          children: [
            for (final p in projects)
              GroupedRow(
                title: '${p['name']}',
                subtitle: [
                  l10n.projectNotesCount(p['notes'] as int? ?? 0),
                  if (p['online'] == false) l10n.projectNotesOffline,
                ].join(' · '),
                wrapSubtitle: true,
                trailing: const SettingsChevron(),
                onTap: () => unawaited(
                  context.push(
                    Uri(
                      pathSegments: [
                        '',
                        'settings',
                        'memory',
                        '${p['nodeId']}',
                        '${p['ledgerKey']}',
                      ],
                      queryParameters: {'name': '${p['name']}'},
                    ).toString(),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// The notes of one repository: what its conversations have learned, what
/// could not be learned from, and, after a Node was restored from a backup,
/// where to start again.
class ProjectNotesPage extends ConsumerStatefulWidget {
  const ProjectNotesPage({
    super.key,
    required this.node,
    required this.ledger,
    this.name,
  });

  final String node;
  final String ledger;
  final String? name;

  @override
  ConsumerState<ProjectNotesPage> createState() => _ProjectNotesPageState();
}

class _ProjectNotesPageState extends ConsumerState<ProjectNotesPage> {
  ShownError? _failure;
  bool _unknown = false;
  bool _busy = false;

  (String, String) get _at => (widget.node, widget.ledger);

  Future<void> _run(Future<void> Function(MemoryApi api) action) async {
    final api = ref.read(apiProvider);
    if (!mounted || _busy || api == null) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await action(MemoryApi(api));
    } on PircException catch (error) {
      if (!mounted) return;
      if (ref.read(connectionProvider.notifier).report(error)) return;
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      final unknown = error is TransportException;
      setState(() {
        _unknown = unknown;
        _failure = ShownError.of(
          error,
          unknown ? l10n.memoryChangeUnknown : l10n.memoryChangeFailed,
        );
      });
    } finally {
      // What is shown is read again, whether or not the change went through.
      if (mounted) {
        setState(() => _busy = false);
        ref.invalidate(_projectProvider(_at));
      }
    }
  }

  Future<void> _confirmed(
    String title,
    String message,
    Future<void> Function(MemoryApi api) action, {
    String? confirm,
  }) async {
    final l10n = AppLocalizations.of(context);
    final sure = await showPircConfirmSheet(
      context,
      title: title,
      message: message,
      confirmLabel: confirm ?? title,
      cancelLabel: l10n.cancel,
      danger: true,
    );
    if (sure) await _run(action);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(_projectProvider(_at));
    return SettingsPage(
      title: widget.name ?? l10n.projectNotes,
      children: [
        if (_failure != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: PircInlineNotice(
              key: const ValueKey('project-notes-error'),
              tone: _unknown
                  ? PircInlineNoticeTone.warning
                  : PircInlineNoticeTone.danger,
              text: _failure!.text,
              reference: requestReference(context, _failure!.requestId),
            ),
          ),
        ...switch (value) {
          AsyncValue(:final value?) => _content(context, value),
          AsyncValue(:final error?) when error is! NotConnected => [
            SettingsErrorState(
              message: l10n.listFailed,
              requestId: shownRequestId(error),
              retryLabel: l10n.retry,
              onRetry: () => ref.invalidate(_projectProvider(_at)),
            ),
          ],
          _ => [const SettingsLoading()],
        },
      ],
    );
  }

  List<Widget> _content(BuildContext context, Map<String, Object?> data) {
    final l10n = AppLocalizations.of(context);
    final state = data['state'];
    final notes = (data['notes'] as List? ?? const []).cast<Map>();
    final omitted = data['omitted'] as int? ?? 0;
    final skipped = <String, int>{};
    for (final s in (data['skipped'] as List? ?? const []).cast<Map>()) {
      final reason = switch (s['reason']) {
        'too_large' => l10n.projectNotesSkippedTooLarge,
        'incomplete' => l10n.projectNotesSkippedCutOff,
        _ => l10n.projectNotesSkippedInvalid,
      };
      skipped[reason] = (skipped[reason] ?? 0) + 1;
    }
    final changeable = state == 'active';
    // Then only the Gateway's copy keeps everyone's notes.
    final shared = data['shared'] == true;
    final notice = switch (state) {
      'rolled_back' => l10n.projectNotesRolledBack,
      'node_offline' => l10n.projectNotesGatewayCopy,
      'node_update_required' => l10n.projectNotesNodeUpdate,
      'cutover_required' => l10n.projectNotesNotStarted,
      _ => null,
    };
    Widget restore(String from, String title, String loses) =>
        SettingsControlRow(
          key: ValueKey('project-notes-from-$from'),
          title: title,
          subtitle: loses,
          wrapSubtitle: true,
          enabled: !_busy,
          control: const SettingsChevron(),
          onTap: _busy
              ? null
              : () => unawaited(
                  _confirmed(
                    title,
                    loses,
                    (api) =>
                        api.restoreProject(widget.node, widget.ledger, from),
                    confirm: l10n.projectNotesStart,
                  ),
                ),
        );
    return [
      if (notice != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: PircInlineNotice(
            tone: state == 'rolled_back'
                ? PircInlineNoticeTone.warning
                : PircInlineNoticeTone.info,
            text: notice,
          ),
        ),
      if (state == 'rolled_back') ...[
        const SizedBox(height: PircSpacing.stackLg),
        GroupedList(
          children: [
            if (!shared)
              restore(
                'node',
                l10n.projectNotesFromNode,
                l10n.projectNotesFromNodeLoses,
              ),
            restore(
              'gateway',
              l10n.projectNotesFromGateway,
              l10n.projectNotesFromGatewayLoses,
            ),
          ],
        ),
        if (shared) GroupNote(l10n.projectNotesShared),
      ],
      const SizedBox(height: PircSpacing.stackLg),
      GroupedList(
        children: notes.isEmpty
            ? [GroupedRow(title: l10n.projectNotesNone)]
            : [
                for (final n in notes)
                  SettingsControlRow(
                    title: '${n['content']}',
                    subtitle: n['replaced'] == true
                        ? l10n.projectNotesReplaced
                        : null,
                    wrapSubtitle: true,
                    control: changeable
                        ? TextButton(
                            onPressed: _busy
                                ? null
                                : () => unawaited(
                                    _run(
                                      (api) => api.forgetProjectNote(
                                        widget.node,
                                        widget.ledger,
                                        '${n['id']}',
                                      ),
                                    ),
                                  ),
                            child: Text(l10n.memoryForget),
                          )
                        : null,
                  ),
              ],
      ),
      if (omitted > 0) GroupNote(l10n.projectNotesOmitted(omitted)),
      if (skipped.isNotEmpty) ...[
        GroupLabel(l10n.projectNotesSkipped),
        GroupedList(
          children: [
            for (final MapEntry(:key, :value) in skipped.entries)
              SettingsControlRow(
                title: key,
                inlineTextValue: true,
                control: Text('$value'),
              ),
          ],
        ),
      ],
      if (changeable && notes.isNotEmpty) ...[
        const SizedBox(height: PircSpacing.stackLg),
        GroupedList(
          children: [
            GroupedRow(
              key: const ValueKey('project-notes-remove-all'),
              title: l10n.projectNotesRemoveAll,
              titleColor: PircColorTokens.of(context)['status.danger'],
              enabled: !_busy,
              onTap: () => unawaited(
                _confirmed(
                  l10n.projectNotesRemoveAll,
                  l10n.projectNotesRemoveAllMessage,
                  (api) => api.clearProject(widget.node, widget.ledger),
                ),
              ),
            ),
          ],
        ),
      ],
    ];
  }
}
