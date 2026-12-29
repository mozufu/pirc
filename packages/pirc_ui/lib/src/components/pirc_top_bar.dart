import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';
import '../token_types.dart';
import '../tokens.g.dart';

/// `c-top`: a 56 high top bar with a leading action, a centered or
/// start-aligned title and subtitle, trailing actions and an optional
/// bottom band such as a tab bar. It fills the top safe area with its own
/// background and can be used as [Scaffold.appBar] or inside a body column.
///
/// The title is centered on the screen when there is room, or uses the
/// outer layout's alignment through the theme. It never uses a fixed inset
/// on both sides: the actual leading and trailing controls reserve space,
/// so long titles ellipsize instead of overlapping the actions.
class PircTopBar extends StatelessWidget implements PreferredSizeWidget {
  const PircTopBar({
    super.key,
    this.title = '',
    this.subtitle = '',
    this.titleWidget,
    this.leading,
    this.leadingWidth,
    this.actions = const [],
    this.bottom,
    this.bottomHeight = kTextTabBarHeight,
    this.centerTitle = true,
    this.automaticallyImplyLeading = false,
    this.backgroundColor,
    this.foregroundColor,
    this.showDivider = false,
    this.textScaler = TextScaler.noScaling,
  }) : _appBarGeometry = false;

  /// Material-compatible geometry for replacing [AppBar] screen by screen:
  /// the leading control centers in the 56 slot (48 buttons start at 4),
  /// actions end at the edge, and a start-aligned title sits 16 after the
  /// slot (or 16 from the edge without a leading control).
  const PircTopBar.appBar({
    super.key,
    this.title = '',
    this.subtitle = '',
    this.titleWidget,
    this.leading,
    this.leadingWidth,
    this.actions = const [],
    this.bottom,
    this.bottomHeight = kTextTabBarHeight,
    this.centerTitle,
    this.automaticallyImplyLeading = true,
    this.backgroundColor,
    this.foregroundColor,
    this.showDivider = false,
    this.textScaler = TextScaler.noScaling,
  }) : _appBarGeometry = true;

  final String title;
  final String subtitle;

  /// A custom title widget instead of [title]/[subtitle], such as a title
  /// with a status dot or an interactive environment line.
  final Widget? titleWidget;

  final Widget? leading;

  /// The width reserved for [leading] with the appBar geometry; defaults to
  /// the 56 bar slot. Wide leading controls, such as a back and search row,
  /// set their own width.
  final double? leadingWidth;
  final List<Widget> actions;
  final Widget? bottom;
  final double bottomHeight;

  /// True, false, or null to follow the theme's compact/wide alignment.
  final bool? centerTitle;

  /// Whether a null [leading] is filled like [AppBar] does: a drawer button
  /// when the scaffold has a drawer, otherwise a back button when the route
  /// can pop. The raw bar defaults to false; the appBar form defaults to true.
  final bool automaticallyImplyLeading;

  final Color? backgroundColor;
  final Color? foregroundColor;

  /// Draws a hairline under the bar (used by custom surfaces).
  final bool showDivider;

  /// The page's text scale, for [preferredSize]. A bar with a second line (a
  /// [subtitle] or a [titleWidget]) that a scaffold places must pass it, so
  /// that both lines are given their height.
  final TextScaler textScaler;

  final bool _appBarGeometry;

  /// The height a scaffold gives a bar with two lines at [scaler]: 56 while
  /// they fit in it, more when they no longer do. Content placed against the
  /// bar uses it.
  static double twoLineHeight(TextScaler scaler) =>
      _scaffoldHeight(scaler, PircType.caption);

  static double _lines(TextScaler scaler, PircTypeSpec? second) {
    double line(PircTypeSpec spec) =>
        scaler.scale(spec.size) * spec.lineHeight! / spec.size;
    return line(PircType.titleBar) + (second == null ? 0 : line(second));
  }

  static double _contentHeight(TextScaler scaler, PircTypeSpec? second) => math
      .max(PircSize.topBar, _lines(scaler, second) + PircSpacing.stackSm + 2);

