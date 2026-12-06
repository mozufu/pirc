import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../format.dart';
import '../work/work_data.dart';
import 'chat_list_screen.dart';
import 'decision_sheet.dart';

/// One effect approval with its full arguments and the durations it may be
/// allowed for, read again on `approvals_changed` (another device may answer
/// it while the sheet is open).
final effectApprovalProvider = FutureProvider.autoDispose
    .family<EffectApproval, String>((ref, id) {
      watchHint(ref, 'approvals_changed');
      return DecisionsApi(requireApi(ref)).effectApproval(id);
    });

/// The effect approval sheet (plans/security.md, Step 3): the exact action
/// and the answers. Pending cards from the same causal root are shown on the
/// same sheet; each is still answered on its own.
Future<void> showEffectApprovalSheet(BuildContext context, String id) =>
    showDecisionSheet(context, EffectApprovalSheet(id: id));

/// The effect class in plain words.
String effectClassWords(AppLocalizations l10n, String effectClass) =>
    switch (effectClass) {
      'read' => l10n.effectClassRead,
      'internal' => l10n.effectClassInternal,
      'reversible_effect' => l10n.effectClassReversible,
      'irreversible_or_outbound' => l10n.effectClassIrreversible,
      'raw_page_access' => l10n.effectClassRawPage,
      _ => effectClass,
    };

/// Which browser profile a call uses: the pot's kept one with its logins, or
/// a temporary one with none.
String effectBrowserProfileWords(
  AppLocalizations l10n,
  EffectApproval approval,
) => approval.keepsBrowserLogins
    ? l10n.effectBrowserProfileKept
    : l10n.effectBrowserProfileTemporary;

/// A grant duration: "30 minutes", "2 hours".
String durationWords(AppLocalizations l10n, int seconds) => seconds % 3600 == 0
    ? l10n.effectHours(seconds ~/ 3600)
    : l10n.effectMinutes(seconds ~/ 60);

/// Who a grant covers: the pot's own conversation or the work it came from.
/// [inline] gives the words for inside a sentence.
String effectScopeWords(
  AppLocalizations l10n,
  WidgetRef ref,
  String? sessionId, {
  bool inline = false,
}) {
  if (sessionId == null) {
    return inline ? l10n.effectScopePot : l10n.effectFromPot;
  }
  final title = workBySessionTitle(
    ref.watch(potWorksProvider).value ?? const [],
    sessionId,
  );
  return switch ((title, inline)) {
    (null, false) => l10n.effectFromWorkSession,
    (null, true) => l10n.effectScopeWorkSession,
    (final title?, false) => l10n.effectFromWork(title),
    (final title?, true) => l10n.effectScopeWork(title),
  };
}

/// The arguments for reading: the Gateway's canonical JSON with line breaks
/// and indentation added between tokens. Nothing is parsed, so every number,
/// string and literal shows exactly as the digest covers it
/// (`18446744073709551615`, `-0`, `1e21`), and nothing is cut.
///
/// Inside strings, characters that are invisible or change the direction of
/// the text are shown as their JSON escape (`\u202e`), so an argument cannot
/// read differently from what it holds. This changes only what is shown: the
/// digest is checked against the Gateway's text.
String prettyArgs(String args) {
  final out = StringBuffer();
  var depth = 0;
  var inString = false;
  var escaped = false;
  void newline() => out
    ..write('\n')
    ..write('  ' * depth);
  bool blank(String c) => c == ' ' || c == '\n' || c == '\r' || c == '\t';
  for (var i = 0; i < args.length; i++) {
    final c = args[i];
    if (inString) {
      final unit = c.codeUnitAt(0);
      if (!escaped && _hiddenUnit(unit)) {
        out.write(_jsonEscape(unit));
        continue;
      }
      if (!escaped &&
          unit == 0xdb40 &&
          i + 1 < args.length &&
          (args.codeUnitAt(i + 1) & 0xff80) == 0xdc00) {
        // A Unicode tag character (U+E0000 to U+E007F): invisible.
        out
          ..write(_jsonEscape(unit))
          ..write(_jsonEscape(args.codeUnitAt(i + 1)));
        i++;
        continue;
      }
      out.write(c);
      if (escaped) {
        escaped = false;
      } else if (c == r'\') {
        escaped = true;
      } else if (c == '"') {
        inString = false;
      }
      continue;
    }
    switch (c) {
      case '"':
        inString = true;
        out.write(c);
      case '{' || '[':
        out.write(c);
        var next = i + 1;
        while (next < args.length && blank(args[next])) {
          next++;
        }
        final close = c == '{' ? '}' : ']';
        if (next < args.length && args[next] == close) {
          // Empty: `{}` or `[]` on one line.
          out.write(close);
          i = next;
        } else {
          depth++;
          newline();
        }
      case '}' || ']':
        if (depth > 0) depth--;
        newline();
        out.write(c);
      case ',':
        out.write(c);
        newline();
      case ':':
        out.write(': ');
      case ' ' || '\n' || '\r' || '\t':
        // Between tokens: the canonical form has none.
        break;
      default:
        out.write(c);
    }
  }
  return out.toString();
}

