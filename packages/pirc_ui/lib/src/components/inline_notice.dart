import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme.dart';
import '../tokens.g.dart';
import 'selectable.dart';

/// What an inline notice refers to: a refusal or failure, a result that is
/// not known yet, or neutral information.
enum PircInlineNoticeTone { info, warning, danger }

/// A persistent, in-place explanation with an optional next step. It replaces
/// transient failure snack bars: local failures and explicit refusals stay
/// readable beside the content they concern; warning is for an outcome that
/// is not known yet ("Not sure it arrived / Check status").
class PircInlineNotice extends StatelessWidget {
  const PircInlineNotice({
    super.key,
    required this.text,
    this.tone = PircInlineNoticeTone.danger,
    this.icon,
    this.actionLabel,
    this.onAction,
    this.actionKey,
    this.liveRegion = true,
    this.reference,
  });

  /// The explanation, including what happened and the next step. Long text
  /// wraps inside the notice; no action label is pushed out of view.
  final String text;
  final PircInlineNoticeTone tone;

  /// Overrides the tone's default icon.
  final IconData? icon;

  /// The next step, when there is one the user can take here. With a
  /// [PircInlineNoticeTone.warning] "not sure" notice this must only check
  /// the result, never resend the action.
  final String? actionLabel;
  final VoidCallback? onAction;
  final Key? actionKey;

  /// Announce the notice once when it appears.
  final bool liveRegion;

  /// A [PircReferenceText] below the explanation, such as a request's ID.
  final String? reference;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final (background, foreground, defaultIcon) = switch (tone) {
      PircInlineNoticeTone.danger => (
        colors['status.dangerSoft'],
        colors['status.danger'],
        LucideIcons.circleAlert,
      ),
      PircInlineNoticeTone.warning => (
        colors['status.warningSoft'],
        colors['text.warning'],
        LucideIcons.circleHelp,
      ),
      PircInlineNoticeTone.info => (
        colors['accent.soft'],
        colors['accent.onSoft'],
        LucideIcons.info,
      ),
    };
    final textStyle = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: foreground);
    final action = actionLabel;
    final content = Container(
      padding: const EdgeInsets.fromLTRB(
        PircSpacing.stackSm,
        PircSpacing.stackSm,
        PircSpacing.stackSm,
        PircSpacing.stackSm,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(PircRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: PircSpacing.stackSm,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(icon ?? defaultIcon, size: 16, color: foreground),
              ),
              Expanded(child: Text(text, style: textStyle)),
            ],
          ),
          if (reference case final reference?)
            Padding(
              // Below the words, past the icon and its gap.
              padding: const EdgeInsetsDirectional.only(
                start: 16 + PircSpacing.stackSm,
                top: 2,
              ),
              child: PircReferenceText(reference),
            ),
          if (action != null)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                key: actionKey,
                onPressed: onAction,
                style: TextButton.styleFrom(
                  foregroundColor: foreground,
                  minimumSize: const Size(0, PircSize.touchTargetMin),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(
                    horizontal: PircSpacing.stackSm,
                  ),
                ),
                child: Text(action),
              ),
            ),
        ],
      ),
    );
    if (!liveRegion) return content;
    return Semantics(liveRegion: true, container: true, child: content);
  }
}

/// The small secondary line that names a failure, such as a request's ID. It
/// can be selected and copied, to compare with the server's logs.
class PircReferenceText extends StatelessWidget {
  const PircReferenceText(this.text, {super.key, this.textAlign});

  final String text;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) => PircSelectableText(
    text,
    textAlign: textAlign,
    style: Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(fontSize: PircType.meta.size - 1),
  );
}
