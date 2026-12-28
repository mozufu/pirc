import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';

import '../../../l10n/app_localizations.dart';
import '../../cache/snapshot_reads.dart';
import '../../connection/data.dart';
import '../../diagnostics/shown_error.dart';
import '../../format.dart';
import 'panel_common.dart';
import '../labels.dart';

/// 10e. Checkpoints (default F): the list, a preview, the recovery job and
/// "continue". Recovery is a user action and needs the control lease.
class CheckpointsPanel extends ConsumerStatefulWidget {
  const CheckpointsPanel({super.key, required this.sessionId});
  final String sessionId;

  @override
  ConsumerState<CheckpointsPanel> createState() => _CheckpointsPanelState();
}

class _CheckpointsPanelState extends ConsumerState<CheckpointsPanel> {
  String? _open;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final key = panelKey(
      widget.sessionId,
      'checkpoints',
      sections: const ['checkpoints'],
    );
    final value = ref.watch(panelReadProvider(key));
    final data = value.value as Map?;
    final captures = (data?['captures'] as List? ?? const []).cast<Map>();
    final capture = captures.where((c) => '${c['id']}' == _open).firstOrNull;
    if (capture != null) {
      return _Capture(
        sessionId: widget.sessionId,
        capture: capture,
        jobs: [
          for (final job in (data?['jobs'] as List? ?? const []).cast<Map>())
            if (job['captureId'] == capture['id']) job,
        ],
        onChanged: () => ref.invalidate(panelReadProvider(key)),
        onBack: () => setState(() => _open = null),
      );
    }
    return PanelBody<Object?>(
      value: value,
      onRetry: () => ref.invalidate(panelReadProvider(key)),
      emptyText: l10n.checkpointsEmpty,
      isEmpty: (d) => ((d as Map?)?['captures'] as List?)?.isEmpty ?? true,
      builder: (d) {
        if ((d! as Map)['enabled'] == false) {
          return PanelNote(
            text: l10n.checkpointsOff,
            icon: LucideIcons.history,
          );
        }
        return ListView(
          children: [
            for (final c in captures)
              ListTile(
                leading: Icon(
                  c['pinned'] == true ? LucideIcons.pin : LucideIcons.history,
                  size: 18,
                ),
                title: Text(
                  listTime(
                    context,
                    (c['created'] as num?)?.toInt() ?? 0,
                    now: ref.read(clockProvider)(),
                  ),
                ),
                subtitle: Text(
                  l10n.checkpointsFiles(
                    (c['operations'] as List? ?? const []).length,
                  ),
                ),
                onTap: () => setState(() => _open = '${c['id']}'),
              ),
          ],
        );
      },
    );
  }
}

/// Why a recorded step cannot be undone, or null when it can.
String? _whyNot(AppLocalizations l10n, Map op) {
  final state = '${op['state']}';
  if (state == 'uncovered') return l10n.checkpointWhyUntracked;
  if (state == 'failed') return l10n.checkpointWhyFailed;
  if (state != 'observed') return l10n.checkpointWhyUnfinished;
  for (final side in [op['before'], op['after']]) {
    if (side is! Map || side['kind'] != 'excluded') continue;
    return switch (side['reason']) {
      'store_full' || 'store_unavailable' => l10n.checkpointWhyStoreFull,
      'unreadable' => l10n.checkpointWhyUnreadable,
      'file_limit' => l10n.checkpointWhyTooLarge,
      'nested_repository' => l10n.checkpointWhyRepository,
      'git_ignored' => l10n.checkpointWhyIgnored,
      _ => l10n.checkpointWhyNotRecorded,
    };
  }
  return null;
}

/// The changes picked at first: the last one of each file that can be undone.
Set<String> _firstPick(AppLocalizations l10n, List<Map> operations) => {
  ...{
    for (final op in operations)
      if (_whyNot(l10n, op) == null) '${op['path']}': '${op['id']}',
  }.values,
};

class _Capture extends ConsumerStatefulWidget {
  const _Capture({
    required this.sessionId,
    required this.capture,
    required this.jobs,
    required this.onChanged,
    required this.onBack,
  });

  final String sessionId;
  final Map capture;

  /// The copies prepared from this run which have not been released.
  final List<Map> jobs;
  final VoidCallback onChanged;
  final VoidCallback onBack;

  @override
  ConsumerState<_Capture> createState() => _CaptureState();
}

