import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SelectedContent;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';
import 'avatar.dart';
import 'buttons.dart';
import 'selection_toolbar.dart';

part 'bubble_fold.dart';
part 'bubble_reading_body.dart';

/// Reading state for a [Bubble] row (plan F §7 and §6.2.5).
///
/// Wrap a message row with this inherited widget to opt into the long-message
/// fold, selection, whole-message actions and character-by-character reveal.
/// Without a [BubbleReading] ancestor a [Bubble] is completely unchanged.
///
/// The app owns the fold choice by stable message ID and the stable viewport
/// height. This widget only measures the body, renders the preview or the full
/// text, exposes selection and reports a fold request. Actions, warnings and
/// [Bubble.meta] stay outside the collapsed body.
class BubbleReading extends InheritedWidget {
  const BubbleReading({
    super.key,
    required super.child,
    required this.viewportHeight,
    required this.expanded,
    required this.onExpandedChanged,
    required this.expandLabel,
    required this.collapseLabel,
    required this.reveal,
    this.onPreviewMeasured,
    this.onCopyWhole,
    this.copyWholeLabel,
    this.shareLabel,
    this.onShareWhole,
  });

  /// The stable visible height of the conversation, excluding the keyboard,
  /// banners, toasts and a growing composer.
  final double viewportHeight;

  /// Whether this message is currently expanded.
  final bool expanded;

  /// Called when the reader taps "Show full message" or "Collapse".
  final ValueChanged<bool> onExpandedChanged;

  /// Localized label for the collapsed-body action (usually "Show full
  /// message").
  final String expandLabel;

  /// Localized label for the expanded-body action (usually "Collapse").
  final String collapseLabel;

  /// True only for a new pot reply that should reveal its already-received
  /// text in grapheme-cluster batches. The motion policy still decides:
  /// reduced motion and off show the whole received text immediately.
  final bool reveal;

  /// Reports overflow during layout so the next entry animation frame can
  /// fade a long preview without scaling it. Must not trigger a rebuild.
  final ValueChanged<bool>? onPreviewMeasured;

  /// Copies the complete original source of this message. It is offered from
  /// the pirc selection toolbar; partial selection continues to copy only the
  /// selected range.
  final VoidCallback? onCopyWhole;

  /// Localized label for [onCopyWhole]. When null, the platform's copy label
  /// is used; the app should pass its "Copy whole message" l10n string.
  final String? copyWholeLabel;

  /// Localized label for [onShareWhole]. When null, the platform's share
  /// label is used. An empty label hides the share action.
  final String? shareLabel;

  /// Shares the complete original source of this message from the selection
  /// toolbar, independent of the visible preview.
  final VoidCallback? onShareWhole;

  static BubbleReading? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BubbleReading>();

  @override
  bool updateShouldNotify(BubbleReading oldWidget) =>
      viewportHeight != oldWidget.viewportHeight ||
      expanded != oldWidget.expanded ||
      onExpandedChanged != oldWidget.onExpandedChanged ||
      expandLabel != oldWidget.expandLabel ||
      collapseLabel != oldWidget.collapseLabel ||
      reveal != oldWidget.reveal ||
      onCopyWhole != oldWidget.onCopyWhole ||
      copyWholeLabel != oldWidget.copyWholeLabel ||
      shareLabel != oldWidget.shareLabel ||
      onShareWhole != oldWidget.onShareWhole;
}

/// `e-msg` / `e-bub` / `e-me`: one message in a pot conversation or a pot's
/// point of view (work conversations keep the document style).
///
/// - Mine ([Bubble.mine]): on the right, `surface.bubble`, at most 82 % of
///   the width, no avatar and no name.
/// - Another's: the [avatar] at the bottom left, the [name] above (with a
///   [hostLabel] tag in groups), `surface.subtle`, at most 282 wide.
/// - In a point of view the pot's own messages are on the right
///   ([rightSide]) with its avatar, tinted 18 % of its colour ([tint]).
class Bubble extends StatelessWidget {
  const Bubble({
    super.key,
    required this.text,
    this.avatar,
    this.name,
    this.hostLabel,
    this.meta,
    this.footer,
    this.rightSide = false,
    this.tint,
  }) : mine = false;

  /// The user's own message.
  const Bubble.mine({super.key, required this.text, this.meta, this.footer})
    : mine = true,
      avatar = null,
      name = null,
      hostLabel = null,
      rightSide = true,
      tint = null;

  /// The message; a [String] or an [InlineSpan] (mentions in `e-at`).
  final Object text;
  final bool mine;
  final Widget? avatar;
  final String? name;

  /// "Host" in a group.
  final String? hostLabel;

  /// A small line under the text (12.5, muted).
  final String? meta;

  /// Content under the bubble in the same column (a handoff label). It stays
  /// outside the bubble body, so folding a long message never hides it.
  final Widget? footer;
  final bool rightSide;

  /// The avatar colour (1–5) whose 18 % tints this bubble, or null.
  final int? tint;

  /// A mention inside [text] (`e-at`: `accent.pressed`, 600; `accent.onSoft`
  /// in dark).
  static TextSpan mention(BuildContext context, String text) {
    final colors = PircColorTokens.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return TextSpan(
      text: text,
      style: TextStyle(
        fontWeight: FontWeight.w600,
        color: dark ? colors['accent.onSoft'] : colors['accent.pressed'],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final body = TextStyle(
      fontSize: 15,
      height: 22 / 15,
      color: colors['text.primary'],
    );
    Widget content() {
      final reading = BubbleReading.maybeOf(context);
      if (reading != null) {
        return _BubbleReadingBody(text: text, style: body, meta: meta);
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          text is InlineSpan
              ? Text.rich(text as InlineSpan, style: body)
              : Text('$text', style: body),
          if (meta != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                meta!,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 18 / 12.5,
                  color: colors['text.muted'],
                ),
              ),
            ),
        ],
      );
    }

