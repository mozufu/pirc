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
    return Scaffold(
      backgroundColor: colors['surface.grouped'],
      body: SafeArea(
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
  });

  final PairingFeedbackTone tone;
  final IconData icon;
  final String text;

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
              child: Text(text, style: style?.copyWith(color: foreground)),
            ),
          ],
        ),
      ),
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
