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
    required this.card,
    required this.float,
    required this.floatFocus,
    required this.pop,
  });

  final List<BoxShadow> card, float, floatFocus, pop;

  @override
  PircElevationTokens copyWith() => this;

  @override
  PircElevationTokens lerp(covariant PircElevationTokens? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

/// Light and dark themes built from `docs/design/tokens.json`.
abstract final class PircTheme {
  static final _themes = <Brightness, ThemeData>{};

  /// Themes are cached: a stable identity avoids theme animations that would
  /// relayout every text block.
  static ThemeData of(Brightness brightness) =>
      _themes.putIfAbsent(brightness, () => _build(brightness));

  /// Color values for [brightness], including the terminal palette as
  /// `terminal.*`.
  static Map<String, Color> colors(Brightness brightness) => {
    ...(brightness == Brightness.dark ? pircDarkColors : pircLightColors),
    for (final MapEntry(:key, :value) in pircTerminalColors.entries)
      'terminal.$key': value,
  };

  static ThemeData _build(Brightness brightness) {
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
          surfaceTint: Colors.transparent,
        );
    TextStyle text(PircTypeSpec spec) => spec.style(
      color: spec.color == null ? colors['text.primary'] : colors[spec.color!],
    );
    final textTheme = TextTheme(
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
    final theme = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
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
          card: dark ? PircElevation.cardDark : PircElevation.cardLight,
          float: dark ? PircElevation.floatDark : PircElevation.floatLight,
          floatFocus: dark
              ? PircElevation.floatFocusDark
              : PircElevation.floatFocusLight,
          pop: dark ? PircElevation.popDark : PircElevation.popLight,
        ),
      ],
      textTheme: textTheme,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
      filledButtonTheme: FilledButtonThemeData(
        style: pircFilledButtonThemeStyle(colors, textTheme),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: pircOutlinedButtonStyle(colors, textTheme),
      ),
      textButtonTheme: TextButtonThemeData(
        style: pircTextButtonStyle(colors, textTheme),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? colors['text.faint']
                : colors['text.secondary'],
          ),
          iconColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? colors['text.faint']
                : colors['text.secondary'],
          ),
          backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
          overlayColor: pircButtonOverlay(colors),
          shape: const WidgetStatePropertyAll(CircleBorder()),
          minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
          padding: const WidgetStatePropertyAll(EdgeInsets.zero),
          iconSize: const WidgetStatePropertyAll(PircSize.iconBar),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
        titleTextStyle: textTheme.titleSmall,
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
        elevation: dark ? 0 : 6,
        shadowColor: dark ? Colors.transparent : colors['text.primary'],
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(PircRadius.xl),
        ),
        titleTextStyle: textTheme.titleLarge,
        contentTextStyle: textTheme.bodyMedium,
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
        modalElevation: dark ? 0 : 6,
        shadowColor: dark ? Colors.transparent : colors['text.primary'],
        modalBarrierColor: colors['scrim'],
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(PircRadius.panel),
          ),
        ),
        showDragHandle: true,
        dragHandleColor: colors['line.strong'],
        dragHandleSize: const Size(36, 5),
        clipBehavior: Clip.antiAlias,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        width: 420,
        backgroundColor: colors['text.primary'],
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          fontSize: 14,
          height: 20 / 14,
          color: colors['surface.page'],
        ),
        actionTextColor: colors['surface.page'],
        disabledActionTextColor: colors['surface.page'].withValues(alpha: 0.5),
        elevation: dark ? 0 : 6,
        shape: const StadiumBorder(),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: colors['surface.layer'],
        surfaceTintColor: Colors.transparent,
        elevation: dark ? 0 : 6,
        shadowColor: dark ? Colors.transparent : colors['text.primary'],
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(PircRadius.lg),
        ),
        menuPadding: const EdgeInsets.symmetric(vertical: PircSpacing.stackXs),
        textStyle: textTheme.bodyMedium,
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: colors['surface.subtle'],
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 15,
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
          borderSide: BorderSide(color: colors['accent.default'], width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(PircRadius.md),
          borderSide: BorderSide(color: colors['status.danger']),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(PircRadius.md),
          borderSide: BorderSide(color: colors['status.danger'], width: 1.5),
        ),
        hintStyle: textTheme.bodyMedium?.copyWith(color: colors['text.muted']),
        labelStyle: textTheme.bodySmall?.copyWith(color: colors['text.muted']),
        floatingLabelStyle: textTheme.bodySmall?.copyWith(
          color: colors['accent.default'],
        ),
        helperStyle: textTheme.bodySmall,
        errorStyle: textTheme.bodySmall?.copyWith(
          color: colors['status.danger'],
        ),
        errorMaxLines: 3,
        helperMaxLines: 3,
        prefixStyle: textTheme.bodyMedium,
        suffixStyle: textTheme.bodyMedium,
        counterStyle: textTheme.bodySmall,
        iconColor: colors['text.muted'],
        prefixIconColor: colors['text.muted'],
        suffixIconColor: colors['text.muted'],
      ),
      listTileTheme: ListTileThemeData(
        minTileHeight: 56,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: PircSpacing.gutterPhone,
        ),
        minVerticalPadding: PircSpacing.stackSm,
        horizontalTitleGap: PircSpacing.stackMd,
        titleTextStyle: textTheme.bodyMedium,
        subtitleTextStyle: textTheme.bodySmall,
        leadingAndTrailingTextStyle: textTheme.bodySmall,
        textColor: colors['text.primary'],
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
        side: BorderSide(color: colors['line.strong'], width: 1.5),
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
        textStyle: textTheme.bodySmall?.copyWith(
          fontSize: 12.5,
          height: 18 / 12.5,
          color: colors['surface.page'],
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: PircSize.tabBarHeight,
        backgroundColor: colors['surface.page'],
        indicatorColor: colors['accent.soft'],
        // `e-tab`: 11.5/14, 500; muted until chosen, then accent.
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 11.5,
            height: 14 / 11.5,
            fontWeight: FontWeight.w500,
            color: states.contains(WidgetState.selected)
                ? colors['accent.pressed']
                : colors['text.muted'],
          ),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: colors['surface.sidebar'],
        indicatorColor: colors['accent.soft'],
      ),
    );
    return theme.copyWith(
      badgeTheme: BadgeThemeData(
        // Tab badges are yellow with white 10/700 text, 16 high (E). The
        // style starts from the text theme so it keeps the app's font
        // family (a bare TextStyle falls back to the engine default).
        backgroundColor: colors['status.warning'],
        textColor: Colors.white,
        textStyle: theme.textTheme.labelSmall!.copyWith(
          fontSize: 10,
          height: 1,
          fontWeight: FontWeight.w700,
          letterSpacing: 0,
        ),
        largeSize: 16,
      ),
    );
  }
}
