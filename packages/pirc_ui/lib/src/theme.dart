import 'package:flutter/material.dart';

import 'components/buttons.dart';
import 'token_types.dart';
import 'tokens.g.dart';

/// Semantic colors by token name (`surface.page`, `text.primary`, …) for the
/// current brightness. Widgets read colors only through this extension.
class PircColorTokens extends ThemeExtension<PircColorTokens> {
  const PircColorTokens(this.values);

  final Map<String, Color> values;

  Color operator [](String name) =>
      values[name] ?? (throw ArgumentError.value(name, 'color token'));

  static PircColorTokens of(BuildContext context) =>
      Theme.of(context).extension<PircColorTokens>()!;

  @override
  PircColorTokens copyWith({Map<String, Color>? values}) =>
      PircColorTokens(values ?? this.values);

  @override
  PircColorTokens lerp(covariant PircColorTokens? other, double t) =>
      other == null
      ? this
      : PircColorTokens({
          for (final key in values.keys)
            key: Color.lerp(values[key], other.values[key], t)!,
        });
}

/// Shadows for raised and floating surfaces; empty in dark mode where the
/// fill alone separates a surface (design rule: one separation per surface).
class PircElevationTokens extends ThemeExtension<PircElevationTokens> {
  const PircElevationTokens({
    required this.brightness,
    required this.card,
    required this.float,
    required this.floatFocus,
    required this.pop,
  });

  final Brightness brightness;
  final List<BoxShadow> card, float, floatFocus, pop;

  /// Material overlay depth for this brightness (`depth.overlay`). Dark
  /// overlays separate by fill alone, so their depth is zero.
  double get overlayDepth => brightness == Brightness.dark
      ? PircElevation.overlayDark
      : PircElevation.overlayLight;

  /// Shadow for anchored/floating overlays (menus, toolbars, pickers): the
  /// light `float` token, or none where overlay depth is zero.
  List<BoxShadow> get overlayFloat =>
      overlayDepth > 0 ? float : const <BoxShadow>[];

  /// Shadow for bottom overlay sheets: the light `pop` token, or none where
  /// overlay depth is zero.
  List<BoxShadow> get overlayPop =>
      overlayDepth > 0 ? pop : const <BoxShadow>[];

  @override
  PircElevationTokens copyWith() => this;

