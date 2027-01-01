import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../diagnostics/shown_error.dart';
import '../format.dart';
import '../leave_guard.dart';
import '../router.dart' show AppTab;
import '../work/work_data.dart';
import 'chat_data.dart';
import 'combination_warning.dart';
import 'pot_draft.dart';
import 'pot_form.dart';
import 'pot_pause.dart';
import 'thread_data.dart';

/// The `section` names of [potSettingsLocation], by step.
const potSettingsSections = ['look', 'work', 'reach', 'models'];

/// A pot's settings (E24): the four New pot sections on one page, each
/// saved on its own with the pot's revision (step ③ saves the permissions
/// and the review interval together), then Pause or Resume, Hand over…
/// and Archive or delete…. A 409 reads the pot again and keeps the
/// user's unsaved edit; sections the user has not touched follow the pot
/// as it changes. Step ③ shows the capability combination warning
/// (plans/security.md, Step 5) whenever the saved pot's combination needs
/// confirmation (an unattended pot holding all three legs), confirmed or
/// not, and after the Gateway refused a save of step ③ for it. Every save
/// of step ③ then waits for "I understand", ticked again each time, and
/// sends `confirmCombination`. An edit of step ③, or a newer revision of
/// the pot, clears the tick and the refusal.
class PotSettingsScreen extends ConsumerStatefulWidget {
  const PotSettingsScreen({super.key, required this.potId, this.section});

  final String potId;

  /// One of [potSettingsSections] to scroll to.
  final String? section;

  @override
  ConsumerState<PotSettingsScreen> createState() => _PotSettingsScreenState();
}

class _PotSettingsScreenState extends ConsumerState<PotSettingsScreen> {
  /// The pot as last read.
  Pot? _pot;

  /// The revision the unsaved edits are based on. It stays behind [_pot]
  /// when the pot changed under a section the user is editing, so saving
  /// that section is answered 409.
  int _revision = 0;
  PotDraft? _draft;
  Map<PersonalityTemplate, String> _templates = const {};

  /// Sections whose problems are shown (Save was pressed there).
  final _shown = <int>{};
  final _busy = <int>{};
  final _errors = <int, ShownError>{};
  final _conflicts = <int>{};
  final _saved = <int>{};

  /// Edited sections the pot changed under since the edit began; a 409's
  /// reread says so on each of them.
  final _stale = <int>{};
  final _uploads = PotLookUploads();
  final _sectionKeys = [for (var i = 0; i < PotStep.count; i++) GlobalKey()];
  bool _scrolled = false;

  /// The Gateway refused the last save of step ③ for the combination.
  bool _combinationAsked = false;

  /// The user ticked "I understand".
  bool _combinationTicked = false;

  /// Step ③ shows the combination warning.
  bool get _warn =>
      _combinationAsked || (_pot?.combination?.needsConfirmation ?? false);

  /// Step ③ may be saved: edited, or ticked for a combination not yet
  /// confirmed; with the warning, only once ticked.
  bool get _reachReady {
    if (_warn && !_combinationTicked) return false;
    final unconfirmed =
        _pot?.combination?.needsConfirmation == true &&
        _pot?.combination?.confirmed != true;
    return _dirty(PotStep.reach) || (_warn && unconfirmed);
  }

  PotDraft _base(Pot pot) {
    final draft = PotDraft.fromPot(pot, templates: _templates);
    if (!ref.read(potAppearanceEnabledProvider)) {
      // An older Gateway takes neither `appearance` nor role uploads.
      return draft.look == null ? draft : draft.copyWith(look: null);
    }
    // A Gateway at version 2 always stores an appearance; test data or an
    // older row without one shows the new default creature.
    return draft.look == null ? draft.copyWith(look: defaultPotLook()) : draft;
  }

