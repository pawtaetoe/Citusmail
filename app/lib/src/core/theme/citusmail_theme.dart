// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../widgets/ui/button.dart';
import '../widgets/ui/focus_ring.dart';
import '../widgets/ui/input.dart';
import '../widgets/ui/menu.dart';
import '../widgets/ui/ui_tokens.dart';
import 'palette.dart';
import 'spacing.dart';
import 'theme_extensions.dart';

export 'motion_tokens.dart';
export 'palette.dart';
export 'spacing.dart';
export 'theme_extensions.dart';

/// The app's look: Material 3, set in IBM Plex Sans (bundled, so it looks
/// the same on every platform and nothing is fetched from the network).
abstract final class CitusmailTheme {
  /// The bundled typeface (see assets/fonts).
  static const fontFamily = 'IBMPlexSans';

  /// The narrow width, for times, dates and stamp initials.
  static const condensedFamily = 'IBMPlexSansCondensed';

  /// [style] in [condensedFamily]; never for sentences.
  static TextStyle? condensed(TextStyle? style) =>
      style?.copyWith(fontFamily: condensedFamily);

  /// Kept for callers that want "the brand colour".
  static const accent = CitusPalette.lagoon;

  /// The widest a column of text gets, so lines stay readable on wide
  /// windows: a message being read, a message being written.
  static const readingWidth = 720.0;
  static const writingWidth = 760.0;

  /// A field without a box, for writing mail: the lines between fields
  /// do the separating.
  static InputDecoration bareField({
    String? hintText,
    String? errorText,
    int? errorMaxLines,
    bool isDense = false,
  }) => InputDecoration(
    hintText: hintText,
    errorText: errorText,
    errorMaxLines: errorMaxLines,
    isDense: isDense,
    filled: false,
    contentPadding: EdgeInsets.symmetric(vertical: isDense ? 8 : 12),
    border: InputBorder.none,
    enabledBorder: InputBorder.none,
    focusedBorder: InputBorder.none,
    errorBorder: InputBorder.none,
    focusedErrorBorder: InputBorder.none,
  );

  /// The light theme; [platform] (this device's unless given) sets the
  /// density of controls: [CitusDensity.mouse] on desktops.
  static ThemeData light({TargetPlatform? platform}) =>
      _build(Brightness.light, platform ?? defaultTargetPlatform);
  static ThemeData dark({TargetPlatform? platform}) =>
      _build(Brightness.dark, platform ?? defaultTargetPlatform);

