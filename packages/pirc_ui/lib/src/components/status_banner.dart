import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';

/// The four `d-banner` tones from `prototype/pirc-d.css`: normal, info,
/// warning and danger. Each uses a soft background and its matching text
/// colour instead of an outline.
enum PircStatusBannerKind { normal, info, warning, danger }

/// The shared status banner (`d-banner`): an optional 16 px icon, an optional
/// bold title inline with a message, a supplementary paragraph, a custom
/// child slot, up to two actions and a separate dismiss button.
///
/// It owns only the surface and content layout. Expansion and collapse are
/// owned by a single parent: either [PircStatusBannerSlot] or the connection
/// frame's always-present hint slot.
class PircStatusBanner extends StatelessWidget {
  const PircStatusBanner({
    super.key,
    this.kind = PircStatusBannerKind.normal,
    this.icon,
    this.title,
    this.titleTag,
    this.message,
    this.detail,
    this.child,
    this.actions = const <Widget>[],
    this.onDismiss,
    this.dismissTooltip,
    this.dismissKey,
    this.liveRegion = false,
    this.margin = const EdgeInsets.fromLTRB(
      PircSpacing.stackMd,
      0,
      PircSpacing.stackMd,
      PircSpacing.stackSm,
    ),
    this.padding = const EdgeInsets.symmetric(
      horizontal: PircSpacing.stackMd,
      vertical: 10,
    ),
    this.borderRadius = PircRadius.md,
  });

  final PircStatusBannerKind kind;

  /// A 16 px leading mark such as an icon or [PircProgress]. It inherits the
  /// banner's foreground colour through [IconTheme] unless it sets its own.
  final Widget? icon;

  /// The bold lead. With [message] it is set inline as one paragraph; alone
  /// it is the main text.
  final String? title;

  /// A small label after the main text saying what kind of notice it is; it
  /// wraps below a text that fills the line.
  final Widget? titleTag;

  /// The regular main text. With [title] it continues the bold lead inline.
  final String? message;

  /// A supplementary paragraph below the main text (a reason or detail).
  final String? detail;

  /// Extra structured content below the text, such as a step list. The
  /// banner's text style is the default for unstyled text inside it.
  final Widget? child;

  /// Up to two actions, wrapped when the window is narrow.
  final List<Widget> actions;

  /// The separate dismiss button; null hides it.
  final VoidCallback? onDismiss;
  final String? dismissTooltip;
  final Key? dismissKey;

  /// Announces the banner content as a live region (used by connection
  /// state changes).
  final bool liveRegion;

  final EdgeInsetsGeometry margin;
  final EdgeInsetsGeometry padding;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    assert(actions.length <= 2, 'A status banner has at most two actions.');
    final colors = PircColorTokens.of(context);
    final (Color background, Color foreground, Color strong) = switch (kind) {
      PircStatusBannerKind.normal => (
        colors['surface.subtle'],
        colors['text.secondary'],
        colors['text.primary'],
      ),
      PircStatusBannerKind.info => (
        colors['accent.soft'],
        colors['accent.onSoft'],
        colors['accent.onSoft'],
      ),
      PircStatusBannerKind.warning => (
        colors['status.warningSoft'],
        colors['text.warning'],
        colors['text.warning'],
      ),
      PircStatusBannerKind.danger => (
        colors['status.dangerSoft'],
        colors['status.danger'],
        colors['status.danger'],
      ),
    };
    final base = (Theme.of(context).textTheme.bodyMedium ?? const TextStyle())
        .copyWith(
          fontSize: PircType.meta.size,
          height: PircType.meta.lineHeight! / PircType.meta.size,
          fontWeight: FontWeight.w400,
          color: foreground,
        );
    final strongStyle = base.copyWith(
      fontWeight: FontWeight.w600,
      color: strong,
    );

    Widget? mainText;
    if (title != null && message != null) {
      mainText = Text.rich(
        TextSpan(
          children: [
            TextSpan(text: title, style: strongStyle),
            TextSpan(text: message),
          ],
        ),
        style: base,
      );
    } else if (title != null) {
      mainText = Text(title!, style: strongStyle);
    } else if (message != null) {
      mainText = Text(message!, style: base);
    }

    if (titleTag != null && mainText != null) {
      mainText = Wrap(
        spacing: PircSpacing.stackSm,
        runSpacing: PircSpacing.stackXs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [mainText, titleTag!],
      );
    }

