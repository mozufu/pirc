import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../../l10n/app_localizations.dart';
import '../../connection/connection.dart';
import '../../connection/data.dart';
import '../../connection/hints.dart';
import '../../diagnostics/shown_error.dart';
import '../../format.dart';
import '../session_controller.dart';

/// The path of a session sub-route.
String sessionPath(String sessionId, String rest) =>
    '/api/sessions/${Uri.encodeComponent(sessionId)}/$rest';

/// Reads [rest] of a session; the panel reads again when a `panel_changed`
/// names one of [sections].
Future<Object?> readPanel(
  Ref ref,
  String sessionId,
  String rest, {
  List<String> sections = const [],
  Map<String, String> query = const {},
}) {
  for (final section in sections) {
    ref.watch(
      sessionControllerProvider(
        sessionId,
      ).select((view) => view.panels[section] ?? 0),
    );
  }
  return requireApi(ref).get(sessionPath(sessionId, rest), query: query);
}

/// The sentence for a failure that has one of its own.
String? _explanation(AppLocalizations l10n, Object error) => error is ApiError
    ? switch (error.code) {
        'git_unavailable' => l10n.gitNoSandbox(error.message),
        'git_refused' => l10n.gitRefused(error.message),
        'file_unreadable' => l10n.filesUnreadableHere,
        'name_not_utf8' => l10n.filesNameNotUtf8,
        _ => null,
      }
    : null;

/// Loading, empty, offline and failed states around a panel's content.
/// Offline and a failed reload keep what was loaded, marked as possibly out
/// of date.
class PanelBody<T> extends ConsumerStatefulWidget {
  const PanelBody({
    super.key,
    required this.value,
    required this.builder,
    required this.isEmpty,
    required this.emptyText,
    required this.onRetry,
  });

  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final bool Function(T data) isEmpty;
  final String emptyText;
  final VoidCallback onRetry;

  @override
  ConsumerState<PanelBody<T>> createState() => _PanelBodyState<T>();
}

class _PanelBodyState<T> extends ConsumerState<PanelBody<T>> {
  /// The content last read, and when it arrived.
  Object? _read;
  DateTime? _readAt;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final offline =
        ref.watch(appConnectionStateProvider) == AppConnectionState.offline;
    final value = widget.value;
    final data = value.value;
    final error = value.error;
    final failed = error != null && error is! NotConnected;
    if (data != null && !failed && !value.isLoading && data != _read) {
      _read = data;
      _readAt = ref.read(clockProvider)();
    }
    if (data != null) {
      final content = widget.isEmpty(data)
          ? PanelNote(text: widget.emptyText, icon: LucideIcons.inbox)
          : widget.builder(data);
      final Widget? notice;
      if (offline) {
        notice = PanelNote(
          text: l10n.offlineBanner,
          icon: LucideIcons.cloudOff,
          compact: true,
        );
      } else if (failed) {
        final now = ref.read(clockProvider)();
        notice = Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          child: PircInlineNotice(
            key: const ValueKey('panel-stale'),
            tone: PircInlineNoticeTone.warning,
            text: l10n.panelStale(
              clockTime(
                context,
                (_readAt ?? now).millisecondsSinceEpoch,
                now: now,
              ),
            ),
            reference: requestReference(context, shownRequestId(error)),
            actionLabel: l10n.retry,
            actionKey: const ValueKey('panel-stale-retry'),
            onAction: value.isLoading ? null : widget.onRetry,
          ),
        );
      } else {
        notice = null;
      }
      // The same place for the content with and without the notice.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          notice ?? const SizedBox.shrink(),
          Expanded(child: content),
        ],
      );
    }
    if (offline) {
      return PanelNote(text: l10n.panelOffline, icon: LucideIcons.cloudOff);
    }
    if (failed) {
      return PanelNote(
        text:
            _explanation(l10n, error) ??
            (error is ApiError && error.status == 503
                ? l10n.panelHostOffline
                : l10n.panelFailed),
        requestId: shownRequestId(error),
        icon: LucideIcons.circleAlert,
        action: OutlinedButton(
          onPressed: widget.onRetry,
          child: Text(l10n.retry),
        ),
      );
    }
    return const Center(child: PircProgress(size: PircProgressSize.block));
  }
}