  static ThemeData _build(Brightness brightness, TargetPlatform platform) {
    final light = brightness == Brightness.light;
    final colors =
        ColorScheme.fromSeed(
          seedColor: CitusPalette.lagoon,
          brightness: brightness,
        ).copyWith(
          primary: light ? CitusPalette.lagoon : CitusPalette.lagoonLight,
          onPrimary: light ? Colors.white : CitusPalette.onLagoonDark,
          primaryContainer: light
              ? CitusPalette.lagoonContainerLight
              : CitusPalette.lagoonContainerDark,
          onPrimaryContainer: light
              ? CitusPalette.onLagoonContainerLight
              : CitusPalette.onLagoonContainerDark,
          secondaryContainer: light
              ? CitusPalette.lagoonSoftLight
              : CitusPalette.lagoonSoftDark,
          // Surfaces: warm neutrals in light mode (paper, not clinic
          // white); in dark mode they get lighter as they rise, so cards
          // sit on top of the page rather than sinking into it.
          surface: light ? const Color(0xFFFCFBF8) : const Color(0xFF171C1B),
          onSurface: light ? CitusPalette.ink : const Color(0xFFECEAE4),
          // Secondary text (senders, times, hints, descriptions). Dark
          // enough to stay legible where thin strokes render lighter, as
          // on Windows at 100% scaling: about 8.8:1 on the surface.
          onSurfaceVariant: light
              ? const Color(0xFF4A4842)
              : const Color(0xFFA9A79F),
          surfaceContainerLowest: light
              ? Colors.white
              : const Color(0xFF121615),
          surfaceContainerLow: light
              ? CitusPalette.paper
              : const Color(0xFF1D2321),
          surfaceContainer: light
              ? const Color(0xFFECE9E1)
              : const Color(0xFF242A28),
          surfaceContainerHigh: light
              ? const Color(0xFFE6E2D9)
              : const Color(0xFF2A312E),
          surfaceContainerHighest: light
              ? const Color(0xFFDFDBD1)
              : const Color(0xFF333A37),
          outline: light ? const Color(0xFF7D7B73) : const Color(0xFF83857F),
          outlineVariant: light
              ? const Color(0xFFE3DFD5)
              : const Color(0xFF343B38),
          surfaceTint: Colors.transparent,
        );

    final base = ThemeData(
      useMaterial3: true,
      colorScheme: colors,
      brightness: brightness,
      platform: platform,
      fontFamily: fontFamily,
      visualDensity: VisualDensity.standard,
    );
    final text = _text(base.textTheme, colors);
    // The shared components' tokens: Material's own widgets get the same
    // shapes, heights and colours below, so one left somewhere matches.
    final tokens = CitusTokens.build(
      colors,
      CitusDensity.forPlatform(platform),
    );
    ButtonStyle button(CitusButtonVariant variant) => CitusButton.styleFor(
      colors,
      text,
      tokens,
      variant,
    ).copyWith(backgroundBuilder: CitusEdgeRing.forButton);
    final menu = CitusMenu.styleFor(colors, tokens);
    final menuItem = CitusMenuItem.styleFor(colors, text, tokens);
    final input = CitusInput.decorationTheme(colors, text, tokens);
    // Faded when the switch can't be used.
    Color switchOffInk(Set<WidgetState> states) =>
        states.contains(WidgetState.disabled)
        ? colors.outline.withValues(alpha: 0.5)
        : colors.outline;
    // Dialogs and the pickers that open as dialogs.
    final dialogShape = RoundedRectangleBorder(
      borderRadius: const BorderRadius.all(
        Radius.circular(CitusTokens.radiusSheet),
      ),
      side: BorderSide(color: tokens.border),
    );
    const controlShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(
        Radius.circular(CitusTokens.radiusControl),
      ),
    );
    final wash = WidgetStateProperty.resolveWith<Color?>((states) {
      if (states.contains(WidgetState.pressed)) return tokens.pressed;
      if (states.contains(WidgetState.hovered)) return tokens.hover;
      if (states.contains(WidgetState.focused)) return tokens.hover;
      return null;
    });
    final muted = text.bodySmall?.copyWith(color: tokens.mutedForeground);
    // A quiet fill that still shows on a popover (in the dark, muted is
    // the popover's own colour).
    final well = light ? tokens.muted : colors.surfaceContainerHighest;

