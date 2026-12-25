import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../diagnostics/shown_error.dart';
import '../work/work_data.dart';
import 'thread_data.dart';

/// The pause sheet (E13): what waits while the pot is paused and what goes
/// on; its button pauses the pot with its current revision.
Future<void> showPotPauseSheet(BuildContext context, String potId) =>
    showPircSheet<void>(
      context,
      useRootNavigator: true,
      showCloseButton: false,
      builder: (_) => _PauseSheet(potId: potId),
    );

/// Resumes [potId] with its current revision. Returns the failure to show
/// on the still-mounted page; null when it succeeded or fatal routing took
/// over.
Future<PotResumeFailure?> resumePot(
  BuildContext context,
  WidgetRef ref,
  String potId,
) async {
  final api = ref.read(apiProvider);
  if (api == null) return null;
  final l10n = AppLocalizations.of(context);
  try {
    final pot = await ref.read(potProvider(potId).future);
    if (!context.mounted) return null;
    await PotsApi(api).resume(potId, revision: pot.revision);
    if (context.mounted) PircHaptics.light(context);
    return null;
  } on PircException catch (error) {
    final unknown = error is TransportException;
    if (!context.mounted) return null;
    if (!unknown) PircHaptics.light(context);
    if (ref.read(connectionProvider.notifier).report(error)) return null;
    return PotResumeFailure(
      message: unknown
          ? l10n.potResumeUnknown
          : l10n.actionFailed(error.message),
      unknown: unknown,
      requestId: shownRequestId(error),
    );
  } finally {
    if (context.mounted) {
      ref.invalidate(potProvider(potId));
      ref.invalidate(potsProvider);
    }
  }
}

/// Why a resume did not finish, and whether its outcome is unknown.
@immutable
class PotResumeFailure {
  const PotResumeFailure({
    required this.message,
    required this.unknown,
    this.requestId,
  });
  final String message;
  final bool unknown;
  final String? requestId;
}

class _PauseSheet extends ConsumerStatefulWidget {
  const _PauseSheet({required this.potId});
  final String potId;

  @override
  ConsumerState<_PauseSheet> createState() => _PauseSheetState();
}

class _PauseSheetState extends ConsumerState<_PauseSheet> {
  bool _busy = false;
  bool _checking = false;
  bool _unknown = false;
  ShownError? _error;

  Future<void> _pause() async {
    if (!mounted) return;
    final api = ref.read(apiProvider);
    if (api == null || _busy || _checking || _unknown) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _unknown = false;
      _error = null;
    });
    try {
      final pot = await ref.read(potProvider(widget.potId).future);
      if (!mounted) return;
      await PotsApi(api).pause(widget.potId, revision: pot.revision);
      if (mounted) {
        PircHaptics.light(context);
        Navigator.pop(context);
      }
    } on PircException catch (error) {
      if (!mounted) return;
      final routed = ref.read(connectionProvider.notifier).report(error);
      if (!mounted) return;
      if (routed) {
        setState(() => _busy = false);
        return;
      }
      final unknown = error is TransportException;
      setState(() {
        _busy = false;
        _unknown = unknown;
        _error = ShownError.of(
          error,
          unknown ? l10n.potPauseUnknown : error.message,
        );
      });
      if (!unknown) PircHaptics.light(context);
    } finally {
      if (mounted) {
        ref.invalidate(potProvider(widget.potId));
        ref.invalidate(potsProvider);
      }
    }
  }

  /// Only reads the pot's current state; never pauses it again. The unknown
  /// pause and its notice stay until a read succeeds.
  Future<void> _checkStatus() async {
    if (!mounted || _checking) return;
    setState(() => _checking = true);
    ref.invalidate(potProvider(widget.potId));
    ref.invalidate(potsProvider);
    try {
      final fresh = await ref.read(potProvider(widget.potId).future);
      if (!mounted) return;
      if (fresh.state == 'paused') {
        Navigator.pop(context);
        return;
      }
      setState(() {
        _unknown = false;
        _error = null;
      });
    } on PircException {
      // Keep the unknown pause and Check status available for another read.
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final pot = ref.watch(potProvider(widget.potId)).value;
    final name = pot?.name ?? '';
    return Column(
      key: const ValueKey('pause-sheet'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Text(
            l10n.potPauseTitle(name),
            style: TextStyle(
              fontSize: PircType.titleSheet.size,
              height: 28 / PircType.titleSheet.size,
              fontWeight: FontWeight.w600,
              color: colors['text.primary'],
            ),
          ),
        ),
        _PreviewHeader(l10n.potPauseWhile),
        _PreviewItem(
          stop: true,
          text: l10n.potPauseNoDelivery,
          detail: l10n.potPauseNoDeliveryDetail,
        ),
        _PreviewItem(stop: true, text: l10n.potPauseWait),
        _PreviewItem(stop: true, text: l10n.potPauseNoWork),
        _PreviewHeader(l10n.potPauseGoesOn),
        _PreviewItem(
          text: l10n.potPauseWorks,
          detail: l10n.potPauseWorksDetail,
        ),
        _PreviewItem(text: l10n.potPauseThreads),
        _PreviewItem(
          text: l10n.potPauseNothingMoves,
          detail: l10n.potPauseNothingMovesDetail,
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: PircInlineNotice(
              key: const ValueKey('pause-error'),
              tone: _unknown
                  ? PircInlineNoticeTone.warning
                  : PircInlineNoticeTone.danger,
              text: _error!.text,
              reference: requestReference(context, _error!.requestId),
              actionLabel: _unknown ? l10n.checkStatus : null,
              actionKey: const ValueKey('pause-error-check'),
              onAction: _unknown && !_checking ? _checkStatus : null,
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Row(
            spacing: 8,
            children: [
              Expanded(
                child: FilledButton(
                  style: plainButtonStyle(context),
                  onPressed: _busy ? null : () => Navigator.pop(context),
                  child: Text(l10n.cancel),
                ),
              ),
              Expanded(
                child: FilledButton(
                  key: const ValueKey('pause-confirm'),
                  style: inkButtonStyle(context),
                  onPressed: _busy || _checking || _unknown || pot == null
                      ? null
                      : _pause,
                  child: Text(l10n.potActionPause),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// `d-prev-h`: 12.5/600 muted, 14 above.
class _PreviewHeader extends StatelessWidget {
  const _PreviewHeader(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
    child: Text(
      text,
      style: TextStyle(
        fontSize: PircType.labelSection.size,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.5,
        color: PircColorTokens.of(context)['text.muted'],
      ),
    ),
  );
}

/// `d-pi`: a 22 icon square (stop: `status.dangerSoft`; keep:
/// `fill.hoverStrong`), the line (14/20) and its detail (12.5/18 muted).
class _PreviewItem extends StatelessWidget {
  const _PreviewItem({required this.text, this.detail, this.stop = false});

  final String text;
  final String? detail;
  final bool stop;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: stop
                  ? colors['status.dangerSoft']
                  : colors['fill.hoverStrong'],
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(
              stop ? LucideIcons.pause : LucideIcons.check,
              size: 13,
              color: stop ? colors['status.danger'] : colors['text.secondary'],
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  style: TextStyle(
                    fontSize: PircType.bodySmall.size,
                    height: 20 / PircType.bodySmall.size,
                    color: colors['text.primary'],
                  ),
                ),
                if (detail != null)
                  Text(
                    detail!,
                    style: TextStyle(
                      fontSize: PircType.caption.size,
                      height: 18 / PircType.caption.size,
                      color: colors['text.muted'],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
