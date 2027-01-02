import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show GestureRecognizer;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SelectedContent;
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../hardware_typing.dart';
import '../haptics.dart';
import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';
import 'avatar.dart';
import 'message_fold.dart';
import 'pirc_select_sheet.dart';
import 'select_menu_overlay.dart';
import 'select_option_row.dart';
import 'selection_toolbar.dart';

part 'bubble_document.dart';
part 'bubble_fold.dart';
part 'bubble_reading_body.dart';
part 'message_actions.dart';
part 'message_menu.dart';

/// Reading state for a [Bubble] row (plan F §7 and §6.2.5).
///
/// Wrap a message row with this inherited widget to opt into the long-message
/// fold, selection and whole-message actions.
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
    this.selectTextLabel,
    this.onCopyWhole,
    this.copyWholeLabel,
    this.onCopyCode,
    this.copyCodeLabel,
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

  /// True only for a new pot reply, whose [BubbleDocument] should reveal its
  /// already-received text bit by bit. The motion policy still decides:
  /// reduced motion and off show the whole received text immediately.
  final bool reveal;

  /// Reports overflow during layout so the next entry animation frame can
  /// fade a long preview without scaling it. Must not trigger a rebuild.
  final ValueChanged<bool>? onPreviewMeasured;

  /// Localized label for the message menu's "Select text" action. Null lets
  /// the shared menu use the English fallback; the app should pass its
  /// localized string.
  final String? selectTextLabel;

  /// Copies the complete original source of this message. It is offered from
  /// the message menu and the pirc selection toolbar; partial selection
  /// continues to copy only the selected range.
  final VoidCallback? onCopyWhole;

  /// Localized label for [onCopyWhole]. When null, the platform's copy label
  /// is used; the app should pass its "Copy whole message" l10n string.
  final String? copyWholeLabel;

  /// Copies a code block in this bubble body, when one is available. The
  /// message menu offers it alongside copy, select text and share.
  final VoidCallback? onCopyCode;

  /// Localized label for [onCopyCode]. Null uses the platform copy label.
  final String? copyCodeLabel;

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
      selectTextLabel != oldWidget.selectTextLabel ||
      onCopyWhole != oldWidget.onCopyWhole ||
      copyWholeLabel != oldWidget.copyWholeLabel ||
      onCopyCode != oldWidget.onCopyCode ||
      copyCodeLabel != oldWidget.copyCodeLabel ||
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
class Bubble extends StatefulWidget {
  const Bubble({
    super.key,
    required this.text,
    this.avatar,
    this.name,
    this.hostLabel,
    this.meta,
    this.footer,
    this.footerGap = 4,
    this.rightSide = false,
    this.tint,
    this.tintColor,
    this.attached = const [],
  }) : mine = false,
       parts = null;

  /// Another's message whose body the app draws: texts ([BubbleDocument]) and
  /// what stands between them.
  const Bubble.document({
    super.key,
    required List<BubblePart> this.parts,
    this.avatar,
    this.name,
    this.hostLabel,
    this.meta,
    this.footer,
    this.footerGap = 4,
    this.rightSide = false,
    this.tint,
    this.tintColor,
  }) : mine = false,
       attached = const [],
       text = '';

  /// The user's own message.
  const Bubble.mine({
    super.key,
    required this.text,
    this.attached = const [],
    this.meta,
    this.footer,
    this.footerGap = 4,
  }) : mine = true,
       parts = null,
       avatar = null,
       name = null,
       hostLabel = null,
       rightSide = true,
       tint = null,
       tintColor = null;

  /// The message; a [String] or an [InlineSpan] (mentions in `e-at`).
  final Object text;

  /// What came with the message, below [text]; each draws its own shape
  /// ([BubbleCorners]). With it an empty [text] has no bubble.
  final List<Widget> attached;

  /// The body in place of [text], drawn by the app.
  final List<BubblePart>? parts;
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

  /// The vertical gap between the bubble and [footer]. A caller that mounts a
  /// footer that may render nothing passes 0 and lets the footer own its gap,
  /// so an empty footer adds no height.
  final double footerGap;
  final bool rightSide;