    return base.copyWith(
      textTheme: text,
      scaffoldBackgroundColor: colors.surface,
      focusColor: colors.primary.withValues(alpha: 0.14),
      hoverColor: colors.onSurface.withValues(alpha: 0.06),
      // Desktop: pages fade forward into place rather than zooming in
      // like a phone app. Android and iOS keep their own transitions.
      pageTransitionsTheme: PageTransitionsTheme(
        builders: {
          ...const PageTransitionsTheme().builders,
          TargetPlatform.linux: const FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.windows: const FadeForwardsPageTransitionsBuilder(),
        },
      ),
      // Flat cards: a white (or, in the dark, a lighter) surface with a
      // hairline, no shadow, so they read the same in a screenshot and on
      // screen.
      cardTheme: CardThemeData(
        elevation: 0,
        color: light ? colors.surfaceContainerLowest : colors.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CitusTokens.radiusCard),
          side: BorderSide(color: colors.outlineVariant),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: colors.outlineVariant,
        space: 1,
        thickness: 1,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: colors.surface,
        foregroundColor: colors.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: text.titleLarge,
        iconTheme: IconThemeData(size: 24, color: colors.onSurface),
        actionsIconTheme: IconThemeData(
          size: 24,
          color: colors.onSurfaceVariant,
        ),
      ),
      // Rows and controls; bars set their own 24.
      iconTheme: base.iconTheme.copyWith(size: 20),
      filledButtonTheme: FilledButtonThemeData(
        style: button(CitusButtonVariant.primary),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: button(CitusButtonVariant.outline),
      ),
      // Text buttons: ghost buttons in lagoon (an inline action).
      textButtonTheme: TextButtonThemeData(
        style: button(CitusButtonVariant.ghost).copyWith(
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? colors.primary.withValues(alpha: 0.5)
                : colors.primary,
          ),
          iconColor: WidgetStatePropertyAll(colors.primary),
          minimumSize: WidgetStatePropertyAll(Size(0, tokens.height())),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: CitusSpace.m),
          ),
        ),
      ),
      // Icon buttons: square ghost buttons, as tall as the others.
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          minimumSize: WidgetStatePropertyAll(Size.square(tokens.height())),
          shape: const WidgetStatePropertyAll(controlShape),
          overlayColor: wash,
          backgroundBuilder: (context, states, child) =>
              CitusEdgeRing(child: child!),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          shape: controlShape,
          side: BorderSide(color: tokens.input),
          selectedBackgroundColor: colors.primaryContainer,
          selectedForegroundColor: colors.onPrimaryContainer,
          foregroundColor: colors.onSurfaceVariant,
          textStyle: text.labelLarge,
        ),
      ),
      inputDecorationTheme: input,
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CitusTokens.radiusMark),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(
            Radius.circular(CitusTokens.radiusItem),
          ),
        ),
        side: BorderSide(color: tokens.border),
        backgroundColor: tokens.muted,
        selectedColor: colors.primaryContainer,
        labelStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w500),
        padding: const EdgeInsets.symmetric(horizontal: CitusSpace.xs),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: tokens.popover,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shape: dialogShape,
        // A page or list inside keeps to the round corners.
        clipBehavior: Clip.antiAlias,
        titleTextStyle: text.titleMedium?.copyWith(fontSize: 18),
        contentTextStyle: text.bodyMedium?.copyWith(
          color: colors.onSurfaceVariant,
        ),
      ),
      // Pickers: the dialog's surface, square-ish days and fields like
      // every other control, the dialog's buttons.
      datePickerTheme: DatePickerThemeData(
        backgroundColor: tokens.popover,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shape: dialogShape,
        headerForegroundColor: colors.onSurface,
        headerHelpStyle: text.labelLarge?.copyWith(
          color: tokens.mutedForeground,
        ),
        headerHeadlineStyle: text.headlineSmall,
        weekdayStyle: muted,
        dayShape: const WidgetStatePropertyAll(controlShape),
        dayOverlayColor: wash,
        todayBorder: BorderSide(color: colors.primary),
        yearShape: const WidgetStatePropertyAll(controlShape),
        yearOverlayColor: wash,
        dividerColor: tokens.border,
        inputDecorationTheme: input,
        cancelButtonStyle: button(CitusButtonVariant.outline),
        confirmButtonStyle: button(CitusButtonVariant.primary),
      ),
      timePickerTheme: TimePickerThemeData(
        backgroundColor: tokens.popover,
        elevation: 8,
        shape: dialogShape,
        helpTextStyle: text.labelLarge?.copyWith(color: tokens.mutedForeground),
        hourMinuteShape: controlShape,
        hourMinuteColor: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? colors.primaryContainer
              : well,
        ),
        hourMinuteTextColor: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? colors.onPrimaryContainer
              : colors.onSurface,
        ),
        dayPeriodShape: controlShape,
        dayPeriodBorderSide: BorderSide(color: tokens.input),
        dayPeriodColor: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? colors.primaryContainer
              : Colors.transparent,
        ),
        dialBackgroundColor: well,
        dialHandColor: colors.primary,
        entryModeIconColor: tokens.mutedForeground,
        inputDecorationTheme: input,
        cancelButtonStyle: button(CitusButtonVariant.outline),
        confirmButtonStyle: button(CitusButtonVariant.primary),
      ),
      // Sheets: the popover surface with the large rounding on top.
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: tokens.popover,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        modalElevation: 8,
        clipBehavior: Clip.antiAlias,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(CitusTokens.radiusSheet),
          ),
        ),
        dragHandleColor: tokens.input,
        dragHandleSize: const Size(32, 4),
      ),
      // The phone's bottom bar: surface, no pill, the place shown by a
      // lagoon icon and a bolder label.
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        indicatorColor: Colors.transparent,
        indicatorShape: controlShape,
        overlayColor: wash,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            size: 24,
            color: states.contains(WidgetState.selected)
                ? colors.primary
                : tokens.mutedForeground,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return text.labelMedium?.copyWith(
            fontSize: 14,
            color: selected ? colors.onSurface : tokens.mutedForeground,
            fontWeight: selected ? FontWeight.w600 : null,
          );
        }),
      ),
      tabBarTheme: TabBarThemeData(
        indicatorColor: colors.primary,
        indicatorSize: TabBarIndicatorSize.label,
        dividerColor: tokens.border,
        labelColor: colors.onSurface,
        unselectedLabelColor: tokens.mutedForeground,
        labelStyle: text.labelLarge,
        unselectedLabelStyle: text.labelLarge?.copyWith(
          fontWeight: FontWeight.w500,
        ),
        overlayColor: wash,
        splashFactory: tokens.dense ? NoSplash.splashFactory : null,
      ),
      // Counts are new mail: citrus, as in the sidebar.
      badgeTheme: BadgeThemeData(
        backgroundColor: CitusPalette.citrus,
        textColor: CitusPalette.onCitrus,
        textStyle: text.labelSmall?.copyWith(fontWeight: FontWeight.w600),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colors.primary,
        linearTrackColor: well,
        circularTrackColor: Colors.transparent,
        linearMinHeight: 3,
        borderRadius: const BorderRadius.all(
          Radius.circular(CitusTokens.radiusMark),
        ),
        strokeCap: StrokeCap.round,
      ),
      // Menus: the shared popover (see CitusMenu).
      menuTheme: MenuThemeData(style: menu),
      menuButtonTheme: MenuButtonThemeData(style: menuItem),
      dropdownMenuTheme: DropdownMenuThemeData(
        menuStyle: menu,
        inputDecorationTheme: input,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: tokens.popover,
        surfaceTintColor: Colors.transparent,
        elevation: 6,
        menuPadding: const EdgeInsets.all(CitusTokens.popoverPadding),
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(
            Radius.circular(CitusTokens.radiusPopover),
          ),
          side: BorderSide(color: tokens.border),
        ),
        textStyle: text.bodyMedium,
      ),
      // Lagoon track when on; off, outline and thumb still reach 3:1.
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? colors.onPrimary
              : switchOffInk(states),
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? colors.primary
              : colors.surfaceContainerHighest,
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? Colors.transparent
              : switchOffInk(states),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        // Every notice can be closed; it also closes by itself (see
        // SnackBar.persist: those with a button pass false).
        showCloseIcon: true,
        closeIconColor: light ? Colors.white70 : CitusPalette.ink,
        backgroundColor: light
            ? const Color(0xFF1E2B28)
            : const Color(0xFFDDE7E4),
        contentTextStyle: text.bodyMedium?.copyWith(
          color: light ? Colors.white : CitusPalette.ink,
        ),
        actionTextColor: light ? CitusPalette.citrus : CitusPalette.lagoon,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CitusTokens.radiusPopover),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 400),
        decoration: BoxDecoration(
          color: light ? const Color(0xF01E2B28) : const Color(0xF0DDE7E4),
          borderRadius: BorderRadius.circular(CitusTokens.radiusItem),
        ),
        textStyle: text.bodySmall?.copyWith(
          color: light ? Colors.white : CitusPalette.ink,
        ),
      ),
      scrollbarTheme: ScrollbarThemeData(
        radius: const Radius.circular(CitusTokens.radiusMark),
        thickness: const WidgetStatePropertyAll(6),
        thumbColor: WidgetStatePropertyAll(
          colors.onSurface.withValues(alpha: 0.22),
        ),
      ),
      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CitusTokens.radiusControl),
        ),
        titleTextStyle: text.bodyLarge?.copyWith(
          color: colors.onSurface,
          fontWeight: FontWeight.w500,
          height: 1.35,
        ),
        subtitleTextStyle: text.bodyMedium?.copyWith(
          color: colors.onSurfaceVariant,
        ),
      ),
      drawerTheme: const DrawerThemeData(
        shape: RoundedRectangleBorder(),
        backgroundColor: CitusPalette.spruce,
      ),
      extensions: [
        SidebarColors(
          background: light ? CitusPalette.spruce : CitusPalette.spruceDark,
          selected: Colors.white.withValues(alpha: 0.09),
          hover: Colors.white.withValues(alpha: 0.05),
          text: Colors.white.withValues(alpha: 0.92),
          muted: Colors.white.withValues(alpha: 0.62),
          badge: CitusPalette.citrus,
          onBadge: CitusPalette.onCitrus,
          indicator: CitusPalette.citrus,
          ring: CitusPalette.lagoonLight,
          problem: CitusPalette.problemOnSpruce,
          synced: CitusPalette.syncedOnSpruce,
        ),
        ChromeColors(
          background: light
              ? CitusPalette.spruce
              : CitusPalette.lagoonContainerDark,
          text: light ? CitusPalette.onSpruce : colors.onSurface,
          muted: light
              ? CitusPalette.chromeMutedLight
              : CitusPalette.chromeMutedDark,
          field: Colors.white.withValues(alpha: 0.12),
          problem: CitusPalette.problemOnSpruce,
        ),
        StatusColors(
          success: light ? CitusPalette.successLight : CitusPalette.successDark,
          onSuccess: light
              ? CitusPalette.onSuccessLight
              : CitusPalette.onSuccessDark,
          warning: light ? CitusPalette.warningLight : CitusPalette.warningDark,
          onWarning: light
              ? CitusPalette.onWarningLight
              : CitusPalette.onWarningDark,
          danger: light ? CitusPalette.dangerLight : CitusPalette.dangerDark,
          onDanger: light
              ? CitusPalette.onDangerLight
              : CitusPalette.onDangerDark,
        ),
        tokens,
        ListColors(
          background: colors.surfaceContainerLow,
          selected: colors.primaryContainer,
          indicator: colors.primary,
          checked: colors.primaryContainer,
          unreadDot: colors.primary,
          // A green apart from the primary (Read swipes use that); about
          // 5.4:1 with white, 9.9:1 with the dark ink.
          archive: light ? const Color(0xFF1E7A45) : const Color(0xFF8BD5A5),
          onArchive: light ? Colors.white : const Color(0xFF00210F),
        ),
        light ? FollowUpColors.light : FollowUpColors.dark,
      ],
    );
  }

  /// IBM Plex Sans at a scale for a dense, scannable mail app: body 16,
  /// secondary 14, headers in semibold with slightly tighter tracking.
  static TextTheme _text(TextTheme base, ColorScheme colors) {
    TextStyle? tune(
      TextStyle? s, {
      double? size,
      FontWeight? weight,
      double? height,
      double? spacing,
    }) => s?.copyWith(
      fontFamily: fontFamily,
      fontSize: size,
      fontWeight: weight,
      height: height,
      letterSpacing: spacing,
    );

    return base.copyWith(
      headlineMedium: tune(
        base.headlineMedium,
        size: 28,
        weight: FontWeight.w600,
        height: 1.2,
        spacing: -0.4,
      ),
      headlineSmall: tune(
        base.headlineSmall,
        size: 24,
        weight: FontWeight.w600,
        height: 1.25,
        spacing: -0.3,
      ),
      titleLarge: tune(
        base.titleLarge,
        size: 20,
        weight: FontWeight.w600,
        spacing: -0.2,
      ),
      titleMedium: tune(
        base.titleMedium,
        size: 16,
        weight: FontWeight.w600,
        spacing: 0,
      ),
      titleSmall: tune(
        base.titleSmall,
        size: 14,
        weight: FontWeight.w600,
        spacing: 0,
      ),
      bodyLarge: tune(base.bodyLarge, size: 16, height: 1.5, spacing: 0),
      bodyMedium: tune(base.bodyMedium, size: 14, height: 1.45, spacing: 0),
      bodySmall: tune(base.bodySmall, size: 12.5, height: 1.4, spacing: 0.1),
      labelLarge: tune(
        base.labelLarge,
        size: 14,
        weight: FontWeight.w600,
        spacing: 0.1,
      ),
      labelMedium: tune(base.labelMedium, size: 12.5, spacing: 0.2),
      labelSmall: tune(base.labelSmall, size: 11.5, spacing: 0.3),
    );
  }
}