  @override
  PircElevationTokens lerp(covariant PircElevationTokens? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

/// Light and dark themes built from `docs/design/tokens.json`.
abstract final class PircTheme {
  static final _themes = <String, ThemeData>{};

  /// Themes are cached: a stable identity avoids theme animations that would
  /// relayout every text block.
  static ThemeData of(
    Brightness brightness, {
    List<String> fontFamilyFallback = const [],
  }) {
    final key = '${brightness.name}:${fontFamilyFallback.join(',')}';
    return _themes.putIfAbsent(
      key,
      () => _build(brightness, fontFamilyFallback),
    );
  }

  /// Color values for [brightness], including the terminal palette as
  /// `terminal.*`.
  static Map<String, Color> colors(Brightness brightness) => {
    ...(brightness == Brightness.dark ? pircDarkColors : pircLightColors),
    for (final MapEntry(:key, :value) in pircTerminalColors.entries)
      'terminal.$key': value,
  };

  static ThemeData _build(
    Brightness brightness,
    List<String> fontFamilyFallback,
  ) {
    final dark = brightness == Brightness.dark;
    final colors = PircColorTokens(PircTheme.colors(brightness));
    final scheme =
        ColorScheme.fromSeed(
          seedColor: colors['accent.default'],
          brightness: brightness,
        ).copyWith(
          // Actions and default filled buttons use the ink action pair;
          // accent stays for selection, links and running state.
          primary: colors['action.primary'],
          onPrimary: colors['action.onPrimary'],
          primaryContainer: colors['accent.soft'],
          onPrimaryContainer: colors['accent.onSoft'],
          surface: colors['surface.page'],
          onSurface: colors['text.primary'],
          onSurfaceVariant: colors['text.secondary'],
          surfaceContainerLowest: colors['surface.page'],
          surfaceContainerLow: colors['surface.sidebar'],
          surfaceContainer: colors['surface.layer'],
          surfaceContainerHigh: colors['surface.layer'],
          surfaceContainerHighest: colors['surface.subtle'],
          secondaryContainer: colors['surface.subtle'],
          onSecondaryContainer: colors['text.primary'],
          outline: colors['line.default'],
          outlineVariant: colors['line.hairline'],
          error: colors['status.danger'],
          errorContainer: colors['status.dangerSoft'],
          scrim: colors['scrim'],
          shadow: Colors.transparent,
          surfaceTint: Colors.transparent,
        );
    TextStyle text(PircTypeSpec spec) => spec.style(
      color: spec.color == null ? colors['text.primary'] : colors[spec.color!],
    );
    final rawTextTheme = TextTheme(
      headlineSmall: text(PircType.display),
      titleLarge: text(PircType.titleSheet),
      titleMedium: text(PircType.titleCard),
      titleSmall: text(PircType.titleBar),
      bodyLarge: text(PircType.bodyReading),
      bodyMedium: text(PircType.row),
      bodySmall: text(PircType.secondary),
      labelLarge: text(PircType.button),
      labelMedium: text(PircType.labelSection),
      labelSmall: text(PircType.caption),
    );
    // ThemeData resolves the platform font family on its text theme. Start
    // from that resolved theme so component text styles keep that family
    // instead of falling back to the engine default.
    final baseTextTheme = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      textTheme: rawTextTheme,
    ).textTheme;
    final resolvedTextTheme = fontFamilyFallback.isEmpty
        ? baseTextTheme
        : baseTextTheme.apply(fontFamilyFallback: fontFamilyFallback);
    final iconButtonForeground = WidgetStateProperty.resolveWith<Color?>(
      (states) => states.contains(WidgetState.disabled)
          ? colors['text.faint']
          : colors['text.secondary'],
    );
    // Material 3 AppBar overrides foregroundColor for leading/actions, but
    // preserves iconColor. Keep only the disabled token here so enabled AppBar
    // buttons inherit the bar's ink colour while standalone buttons stay muted.
    final disabledIconColor = WidgetStateProperty.resolveWith<Color?>(
      (states) =>
          states.contains(WidgetState.disabled) ? colors['text.faint'] : null,
    );
    final theme = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      shadowColor: Colors.transparent,
      scaffoldBackgroundColor: colors['surface.page'],
      dividerColor: colors['line.hairline'],
      // One feedback vocabulary: no flashes or ripples, a token fill on hover
      // and a stronger one while a row is pressed and held.
      splashFactory: NoSplash.splashFactory,
      splashColor: Colors.transparent,
      hoverColor: colors['fill.hover'],
      highlightColor: colors['fill.hoverStrong'],
      focusColor: colors['fill.hover'],
      extensions: [
        colors,
        PircElevationTokens(
          brightness: brightness,
          card: dark ? PircElevation.cardDark : PircElevation.cardLight,
          float: dark ? PircElevation.floatDark : PircElevation.floatLight,
          floatFocus: dark
              ? PircElevation.floatFocusDark
              : PircElevation.floatFocusLight,
          pop: dark ? PircElevation.popDark : PircElevation.popLight,
        ),
      ],
      textTheme: resolvedTextTheme,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
      filledButtonTheme: FilledButtonThemeData(
        style: pircFilledButtonThemeStyle(colors, resolvedTextTheme),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: pircOutlinedButtonStyle(colors, resolvedTextTheme),
      ),
      textButtonTheme: TextButtonThemeData(
        style: pircTextButtonStyle(colors, resolvedTextTheme),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          foregroundColor: iconButtonForeground,
          iconColor: disabledIconColor,
          backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
          overlayColor: pircButtonOverlay(colors),
          shape: const WidgetStatePropertyAll(CircleBorder()),
          minimumSize: const WidgetStatePropertyAll(
            Size.square(PircSize.touchTargetMin),
          ),
          padding: const WidgetStatePropertyAll(EdgeInsets.zero),
          iconSize: const WidgetStatePropertyAll(PircSize.iconBar),
          animationDuration: PircMotion.standard,
        ),
      ),
      appBarTheme: AppBarThemeData(
        backgroundColor: colors['surface.page'],
        foregroundColor: colors['text.primary'],
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        shadowColor: Colors.transparent,
        toolbarHeight: PircSize.topBar,
        titleTextStyle: resolvedTextTheme.titleSmall,
        iconTheme: IconThemeData(
          color: colors['text.primary'],
          size: PircSize.iconBar,
        ),
        actionsIconTheme: IconThemeData(
          color: colors['text.primary'],
          size: PircSize.iconBar,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors['surface.layer'],
        surfaceTintColor: Colors.transparent,
        elevation: dark
            ? PircElevation.overlayDark
            : PircElevation.overlayLight,
        shadowColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(PircRadius.xl),
        ),
        titleTextStyle: resolvedTextTheme.titleLarge,
        contentTextStyle: resolvedTextTheme.bodyMedium,
        // Keep Material's 280 minimum at compact widths and cap wide dialogs
        // at the reading measure; explicit dialog constraints still win.
        constraints: const BoxConstraints(
          minWidth: 280,
          maxWidth: PircSize.readingMaxWidth,
        ),
        actionsPadding: const EdgeInsets.fromLTRB(
          PircSpacing.stackLg,
          0,
          PircSpacing.stackLg,
          PircSpacing.stackLg,
        ),
        insetPadding: const EdgeInsets.symmetric(
          horizontal: PircSpacing.stackXl,
          vertical: PircSpacing.stackXl,
        ),
        barrierColor: colors['scrim'],
        clipBehavior: Clip.antiAlias,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: colors['surface.layer'],
        modalBackgroundColor: colors['surface.layer'],
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        modalElevation: dark
            ? PircElevation.overlayDark
            : PircElevation.overlayLight,
        shadowColor: Colors.transparent,
        modalBarrierColor: colors['scrim'],
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(PircRadius.panel),
          ),
        ),
        showDragHandle: true,
        dragHandleColor: colors['line.strong'],
        dragHandleSize: const Size(
          PircSize.sheetHandleWidth,
          PircSize.sheetHandleHeight,
        ),
        clipBehavior: Clip.antiAlias,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        width: PircSize.snackbarWidth,
        backgroundColor: colors['text.primary'],
        contentTextStyle: resolvedTextTheme.bodyMedium?.copyWith(
          fontSize: PircType.snackbar.size,
          height: PircType.snackbar.lineHeight! / PircType.snackbar.size,
          fontWeight: pircFontWeight(PircType.snackbar.weight),
          letterSpacing: PircType.snackbar.letterSpacing,
          color: colors['surface.page'],
        ),
        actionTextColor: colors['surface.page'],
        disabledActionTextColor: colors['surface.page'].withValues(
          alpha: PircGeometry.disabledOpacity,
        ),
        elevation: dark
            ? PircElevation.overlayDark
            : PircElevation.overlayLight,
        shape: const StadiumBorder(),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: colors['surface.layer'],
        surfaceTintColor: Colors.transparent,
        elevation: dark
            ? PircElevation.overlayDark
            : PircElevation.overlayLight,
        shadowColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(PircRadius.lg),
        ),
        menuPadding: const EdgeInsets.symmetric(vertical: PircSpacing.stackXs),
        textStyle: resolvedTextTheme.bodyMedium,
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: colors['surface.subtle'],
        contentPadding: const EdgeInsets.symmetric(
          horizontal: PircSpacing.fieldPaddingInline,
          vertical: PircSpacing.fieldPaddingBlock,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(PircRadius.md),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(PircRadius.md),
          borderSide: BorderSide.none,
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(PircRadius.md),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(PircRadius.md),
          borderSide: BorderSide(
            color: colors['accent.default'],
            width: PircSize.strokeFocus,
          ),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(PircRadius.md),
          borderSide: BorderSide(
            color: colors['status.danger'],
            width: PircSize.strokeBorder,
          ),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(PircRadius.md),
          borderSide: BorderSide(
            color: colors['status.danger'],
            width: PircSize.strokeFocus,
          ),
        ),
        hintStyle: resolvedTextTheme.bodyMedium?.copyWith(
          color: colors['text.muted'],
        ),
        labelStyle: resolvedTextTheme.bodySmall?.copyWith(
          color: colors['text.muted'],
        ),
        floatingLabelStyle: resolvedTextTheme.bodySmall?.copyWith(
          color: colors['accent.default'],
        ),
        helperStyle: resolvedTextTheme.bodySmall,
        errorStyle: resolvedTextTheme.bodySmall?.copyWith(
          color: colors['status.danger'],
        ),
        errorMaxLines: 3,
        helperMaxLines: 3,
        prefixStyle: resolvedTextTheme.bodyMedium,
        suffixStyle: resolvedTextTheme.bodyMedium,
        counterStyle: resolvedTextTheme.bodySmall,
        iconColor: colors['text.muted'],
        prefixIconColor: colors['text.muted'],
        suffixIconColor: colors['text.muted'],
      ),
      listTileTheme: ListTileThemeData(
        minTileHeight: PircSize.listTileMinHeight,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: PircSpacing.gutterPhone,
        ),
        minVerticalPadding: PircSpacing.stackSm,
        horizontalTitleGap: PircSpacing.stackMd,
        titleTextStyle: resolvedTextTheme.bodyMedium?.copyWith(
          color: colors['text.primary'],
        ),
        subtitleTextStyle: resolvedTextTheme.bodySmall?.copyWith(
          color: colors['text.muted'],
        ),
        leadingAndTrailingTextStyle: resolvedTextTheme.bodySmall,
        iconColor: colors['text.secondary'],
        tileColor: Colors.transparent,
        selectedTileColor: colors['fill.active'],
        selectedColor: colors['text.primary'],
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return states.contains(WidgetState.disabled)
                ? colors['line.default']
                : colors['accent.default'];
          }
          return Colors.transparent;
        }),
        checkColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? colors['text.muted']
              : colors['accent.on'],
        ),
        side: BorderSide(
          color: colors['line.strong'],
          width: PircSize.strokeControl,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(PircRadius.sm / 2),
        ),
        overlayColor: pircButtonOverlay(colors),
        materialTapTargetSize: MaterialTapTargetSize.padded,
        visualDensity: VisualDensity.standard,
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return states.contains(WidgetState.disabled)
                ? colors['line.default']
                : colors['accent.default'];
          }
          return states.contains(WidgetState.disabled)
              ? colors['text.faint']
              : colors['text.muted'];
        }),
        overlayColor: pircButtonOverlay(colors),
        materialTapTargetSize: MaterialTapTargetSize.padded,
        visualDensity: VisualDensity.standard,
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: colors['accent.default'],
        selectionColor: colors['accent.soft'],
        selectionHandleColor: colors['accent.default'],
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: colors['text.primary'],
          borderRadius: BorderRadius.circular(PircRadius.sm),
        ),
        textStyle: resolvedTextTheme.bodySmall?.copyWith(
          fontSize: PircType.caption.size,
          height: PircType.caption.lineHeight! / PircType.caption.size,
          fontWeight: pircFontWeight(PircType.caption.weight),
          letterSpacing: PircType.caption.letterSpacing,
          color: colors['surface.page'],
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: PircSpacing.tooltipPaddingInline,
          vertical: PircSpacing.tooltipPaddingBlock,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          final knob = dark ? colors['text.primary'] : colors['surface.page'];
          return states.contains(WidgetState.disabled)
              ? knob.withValues(alpha: knob.a * PircGeometry.disabledOpacity)
              : knob;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          if (states.contains(WidgetState.disabled)) {
            final base = selected
                ? colors['accent.default']
                : colors['line.strong'];
            return base.withValues(
              alpha: base.a * PircGeometry.disabledOpacity,
            );
          }
          return selected ? colors['accent.default'] : colors['line.strong'];
        }),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        trackOutlineWidth: const WidgetStatePropertyAll(0),
        overlayColor: pircButtonOverlay(colors),
        materialTapTargetSize: MaterialTapTargetSize.padded,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) {
              return colors['surface.subtle'];
            }
            return states.contains(WidgetState.selected)
                ? colors['surface.layer']
                : colors['fill.hover'];
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) {
              return colors['text.faint'];
            }
            return states.contains(WidgetState.selected)
                ? colors['text.primary']
                : colors['text.muted'];
          }),
          iconColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) {
              return colors['text.faint'];
            }
            return states.contains(WidgetState.selected)
                ? colors['text.primary']
                : colors['text.muted'];
          }),
          overlayColor: pircButtonOverlay(colors),
          side: WidgetStateProperty.resolveWith(
            (states) => BorderSide(
              color: colors['line.hairline'],
              width: PircSize.strokeBorder,
            ),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(PircRadius.md),
            ),
          ),
          textStyle: WidgetStatePropertyAll(
            resolvedTextTheme.labelLarge?.copyWith(
              fontSize: PircType.segment.size,
              height: PircType.segment.lineHeight! / PircType.segment.size,
              fontWeight: pircFontWeight(PircType.segment.weight),
              letterSpacing: PircType.segment.letterSpacing,
            ),
          ),
          minimumSize: const WidgetStatePropertyAll(
            Size(0, PircSize.segmentHeight),
          ),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: PircSpacing.stackMd),
          ),
          iconSize: const WidgetStatePropertyAll(PircSize.iconRow),
          tapTargetSize: MaterialTapTargetSize.padded,
          animationDuration: PircMotion.standard,
        ),
      ),
      sliderTheme: SliderThemeData(
        trackHeight: PircSize.sliderTrackHeight,
        activeTrackColor: colors['action.primary'],
        inactiveTrackColor: colors['line.strong'],
        secondaryActiveTrackColor: colors['action.primary'],
        disabledActiveTrackColor: colors['text.faint'],
        disabledInactiveTrackColor: colors['line.default'],
        disabledSecondaryActiveTrackColor: colors['text.faint'],
        activeTickMarkColor: colors['surface.page'],
        inactiveTickMarkColor: colors['line.strong'],
        disabledActiveTickMarkColor: colors['line.default'],
        disabledInactiveTickMarkColor: colors['line.default'],
        thumbColor: dark ? colors['text.primary'] : colors['surface.page'],
        disabledThumbColor: colors['text.faint'],
        overlayColor: colors['fill.hoverStrong'],
        valueIndicatorColor: colors['action.primary'],
        valueIndicatorTextStyle: resolvedTextTheme.bodySmall?.copyWith(
          color: colors['surface.page'],
        ),
        trackShape: const RoundedRectSliderTrackShape(),
        thumbShape: const RoundSliderThumbShape(
          enabledThumbRadius: PircSize.sliderThumbRadius,
          disabledThumbRadius: PircSize.sliderThumbRadius,
        ),
        overlayShape: const RoundSliderOverlayShape(
          overlayRadius: PircSize.sliderOverlayRadius,
        ),
        tickMarkShape: const RoundSliderTickMarkShape(
          tickMarkRadius: PircSize.sliderTickRadius,
        ),
        showValueIndicator: ShowValueIndicator.onlyForDiscrete,
        trackGap: 0,
      ),
      expansionTileTheme: ExpansionTileThemeData(
        backgroundColor: Colors.transparent,
        collapsedBackgroundColor: Colors.transparent,
        textColor: colors['text.primary'],
        collapsedTextColor: colors['text.primary'],
        iconColor: colors['text.secondary'],
        collapsedIconColor: colors['text.secondary'],
        tilePadding: const EdgeInsets.symmetric(
          horizontal: PircSpacing.gutterPhone,
        ),
        childrenPadding: const EdgeInsets.fromLTRB(
          PircSpacing.gutterPhone,
          0,
          PircSpacing.gutterPhone,
          PircSpacing.stackMd,
        ),
        expandedAlignment: Alignment.centerLeft,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(PircRadius.md),
        ),
        collapsedShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(PircRadius.md),
        ),
        expansionAnimationStyle: const AnimationStyle(
          duration: PircMotion.enter,
          reverseDuration: PircMotion.exit,
        ),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.hovered) ||
                  states.contains(WidgetState.dragged)
              ? PircSize.scrollbarThicknessHover
              : PircSize.scrollbarThickness,
        ),
        radius: const Radius.circular(PircRadius.pill),
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.dragged)) {
            return colors['text.muted'];
          }
          if (states.contains(WidgetState.hovered)) {
            return colors['text.secondary'];
          }
          return colors['line.strong'];
        }),
        trackColor: const WidgetStatePropertyAll(Colors.transparent),
        trackBorderColor: const WidgetStatePropertyAll(Colors.transparent),
        trackVisibility: const WidgetStatePropertyAll(false),
        crossAxisMargin: PircSize.scrollbarMargin,
        mainAxisMargin: PircSize.scrollbarMargin,
        minThumbLength: PircSize.scrollbarMinThumbLength,
        interactive: true,
      ),
      tabBarTheme: TabBarThemeData(
        indicator: BoxDecoration(
          color: colors['fill.hoverStrong'],
          borderRadius: BorderRadius.circular(PircRadius.pill),
        ),
        indicatorColor: colors['fill.hoverStrong'],
        indicatorSize: TabBarIndicatorSize.tab,
        dividerColor: colors['line.hairline'],
        dividerHeight: PircSize.strokeBorder,
        labelColor: colors['text.primary'],
        unselectedLabelColor: colors['text.muted'],
        labelStyle: resolvedTextTheme.bodyMedium?.copyWith(
          fontSize: PircType.tabLabel.size,
          height: PircType.tabLabel.lineHeight! / PircType.tabLabel.size,
          fontWeight: pircFontWeight(PircType.tabLabel.weight),
          letterSpacing: PircType.tabLabel.letterSpacing,
        ),
        unselectedLabelStyle: resolvedTextTheme.bodyMedium?.copyWith(
          fontSize: PircType.tabUnselected.size,
          height:
              PircType.tabUnselected.lineHeight! / PircType.tabUnselected.size,
          fontWeight: pircFontWeight(PircType.tabUnselected.weight),
          letterSpacing: PircType.tabUnselected.letterSpacing,
        ),
        labelPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        overlayColor: pircButtonOverlay(colors),
        splashFactory: NoSplash.splashFactory,
        splashBorderRadius: BorderRadius.circular(PircRadius.pill),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colors['accent.default'],
        linearTrackColor: colors['surface.subtle'],
        linearMinHeight: PircSize.progressLinearMinHeight,
        circularTrackColor: Colors.transparent,
        refreshBackgroundColor: colors['surface.page'],
        strokeWidth: PircSize.progressStrokeWidth,
        strokeCap: StrokeCap.round,
        borderRadius: BorderRadius.circular(PircRadius.pill),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: PircSize.tabBarHeight,
        backgroundColor: colors['surface.page'],
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shadowColor: Colors.transparent,
        indicatorColor: Colors.transparent,
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(PircRadius.tabIndicator),
        ),
        // `e-tab`/F tab: muted until chosen, then accent ink with a heavier
        // selected label. The tab item draws the selected pill itself.
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => resolvedTextTheme.labelSmall!.copyWith(
            fontSize: PircType.navigationLabel.size,
            height:
                PircType.navigationLabel.lineHeight! /
                PircType.navigationLabel.size,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w600
                : pircFontWeight(PircType.navigationLabel.weight),
            letterSpacing: PircType.navigationLabel.letterSpacing,
            color: states.contains(WidgetState.selected)
                ? colors['accent.onSoft']
                : colors['text.muted'],
          ),
        ),
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            size: PircSize.iconBar,
            color: states.contains(WidgetState.selected)
                ? colors['accent.onSoft']
                : colors['text.muted'],
          ),
        ),
        overlayColor: pircButtonOverlay(colors),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: colors['surface.sidebar'],
        elevation: 0,
        useIndicator: false,
        indicatorColor: Colors.transparent,
        selectedIconTheme: IconThemeData(
          color: colors['accent.onSoft'],
          size: PircSize.iconBar,
        ),
        unselectedIconTheme: IconThemeData(
          color: colors['text.muted'],
          size: PircSize.iconBar,
        ),
        selectedLabelTextStyle: resolvedTextTheme.labelSmall?.copyWith(
          fontSize: PircType.navigationLabel.size,
          height:
              PircType.navigationLabel.lineHeight! /
              PircType.navigationLabel.size,
          fontWeight: pircFontWeight(PircType.navigationLabel.weight),
          letterSpacing: PircType.navigationLabel.letterSpacing,
          color: colors['accent.onSoft'],
        ),
        unselectedLabelTextStyle: resolvedTextTheme.labelSmall?.copyWith(
          fontSize: PircType.navigationLabel.size,
          height:
              PircType.navigationLabel.lineHeight! /
              PircType.navigationLabel.size,
          fontWeight: pircFontWeight(PircType.navigationLabel.weight),
          letterSpacing: PircType.navigationLabel.letterSpacing,
          color: colors['text.muted'],
        ),
      ),
    );
    return theme.copyWith(
      primaryTextTheme: fontFamilyFallback.isEmpty
          ? theme.primaryTextTheme
          : theme.primaryTextTheme.apply(
              fontFamilyFallback: fontFamilyFallback,
            ),
      badgeTheme: BadgeThemeData(
        // Tab badges are yellow with white 10/700 text, 16 high (E). The
        // style starts from the text theme so it keeps the app's font
        // family (a bare TextStyle falls back to the engine default).
        backgroundColor: colors['status.warning'],
        textColor: colors['pot.badgeOnColor'],
        textStyle: theme.textTheme.labelSmall!.copyWith(
          fontSize: PircType.badge.size,
          height: PircType.badge.lineHeight! / PircType.badge.size,
          fontWeight: pircFontWeight(PircType.badge.weight),
          letterSpacing: PircType.badge.letterSpacing,
        ),
        largeSize: PircSize.badgeHeight,
      ),
    );
  }
}