class PanelNote extends StatelessWidget {
  const PanelNote({
    super.key,
    required this.text,
    required this.icon,
    this.action,
    this.compact = false,
    this.requestId,
  });

  final String text;
  final IconData icon;
  final Widget? action;
  final bool compact;

  final String? requestId;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final note = Text(
      text,
      textAlign: compact ? TextAlign.start : TextAlign.center,
      style: Theme.of(context).textTheme.bodySmall,
    );
    if (compact) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Icon(icon, size: 16, color: colors['text.warning']),
            const SizedBox(width: 8),
            Expanded(child: note),
          ],
        ),
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(PircSpacing.stackXl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 28, color: colors['text.faint']),
            const SizedBox(height: 8),
            note,
            ...requestIdLines(requestId, textAlign: TextAlign.center),
            if (action != null) ...[const SizedBox(height: 8), action!],
          ],
        ),
      ),
    );
  }
}

/// Whether this device may act in the panel (create, type, stop, recover).
bool canControl(WidgetRef ref, String sessionId) =>
    ref.watch(sessionControllerProvider(sessionId)).control ==
        ControlState.mine &&
    ref.watch(appConnectionStateProvider) == AppConnectionState.online;

/// The read-only note shown where an action needs the control lease.
class ReadOnlyNote extends ConsumerWidget {
  const ReadOnlyNote({super.key, required this.sessionId});
  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return PanelNote(
      text: l10n.panelReadOnly,
      icon: LucideIcons.lock,
      compact: true,
    );
  }
}

/// One panel read: a session sub-route with its query, read again when a
/// `panel_changed` names one of [sections] (comma-separated).
typedef PanelKey = ({
  String sessionId,
  int generation,
  String rest,
  String query,
  String sections,
});

PanelKey panelKey(
  String sessionId,
  String rest, {
  Map<String, String> query = const {},
  List<String> sections = const [],
  int generation = 0,
}) => (
  sessionId: sessionId,
  generation: generation,
  rest: rest,
  query: Uri(queryParameters: query.isEmpty ? null : query).query,
  sections: sections.join(','),
);

/// The conversation's execution generation. It moves with an environment
/// switch, after which nothing read from the folder before still applies.
int bindingGeneration(WidgetRef ref, String sessionId) => ref.watch(
  sessionControllerProvider(
    sessionId,
  ).select((view) => view.state?.session.binding?.execution.generation ?? 0),
);

final panelReadProvider = FutureProvider.autoDispose.family<Object?, PanelKey>(
  (ref, key) => readPanel(
    ref,
    key.sessionId,
    key.rest,
    sections: key.sections.isEmpty ? const [] : key.sections.split(','),
    query: key.query.isEmpty ? const {} : Uri.splitQueryString(key.query),
  ),
);

/// The held lease as a request body, or null when this device does not
/// control the session.
Map<String, Object?>? leaseBody(WidgetRef ref, String sessionId) {
  final lease = ref
      .read(sessionControllerProvider(sessionId).notifier)
      .heldLease;
  return lease == null
      ? null
      : {'clientId': lease.clientId, 'generation': lease.generation};
}

/// One difference of a [DiffView].
typedef DiffPart = ({String? heading, String diff, bool truncated});

/// Unified diffs, one line per row, added and removed lines marked.
class DiffView extends StatelessWidget {
  const DiffView({super.key, required this.parts, this.message});
  final List<DiffPart> parts;

  /// A commit's message, above the difference.
  final String? message;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final l10n = AppLocalizations.of(context);
    final base = PircType.monoCode.style(color: colors['code.text']);
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        if (message != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SelectableText(message!),
          ),
        for (final part in parts) ...[
          if (part.heading != null)
            Text(part.heading!, style: Theme.of(context).textTheme.labelMedium),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SelectionArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final line in part.diff.split('\n'))
                    Container(
                      color: line.startsWith('+') && !line.startsWith('+++')
                          ? colors['status.success'].withValues(alpha: 0.12)
                          : line.startsWith('-') && !line.startsWith('---')
                          ? colors['status.danger'].withValues(alpha: 0.12)
                          : null,
                      child: Text(
                        line.isEmpty ? ' ' : line,
                        style: line.startsWith('@@')
                            ? base.copyWith(color: colors['accent.default'])
                            : base,
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (part.truncated)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(l10n.gitDiffTruncated),
            ),
        ],
      ],
    );
  }
}
