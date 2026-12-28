import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../diagnostics/shown_error.dart';

/// The app version; `test/version_test.dart` keeps it equal to pubspec.yaml.
const appVersion = '0.11.0-alpha.1';

/// The build number (`+<build>` in pubspec.yaml), kept equal the same way.
const appBuild = 81;

/// A settings page: at most 720 wide, grouped rows on `surface.grouped`.
class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.title,
    this.subtitle = '',
    required this.children,
    this.actions,
    this.listKey,
  });

  final String title;
  final String subtitle;
  final List<Widget> children;
  final List<Widget>? actions;
  final Key? listKey;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final grouped = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      final child = children[i];
      if (child is GroupLabel &&
          i + 1 < children.length &&
          children[i + 1] is GroupedList) {
        grouped.add(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [child, children[i + 1]],
          ),
        );
        i++;
      } else {
        grouped.add(child);
      }
    }
    return Scaffold(
      backgroundColor: colors['surface.grouped'],
      appBar: PircTopBar.appBar(
        title: title,
        subtitle: subtitle,
        textScaler: MediaQuery.textScalerOf(context),
        backgroundColor: colors['surface.grouped'],
        actions: actions ?? const [],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            key: listKey,
            padding: const EdgeInsets.only(bottom: PircSpacing.stackXl),
            children: grouped,
          ),
        ),
      ),
    );
  }
}

/// The 16 px chevron at the end of a settings row that opens another page.
class SettingsChevron extends StatelessWidget {
  const SettingsChevron({super.key});

  @override
  Widget build(BuildContext context) => Icon(
    LucideIcons.chevronRight,
    size: PircSize.iconInline,
    color: PircColorTokens.of(context)['text.faint'],
  );
}

/// A 18 px line icon at the start of a settings row.
class SettingsLeadingIcon extends StatelessWidget {
  const SettingsLeadingIcon(this.icon, {super.key, this.color});

  final IconData icon;
  final Color? color;

  @override
  Widget build(BuildContext context) => Icon(
    icon,
    size: PircSize.iconRow,
    color: color ?? PircColorTokens.of(context)['text.secondary'],
  );
}

/// Whether a settings row with a trailing control puts the control below
/// the title: on a narrow card or at 150 % text and above.
bool settingsRowStacks(BuildContext context, BoxConstraints constraints) =>
    constraints.maxWidth < 320 ||
    MediaQuery.textScalerOf(context).scale(1) >= 1.5;

/// Below this card width even a short plain text value stacks (about a
/// 272 px phone window), keeping the narrowest layouts readable.
const double _inlineTextMinCardWidth = 240;

double _singleLineTextWidth(
  BuildContext context,
  String text,
  TextStyle? style,
) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    maxLines: 1,
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

bool _plainTextValueFits(
  BuildContext context,
  BoxConstraints constraints,
  Widget control, {
  String? title,
  String? subtitle,
  Widget? leading,
}) {
  if (control is! Text || title == null) return false;
  final value = control.data ?? control.textSpan?.toPlainText();
  if (value == null) return false;
  final theme = Theme.of(context);
  final text = theme.textTheme;
  final titleWidth = _singleLineTextWidth(context, title, text.bodyMedium);
  final subtitleWidth = subtitle == null
      ? 0.0
      : _singleLineTextWidth(context, subtitle, text.bodySmall);
  final valueWidth = _singleLineTextWidth(
    context,
    value,
    control.style ?? text.bodyMedium,
  );
  final columnWidth = titleWidth > subtitleWidth ? titleWidth : subtitleWidth;
  const gap = PircSpacing.stackMd;
  final leadingWidth = leading == null ? 0.0 : PircSize.iconRow + gap;
  final contentWidth = constraints.maxWidth - PircSpacing.gutterPhone * 2;
  return leadingWidth + columnWidth + gap + valueWidth <= contentWidth;
}

/// A grouped row with one trailing control (a select, text action or value).
///
/// On a narrow card or at large text the control stays whole and moves below
/// the title, aligned to the trailing edge, instead of squeezing the text.
class SettingsControlRow extends StatelessWidget {
  const SettingsControlRow({
    super.key,
    this.leading,
    this.title,
    this.titleWidget,
    this.subtitle,
    this.subtitleWidget,
    this.control,
    this.wrapSubtitle = false,
    this.controlFraction,
    this.maxControlWidth = 280,
    this.inlineTextValue = false,
    this.titleColor,
    this.enabled = true,
    this.onTap,
  });

  final Widget? leading;
  final String? title;
  final Widget? titleWidget;
  final String? subtitle;
  final Widget? subtitleWidget;
  final Widget? control;
  final bool wrapSubtitle;

  /// When set, the control may take at most this fraction of the card width
  /// in the inline layout, capped at [maxControlWidth].
  final double? controlFraction;
  final double maxControlWidth;