  /// The avatar colour (1–5) whose 18 % tints this bubble, or null.
  final int? tint;

  /// A free colour that stands in for [tint]'s (P100).
  final Color? tintColor;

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

  /// An address in the user's own text.
  static TextSpan link(
    BuildContext context,
    String text, {
    GestureRecognizer? recognizer,
  }) {
    final colors = PircColorTokens.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final color = colors[dark ? 'accent.onSoft' : 'accent.pressed'];
    return TextSpan(
      text: text,
      style: TextStyle(
        color: color,
        decoration: TextDecoration.underline,
        decorationColor: color.withValues(alpha: .35),
      ),
      recognizer: recognizer,
    );
  }

  @override
  State<Bubble> createState() => _BubbleState();
}

class _BubbleState extends State<Bubble> {
  /// Gives [child] the menu of its message, in a conversation.
  Widget _withMenu(
    BubbleReading? reading,
    Widget child, {
    bool selectable = true,
  }) => reading == null
      ? child
      : PircMessageMenu(
          selectable: selectable,
          onCopyWhole: reading.onCopyWhole,
          copyWholeLabel: reading.copyWholeLabel,
          selectTextLabel: reading.selectTextLabel,
          onCopyCode: reading.onCopyCode,
          copyCodeLabel: reading.copyCodeLabel,
          onShareWhole: reading.onShareWhole,
          shareLabel: reading.shareLabel,
          child: child,
        );