    if (mine) {
      final bubble = Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: colors['surface.bubble'],
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(18),
            topRight: Radius.circular(18),
            bottomLeft: Radius.circular(18),
            bottomRight: Radius.circular(6),
          ),
        ),
        child: content(),
      );
      return Align(
        alignment: Alignment.centerRight,
        child: FractionallySizedBox(
          widthFactor: 0.82,
          alignment: Alignment.centerRight,
          child: footer == null
              ? Align(alignment: Alignment.centerRight, child: bubble)
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  spacing: 4,
                  children: [
                    Align(alignment: Alignment.centerRight, child: bubble),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 282),
                      child: footer,
                    ),
                  ],
                ),
        ),
      );
    }
    final background = tint == null
        ? colors['surface.subtle']
        : Color.lerp(
            colors['surface.page'],
            colors[avatarColorToken(tint!)],
            0.18,
          )!;
    const big = Radius.circular(18);
    const small = Radius.circular(6);
    final bubble = Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.only(
          topLeft: big,
          topRight: big,
          bottomLeft: rightSide ? big : small,
          bottomRight: rightSide ? small : big,
        ),
      ),
      child: content(),
    );
    final column = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 282),
      child: Column(
        crossAxisAlignment: rightSide
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          if (name != null)
            Padding(
              padding: rightSide
                  ? const EdgeInsets.only(right: 4)
                  : const EdgeInsets.only(left: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  Flexible(
                    child: Text(
                      name!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 16 / 12,
                        color: colors['text.muted'],
                      ),
                    ),
                  ),
                  if (hostLabel != null) HostTag(hostLabel!),
                ],
              ),
            ),
          bubble,
          ?footer,
        ],
      ),
    );
    // `.r` is `row-reverse`: the avatar at the right edge, the bubble left
    // of it. In a right-to-left row, start is the right edge.
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      textDirection: rightSide ? TextDirection.rtl : TextDirection.ltr,
      spacing: 8,
      children: [
        if (avatar != null)
          Padding(padding: const EdgeInsets.only(bottom: 2), child: avatar),
        Flexible(
          child: Directionality(
            textDirection: Directionality.of(context),
            child: column,
          ),
        ),
      ],
    );
  }
}

/// `e-host`: the host's tag next to its name in a group.
class HostTag extends StatelessWidget {
  const HostTag(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Container(
      height: 16,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors['fill.hoverStrong'],
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          height: 1,
          fontWeight: FontWeight.w600,
          color: colors['text.secondary'],
        ),
      ),
    );
  }
}

/// One part of a [HandoffLine]: plain, or a name in bold.
@immutable
class HandoffPart {
  const HandoffPart(this.text) : strong = false;
  const HandoffPart.name(this.text) : strong = true;
  final String text;
  final bool strong;
}

/// `e-hand`: "A asked B to …", centred in a pill (12.5, `text.secondary`,
/// names in `text.primary` 600), at most 92 % of the width. The backend's
/// events produce it; the app never writes one itself.
class HandoffLine extends StatelessWidget {
  const HandoffLine({super.key, required this.parts});

  final List<HandoffPart> parts;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Center(
      child: FractionallySizedBox(
        widthFactor: 0.92,
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: colors['fill.hover'],
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text.rich(
              TextSpan(
                children: [
                  for (final (i, part) in parts.indexed) ...[
                    if (i > 0) const WidgetSpan(child: SizedBox(width: 6)),
                    TextSpan(
                      text: part.text,
                      style: part.strong
                          ? TextStyle(
                              fontWeight: FontWeight.w600,
                              color: colors['text.primary'],
                            )
                          : null,
                    ),
                  ],
                ],
              ),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                height: 18 / 12.5,
                color: colors['text.secondary'],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// `e-work`: a work conversation inside a pot conversation; no icon. The
/// [title] (14.5/500) over a [subtitle] (12.5 muted: who coordinates it,
/// the host and its state), then a chevron. Conversations indent it 36
/// (`e-indent`) under the pot's bubbles.
class WorkCard extends StatelessWidget {
  const WorkCard({
    super.key,
    required this.title,
    required this.subtitle,
    this.onTap,
  });

  final String title;

  /// A [String], or an [InlineSpan] (a state symbol as a [WidgetSpan]).
  final Object subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final subtitleStyle = TextStyle(
      fontSize: 12.5,
      height: 17 / 12.5,
      color: colors['text.muted'],
    );
    final subtitle = this.subtitle;
    return Container(
      decoration: BoxDecoration(
        color: colors['surface.layer'],
        borderRadius: BorderRadius.circular(14),
        boxShadow: dark ? PircElevation.cardDark : PircElevation.cardLight,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              spacing: 10,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 1,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          height: 20 / 14.5,
                          fontWeight: FontWeight.w500,
                          color: colors['text.primary'],
                        ),
                      ),
                      subtitle is InlineSpan
                          ? Text.rich(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: subtitleStyle,
                            )
                          : Text(
                              '$subtitle',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: subtitleStyle,
                            ),
                    ],
                  ),
                ),
                Icon(
                  LucideIcons.chevronRight,
                  size: 16,
                  color: colors['text.faint'],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
