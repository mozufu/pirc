import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

const double _pairingPageMaxWidth = 440;
const double _pairingActionsStackWidth = 300;
const double _pairingActionsStackTextScale = 1.15;

/// The focused grouped layout of the pairing and browser-approval pages:
/// `surface.grouped` behind one centered column of at most 440, which stays
/// scrollable when the keyboard or a narrow window leaves little height.
class PairingPage extends StatelessWidget {
  const PairingPage({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Scaffold(
      backgroundColor: colors['surface.grouped'],
      // The view below shrinks by MediaQuery.viewInsets itself, so the
      // scaffold must not subtract the keyboard twice.
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.only(bottom: keyboard),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= PircBreakpoints.portrait;
              final horizontal = wide
                  ? PircSpacing.stackXl
                  : PircSpacing.gutterPhone;
              const vertical = PircSpacing.stackXl;
              final minHeight = constraints.maxHeight > vertical * 2
                  ? constraints.maxHeight - vertical * 2
                  : 0.0;
              return SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: horizontal,
                  vertical: vertical,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: minHeight),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: _pairingPageMaxWidth,
                      ),
                      child: SizedBox(
                        width: double.infinity,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: children,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// A grouped card for the pairing forms: `surface.layer`, radius 16, no
/// outline or shadow.
class PairingCard extends StatelessWidget {
  const PairingCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(PircSpacing.stackLg),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: colors['surface.layer'],
        borderRadius: BorderRadius.circular(PircRadius.lg),
      ),
      child: child,
    );
  }
}

/// The feedback tones of the pairing pages, each with its semantic token
/// pair and Lucide icon color.
enum PairingFeedbackTone { info, warning, danger }

/// A live feedback box on the pairing pages: status, warning or error.
class PairingFeedback extends StatelessWidget {
  const PairingFeedback({
    super.key,
    required this.tone,
    required this.icon,
    required this.text,
    this.reference,
  });

  final PairingFeedbackTone tone;
  final IconData icon;
  final String text;