  @override
  Widget build(BuildContext context) {
    final text = widget.text;
    final mine = widget.mine;
    final avatar = widget.avatar;
    final name = widget.name;
    final hostLabel = widget.hostLabel;
    final meta = widget.meta;
    final footer = widget.footer;
    final footerGap = widget.footerGap;
    final rightSide = widget.rightSide;
    final tint = widget.tint;
    final colors = PircColorTokens.of(context);
    final body = TextStyle(
      // As in a document, so that both sides of a chat match.
      letterSpacing: 0,
      fontSize: PircType.row.size,
      height: 22 / PircType.row.size,
      color: colors['text.primary'],
    );
    final run = BubbleRun.maybeOf(context);
    final above = run?.above ?? false;
    final below = run?.below ?? false;
    BorderRadius corners({
      required bool above,
      required bool below,
      required bool right,
    }) {
      const big = Radius.circular(PircRadius.bubble);
      const small = Radius.circular(PircRadius.bubbleTail);
      final top = above ? small : big;
      final bottom = below ? small : big;
      return BorderRadius.only(
        topLeft: right ? big : top,
        topRight: right ? top : big,
        bottomLeft: right ? big : bottom,
        bottomRight: right ? bottom : big,
      );
    }

    final reading = BubbleReading.maybeOf(context);
    Widget? metaLine() => meta == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              meta,
              style: TextStyle(
                fontSize: PircType.caption.size,
                height: 18 / PircType.caption.size,
                color: colors['text.muted'],
              ),
            ),
          );
    Widget content() {
      if (reading != null) {
        return _BubbleReadingBody(text: text, style: body, meta: meta);
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (text is InlineSpan)
            Text.rich(text, style: body)
          else
            Text('$text', style: body),
          ?metaLine(),
        ],
      );
    }

    final attached = widget.attached;
    final showsText =
        attached.isEmpty ||
        switch (text) {
          InlineSpan() => text.toPlainText().trim().isNotEmpty,
          _ => '$text'.trim().isNotEmpty,
        };
    if (mine) {
      final mineRadius = corners(
        above: above,
        below: below || attached.isNotEmpty,
        right: true,
      );
      Widget bubble = Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: colors['surface.bubble'],
          borderRadius: mineRadius,
        ),
        child: content(),
      );
      if (reading != null) {
        bubble = _PircMessageHighlight(borderRadius: mineRadius, child: bubble);
      }
      if (attached.isNotEmpty) {
        bubble = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: BubbleRun.gap,
          children: [
            if (showsText) bubble,
            for (final (index, part) in attached.indexed)
              () {
                final radius = corners(
                  above: above || showsText || index > 0,
                  below: below || index < attached.length - 1,
                  right: true,
                );
                return BubbleCorners._(
                  radius: radius,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 282),
                    child: reading == null
                        ? part
                        : _PircMessageHighlight(
                            borderRadius: radius,
                            child: part,
                          ),
                  ),
                );
              }(),
          ],
        );
      }
      bubble = _withMenu(reading, bubble, selectable: showsText);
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
                  children: [
                    Align(alignment: Alignment.centerRight, child: bubble),
                    Padding(
                      padding: EdgeInsets.only(top: footerGap),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 282),
                        child: footer,
                      ),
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
            widget.tintColor ?? colors[avatarColorToken(tint)],
            0.18,
          )!;
    final parts =
        widget.parts ??
        (attached.isEmpty
            ? null
            : [
                if (showsText) BubblePart.framed(content()),
                for (final part in attached) BubblePart.bare(part),
              ]);
    // The text brings its own.
    final metaBelow = widget.parts != null;
    final count = parts?.length ?? 1;
    BorderRadius cornersOf(int index) => corners(
      above: above || index > 0,
      below: below || index < count - 1,
      right: rightSide,
    );
    Widget framed(Widget child, [int index = 0]) {
      final radius = cornersOf(index);
      final frame = Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        decoration: BoxDecoration(color: background, borderRadius: radius),
        child: child,
      );
      return reading == null
          ? frame
          : _PircMessageHighlight(borderRadius: radius, child: frame);
    }

    final lastText = parts?.lastIndexWhere((part) => part.framed) ?? -1;
    final bodies = parts == null
        ? [framed(content())]
        : [
            for (final (index, part) in parts.indexed)
              if (part.framed)
                framed(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      part.child,
                      if (metaBelow && index == lastText) ?metaLine(),
                    ],
                  ),
                  index,
                )
              else
                BubbleCorners._(
                  radius: cornersOf(index),
                  child: reading == null
                      ? part.child
                      : _PircMessageHighlight(
                          borderRadius: cornersOf(index),
                          child: part.child,
                        ),
                ),
            if (metaBelow && lastText < 0) ?metaLine(),
          ];
    final column = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 282),
      child: Column(
        crossAxisAlignment: rightSide
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (name != null && !above)
            Padding(
              padding: EdgeInsets.only(
                left: rightSide ? 0 : 4,
                right: rightSide ? 4 : 0,
                bottom: 4,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  Flexible(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: PircType.captionSmall.size,
                        height: 16 / PircType.captionSmall.size,
                        color: colors['text.muted'],
                      ),
                    ),
                  ),
                  if (hostLabel != null) HostTag(hostLabel),
                ],
              ),
            ),
          for (final (index, body) in bodies.indexed) ...[
            if (index > 0) const SizedBox(height: BubbleRun.gap),
            body,
          ],
          if (footer != null)
            Padding(
              padding: EdgeInsets.only(top: footerGap),
              child: footer,
            ),
        ],
      ),
    );
    // `.r` is `row-reverse`: the avatar at the right edge, the bubble left
    // of it. In a right-to-left row, start is the right edge.
    final result = Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      textDirection: rightSide ? TextDirection.rtl : TextDirection.ltr,
      spacing: 8,
      children: [
        if (avatar != null)
          below
              // Its place stays, so that the bubbles of a row line up.
              ? SizedBox(width: AvatarSize.sm.diameter)
              : Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: avatar,
                ),
        Flexible(
          child: Directionality(
            textDirection: Directionality.of(context),
            child: column,
          ),
        ),
      ],
    );
    return _withMenu(
      reading,
      result,
      selectable: parts == null || lastText >= 0,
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
          fontSize: PircType.labelHost.size,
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

/// `e-hand`: "A asked B to …", centred (12.5, `text.secondary`, names in
/// `text.primary` 600), at most 92 % of the width, straight on the page: the
/// handoff's grey pill is gone (owner, 2026-12-30). The backend's events
/// produce it; the app never writes one itself.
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
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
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
                fontSize: PircType.caption.size,
                height: 18 / PircType.caption.size,
                color: colors['text.secondary'],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
