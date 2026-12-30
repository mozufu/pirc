import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../reason_words.dart';
import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../diagnostics/shown_error.dart';
import 'memory_proposal_card.dart';
import 'project_notes.dart';
import 'settings_widgets.dart';

/// Reads a settings page's data; read again on `memory_changed` for memory
/// and `schedules_changed` for calendar access (which the Gateway also
/// announces with it).
final _memoryProvider = FutureProvider.autoDispose<Map<String, Object?>>((ref) {
  watchHint(ref, 'memory_changed');
  return MemoryApi(requireApi(ref)).view();
});

final _modesProvider = FutureProvider.autoDispose<List<Map<String, Object?>>>(
  (ref) => ModesApi(requireApi(ref)).list(),
);

final _calendarAccessProvider =
    FutureProvider.autoDispose<Map<String, Object?>>((ref) async {
      watchHint(ref, 'schedules_changed');
      return (await requireApi(ref).get('/api/calendar/permissions') as Map)
          .cast<String, Object?>();
    });

/// Loading and failed states of a settings page; [onRetry] reads again.
List<Widget> _states<T>(
  BuildContext context,
  AsyncValue<T> value,
  VoidCallback onRetry,
  List<Widget> Function(T data) builder,
) {
  final l10n = AppLocalizations.of(context);
  return switch (value) {
    AsyncValue(:final value?) => builder(value),
    AsyncValue(:final error?) when error is! NotConnected => [
      SettingsErrorState(
        message: l10n.listFailed,
        requestId: shownRequestId(error),
        retryLabel: l10n.retry,
        onRetry: onRetry,
      ),
    ],
    _ => [const SettingsLoading()],
  };
}

/// Memory: what the agent remembers about the user, its notes, its
/// proposals to approve or reject, and removed entries to restore. Only the
/// agent writes entries; the user can forget one.
class MemoryPage extends ConsumerStatefulWidget {
  const MemoryPage({super.key});

  @override
  ConsumerState<MemoryPage> createState() => _MemoryPageState();
}

class _MemoryPageState extends ConsumerState<MemoryPage> {
  ShownError? _failure;
  bool _failureUnknown = false;
  bool _busy = false;
  bool _checking = false;

  bool get _blocked => _busy || _checking || _failureUnknown;