  static double _scaffoldHeight(TextScaler scaler, PircTypeSpec? second) =>
      _lines(scaler, second) <= PircSize.topBar
      ? PircSize.topBar
      : _contentHeight(scaler, second);

  PircTypeSpec? get _secondLine => titleWidget != null
      ? PircType.caption
      : subtitle.isEmpty
      ? null
      : PircType.captionSmall;

  @override
  Size get preferredSize => Size.fromHeight(
    _scaffoldHeight(textScaler, _secondLine) +
        (bottom == null ? 0 : bottomHeight),
  );

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final appBarTheme = theme.appBarTheme;
    final background =
        backgroundColor ??
        (_appBarGeometry
            ? (appBarTheme.backgroundColor ?? colors['surface.page'])
            : Colors.transparent);
    final foreground =
        foregroundColor ??
        appBarTheme.foregroundColor ??
        colors['text.primary'];
    final barIconTheme = IconThemeData(
      color: foreground,
      size: PircSize.iconBar,
    );
    final barIconButtonStyle = IconButton.styleFrom(
      foregroundColor: foreground,
      iconSize: barIconTheme.size,
    );
    final barIconButtonTheme = IconButtonThemeData(
      style: theme.iconButtonTheme.style?.copyWith(
        foregroundColor: barIconButtonStyle.foregroundColor,
        overlayColor: barIconButtonStyle.overlayColor,
        iconSize: barIconButtonStyle.iconSize,
      ),
    );
    Widget barControls(Widget child) => IconButtonTheme(
      data: barIconButtonTheme,
      child: IconTheme.merge(data: barIconTheme, child: child),
    );
    final centered = centerTitle ?? appBarTheme.centerTitle ?? false;
    final topInset = MediaQuery.paddingOf(context).top;
    final scaler = MediaQuery.textScalerOf(context);
    final titleStyle =
        (_appBarGeometry
                ? (appBarTheme.titleTextStyle ?? text.titleSmall)
                : text.titleSmall)
            ?.copyWith(color: foreground);
    final subtitleStyle = PircType.captionSmall.style(
      color: colors['text.muted'],
    );
    final contentHeight = _contentHeight(scaler, _secondLine);