  /// A [PircReferenceText] below the words, such as a failed request's ID.
  final String? reference;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final style = Theme.of(context).textTheme.bodyMedium;
    final (
      Color background,
      Color foreground,
      Color iconColor,
    ) = switch (tone) {
      PairingFeedbackTone.info => (
        colors['accent.soft'],
        colors['accent.onSoft'],
        colors['accent.default'],
      ),
      PairingFeedbackTone.warning => (
        colors['status.warningSoft'],
        colors['text.warning'],
        colors['text.warning'],
      ),
      PairingFeedbackTone.danger => (
        colors['status.dangerSoft'],
        colors['status.danger'],
        colors['status.danger'],
      ),
    };
    final firstLineHeight =
        MediaQuery.textScalerOf(
          context,
        ).scale(style?.fontSize ?? PircType.row.size) *
        (style?.height ?? PircType.row.lineHeight! / PircType.row.size);
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: PircSpacing.stackMd,
          vertical: PircSpacing.stackSm,
        ),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(PircRadius.md),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: PircSpacing.stackSm,
          children: [
            SizedBox(
              height: firstLineHeight,
              child: Center(
                child: Icon(icon, size: PircSize.iconInline, color: iconColor),
              ),
            ),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(text, style: style?.copyWith(color: foreground)),
                  if (reference case final reference?)
                    PircReferenceText(reference),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Reveals or hides an inline part of the pairing page with the shared pirc
/// motion policy: height and fade over [PircMotion.standard] when full, a
/// 150 ms linear fade with no height displacement when reduced, and an
/// immediate state change when motion is off.
///
/// The child stays mounted, so typed input, selection, focus node and error
/// state survive collapsing and expanding. While collapsed it is offstage and
/// excluded from focus, hits and semantics.
class PairingReveal extends StatefulWidget {
  const PairingReveal({super.key, required this.expanded, required this.child});

  final bool expanded;
  final Widget child;

  @override
  State<PairingReveal> createState() => _PairingRevealState();
}

class _PairingRevealState extends State<PairingReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: widget.expanded ? 1 : 0,
    // PircMotionPolicy already supplies the reduced 150 ms linear fade; keep
    // it under the system disableAnimations flag instead of letting the
    // framework shorten it to 5%.
    animationBehavior: AnimationBehavior.preserve,
  );

  PircMotionPolicy _policy = const PircMotionPolicy(PircMotionLevel.full);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = PircMotionPolicy.of(context);
    final changed = next.level != _policy.level;
    _policy = next;
    if (changed) _finishPolicyChange();
  }

  @override
  void didUpdateWidget(PairingReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.expanded != widget.expanded) _animateToTarget();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Duration get _fullDuration =>
      _policy.isReduced ? PircMotion.fast : PircMotion.standard;

  Curve get _curve => _policy.isReduced ? Curves.linear : PircMotion.ease;

  double get _target => widget.expanded ? 1.0 : 0.0;

  void _animateToTarget() {
    if (_policy.isOff) {
      _controller.stop();
      _controller.value = _target;
      return;
    }
    final distance = (_target - _controller.value).abs();
    final full = _fullDuration;
    final remaining = Duration(
      microseconds: (full.inMicroseconds * distance).round(),
    );
    _controller.duration = full;
    _controller.reverseDuration = full;
    if (distance == 0 || remaining <= Duration.zero) {
      _controller.stop();
      _controller.value = _target;
      return;
    }
    if (_target == 0) {
      _controller.animateBack(_target, duration: remaining, curve: _curve);
    } else {
      _controller.animateTo(_target, duration: remaining, curve: _curve);
    }
  }

  void _finishPolicyChange() {
    if (_policy.isOff) {
      _controller.stop();
      _controller.value = _target;
      return;
    }
    if (_controller.isAnimating) _animateToTarget();
  }

  @override
  Widget build(BuildContext context) {
    final policy = PircMotionPolicy.of(context);
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final closed =
            !widget.expanded && (policy.isOff || _controller.isDismissed);
        final double factor;
        final double opacity;
        if (policy.isOff) {
          factor = _target;
          opacity = _target;
        } else if (policy.isReduced) {
          factor = closed ? 0.0 : 1.0;
          opacity = _controller.value.clamp(0.0, 1.0);
        } else {
          final value = _controller.value.clamp(0.0, 1.0);
          factor = value;
          opacity = value;
        }
        return Offstage(
          offstage: closed,
          child: TickerMode(
            enabled: !closed,
            child: ExcludeFocus(
              excluding: !widget.expanded,
              child: IgnorePointer(
                ignoring: !widget.expanded,
                child: ExcludeSemantics(
                  excluding: !widget.expanded,
                  child: ClipRect(
                    child: Align(
                      alignment: Alignment.topCenter,
                      heightFactor: factor,
                      child: Opacity(opacity: opacity, child: child),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Arranges a secondary and a primary pairing action: side by side when they
/// fit, or stacked full width on a narrow window or with large text so no
/// label is clipped. With no [secondary], the primary fills the width.
class PairingActions extends StatelessWidget {
  const PairingActions({
    super.key,
    required this.primary,
    this.secondary,
    this.expandSecondary = false,
  });

  final Widget primary;
  final Widget? secondary;

  /// Gives the secondary action the same width as the primary when both sit
  /// on one row (the approval page); otherwise it keeps its natural width.
  final bool expandSecondary;

  @override
  Widget build(BuildContext context) {
    final secondary = this.secondary;
    if (secondary == null) return primary;
    return LayoutBuilder(
      builder: (context, constraints) {
        final stacked =
            constraints.maxWidth < _pairingActionsStackWidth ||
            MediaQuery.textScalerOf(context).scale(1) >=
                _pairingActionsStackTextScale;
        if (stacked) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: PircSpacing.stackSm,
            children: [secondary, primary],
          );
        }
        return Row(
          spacing: PircSpacing.stackSm,
          children: [
            if (expandSecondary) Expanded(child: secondary) else secondary,
            Expanded(child: primary),
          ],
        );
      },
    );
  }
}