/// Format and other invisible characters that can hide or reorder text:
/// soft hyphen, Arabic letter mark, Mongolian vowel separator, zero-width
/// characters, direction marks, embeddings, overrides and isolates, invisible
/// operators and the byte order mark.
bool _hiddenUnit(int unit) =>
    unit == 0x00ad ||
    unit == 0x061c ||
    unit == 0x180e ||
    (unit >= 0x200b && unit <= 0x200f) ||
    (unit >= 0x202a && unit <= 0x202e) ||
    (unit >= 0x2060 && unit <= 0x2064) ||
    (unit >= 0x2066 && unit <= 0x206f) ||
    unit == 0xfeff;

String _jsonEscape(int unit) => '\\u${unit.toRadixString(16).padLeft(4, '0')}';

final _digestMatches = Expando<bool>('argsDigest');

/// The arguments shown are the ones the approval's digest binds:
/// `sha256("<op>\n<args>")` in lower-case hex, as the Gateway computes it.
/// When they differ, nothing may be allowed.
bool argsMatchDigest(EffectApproval approval) {
  final args = approval.args;
  if (args == null) return false;
  return _digestMatches[approval] ??=
      sha256.convert(utf8.encode('${approval.op}\n$args')).toString() ==
      approval.argsDigest;
}

/// Arguments too long to show open: they are collapsed and must be opened
/// before an allow.
bool longArgs(String args) => args.length > 180 || args.split('\n').length > 4;

/// The neutral label of a pot whose context has read outside content
/// (P42): never a warning.
class TrustLabel extends ConsumerWidget {
  const TrustLabel({super.key, this.since});

  /// When the context became external, epoch milliseconds.
  final int? since;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final since = this.since;
    // The tag's look, but the words wrap: they are never cut, at any width
    // or text size.
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: colors['fill.hover'],
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        since == null
            ? l10n.trustExternalLabel
            : l10n.trustExternalSince(
                clockTime(context, since, now: ref.read(clockProvider)()),
              ),
        style: TextStyle(
          fontSize: 11.5,
          height: 14 / 11.5,
          fontWeight: FontWeight.w500,
          color: colors['text.secondary'],
        ),
      ),
    );
  }
}

PotSummary? _pot(WidgetRef ref, String id) {
  for (final pot in ref.watch(potsProvider).value ?? const <PotSummary>[]) {
    if (pot.id == id) return pot;
  }
  return null;
}

class EffectApprovalSheet extends ConsumerStatefulWidget {
  const EffectApprovalSheet({super.key, required this.id});

  /// The card the sheet was opened from.
  final String id;

  @override
  ConsumerState<EffectApprovalSheet> createState() =>
      _EffectApprovalSheetState();
}

class _EffectApprovalSheetState extends ConsumerState<EffectApprovalSheet> {
  final _reason = TextEditingController();