    Widget titleContent;
    if (titleWidget != null) {
      // Its own node: a tappable title would otherwise merge into the
      // page's, whose area is the whole screen.
      titleContent = Semantics(
        container: true,
        child: DefaultTextStyle(
          style: titleStyle ?? const TextStyle(),
          overflow: TextOverflow.ellipsis,
          maxLines: 1,
          child: titleWidget!,
        ),
      );
    } else {
      titleContent = Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: centered
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: centered ? TextAlign.center : TextAlign.start,
            style: titleStyle,
          ),
          if (subtitle.isNotEmpty)
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: centered ? TextAlign.center : TextAlign.start,
              style: subtitleStyle,
            ),
        ],
      );
    }

    Widget? effectiveLeading = leading;
    if (effectiveLeading == null &&
        _appBarGeometry &&
        automaticallyImplyLeading) {
      if (Scaffold.maybeOf(context)?.hasDrawer ?? false) {
        effectiveLeading = const DrawerButton();
      } else if (ModalRoute.of(context)?.canPop ?? false) {
        effectiveLeading = const BackButton();
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final fixedBelow =
            (bottom == null ? 0.0 : bottomHeight) +
            (showDivider ? PircSize.strokeBorder : 0.0);
        final available = constraints.hasBoundedHeight
            ? math.max(0.0, constraints.maxHeight - topInset - fixedBelow)
            : double.infinity;
        final barHeight = math.min(contentHeight, available);
        final bar = SizedBox(
          height: barHeight,
          child: CustomMultiChildLayout(
            delegate: _PircTopBarLayout(
              centered: centered,
              appBarGeometry: _appBarGeometry,
              trailingCount: actions.length,
              leadingWidth: leadingWidth,
            ),
            children: [
              if (effectiveLeading != null)
                LayoutId(
                  id: _PircTopBarSlot.leading,
                  child: barControls(effectiveLeading),
                ),
              if (actions.isNotEmpty)
                LayoutId(
                  id: _PircTopBarSlot.trailing,
                  child: barControls(
                    Row(mainAxisSize: MainAxisSize.min, children: actions),
                  ),
                ),
              LayoutId(
                id: _PircTopBarSlot.title,
                child: Align(
                  alignment: centered
                      ? Alignment.center
                      : AlignmentDirectional.centerStart,
                  child: ClipRect(
                    child: LayoutBuilder(
                      builder: (context, titleConstraints) => OverflowBox(
                        alignment: centered
                            ? Alignment.center
                            : AlignmentDirectional.centerStart,
                        minWidth: 0,
                        maxWidth: titleConstraints.maxWidth,
                        minHeight: 0,
                        maxHeight: double.infinity,
                        child: titleContent,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );

        final content = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            bar,
            if (bottom != null) SizedBox(height: bottomHeight, child: bottom),
            if (showDivider)
              SizedBox(
                height: PircSize.strokeBorder,
                child: ColoredBox(color: colors['line.hairline']),
              ),
          ],
        );

        return Material(
          color: background,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          shadowColor: Colors.transparent,
          child: Padding(
            padding: EdgeInsets.only(top: topInset),
            child: content,
          ),
        );
      },
    );
  }
}

enum _PircTopBarSlot { leading, trailing, title }

class _PircTopBarLayout extends MultiChildLayoutDelegate {
  _PircTopBarLayout({
    required this.centered,
    required this.appBarGeometry,
    required this.trailingCount,
    required this.leadingWidth,
  });

  final bool centered;
  final bool appBarGeometry;
  final int trailingCount;
  final double? leadingWidth;

  @override
  void performLayout(Size size) {
    const edge = 6.0;
    const gap = PircSpacing.stackSm;
    const appBarTitleSpacing = PircSpacing.gutterPhone;
    var leadingReserve = appBarGeometry ? appBarTitleSpacing : edge + gap;
    var trailingReserve = appBarGeometry ? appBarTitleSpacing : edge + gap;

    if (hasChild(_PircTopBarSlot.leading)) {
      final slot = appBarGeometry
          ? (leadingWidth ?? PircSize.topBar)
          : double.infinity;
      final child = layoutChild(
        _PircTopBarSlot.leading,
        BoxConstraints(
          maxWidth: appBarGeometry ? slot : size.width,
          maxHeight: size.height,
        ),
      );
      final reserved = appBarGeometry
          ? math.max(slot, child.width)
          : child.width;
      final x = appBarGeometry ? (reserved - child.width) / 2 : edge;
      positionChild(
        _PircTopBarSlot.leading,
        Offset(x, (size.height - child.height) / 2),
      );
      leadingReserve += appBarGeometry ? reserved : child.width + gap;
    }
    if (hasChild(_PircTopBarSlot.trailing)) {
      final child = layoutChild(
        _PircTopBarSlot.trailing,
        BoxConstraints(maxWidth: size.width, maxHeight: size.height),
      );
      positionChild(
        _PircTopBarSlot.trailing,
        Offset(
          size.width - (appBarGeometry ? 0 : edge) - child.width,
          (size.height - child.height) / 2,
        ),
      );
      trailingReserve += appBarGeometry ? child.width : child.width + gap;
    }

    final reserve = centered
        ? math.max(leadingReserve, trailingReserve)
        : (hasChild(_PircTopBarSlot.leading)
              ? leadingReserve
              : appBarGeometry
              ? appBarTitleSpacing
              : edge);
    final rightReserve = centered
        ? reserve
        : (hasChild(_PircTopBarSlot.trailing)
              ? trailingReserve
              : appBarGeometry
              ? appBarTitleSpacing
              : edge);
    final width = math.max(0.0, size.width - reserve - rightReserve);
    layoutChild(
      _PircTopBarSlot.title,
      BoxConstraints.tightFor(width: width, height: size.height),
    );
    positionChild(_PircTopBarSlot.title, Offset(reserve, 0));
  }

  @override
  bool shouldRelayout(covariant _PircTopBarLayout oldDelegate) =>
      oldDelegate.centered != centered ||
      oldDelegate.appBarGeometry != appBarGeometry ||
      oldDelegate.trailingCount != trailingCount ||
      oldDelegate.leadingWidth != leadingWidth;
}