class _CaptureState extends ConsumerState<_Capture> {
  Set<String>? _picked;
  Map? _preview;

  /// The request for the previewed copy: a repeat after a lost answer is
  /// answered with the same copy.
  String? _requestKey;
  String? _requestRevision;

  /// Copies made here which the list does not have yet.
  final _made = <String, Map>{};
  final _released = <String>{};
  final _keep = <String>{};
  ShownError? _error;
  bool _busy = false;

  String get _base =>
      'checkpoints/${Uri.encodeComponent('${widget.capture['id']}')}';

  List<Map> get _operations =>
      (widget.capture['operations'] as List? ?? const []).cast<Map>();

  String _recovery(Map job, String action) => sessionPath(
    widget.sessionId,
    '$_base/recoveries/${Uri.encodeComponent('${job['id']}')}/$action',
  );

  Future<void> _run(Future<void> Function(ApiClient api) action) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action(api);
    } on PircException catch (error) {
      if (!mounted) return;
      setState(() => _error = ShownError.of(error));
      // A copy may have been made, or become out of date.
      widget.onChanged();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Map<String, Object?> _selection() => {
    'operations': _picked!.toList(),
    // Picking a change and reading what happens to it is the review.
    'reviewObservational': true,
  };

  Future<void> _previewIt() => _run((api) async {
    final reply = await api.post(
      sessionPath(widget.sessionId, '$_base/preview'),
      _selection(),
    );
    if (!mounted) return;
    setState(() {
      _preview = reply as Map?;
      final revision = '${_preview?['revision']}';
      if (revision != _requestRevision) {
        _requestRevision = revision;
        _requestKey = randomId();
      }
    });
  });

  Future<void> _recover() => _run((api) async {
    final lease = leaseBody(ref, widget.sessionId);
    if (lease == null) return;
    final reply = await api
        .post(sessionPath(widget.sessionId, '$_base/recoveries'), {
          'version': _preview!['version'],
          'key': _requestKey,
          'previewRevision': _preview!['revision'],
          ..._selection(),
          ...lease,
        });
    if (!mounted) return;
    setState(() {
      if (reply case final Map job) {
        _made['${job['id']}'] = job;
        _released.remove('${job['id']}');
      }
      _preview = null;
    });
    widget.onChanged();
  });

  Future<void> _continue(Map job) => _run((api) async {
    final lease = leaseBody(ref, widget.sessionId);
    if (lease == null) return;
    final reply = await api.post(_recovery(job, 'continue'), {
      'revision': job['revision'],
      'acceptUnresolved': _keep.contains('${job['id']}'),
      ...lease,
    });
    final session = (reply as Map?)?['session'];
    if (session is Map) _openSession('${session['id']}');
  });

  void _openSession(String id) {
    if (!mounted) return;
    context.go(Uri(path: '/work', queryParameters: {'open': id}).toString());
  }

  Future<void> _release(Map job) => _run((api) async {
    final lease = leaseBody(ref, widget.sessionId);
    if (lease == null) return;
    await api.post(_recovery(job, 'release'), lease);
    if (!mounted) return;
    setState(() {
      _made.remove('${job['id']}');
      _released.add('${job['id']}');
    });
    widget.onChanged();
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final control = canControl(ref, widget.sessionId);
    final operations = _operations;
    final picked = _picked ??= _firstPick(l10n, operations);
    final listed = {for (final job in widget.jobs) '${job['id']}'};
    final jobs = [
      for (final job in _made.values)
        if (!listed.contains('${job['id']}')) job,
      for (final job in widget.jobs)
        if (!_released.contains('${job['id']}')) job,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: l10n.back,
              icon: const Icon(LucideIcons.chevronLeft),
              onPressed: widget.onBack,
            ),
            Expanded(
              child: Text(
                l10n.checkpointsCoverage,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
        if (!control) ReadOnlyNote(sessionId: widget.sessionId),
        Expanded(
          child: ListView(
            children: [
              if (_error case final error?)
                ListTile(
                  title: Text(error.text),
                  subtitle: error.requestId == null
                      ? null
                      : RequestIdText(error.requestId),
                ),
              if (jobs.isNotEmpty) ...[
                ListTile(dense: true, title: Text(l10n.checkpointsCopies)),
                for (final job in jobs) ..._jobRows(context, job, control),
                const Divider(),
              ],
              for (final op in operations) _operationRow(l10n, operations, op),
              if (widget.capture['operationsTruncated'] == true)
                ListTile(
                  dense: true,
                  title: Text(l10n.checkpointsOnlyFirst(operations.length)),
                ),
              if (_preview case final preview?)
                ListTile(
                  title: Text(l10n.checkpointsPreview),
                  subtitle: Text(
                    [
                      l10n.checkpointsPreviewBody(
                        (preview['copiedBytes'] as num?)?.toInt() ?? 0,
                        ((preview['exclusions'] as Map?) ?? const {}).length,
                      ),
                      l10n.checkpointsUndoNote,
                      l10n.checkpointsNotCopied,
                    ].join('\n'),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Align(
            alignment: Alignment.centerRight,
            child: _preview != null
                ? FilledButton(
                    onPressed: _busy || !control ? null : _recover,
                    child: Text(l10n.checkpointsRecover),
                  )
                : OutlinedButton(
                    onPressed: _busy || picked.isEmpty ? null : _previewIt,
                    child: Text(l10n.checkpointsPreviewAction),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _operationRow(AppLocalizations l10n, List<Map> operations, Map op) {
    final picked = _picked!;
    final id = '${op['id']}';
    final path = '${op['path'] ?? ''}';
    final why = _whyNot(l10n, op);
    final samePath = {
      for (final other in operations)
        if (other['path'] == op['path']) '${other['id']}',
    };
    return CheckboxListTile(
      dense: true,
      value: picked.contains(id),
      onChanged: why != null
          ? null
          : (on) => setState(() {
              if (on == true) {
                picked
                  ..removeAll(samePath)
                  ..add(id);
              } else {
                picked.remove(id);
              }
              _preview = null;
            }),
      title: Text(path.isEmpty ? '${op['tool']}' : path),
      subtitle: Text(
        '${op['tool']} · ${why ?? (!picked.contains(id) && samePath.any(picked.contains) ? l10n.checkpointWhySamePath : l10n.checkpointOperationState('${op['state']}'))}',
      ),
    );
  }

  List<Widget> _jobRows(BuildContext context, Map job, bool control) {
    final l10n = AppLocalizations.of(context);
    final id = '${job['id']}';
    final state = '${job['state']}';
    final manifest = job['manifest'] as Map? ?? const {};
    final paths = (manifest['paths'] as List? ?? const []).cast<Map>();
    final leftOut = (manifest['exclusions'] as Map?)?.length ?? 0;
    final continuation = job['continuation'] as Map?;
    final usable = state == 'ready' || state == 'opened';
    final unresolved = paths.any(
      (p) => p['status'] != 'inverse_reviewed_observation',
    );
    final released =
        continuation == null &&
        (ref.watch(knownCapabilitiesProvider)?.supportsCheckpointRelease ??
            false);
    return [
      ListTile(
        title: Text(l10n.checkpointsJob(l10n.checkpointJobState(state))),
        subtitle: Text(
          [
            for (final p in paths)
              '${p['path']}: ${switch (p['status']) {
                'inverse_reviewed_observation' => l10n.checkpointPathUndone,
                'conflict' => l10n.checkpointPathConflict,
                'excluded' => l10n.checkpointPathExcluded,
                _ => l10n.checkpointPathNotReviewed,
              }}',
            if (leftOut > 0) l10n.checkpointsLeftOut(leftOut),
            l10n.checkpointsNotCopied,
          ].join('\n'),
        ),
      ),
      if (state == 'ready' && unresolved)
        CheckboxListTile(
          dense: true,
          value: _keep.contains(id),
          onChanged: (on) =>
              setState(() => on == true ? _keep.add(id) : _keep.remove(id)),
          title: Text(l10n.checkpointsKeep),
        ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: [
            if (released)
              TextButton(
                onPressed: _busy || !control ? null : () => _release(job),
                child: Text(l10n.checkpointsRelease),
              ),
            if (continuation case final opened?)
              FilledButton(
                onPressed: () => _openSession('${opened['sessionId']}'),
                child: Text(l10n.checkpointsOpen),
              )
            else if (usable)
              FilledButton(
                onPressed:
                    _busy ||
                        !control ||
                        (state == 'ready' && unresolved && !_keep.contains(id))
                    ? null
                    : () => _continue(job),
                child: Text(l10n.checkpointsContinue),
              ),
          ],
        ),
      ),
    ];
  }
}
