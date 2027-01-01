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
import '../leave_guard.dart';
import '../router.dart' show AppTab;
import '../work/composer/model_sheet.dart';
import '../work/work_data.dart';
import 'chat_data.dart';
import 'combination_warning.dart';
import 'handover_parts.dart' show ErrorBox;
import 'group_data.dart';
import 'pot_draft.dart';
import 'pot_form.dart';

/// New pot (E7–E10): the four sections one at a time with Back / Next;
/// the last button creates the pot with one request and opens its
/// conversation. A refused request shows its message on the step it
/// concerns; the draft is kept whole while moving between steps. When the
/// Gateway refuses the create because the pot's capability combination
/// needs confirmation (plans/security.md, Step 5), the last step shows the
/// warning and Create waits for "I understand".
class NewPotScreen extends ConsumerStatefulWidget {
  const NewPotScreen({super.key, this.showBack = true});

  /// Shows Cancel on step ① (the content pane hides it on desktop, where
  /// the list stays beside it).
  final bool showBack;

  @override
  ConsumerState<NewPotScreen> createState() => _NewPotScreenState();
}

class _NewPotScreenState extends ConsumerState<NewPotScreen> {
  PotDraft? _draft;
  int _step = PotStep.look;

  /// Steps whose problems are shown (Next was pressed there).
  final _shown = <int>{};

  /// The Gateway's message for a step, after a refused create.
  final _errors = <int, ShownError>{};
  bool _busy = false;
  final _scroll = ScrollController();
  final _uploads = PotLookUploads();

  /// The user changed the look; the automatic stagger from existing pots
  /// no longer replaces it.
  bool _lookEdited = false;

  /// The user changed something; nothing of it is kept until Create.
  bool _edited = false;

  /// The Gateway asked to confirm the capability combination.
  bool _combination = false;

  /// The user ticked "I understand".
  bool _confirmed = false;
  final _warningKey = GlobalKey();

  /// The motion policy of the current build, for post-frame scrolls.
  PircMotionPolicy _motion = const PircMotionPolicy(PircMotionLevel.full);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// A change of step ③ (permissions, review interval, trust), the only
  /// step that feeds the combination, is a new configuration: the Gateway
  /// asks again.
  void _update(PotDraft draft) => setState(() {
    if (_draft != null && _draft!.look != draft.look) {
      _lookEdited = true;
    }
    _draft = draft;
    _edited = true;
    if (_step == PotStep.reach) _forgetCombination();
  });

  void _forgetCombination() {
    _combination = false;
    _confirmed = false;
  }