    final content = <Widget>[
      ?mainText,
      if (detail != null && detail!.isNotEmpty)
        Padding(
          padding: EdgeInsets.only(
            top: mainText == null ? 0 : PircSpacing.stackXs,
          ),
          child: Text(detail!, style: base),
        ),
      if (child != null)
        Padding(
          padding: EdgeInsets.only(
            top: mainText == null && detail == null ? 0 : PircSpacing.stackXs,
          ),
          child: DefaultTextStyle(style: base, child: child!),
        ),
      if (actions.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: PircSpacing.stackSm),
          child: Wrap(
            spacing: PircSpacing.stackSm,
            runSpacing: PircSpacing.stackXs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: actions,
          ),
        ),
    ];

    final dismiss = onDismiss == null
        ? null
        : IconButton(
            key: dismissKey,
            tooltip:
                dismissTooltip ??
                MaterialLocalizations.of(context).closeButtonTooltip,
            icon: const Icon(LucideIcons.x, size: PircSize.iconRow),
            color: foreground,
            onPressed: onDismiss,
          );

    final shape = borderRadius <= 0
        ? const RoundedRectangleBorder()
        : RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(borderRadius),
          );
    final surface = Padding(
      padding: margin,
      child: Material(
        color: background,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: padding,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (icon != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: IconTheme(
                    data: IconThemeData(
                      color: foreground,
                      size: PircSize.iconInline,
                    ),
                    child: icon!,
                  ),
                ),
              if (icon != null) const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: content,
                ),
              ),
              ?dismiss,
            ],
          ),
        ),
      ),
    );
    if (!liveRegion) return surface;
    return Semantics(container: true, liveRegion: true, child: surface);
  }
}

/// The always-present display slot for a banner. It accepts nullable content
/// in build; a null child collapses to zero height while the previous banner
/// fades/clips out.
///
/// Exactly one layer owns the `standard` expand/collapse. Full motion clips
/// the measured height with [PircMotion.standardCurve]; reduced motion keeps
/// the layout already expanded while fading over [PircMotion.fast]; motion
/// off jumps straight to the end state.
class PircStatusBannerSlot extends StatefulWidget {
  const PircStatusBannerSlot({super.key, required this.child});

  final Widget? child;

  @override
  State<PircStatusBannerSlot> createState() => _PircStatusBannerSlotState();
}

class _PircStatusBannerSlotState extends State<PircStatusBannerSlot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: PircMotion.standard,
    // The policy supplies its own 150 ms linear reduced fade; preserve it
    // under the system disableAnimations flag instead of shortening it to 5%.
    animationBehavior: AnimationBehavior.preserve,
  );

  Widget? _lastChild;
  double? _appliedTarget;
  PircMotionLevel? _appliedLevel;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _applySync(double target, PircMotionPolicy policy) {
    if (policy.isOff) {
      if (_controller.value == target && !_controller.isAnimating) {
        _appliedTarget = target;
        _appliedLevel = policy.level;
        return;
      }
      _appliedTarget = target;
      _appliedLevel = policy.level;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _controller.stop();
        if (_controller.value != target) _controller.value = target;
      });
      return;
    }
    if (_appliedTarget == target &&
        _appliedLevel == policy.level &&
        (_controller.isAnimating || _controller.value == target)) {
      return;
    }
    if (_controller.value == target && !_controller.isAnimating) {
      _appliedTarget = target;
      _appliedLevel = policy.level;
      return;
    }
    _appliedTarget = target;
    _appliedLevel = policy.level;
    final duration = policy.moves
        ? PircMotion.standard
        : policy.transition(PircMotion.standard);
    final curve = policy.moves
        ? PircMotion.standardCurve
        : policy.transitionCurve(PircMotion.standardCurve);
    _controller.animateTo(target, duration: duration, curve: curve);
  }

  @override
  Widget build(BuildContext context) {
    final policy = PircMotionPolicy.of(context);
    final data = widget.child;
    if (data != null) _lastChild = data;
    final target = data != null ? 1.0 : 0.0;
    _applySync(target, policy);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final rawProgress = policy.isOff ? target : _controller.value;
        final showing = data != null || rawProgress > 0;
        final display = data ?? _lastChild;
        if (!showing || display == null) {
          return const ClipRect(
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: 0,
              child: SizedBox(width: double.infinity, height: 0),
            ),
          );
        }
        final double factor;
        final double opacity;
        if (policy.moves) {
          factor = rawProgress.clamp(0.0, 1.0);
          opacity = 1;
        } else if (policy.isOff) {
          factor = target;
          opacity = 1;
        } else {
          // Reduced motion: change the layout directly and keep only the
          // 150 ms linear fade. On exit the slot stays measured while the last
          // text fades, then closes.
          factor = target == 1 || rawProgress > 0 ? 1 : 0;
          opacity = rawProgress.clamp(0.0, 1.0);
        }
        return ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: factor.clamp(0.0, 1.0),
            child: IgnorePointer(
              ignoring: target == 0,
              child: Opacity(opacity: opacity, child: display),
            ),
          ),
        );
      },
    );
  }
}