  /// The card whose deny reason is being written.
  String? _denying;

  /// Digests of long arguments the user opened.
  final _reviewed = <String>{};
  final _busy = <String>{};
  final _errors = <String, String>{};
  bool _all = false;
  String? _allError;

  /// The cards shown, fixed once read: answering one does not take it off
  /// the sheet, it shows its answer.
  List<String>? _ids;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  /// What an answer needs, read before any await: the sheet may be closed
  /// while answers are on their way.
  _Env? _env() {
    final api = ref.read(apiProvider);
    if (api == null) return null;
    return (
      api: api,
      container: ProviderScope.containerOf(context, listen: false),
      l10n: AppLocalizations.of(context),
    );
  }

  /// Sends one answer; true when it was taken. A 409 (answered elsewhere,
  /// expired) or a refused review reads the card again and shows why.
  Future<bool> _send(
    _Env env,
    EffectApproval approval,
    String answer, {
    int? durationS,
    String? reason,
  }) async {
    final l10n = env.l10n;
    if (answer != 'deny' && !argsMatchDigest(approval)) {
      _errors[approval.id] = l10n.effectDigestMismatch;
      return false;
    }
    try {
      await DecisionsApi(env.api).answerEffectApproval(
        approval.id,
        answer: answer,
        durationS: durationS,
        reason: reason,
        argsDigest: answer == 'deny' ? null : approval.argsDigest,
      );
      return true;
    } on ApiError catch (error) {
      if (mounted && error.status != 409) {
        _errors[approval.id] = error.code == 'approval_review_required'
            ? l10n.effectReviewRequired
            : error.message;
      }
      return false;
    } on PircException catch (error) {
      if (mounted) _errors[approval.id] = error.message;
      return false;
    } on ArgumentError {
      // An answer the client refuses to send: read the card again.
      if (mounted) _errors[approval.id] = l10n.effectReviewRequired;
      return false;
    } finally {
      // The container outlives the sheet.
      env.container.invalidate(effectApprovalProvider(approval.id));
      env.container.invalidate(pendingEffectApprovalsProvider);
    }
  }

  Future<void> _answer(
    EffectApproval approval,
    String answer, {
    int? durationS,
    String? reason,
  }) async {
    if (_busy.contains(approval.id)) return;
    final env = _env();
    if (env == null) return;
    setState(() {
      _busy.add(approval.id);
      _errors.remove(approval.id);
    });
    final sent = await _send(
      env,
      approval,
      answer,
      durationS: durationS,
      reason: reason,
    );
    if (!mounted) return;
    setState(() {
      _busy.remove(approval.id);
      if (sent && _denying == approval.id) {
        _denying = null;
        _reason.clear();
      }
    });
    if (sent && (_ids?.length ?? 1) == 1) Navigator.pop(context);
  }