  /// A plain [Text] value may stay inline below the narrow-card threshold
  /// while the title and value fit, and the card is not very narrow. Other
  /// controls (selects, buttons, switches) keep the conservative stacking.
  final bool inlineTextValue;
  final Color? titleColor;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final control = this.control;
    if (control == null) {
      return GroupedRow(
        leading: leading,
        title: title,
        titleWidget: titleWidget,
        subtitle: subtitle,
        subtitleWidget: subtitleWidget,
        wrapSubtitle: wrapSubtitle,
        titleColor: titleColor,
        enabled: enabled,
        onTap: onTap,
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(1);
        final stacks =
            scale >= 1.5 ||
            (inlineTextValue
                ? constraints.maxWidth < _inlineTextMinCardWidth ||
                      !_plainTextValueFits(
                        context,
                        constraints,
                        control,
                        title: title,
                        subtitle: subtitle,
                        leading: leading,
                      )
                : constraints.maxWidth < 320);
        if (stacks) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GroupedRow(
                leading: leading,
                title: title,
                titleWidget: titleWidget,
                subtitle: subtitle,
                subtitleWidget: subtitleWidget,
                wrapSubtitle: wrapSubtitle,
                titleColor: titleColor,
                enabled: enabled,
                onTap: onTap,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  PircSpacing.gutterPhone,
                  0,
                  PircSpacing.gutterPhone,
                  PircSpacing.stackMd,
                ),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: control,
                ),
              ),
            ],
          );
        }
        var trailing = control;
        final fraction = controlFraction;
        if (fraction != null) {
          final width = (constraints.maxWidth * fraction).clamp(
            0.0,
            maxControlWidth,
          );
          trailing = ConstrainedBox(
            constraints: BoxConstraints(maxWidth: width),
            child: trailing,
          );
        }
        return GroupedRow(
          leading: leading,
          title: title,
          titleWidget: titleWidget,
          subtitle: subtitle,
          subtitleWidget: subtitleWidget,
          wrapSubtitle: wrapSubtitle,
          titleColor: titleColor,
          enabled: enabled,
          onTap: onTap,
          trailing: trailing,
        );
      },
    );
  }
}

/// A settings note in the shared [GroupNote] caption style, with an optional
/// leading line icon.
class SettingsNote extends StatelessWidget {
  const SettingsNote(this.text, {super.key, this.icon});

  final String text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final icon = this.icon;
    if (icon == null) return GroupNote(text);
    final colors = PircColorTokens.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        PircSpacing.gutterGroupedText,
        PircSpacing.stackSm,
        PircSpacing.gutterGroupedText,
        0,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              icon,
              size: PircSize.iconInline,
              color: colors['text.muted'],
            ),
          ),
          const SizedBox(width: PircSpacing.stackSm),
          Expanded(
            child: Text(
              text,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: colors['text.muted']),
            ),
          ),
        ],
      ),
    );
  }
}

/// A failed settings read in the shared grouped style, with an optional
/// retry action. The row follows [SettingsControlRow] at narrow widths.
class SettingsErrorRow extends StatelessWidget {
  const SettingsErrorRow({
    super.key,
    required this.message,
    this.detail,
    this.retryLabel,
    this.onRetry,
    this.requestId,
  });

  final String message;
  final String? detail;
  final String? retryLabel;
  final VoidCallback? onRetry;

  /// The failed request's ID, from [shownRequestId].
  final String? requestId;

  @override
  Widget build(BuildContext context) {
    final label = retryLabel;
    final reference = requestReference(context, requestId);
    return SettingsControlRow(
      leading: const SettingsLeadingIcon(LucideIcons.circleAlert),
      title: message,
      subtitle: reference == null ? detail : null,
      subtitleWidget: reference == null
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (detail case final detail?) Text(detail),
                PircReferenceText(reference),
              ],
            ),
      wrapSubtitle: true,
      control: onRetry == null || label == null
          ? null
          : TextButton(onPressed: onRetry, child: Text(label)),
    );
  }
}

/// A failed settings page state: the grouped error row below the page's
/// regular top gap.
class SettingsErrorState extends StatelessWidget {
  const SettingsErrorState({
    super.key,
    required this.message,
    this.detail,
    this.retryLabel,
    this.onRetry,
    this.requestId,
  });

  final String message;
  final String? detail;
  final String? retryLabel;
  final VoidCallback? onRetry;
  final String? requestId;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: PircSpacing.stackLg),
      GroupedList(
        children: [
          SettingsErrorRow(
            message: message,
            detail: detail,
            retryLabel: retryLabel,
            onRetry: onRetry,
            requestId: requestId,
          ),
        ],
      ),
    ],
  );
}

/// The shared loading placeholder of a settings page.
class SettingsLoading extends StatelessWidget {
  const SettingsLoading({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(PircSpacing.stackXl),
    child: Center(child: PircProgress(size: PircProgressSize.block)),
  );
}