  /// Takes [fresh] in: untouched sections follow it, edited ones keep the
  /// user's values. The revision moves on unless the pot changed under an
  /// edited section; [force] (a 409's reread, or the answer to a save of
  /// section [saved]) moves it anyway and returns the edited sections the
  /// pot changed under.
  Set<int> _adopt(Pot fresh, {bool force = false, int? saved}) {
    final old = _pot, draft = _draft;
    // A newer pot is a new configuration: the refusal and the tick were
    // for the old one. A refresh at the same revision keeps them.
    if (old != null && fresh.revision > old.revision) {
      _combinationAsked = false;
      _combinationTicked = false;
    }
    if (old == null || draft == null) {
      _pot = fresh;
      _revision = fresh.revision;
      _draft = _base(fresh);
      return const {};
    }
    if (!force && fresh.revision < old.revision) return const {};
    final oldBase = _base(old), next = _base(fresh);
    var merged = next;
    for (var step = 0; step < PotStep.count; step++) {
      if (!draft.sameSection(step, oldBase)) {
        merged = merged.withSectionFrom(step, draft);
        if (step != saved && !oldBase.sameSection(step, next)) {
          _stale.add(step);
        }
      } else {
        _stale.remove(step);
      }
    }
    _stale.remove(saved);
    _pot = fresh;
    _draft = merged;
    if (force) {
      _revision = fresh.revision;
      final stale = {..._stale};
      _stale.clear();
      return stale;
    }
    if (_stale.isEmpty && _revision == old.revision) {
      _revision = fresh.revision;
    }
    return const {};
  }

  bool _dirty(int step) => !_draft!.sameSection(step, _base(_pot!));

  void _update(int step, PotDraft draft) => setState(() {
    _draft = draft;
    _saved.remove(step);
    // Only step ③ (permissions, review interval, trust) feeds the
    // combination.
    if (step == PotStep.reach) {
      _combinationAsked = false;
      _combinationTicked = false;
    }
  });

  bool get _unsaved =>
      _pot != null &&
      [for (var step = 0; step < PotStep.count; step++) step].any(_dirty);

  /// Saves the edited sections from the first on, up to one that cannot be
  /// saved; that one then says why.
  Future<bool> _saveAll() async {
    for (var step = 0; step < PotStep.count; step++) {
      if (!mounted) return false;
      if (!_dirty(step)) continue;
      if (step != PotStep.reach || _reachReady) await _save(step);
      if (!mounted) return false;
      if (_dirty(step)) {
        final section = _sectionKeys[step].currentContext;
        if (section != null && section.mounted) {
          await Scrollable.ensureVisible(section);
        }
        return false;
      }
    }
    return true;
  }

  void _discard() => setState(() {
    final pot = _pot!;
    _draft = _base(pot);
    _revision = pot.revision;
    _combinationAsked = false;
    _combinationTicked = false;
    for (final marks in [_shown, _conflicts, _saved, _stale]) {
      marks.clear();
    }
    _errors.clear();
  });

  Future<void> _save(int step) async {
    final draft = _draft;
    final api = ref.read(apiProvider);
    if (draft == null || api == null || _busy.contains(step)) return;
    if (draft.issues(step).isNotEmpty) {
      setState(() => _shown.add(step));
      return;
    }
    setState(() {
      _busy.add(step);
      _errors.remove(step);
      _conflicts.remove(step);
    });
    final appearanceEnabled = ref.read(potAppearanceEnabledProvider);
    final capabilities = ref.read(connectionProvider).connection?.capabilities;
    final pots = PotsApi(api, capabilities: capabilities);
    // The pot changed this section under the edit (its own review interval
    // and thinking level do not move the revision): the user sees the
    // pot's value first, and saves again to replace it.
    if (_stale.contains(step)) {
      await _reload(pots, step);
      return;
    }
    final revision = _revision;
    try {
      var send = draft;
      if (!appearanceEnabled) {
        if (send.look != null) send = send.copyWith(look: null);
      } else if (step == PotStep.look) {
        final look = send.look ?? defaultPotLook();
        final uploaded = await uploadPotLook(look, api: api, uploads: _uploads);
        send = send.copyWith(look: uploaded);
      }
      if (!mounted) return;
      if (ref.read(apiProvider) != api) {
        setState(() => _busy.remove(step));
        return;
      }
      final pot = await pots.update(
        widget.potId,
        revision: revision,
        profile: step == PotStep.look ? send.profile : null,
        work: step == PotStep.work ? draft.work : null,
        permissions: step == PotStep.reach ? draft.permissions : null,
        autonomy: step == PotStep.reach ? draft.autonomy : null,
        trust: step == PotStep.reach ? draft.trust : null,
        models: step == PotStep.models ? draft.models : null,
        confirmCombination:
            step == PotStep.reach && _warn && _combinationTicked,
        confirmNoLimits: step == PotStep.reach && draft.confirmNoLimits,
      );
      if (!mounted) return;
      setState(() {
        _busy.remove(step);
        _shown.remove(step);
        _saved.add(step);
        if (step == PotStep.look && identical(_draft?.look, draft.look)) {
          _draft = _draft?.copyWith(look: _base(pot).look);
        }
        // The Gateway took this revision: move on with the edits of the
        // other sections.
        _conflicts.addAll(_adopt(pot, force: true, saved: step));
      });
      ref.invalidate(potProvider(widget.potId));
      ref.invalidate(potsProvider);
      PircHaptics.light(context);
    } on CombinationUnconfirmed {
      if (!mounted) return;
      setState(() {
        _busy.remove(step);
        _combinationAsked = true;
        _combinationTicked = false;
      });
      PircHaptics.light(context);
    } on LimitsUnconfirmed {
      // The pot got a limit again (another device) since both were turned
      // off here: ask again, and save only on a yes.
      if (!mounted) return;
      setState(() => _busy.remove(step));
      final confirmed = await showNoLimitsSheet(context, draft.name.trim());
      if (!confirmed || !mounted) return;
      setState(() => _draft = _draft?.copyWith(noLimitsConfirmed: true));
      await _save(step);
    } on ApiError catch (error) {
      if (error.status == 409 && error.code == 'revision_conflict') {
        await _reload(pots, step);
      } else if (mounted) {
        setState(() {
          _busy.remove(step);
          _errors[step] = ShownError.of(error);
        });
        PircHaptics.light(context);
      }
    } on PircException catch (error) {
      if (mounted) {
        setState(() {
          _busy.remove(step);
          _errors[step] = ShownError.of(error);
        });
        PircHaptics.light(context);
      }
    }
  }