  Future<void> _run(Future<Object?> Function() action) async {
    if (!mounted || _blocked) return;
    setState(() {
      _busy = true;
      _failure = null;
      _failureUnknown = false;
    });
    try {
      await action();
    } on PircException catch (error) {
      if (!mounted) return;
      if (ref.read(connectionProvider.notifier).report(error)) return;
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      final unknown = error is TransportException;
      setState(() {
        _failureUnknown = unknown;
        _failure = ShownError.of(
          error,
          unknown
              ? l10n.memoryChangeUnknown
              // The entry is read again below and shown as it is now.
              : error is ApiError && error.status == 409
              ? l10n.memoryEntryChanged
              : l10n.memoryChangeFailed,
        );
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        ref.invalidate(_memoryProvider);
      }
    }
  }

  /// Only reads memory again; never repeats the failed change. The warning
  /// and disabled actions stay until a read succeeds.
  Future<void> _check() async {
    if (!mounted || _checking || _busy) return;
    setState(() => _checking = true);
    ref.invalidate(_memoryProvider);
    try {
      await ref.read(_memoryProvider.future);
      if (!mounted) return;
      setState(() {
        _failure = null;
        _failureUnknown = false;
      });
    } catch (_) {
      // Keep the unknown outcome and Check status available for another read.
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(_memoryProvider);
    final memory = MemoryApi(
      ref.watch(apiProvider) ?? ApiClient(_NoTransport()),
    );
    void act(Future<Object?> Function() action) => unawaited(_run(action));
    final blocked = _blocked;
    Widget entry(Map e, {bool removed = false}) => SettingsControlRow(
      title: '${e['content']}',
      control: removed
          ? TextButton(
              onPressed: blocked
                  ? null
                  : () => act(() => memory.restore('${e['id']}')),
              child: Text(l10n.memoryRestore),
            )
          : TextButton(
              onPressed: blocked
                  ? null
                  : () => act(() => memory.forget('${e['id']}')),
              child: Text(l10n.memoryForget),
            ),
    );
    return SettingsPage(
      title: l10n.settingsMemory,
      children: [
        if (_failure != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: PircInlineNotice(
              key: const ValueKey('memory-action-error'),
              tone: _failureUnknown
                  ? PircInlineNoticeTone.warning
                  : PircInlineNoticeTone.danger,
              text: _failure!.text,
              reference: requestReference(context, _failure!.requestId),
              actionLabel: _failureUnknown ? l10n.checkStatus : null,
              actionKey: const ValueKey('memory-action-check'),
              onAction: _failureUnknown && !_checking && !_busy ? _check : null,
            ),
          ),
        ..._states(context, value, () => ref.invalidate(_memoryProvider), (
          data,
        ) {
          final proposals = (data['proposals'] as List? ?? const [])
              .cast<Map>();
          final user = (data['user'] as List? ?? const []).cast<Map>();
          final notes = (data['notes'] as List? ?? const []).cast<Map>();
          final removed = (data['removed'] as List? ?? const []).cast<Map>();
          return [
            if (proposals.isNotEmpty) ...[
              GroupLabel(l10n.memoryProposals),
              GroupedList(
                children: [
                  for (final p in proposals)
                    MemoryProposalCard(
                      key: ValueKey('memory-proposal-${p['id']}'),
                      proposal: p,
                      chat:
                          (data['sessions'] as Map?)?[p['sessionId']]
                              as String?,
                      onReject: blocked
                          ? null
                          : () => act(() => memory.reject('${p['id']}')),
                      onApprove: blocked
                          ? null
                          : () => act(
                              () => memory.approve(
                                '${p['id']}',
                                targetRevision:
                                    (p['target'] as Map?)?['revision'] as int?,
                              ),
                            ),
                    ),
                ],
              ),
            ],
            GroupLabel(l10n.memoryAboutYou),
            GroupedList(
              children: user.isEmpty
                  ? [GroupedRow(title: l10n.memoryNone)]
                  : [for (final e in user) entry(e)],
            ),
            if (notes.isNotEmpty) ...[
              GroupLabel(l10n.memoryNotes),
              GroupedList(children: [for (final e in notes) entry(e)]),
            ],
            if (removed.isNotEmpty) ...[
              GroupLabel(l10n.memoryRemoved),
              GroupedList(
                children: [for (final e in removed) entry(e, removed: true)],
              ),
            ],
          ];
        }),
        const ProjectNotesGroup(),
      ],
    );
  }
}

/// Calendar and agent access: may agents read the calendar, and may they
/// propose changes (`/api/calendar/permissions`).
class CalendarAccessPage extends ConsumerStatefulWidget {
  const CalendarAccessPage({super.key});

  @override
  ConsumerState<CalendarAccessPage> createState() => _CalendarAccessPageState();
}

class _CalendarAccessPageState extends ConsumerState<CalendarAccessPage> {
  ShownError? _failure;
  bool _failureUnknown = false;
  bool _busy = false;
  bool _checking = false;

  bool get _blocked => _busy || _checking || _failureUnknown;

  Future<void> _set(bool read, bool propose) async {
    if (!mounted || _blocked) return;
    setState(() {
      _busy = true;
      _failure = null;
      _failureUnknown = false;
    });
    try {
      await ref.read(apiProvider)!.patch('/api/calendar/permissions', {
        'allowRead': read,
        'allowPropose': propose,
      });
      if (!mounted) return;
      PircHaptics.light(context);
    } on PircException catch (error) {
      if (!mounted) return;
      if (ref.read(connectionProvider.notifier).report(error)) return;
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      final unknown = error is TransportException;
      setState(() {
        _failureUnknown = unknown;
        _failure = ShownError.of(
          error,
          unknown ? l10n.settingChangeUnknown : l10n.calendarAccessFailed,
        );
      });
      if (!unknown) PircHaptics.light(context);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        ref.invalidate(_calendarAccessProvider);
      }
    }
  }

  /// Only reads the permission again; never repeats the failed change. The
  /// warning and disabled switches stay until a read succeeds.
  Future<void> _check() async {
    if (!mounted || _checking || _busy) return;
    setState(() => _checking = true);
    ref.invalidate(_calendarAccessProvider);
    try {
      await ref.read(_calendarAccessProvider.future);
      if (!mounted) return;
      setState(() {
        _failure = null;
        _failureUnknown = false;
      });
    } catch (_) {
      // Keep the unknown outcome and Check status available for another read.
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(_calendarAccessProvider);
    final blocked = _blocked;
    return SettingsPage(
      title: l10n.settingsCalendar,
      children: [
        if (_failure != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: PircInlineNotice(
              key: const ValueKey('calendar-access-error'),
              tone: _failureUnknown
                  ? PircInlineNoticeTone.warning
                  : PircInlineNoticeTone.danger,
              text: _failure!.text,
              reference: requestReference(context, _failure!.requestId),
              actionLabel: _failureUnknown ? l10n.checkStatus : null,
              actionKey: const ValueKey('calendar-access-check'),
              onAction: _failureUnknown && !_checking && !_busy ? _check : null,
            ),
          ),
        ..._states(
          context,
          value,
          () => ref.invalidate(_calendarAccessProvider),
          (data) {
            final read = data['allowRead'] == true;
            final propose = data['allowPropose'] == true;
            void set(bool read, bool propose) => unawaited(_set(read, propose));
            return [
              const SizedBox(height: PircSpacing.stackLg),
              GroupedList(
                children: [
                  GroupedSwitchRow(
                    key: const ValueKey('calendar-allow-read'),
                    haptic: false,
                    title: l10n.calendarAllowRead,
                    value: read,
                    onChanged: blocked ? null : (on) => set(on, on && propose),
                  ),
                  GroupedSwitchRow(
                    key: const ValueKey('calendar-allow-propose'),
                    haptic: false,
                    title: l10n.calendarAllowPropose,
                    subtitle: l10n.calendarAllowProposeNote,
                    wrapSubtitle: true,
                    value: propose,
                    onChanged: blocked || !read ? null : (on) => set(read, on),
                  ),
                ],
              ),
            ];
          },
        ),
      ],
    );
  }
}

/// Modes (read only): each mode the Gateway serves. Source files and
/// validation warnings are not reported by the Gateway yet.
Widget _modeRow(AppLocalizations l10n, Map<String, Object?> mode) {
  final (label, description) = modeWords(
    l10n,
    '${mode['id']}',
    '${mode['label'] ?? mode['id']}',
    '${mode['description'] ?? ''}',
  );
  return GroupedRow(
    title: label,
    subtitle: [
      '${mode['id']}',
      if (description.isNotEmpty) description,
    ].join(' · '),
    wrapSubtitle: true,
  );
}

class ModesPage extends ConsumerWidget {
  const ModesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(_modesProvider);
    return SettingsPage(
      title: l10n.settingsModes,
      children: _states(context, value, () => ref.invalidate(_modesProvider), (
        modes,
      ) {
        return [
          const SizedBox(height: PircSpacing.stackLg),
          GroupedList(children: [for (final m in modes) _modeRow(l10n, m)]),
          GroupNote(l10n.modesNoWarnings),
        ];
      }),
    );
  }
}

/// Stands in until the connection exists; every call fails.
class _NoTransport implements Transport {
  @override
  TransportConfig get config => TransportConfig(baseUri: Uri());
  @override
  Future<ApiResponse> send(ApiRequest request) =>
      Future.error(const TransportException('Not connected'));
  @override
  Future<EventSocket> connectEvents(Uri target) =>
      Future.error(const TransportException('Not connected'));
  @override
  void close() {}
}