  /// "Allow all shown": one allow-once answer per card, each with the
  /// digest of the arguments shown for it.
  Future<void> _allowAll(List<EffectApproval> shown) async {
    if (_all) return;
    final env = _env();
    if (env == null) return;
    setState(() {
      _all = true;
      _allError = null;
      _errors.clear();
    });
    var failed = 0;
    // Each answer goes even if the sheet is closed meanwhile; only the
    // sheet's own state waits for it to be open.
    for (final approval in shown) {
      if (!await _send(env, approval, 'allow_once')) failed++;
    }
    if (!mounted) return;
    setState(() {
      _all = false;
      _allError = failed == 0 ? null : env.l10n.effectAllowAllFailed(failed);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final focusValue = ref.watch(effectApprovalProvider(widget.id));
    final focus = focusValue.value;
    if (focus == null) {
      return SheetStatus(
        failed: focusValue.hasError,
        onRetry: () => ref.invalidate(effectApprovalProvider(widget.id)),
      );
    }
    // The pending list names the card's siblings; until it is read, the
    // card is shown alone.
    final list = ref.watch(pendingEffectApprovalsProvider);
    final List<String> ids;
    if (_ids != null) {
      ids = _ids!;
    } else if (list.hasValue || list.hasError) {
      ids = _ids = _siblings(focus, list.value ?? const []);
    } else {
      ids = [focus.id];
    }
    if (ids.length == 1) {
      return _card(
        focus,
        single: true,
        title: l10n.effectSheetTitle(
          _pot(ref, focus.potId)?.name ?? focus.potName ?? '',
        ),
      );
    }
    final loaded = [
      for (final id in ids) ?ref.watch(effectApprovalProvider(id)).value,
    ];
    final pending = [
      for (final approval in loaded)
        if (approval.pending) approval,
    ];
    final allReviewed =
        loaded.length == ids.length &&
        pending.every((a) => _visible(a) && a.args != null);
    final pot = _pot(ref, focus.potId);
    // While "allow all" runs the sheet stays open (Close is off too).
    return PopScope(
      canPop: !_all,
      child: _group(
        context,
        l10n,
        ids,
        pending,
        allReviewed,
        pot,
        pot?.name ?? focus.potName ?? '',
      ),
    );
  }

  Widget _group(
    BuildContext context,
    AppLocalizations l10n,
    List<String> ids,
    List<EffectApproval> pending,
    bool allReviewed,
    PotSummary? pot,
    String potName,
  ) {
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    return Column(
      key: const ValueKey('effect-group'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Row(
            spacing: 10,
            children: [
              if (pot != null) PotAvatar(pot: pot, size: AvatarSize.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.effectSheetTitle(potName),
                      style: text.titleLarge,
                    ),
                    Text(
                      '${l10n.effectGroupTitle(ids.length)} · '
                      '${l10n.effectGroupNote}',
                      style: text.bodySmall?.copyWith(
                        color: colors['text.secondary'],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        for (final (index, id) in ids.indexed) ...[
          if (index > 0)
            Divider(
              height: 24,
              indent: 16,
              endIndent: 16,
              color: colors['line.hairline'],
            ),
          switch (ref.watch(effectApprovalProvider(id))) {
            AsyncValue(value: final approval?) => _card(
              approval,
              key: ValueKey('effect-card-$id'),
              single: false,
              title: '${index + 1}. ${approval.op}',
            ),
            final value => SheetStatus(
              failed: value.hasError,
              onRetry: () => ref.invalidate(effectApprovalProvider(id)),
            ),
          },
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              if (pending.length > 1) ...[
                if (!allReviewed)
                  Text(
                    l10n.effectAllowAllReview,
                    style: text.bodySmall?.copyWith(
                      color: colors['text.secondary'],
                    ),
                  ),
                FilledButton(
                  key: const ValueKey('effect-allow-all'),
                  style: inkButtonStyle(context),
                  onPressed: !allReviewed || _all || _busy.isNotEmpty
                      ? null
                      : () => _allowAll(pending),
                  child: Text(l10n.effectAllowAll(pending.length)),
                ),
              ],
              if (_allError != null)
                Text(
                  _allError!,
                  style: text.bodySmall?.copyWith(
                    color: colors['status.danger'],
                  ),
                ),
              FilledButton(
                key: const ValueKey('effect-close'),
                style: plainButtonStyle(context),
                onPressed: _all ? null : () => Navigator.pop(context),
                child: Text(l10n.close),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _card(
    EffectApproval approval, {
    Key? key,
    required bool single,
    required String title,
  }) => _Card(
    key: key,
    approval: approval,
    single: single,
    title: title,
    visible: _visible(approval),
    reviewed: _reviewed.contains(approval.argsDigest),
    busy: _busy.contains(approval.id) || _all,
    denying: _denying == approval.id,
    reason: _reason,
    error: _errors[approval.id],
    onReviewed: () => setState(() => _reviewed.add(approval.argsDigest)),
    onDeny: (on) => setState(() {
      _denying = on ? approval.id : null;
      _reason.clear();
    }),
    onReasonChanged: () => setState(() {}),
    onAnswer: (answer, {durationS, reason}) =>
        _answer(approval, answer, durationS: durationS, reason: reason),
  );

  /// The card and the other pending cards of the same pot from its causal
  /// root, oldest first. A root crosses pots (a pot's DM carries the
  /// sender's root), and one sheet answers for one pot only.
  List<String> _siblings(EffectApproval focus, List<EffectApproval> pending) {
    final root = focus.causalRoot;
    if (root == null || !focus.pending) return [focus.id];
    final group = [
      focus,
      for (final other in pending)
        if (other.causalRoot == root &&
            other.potId == focus.potId &&
            other.id != focus.id &&
            other.pending)
          other,
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return [for (final approval in group) approval.id];
  }

  /// The arguments were all on screen (short, or opened) and are the ones
  /// the digest binds.
  bool _visible(EffectApproval approval) {
    final args = approval.args;
    return args != null &&
        argsMatchDigest(approval) &&
        (!longArgs(prettyArgs(args)) ||
            _reviewed.contains(approval.argsDigest));
  }
}

typedef _Env = ({
  ApiClient api,
  ProviderContainer container,
  AppLocalizations l10n,
});

/// Sends one answer to the card's approval.
typedef _AnswerCard =
    Future<void> Function(String answer, {int? durationS, String? reason});

/// One card on the sheet: the facts, the full arguments, the notes and its
/// own answers.
class _Card extends ConsumerWidget {
  const _Card({
    super.key,
    required this.approval,
    required this.single,
    required this.title,
    required this.visible,
    required this.reviewed,
    required this.busy,
    required this.denying,
    required this.reason,
    required this.error,
    required this.onReviewed,
    required this.onDeny,
    required this.onReasonChanged,
    required this.onAnswer,
  });

  final EffectApproval approval;

  /// The only card on the sheet: it shows the pot and Close.
  final bool single;
  final String title;

  /// Its arguments were all on screen.
  final bool visible;

  /// Its long arguments were opened.
  final bool reviewed;
  final bool busy;

  /// The deny reason is being written.
  final bool denying;
  final TextEditingController reason;
  final String? error;
  final VoidCallback onReviewed;
  final ValueChanged<bool> onDeny;
  final VoidCallback onReasonChanged;
  final _AnswerCard onAnswer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final pot = _pot(ref, approval.potId);
    final potName = pot?.name ?? approval.potName ?? '';
    final args = approval.args;
    final pretty = args == null ? null : prettyArgs(args);
    final long = pretty != null && longArgs(pretty);
    final matches = argsMatchDigest(approval);
    final durations = approval.grantDurationsS ?? const <int>[];
    final scope = effectScopeWords(l10n, ref, approval.sessionId);
    final inScope = effectScopeWords(
      l10n,
      ref,
      approval.sessionId,
      inline: true,
    );
    final pending = approval.pending;
    final now = ref.read(clockProvider)();
    final grant = approval.grant;
    final notes = <String>[
      if (approval.usesBrowserProfile)
        effectBrowserProfileWords(l10n, approval),
      if (approval.userAsked) l10n.effectUserAsked,
      if (approval.external) l10n.trustExternalNote,
      if (grant != null && approval.state == 'allowed_for')
        l10n.effectGrantLine(
          inScope,
          grant.target,
          clockTime(context, grant.expiresAt, now: now),
        ),
      if (pending && args == null) l10n.effectReviewRequired,
      if (pending && args != null && !matches) l10n.effectDigestMismatch,
      if (pending && matches && !visible) l10n.effectExpandArgs,
      if (pending && visible && durations.isEmpty) l10n.effectOnceOnly,
      if (pending && visible && durations.isNotEmpty)
        l10n.effectGrantScope(approval.target, inScope),
    ];
    final argsView = pretty == null
        ? null
        : long
        ? ExpansionTile(
            key: ValueKey('effect-args-${approval.id}'),
            title: Text(l10n.effectRowArgs),
            initiallyExpanded: reviewed,
            onExpansionChanged: (expanded) {
              if (expanded) onReviewed();
            },
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            children: [SelectableText(pretty, style: text.bodySmall)],
          )
        : Padding(
            key: ValueKey('effect-args-${approval.id}'),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(l10n.effectRowArgs, style: text.labelMedium),
                SelectableText(pretty, style: text.bodySmall),
              ],
            ),
          );
    final Widget actions;
    if (!pending) {
      actions = SheetAnswered(
        close: single,
        text: switch (approval.state) {
          'denied' when (approval.denyReason ?? '').isNotEmpty =>
            l10n.answeredDeniedWithReason(approval.denyReason!),
          'denied' => l10n.answeredDenied,
          'used' => l10n.answeredUsed,
          'expired' => l10n.approvalExpired,
          'allowed_for' when grant != null => l10n.effectAllowedUntil(
            clockTime(context, grant.expiresAt, now: now),
          ),
          _ => l10n.answeredAllowedOnce,
        },
        showAnswered: approval.state != 'expired',
      );
    } else if (denying) {
      actions = SheetField(
        field: TextField(
          key: const ValueKey('effect-deny-reason'),
          controller: reason,
          autofocus: true,
          minLines: 2,
          maxLines: 5,
          maxLength: 2000,
          inputFormatters: [LengthLimitingTextInputFormatter(2000)],
          decoration: sheetFieldDecoration(
            context,
            l10n.denyReasonHint(potName),
          ),
          onChanged: (_) => onReasonChanged(),
        ),
        back: l10n.back,
        onBack: busy ? null : () => onDeny(false),
        confirm: l10n.denyAndSend,
        onConfirm: busy || reason.text.trim().isEmpty
            ? null
            : () => onAnswer('deny', reason: reason.text.trim()),
      );
    } else {
      final canAllow = !busy && visible;
      actions = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            spacing: 8,
            children: [
              Expanded(
                flex: 2,
                child: OutlinedButton(
                  key: ValueKey('effect-deny-${approval.id}'),
                  style: ghostButtonStyle(context),
                  onPressed: busy ? null : () => onAnswer('deny'),
                  child: Text(l10n.deny),
                ),
              ),
              Expanded(
                flex: 3,
                child: FilledButton(
                  key: ValueKey('effect-deny-reason-${approval.id}'),
                  style: plainButtonStyle(context),
                  onPressed: busy ? null : () => onDeny(true),
                  child: Text(l10n.denyWithReason),
                ),
              ),
            ],
          ),
          if (durations.isNotEmpty)
            Row(
              spacing: 8,
              children: [
                for (final duration in durations)
                  Expanded(
                    child: FilledButton(
                      key: ValueKey(
                        'effect-allow-for-${approval.id}-$duration',
                      ),
                      style: plainButtonStyle(context),
                      onPressed: canAllow
                          ? () => onAnswer('allow_for', durationS: duration)
                          : null,
                      child: Text(
                        l10n.effectAllowFor(durationWords(l10n, duration)),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
              ],
            ),
          FilledButton(
            key: ValueKey('effect-allow-once-${approval.id}'),
            style: inkButtonStyle(context),
            onPressed: canAllow ? () => onAnswer('allow_once') : null,
            child: Text(l10n.allowOnce),
          ),
        ],
      );
    }
    return DecisionSheetBody(
      pot: single ? pot : null,
      title: title,
      labelWidth: 72,
      rows: [
        SheetFact(l10n.effectRowAction, approval.op),
        SheetFact(l10n.effectRowTarget, approval.target),
        SheetFact(
          l10n.effectRowKind,
          effectClassWords(l10n, approval.effectClass),
        ),
        SheetFact(l10n.effectRowFrom, scope),
        if ((approval.reason ?? '').isNotEmpty)
          SheetFact(l10n.approvalRowWhy, approval.reason!),
      ],
      extra: argsView,
      note: notes.isEmpty ? null : notes.join('\n\n'),
      error: error,
      actions: actions,
    );
  }
}