  /// After a 409: reads the pot again, keeps the edit and says so.
  Future<void> _reload(PotsApi pots, int step) async {
    try {
      final fresh = await pots.read(widget.potId);
      if (!mounted) return;
      setState(() {
        _busy.remove(step);
        _conflicts
          ..add(step)
          ..addAll(_adopt(fresh, force: true));
      });
      PircHaptics.light(context);
    } on PircException catch (error) {
      if (mounted) {
        setState(() {
          _busy.remove(step);
          _errors[step] = ShownError.of(error);
        });
        PircHaptics.light(context);
      }
    }
  }

  bool _resetting = false;
  bool _resetTrustChecking = false;
  ShownError? _resetTrustError;
  bool _resetTrustUnknown = false;
  bool _resetTrustConflict = false;
  PotResumeFailure? _resumeFailure;
  bool _resuming = false;
  bool _resumeChecking = false;

  bool get _resumeBlocked =>
      _resuming || _resumeChecking || (_resumeFailure?.unknown ?? false);

  Future<void> _resume() async {
    if (!mounted || _resumeBlocked) return;
    setState(() {
      _resuming = true;
      _resumeFailure = null;
    });
    final failure = await resumePot(context, ref, widget.potId);
    if (!mounted) return;
    setState(() {
      _resuming = false;
      if (failure != null) _resumeFailure = failure;
    });
  }

  /// Only checks the pot's current state; never resumes it again. The unknown
  /// resume and its notice stay until a read succeeds.
  Future<void> _checkResume() async {
    if (!mounted || _resumeChecking) return;
    setState(() => _resumeChecking = true);
    ref.invalidate(potProvider(widget.potId));
    ref.invalidate(potsProvider);
    try {
      await ref.read(potProvider(widget.potId).future);
      if (!mounted) return;
      setState(() => _resumeFailure = null);
    } on PircException {
      // Keep the unknown resume and Check status available for another read.
    } finally {
      if (mounted) setState(() => _resumeChecking = false);
    }
  }