  void _go(int step) {
    setState(() => _step = step);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _back() {
    if (_busy) return;
    setState(_forgetCombination);
    if (_step > PotStep.look) {
      _go(_step - 1);
    } else {
      context.go('/chat');
    }
  }

  void _next(PotDraft draft) {
    if (_busy) return;
    if (draft.issues(_step).isNotEmpty) {
      setState(() => _shown.add(_step));
      return;
    }
    if (_step < PotStep.models) {
      _go(_step + 1);
    } else {
      _create(draft);
    }
  }

  /// The same for every press of this form's Create, so that pressing again
  /// after a lost answer makes nothing twice.
  final _creationId = randomId();

  Future<void> _create(PotDraft draft) async {
    if (_busy) return;
    for (var step = 0; step < PotStep.count; step++) {
      if (draft.issues(step).isNotEmpty) {
        _shown.add(step);
        return _go(step);
      }
    }
    final api = ref.read(apiProvider);
    if (api == null) return;
    final appearanceEnabled = ref.read(potAppearanceEnabledProvider);
    final capabilities = ref.read(connectionProvider).connection?.capabilities;
    final once = capabilities?.supportsPotCreationId ?? false;
    setState(() {
      _busy = true;
      _errors.clear();
    });
    var send = draft;
    if (appearanceEnabled) {
      final look = draft.look ?? defaultPotLook();
      try {
        final uploaded = await uploadPotLook(look, api: api, uploads: _uploads);
        send = draft.copyWith(look: uploaded);
      } on PircException catch (error) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _errors[PotStep.look] = ShownError.of(error);
        });
        if (_step != PotStep.look) _go(PotStep.look);
        return;
      }
    } else if (draft.look != null) {
      // An older Gateway takes neither `appearance` nor role uploads.
      send = draft.copyWith(look: null);
    }
    if (!mounted) return;
    if (ref.read(apiProvider) != api) {
      setState(() => _busy = false);
      return;
    }
    try {
      final pot = await PotsApi(api, capabilities: capabilities).create(
        send.toInput(),
        confirmCombination: _combination && _confirmed,
        confirmNoLimits: send.confirmNoLimits,
        creationId: once ? _creationId : null,
      );
      if (!mounted) return;
      ref.invalidate(potsProvider);
      _edited = false;
      ref.read(leaveGuardsProvider.notifier).release(AppTab.chat, newPotKey);
      context.go(chatLocation(potChatKey(pot.id)));
    } on CombinationUnconfirmed {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _combination = true;
        _confirmed = false;
      });
      if (_step != PotStep.models) _go(PotStep.models);
      final motion = _motion;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final warning = _warningKey.currentContext;
        if (warning != null && warning.mounted) {
          Scrollable.ensureVisible(
            warning,
            duration: motion.transition(PircMotion.standard),
            curve: motion.transitionCurve(PircMotion.ease),
          );
        }
      });
    } on PircException catch (error) {
      if (!mounted) return;
      final step = error is ApiError ? potErrorStep(error) ?? _step : _step;
      // Without an answer the pot may have been made.
      final unanswered = error is TransportException;
      if (unanswered) ref.invalidate(potsProvider);
      final l10n = AppLocalizations.of(context);
      setState(() {
        _busy = false;
        _errors[step] = ShownError.of(
          error,
          unanswered ? createUnanswered(l10n, once: once) : null,
        );
      });
      if (step != _step) _go(step);
    }
  }

  PotDraft _initial(AppLocalizations l10n) => PotDraft(
    template: PersonalityTemplate.rigorous,
    personality: templateText(l10n, PersonalityTemplate.rigorous),
  );

  @override
  Widget build(BuildContext context) => LeaveGuard.pane(
    tab: AppTab.chat,
    open: newPotKey,
    unsaved: _edited,
    onSave: null,
    onDiscard: () => setState(() {
      _draft = null;
      _step = PotStep.look;
      _edited = _lookEdited = false;
      _shown.clear();
      _errors.clear();
      _forgetCombination();
    }),
    child: _page(context),
  );

  Widget _page(BuildContext context) {
    _motion = PircMotionPolicy.of(context);
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final appearanceEnabled = ref.watch(potAppearanceEnabledProvider);
    final existing = appearanceEnabled
        ? ref.watch(potsProvider).value ?? const <PotSummary>[]
        : const <PotSummary>[];
    var draft = _draft ??= _initial(l10n);
    if (appearanceEnabled && !_lookEdited) {
      final next = nextPotLook(existing);
      if (draft.look != next) {
        draft = _draft = draft.copyWith(look: next);
      }
    }
    final catalog = ref.watch(modelCatalogProvider).value;
    if (catalog != null && draft.main == null) {
      // The Gateway's default model, once the list arrives.
      draft = _draft = draft.withDefaultModel(catalog);
    }
    final issues = _shown.contains(_step) ? draft.issues(_step) : <PotIssue>{};
    final section = switch (_step) {
      PotStep.look => PotLookForm(
        key: const ValueKey('pot-step-look'),
        draft: draft,
        onChanged: _update,
        issues: issues,
      ),
      PotStep.work => PotWorkForm(
        key: const ValueKey('pot-step-work'),
        draft: draft,
        onChanged: _update,
        issues: issues,
      ),
      PotStep.reach => PotReachForm(
        key: const ValueKey('pot-step-reach'),
        draft: draft,
        onChanged: _update,
        issues: issues,
      ),
      _ => PotModelsForm(
        key: const ValueKey('pot-step-models'),
        draft: draft,
        onChanged: _update,
        issues: issues,
      ),
    };
    final stepTitle = switch (_step) {
      PotStep.look => l10n.newPotStepLook,
      PotStep.work => l10n.newPotStepWork,
      PotStep.reach => l10n.newPotStepReach,
      _ => l10n.newPotStepModels,
    };
    final error = _errors[_step];
    final last = _step == PotStep.models;
    final warn = last && _combination;
    final name = draft.name.trim();
    final submitLabel = !last
        ? l10n.newPotNext
        : name.isEmpty
        ? l10n.newPotCreatePlain
        : l10n.newPotCreate(name);
    final stepContent = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (error != null)
          ErrorBox(
            error.text,
            requestId: error.requestId,
            key: const ValueKey('pot-error'),
          ),
        section,
        if (warn)
          KeyedSubtree(
            key: _warningKey,
            child: CombinationWarning(
              confirmed: _confirmed,
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _confirmed = value),
            ),
          ),
      ],
    );
    Widget narrow(Widget child) => Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: SizedBox(width: double.infinity, child: child),
      ),
    );
    return Scaffold(
      backgroundColor: colors['surface.grouped'],
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PircTopBar(
              title: l10n.newPotTitle,
              subtitle: l10n.newPotStep(_step + 1, stepTitle),
              leading: _step > PotStep.look
                  ? IconButton(
                      key: const ValueKey('pot-back'),
                      tooltip: l10n.back,
                      onPressed: _busy ? null : _back,
                      color: colors['text.secondary'],
                      icon: const Icon(
                        LucideIcons.chevronLeft,
                        size: PircSize.iconBar,
                      ),
                    )
                  : widget.showBack
                  ? TextButton(
                      key: const ValueKey('pot-cancel'),
                      onPressed: _busy ? null : _back,
                      style: TextButton.styleFrom(
                        foregroundColor: colors['text.primary'],
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        shape: const StadiumBorder(),
                        textStyle: Theme.of(context).textTheme.labelLarge
                            ?.copyWith(fontSize: PircType.buttonSmall.size),
                      ),
                      child: Text(l10n.cancel),
                    )
                  : null,
            ),
            Expanded(
              child: SingleChildScrollView(
                key: const ValueKey('pot-scroll'),
                controller: _scroll,
                padding: const EdgeInsets.only(bottom: 16),
                child: narrow(_StepSwitcher(step: _step, child: stepContent)),
              ),
            ),
            narrow(
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                child: FilledButton(
                  key: const ValueKey('pot-next'),
                  style: inkButtonStyle(context),
                  onPressed: _busy || (warn && !_confirmed)
                      ? null
                      : () => _next(draft),
                  child: _busy
                      ? PircProgress(
                          size: PircProgressSize.inline,
                          color: colors['action.onPrimary'],
                          semanticLabel: submitLabel,
                        )
                      : Text(submitLabel),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Slides the New pot steps in the direction of travel with the shared
/// `standard` motion, or only fades over `fast` under reduced motion.
///
/// The previous step keeps its original element until the transition ends
/// so its fields and draft are never remounted; while exiting it cannot be
/// tapped, focused or read by a screen reader.
class _StepSwitcher extends StatefulWidget {
  const _StepSwitcher({required this.step, required this.child});

  final int step;
  final Widget child;

  @override
  State<_StepSwitcher> createState() => _StepSwitcherState();
}

class _StepSwitcherState extends State<_StepSwitcher>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: 1,
  )..addStatusListener(_handleStatus);
  Widget? _previous;
  int? _previousStep;
  int _direction = 1;
  PircMotionLevel _level = PircMotionLevel.full;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final policy = PircMotionPolicy.of(context);
    final was = _level;
    _level = policy.level;
    if (!_initialized) {
      _initialized = true;
      _configure(policy);
      return;
    }
    if (was == policy.level) return;
    _configure(policy);
    if (!policy.isFull && _previous != null) {
      // Reduced motion fades linearly; off jumps straight to the new step.
      _controller.stop();
      _controller.value = 1;
      setState(() {
        _previous = null;
        _previousStep = null;
      });
    }
  }

  void _configure(PircMotionPolicy policy) {
    _controller.duration = policy.isOff
        ? Duration.zero
        : policy.transition(PircMotion.standard);
  }

  @override
  void didUpdateWidget(_StepSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.step == widget.step) return;
    final policy = PircMotionPolicy.of(context);
    _configure(policy);
    _direction = widget.step > oldWidget.step ? 1 : -1;
    if (policy.isOff) {
      _controller.stop();
      _controller.value = 1;
      _previous = null;
      _previousStep = null;
      return;
    }
    setState(() {
      _previous = oldWidget.child;
      _previousStep = oldWidget.step;
    });
    _controller.forward(from: 0);
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _previous != null && mounted) {
      setState(() {
        _previous = null;
        _previousStep = null;
      });
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_handleStatus);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final policy = PircMotionPolicy.of(context);
    final outgoing = _previous;
    if (outgoing == null || policy.isOff) return widget.child;
    final curve = policy.transitionCurve(PircMotion.ease);
    final distance = PircSpacing.stackXl;
    Widget layer({
      required Key key,
      required Widget child,
      required bool exiting,
    }) => AnimatedBuilder(
      key: key,
      animation: _controller,
      child: child,
      builder: (context, child) {
        final t = curve.transform(_controller.value.clamp(0.0, 1.0));
        final opacity = exiting ? (1 - t).clamp(0.0, 1.0) : t;
        final dx = policy.moves
            ? (exiting ? -_direction * t : _direction * (1 - t)) * distance
            : 0.0;
        return IgnorePointer(
          ignoring: exiting,
          child: ExcludeFocus(
            excluding: exiting,
            child: ExcludeSemantics(
              excluding: exiting,
              child: Opacity(
                opacity: opacity,
                child: Transform.translate(offset: Offset(dx, 0), child: child),
              ),
            ),
          ),
        );
      },
    );

    return Stack(
      alignment: Alignment.topCenter,
      children: [
        layer(
          key: ValueKey('pot-step-layer-$_previousStep'),
          child: outgoing,
          exiting: true,
        ),
        layer(
          key: ValueKey('pot-step-layer-${widget.step}'),
          child: widget.child,
          exiting: false,
        ),
      ],
    );
  }
}