  /// Reset trust (security.md, Step 3): confirmed first, because the pot
  /// will not remember the conversation. Saved with the pot's revision; a
  /// 409 reads the pot again.
  Future<void> _resetTrust() async {
    if (!mounted || _resetting || _resetTrustChecking || _resetTrustUnknown) {
      return;
    }
    final pot = _pot;
    final api = ref.read(apiProvider);
    if (pot == null || api == null) return;
    final reset = await showResetTrustDialog(context, pot.name);
    if (!reset || !mounted) return;
    if (_resetting || _resetTrustChecking || _resetTrustUnknown) return;
    setState(() => _resetting = true);
    final pots = PotsApi(
      api,
      capabilities: ref.read(connectionProvider).connection?.capabilities,
    );
    try {
      final fresh = await pots.resetTrust(widget.potId, revision: pot.revision);
      if (!mounted) return;
      setState(() {
        _resetting = false;
        _resetTrustError = null;
        _resetTrustUnknown = false;
        _resetTrustConflict = false;
        _conflicts.addAll(_adopt(fresh, force: true));
      });
      ref.invalidate(potProvider(widget.potId));
      ref.invalidate(potsProvider);
      PircHaptics.light(context);
    } on PircException catch (error) {
      if (!mounted) return;
      final routed = ref.read(connectionProvider.notifier).report(error);
      if (!mounted) return;
      if (routed) {
        setState(() => _resetting = false);
        return;
      }
      final l10n = AppLocalizations.of(context);
      final unknown = error is TransportException;
      final conflict = error is ApiError && error.status == 409;
      setState(() {
        _resetting = false;
        _resetTrustConflict = conflict;
        _resetTrustUnknown = unknown;
        _resetTrustError = ShownError.of(
          error,
          unknown
              ? l10n.potResetTrustUnknown
              : l10n.potResetTrustFailed(error.message),
        );
      });
      if (!unknown) PircHaptics.light(context);
      ref.invalidate(potProvider(widget.potId));
      ref.invalidate(potsProvider);
    }
  }

  /// Only checks the pot's current state; never resets trust again. The
  /// unknown reset and its notice stay until a read succeeds.
  Future<void> _checkResetTrust() async {
    if (!mounted || _resetTrustChecking) return;
    setState(() => _resetTrustChecking = true);
    ref.invalidate(potProvider(widget.potId));
    ref.invalidate(potsProvider);
    try {
      await ref.read(potProvider(widget.potId).future);
      if (!mounted) return;
      setState(() {
        _resetTrustError = null;
        _resetTrustUnknown = false;
        _resetTrustConflict = false;
      });
    } on PircException {
      // Keep the unknown reset and Check status available for another read.
    } finally {
      if (mounted) setState(() => _resetTrustChecking = false);
    }
  }

  void _scrollToSection(PircMotionPolicy policy) {
    if (_scrolled) return;
    _scrolled = true;
    final index = potSettingsSections.indexOf(widget.section ?? '');
    if (index < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _sectionKeys[index].currentContext;
      if (target != null && target.mounted) {
        Scrollable.ensureVisible(
          target,
          duration: policy.transition(PircMotion.standard),
          curve: policy.transitionCurve(PircMotion.ease),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) => LeaveGuard.pane(
    tab: AppTab.chat,
    open: potSettingsKey(widget.potId),
    unsaved: _unsaved,
    onSave: _saveAll,
    onDiscard: _discard,
    child: _page(context),
  );

  Widget _page(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    _templates = templateTexts(l10n);
    ref.listen(potProvider(widget.potId), (_, next) {
      final pot = next.value;
      if (pot != null && _pot != null) setState(() => _adopt(pot));
    });
    final value = ref.watch(potProvider(widget.potId));
    if (_pot == null && value.value != null) _adopt(value.value!);
    final pot = _pot;
    final draft = _draft;
    final name = pot?.name ?? '';

    Widget narrow(Widget child) => Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: SizedBox(width: double.infinity, child: child),
      ),
    );

    final Widget body;
    if (pot == null || draft == null) {
      body = value.hasError
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  Text(l10n.listFailed),
                  ...requestIdLines(shownRequestId(value.error)),
                  OutlinedButton(
                    onPressed: () => ref.invalidate(potProvider(widget.potId)),
                    child: Text(l10n.retry),
                  ),
                ],
              ),
            )
          : const Center(child: PircProgress(size: PircProgressSize.block));
    } else {
      _scrollToSection(PircMotionPolicy.of(context));
      final paused = pot.state == 'paused';
      Set<PotIssue> issues(int step) =>
          _shown.contains(step) ? draft.issues(step) : const {};
      body = SingleChildScrollView(
        key: const ValueKey('settings-scroll'),
        padding: const EdgeInsets.only(bottom: 24),
        child: narrow(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var step = 0; step < PotStep.count; step++)
                _Section(
                  key: _sectionKeys[step],
                  step: step,
                  dirty: _dirty(step),
                  ready: step == PotStep.reach ? _reachReady : _dirty(step),
                  busy: _busy.contains(step),
                  saved: _saved.contains(step),
                  conflict: _conflicts.contains(step)
                      ? l10n.potSettingsConflict(name)
                      : null,
                  error: _errors[step],
                  notice: step == PotStep.reach && _warn
                      ? CombinationWarning(
                          confirmed: _combinationTicked,
                          onChanged: _busy.contains(step)
                              ? null
                              : (value) =>
                                    setState(() => _combinationTicked = value),
                        )
                      : null,
                  onSave: () => _save(step),
                  child: switch (step) {
                    PotStep.look => PotLookForm(
                      key: const ValueKey('pot-step-look'),
                      draft: draft,
                      onChanged: (d) => _update(step, d),
                      issues: issues(step),
                      potId: widget.potId,
                      onLookConflict: () => _stale.add(PotStep.look),
                    ),
                    PotStep.work => PotWorkForm(
                      key: const ValueKey('pot-step-work'),
                      draft: draft,
                      onChanged: (d) => _update(step, d),
                      issues: issues(step),
                    ),
                    PotStep.reach => PotReachForm(
                      key: const ValueKey('pot-step-reach'),
                      draft: draft,
                      onChanged: (d) => _update(step, d),
                      issues: issues(step),
                      potId: widget.potId,
                      allowlist: true,
                    ),
                    _ => PotModelsForm(
                      key: const ValueKey('pot-step-models'),
                      reachSection: l10n.newPotStepReach,
                      draft: draft,
                      onChanged: (d) => _update(step, d),
                      issues: issues(step),
                    ),
                  },
                ),
              GroupLabel(l10n.potSettingsOther),
              GroupedList(
                children: [
                  GroupedRow(
                    key: const ValueKey('settings-pause'),
                    title: paused
                        ? l10n.potSettingsResume
                        : l10n.potSettingsPause,
                    enabled:
                        pot.state != 'archived' && (!paused || !_resumeBlocked),
                    onTap: paused
                        ? _resume
                        : () => showPotPauseSheet(context, widget.potId),
                  ),
                  GroupedRow(
                    key: const ValueKey('settings-handover'),
                    title: l10n.potSettingsHandOver,
                    enabled: pot.state != 'archived',
                    onTap: () =>
                        context.go(chatLocation(handoverNewKey(widget.potId))),
                  ),
                  GroupedRow(
                    key: const ValueKey('settings-reset-trust'),
                    title: l10n.potSettingsResetTrust,
                    wrapSubtitle: true,
                    subtitle: !pot.external
                        ? l10n.trustCleanLabel
                        : pot.contextExternalSince == null
                        ? l10n.trustExternalLabel
                        : l10n.trustExternalSince(
                            clockTime(
                              context,
                              pot.contextExternalSince!,
                              now: ref.read(clockProvider)(),
                            ),
                          ),
                    enabled:
                        pot.state != 'archived' &&
                        !_resetting &&
                        !_resetTrustChecking &&
                        !_resetTrustUnknown,
                    onTap: _resetTrust,
                  ),
                  GroupedRow(
                    key: const ValueKey('settings-retire'),
                    title: l10n.potSettingsRetire,
                    titleColor: colors['status.danger'],
                    onTap: () =>
                        context.go(chatLocation(retireKey(widget.potId))),
                  ),
                ],
              ),
              if (_resumeFailure != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: PircInlineNotice(
                    key: const ValueKey('settings-resume-error'),
                    tone: _resumeFailure!.unknown
                        ? PircInlineNoticeTone.warning
                        : PircInlineNoticeTone.danger,
                    text: _resumeFailure!.message,
                    reference: requestReference(
                      context,
                      _resumeFailure!.requestId,
                    ),
                    actionLabel: _resumeFailure!.unknown
                        ? l10n.checkStatus
                        : l10n.retry,
                    actionKey: const ValueKey('settings-resume-action'),
                    onAction: _resumeFailure!.unknown
                        ? (_resumeChecking ? null : _checkResume)
                        : (_resuming ? null : _resume),
                  ),
                ),
              if (_resetTrustError != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: PircInlineNotice(
                    key: const ValueKey('settings-reset-trust-error'),
                    tone: _resetTrustUnknown
                        ? PircInlineNoticeTone.warning
                        : PircInlineNoticeTone.danger,
                    text: _resetTrustError!.text,
                    reference: requestReference(
                      context,
                      _resetTrustError!.requestId,
                    ),
                    actionLabel: _resetTrustUnknown
                        ? l10n.checkStatus
                        : _resetTrustConflict
                        ? null
                        : l10n.retry,
                    actionKey: const ValueKey('settings-reset-trust-action'),
                    onAction: _resetTrustUnknown
                        ? (_resetTrustChecking ? null : _checkResetTrust)
                        : _resetTrustConflict
                        ? null
                        : (_resetting ? null : _resetTrust),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      key: const ValueKey('pot-settings'),
      backgroundColor: colors['surface.grouped'],
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PircTopBar(
              title: l10n.potSettingsTitle(name),
              subtitle: l10n.potSettingsSubtitle,
              leading: IconButton(
                tooltip: l10n.back,
                color: colors['text.secondary'],
                onPressed: () => context.go(potProfileLocation(widget.potId)),
                icon: const Icon(
                  LucideIcons.chevronLeft,
                  size: PircSize.iconBar,
                ),
              ),
            ),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}

/// The reset confirmation: the pot will not remember the conversation; the
/// transcript stays readable; notes and reminders keep their own level.
Future<bool> showResetTrustDialog(BuildContext context, String name) {
  final l10n = AppLocalizations.of(context);
  return showPircConfirmSheet(
    context,
    key: const ValueKey('reset-trust-dialog'),
    title: l10n.potResetTrustTitle(name),
    message: l10n.potResetTrustBody(name),
    cancelLabel: l10n.cancel,
    confirmLabel: l10n.potResetTrustConfirm,
    confirmKey: const ValueKey('confirm-reset-trust'),
    danger: true,
  );
}

/// One of the four sections: its title, the form, what happened to the
/// last save and its own Save button.
class _Section extends StatelessWidget {
  const _Section({
    super.key,
    required this.step,
    required this.dirty,
    required this.ready,
    required this.busy,
    required this.saved,
    required this.onSave,
    required this.child,
    this.conflict,
    this.error,
    this.notice,
  });

  final int step;
  final bool dirty;

  /// Save is enabled (and not busy).
  final bool ready;
  final bool busy;
  final bool saved;
  final String? conflict;
  final ShownError? error;

  /// Shown below the form, above the problems and Save.
  final Widget? notice;
  final VoidCallback onSave;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final title = switch (step) {
      PotStep.look => l10n.newPotStepLook,
      PotStep.work => l10n.newPotStepWork,
      PotStep.reach => l10n.newPotStepReach,
      _ => l10n.newPotStepModels,
    };
    final name = potSettingsSections[step];
    return Column(
      key: ValueKey('section-$name'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(16, step == 0 ? 8 : 32, 16, 0),
          child: Semantics(
            header: true,
            child: Text(
              '${'①②③④'[step]} $title',
              style: TextStyle(
                fontSize: PircType.titleCard.size,
                height: 24 / PircType.titleCard.size,
                fontWeight: FontWeight.w600,
                color: colors['text.primary'],
              ),
            ),
          ),
        ),
        child,
        ?notice,
        if (conflict != null)
          Container(
            key: ValueKey('conflict-$name'),
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: colors['status.warningSoft'],
              borderRadius: BorderRadius.circular(PircRadius.md),
            ),
            child: Text(
              conflict!,
              style: TextStyle(
                fontSize: PircType.meta.size,
                height: 20 / PircType.meta.size,
                color: colors['text.warning'],
              ),
            ),
          ),
        if (error != null)
          GroupNote(
            error!.text,
            reference: requestReference(context, error!.requestId),
            error: true,
            key: ValueKey('error-$name'),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            spacing: 12,
            children: [
              if (saved && !dirty)
                Text(
                  l10n.potSettingsSaved,
                  key: ValueKey('saved-$name'),
                  style: TextStyle(
                    fontSize: PircType.meta.size,
                    color: colors['text.muted'],
                  ),
                ),
              FilledButton(
                key: ValueKey('save-$name'),
                style: inkButtonStyle(context),
                onPressed: ready && !busy ? onSave : null,
                child: busy
                    ? PircProgress(
                        size: PircProgressSize.inline,
                        color: colors['action.onPrimary'],
                        semanticLabel: l10n.potSettingsSave,
                      )
                    : Text(l10n.potSettingsSave),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
