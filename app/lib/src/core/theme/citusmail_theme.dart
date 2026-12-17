// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../widgets/ui/button.dart';
import '../widgets/ui/input.dart';
import '../widgets/ui/menu.dart';
import '../widgets/ui/ui_tokens.dart';

/// The app's colours, in one place: "paper and lagoon". Warm, paper-like
/// neutrals for everything you read, a deep spruce sidebar as the one cool
/// dark element, lagoon green strictly for what you can act on (buttons,
/// links, the open row) and one citrus accent strictly for what is
/// time-sensitive (new mail counts, "today", "in 2 days", the "New
/// message" button).
///
/// Text colours meet WCAG AA (4.5:1) on the backgrounds they are used on.
abstract final class CitusPalette {
  static const spruce = Color(0xFF15332E);
  static const spruceDark = Color(0xFF111917);
  static const citrus = Color(0xFFF4B740);
  static const onCitrus = Color(0xFF2B1D00);
  static const lagoon = Color(0xFF0F7A69);
  static const lagoonLight = Color(0xFF5DCAB4);

  /// The message list's background: a warm off-white.
  static const paper = Color(0xFFF4F2EC);

  /// Text on paper: a warm near-black.
  static const ink = Color(0xFF1B1A17);

  /// Charts of how one total splits (the year's subscriptions): one
  /// lagoon ramp, the biggest part darkest on light and brightest on
  /// dark, so the parts read as one family and stay apart from senders'
  /// avatar colours. Neighbouring steps can be told apart, the parts are
  /// split by gaps and named in a legend, so colour is never the only
  /// clue. Citrus marks a part that is time-sensitive (it renews this
  /// week), as everywhere else.
  static const chartLight = [
    Color(0xFF0B5E51),
    Color(0xFF0F7A69),
    Color(0xFF3FA08C),
    Color(0xFF7BC4B3),
    Color(0xFFB5E0D5),
  ];
  static const chartDark = [
    Color(0xFF8FE0CE),
    Color(0xFF5DCAB4),
    Color(0xFF2FA58F),
    Color(0xFF1C7E6D),
    Color(0xFF16594E),
  ];

  /// [chartLight] or [chartDark].
  static List<Color> chart(Brightness brightness) =>
      brightness == Brightness.dark ? chartDark : chartLight;
}

/// The spacing scale: every gap and padding is one of these, so screens
/// share a rhythm.
abstract final class CitusSpace {
  static const xs = 4.0;
  static const s = 8.0;
  static const m = 12.0;
  static const l = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
}

/// How things move, in one place: every duration and curve in the app is
/// one of these. Short, so nothing waits on an animation; none at all
/// when the system asks for less motion (see [of]).
abstract final class CitusMotion {
  /// A button giving under the finger.
  static const press = Duration(milliseconds: 100);

  /// Small changes: the reader's content, a count, the unread dot.
  static const short = Duration(milliseconds: 150);

  /// A section folding, its chevron turning.
  static const fold = Duration(milliseconds: 200);

  /// A row growing into the open message (phones), and back; one tab
  /// fading through to another.
  static const medium = Duration(milliseconds: 300);

  /// One sweep of the light across rows still loading (it repeats while
  /// they load).
  static const shimmer = Duration(milliseconds: 1400);

  /// Material's standard easing, for things that move on screen.
  static const standard = Easing.standard;

  /// A popover springing open from its trigger; it closes in [press].
  static const popoverSpring = SpringDescription(
    mass: 1,
    stiffness: 420,
    damping: 32,
  );

  /// The system asks for less motion (an accessibility setting).
  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// [duration], or none when the system asks for less motion.
  static Duration of(BuildContext context, Duration duration) =>
      reduced(context) ? Duration.zero : duration;
}

/// The app's look: Material 3, set in IBM Plex Sans (bundled, so it looks
/// the same on every platform and nothing is fetched from the network).
abstract final class CitusmailTheme {
  /// The bundled typeface (see assets/fonts).
  static const fontFamily = 'IBMPlexSans';

  /// Kept for callers that want "the brand colour".
  static const accent = CitusPalette.lagoon;

  /// Corner radii, from small to large: marks (thin bars, checkboxes,
  /// scrollbars), badges, chips and text buttons, controls (buttons,
  /// fields, list rows), cards, dialogs and sheets. Every corner in the
  /// app is one of these.
  static const radiusMark = 4.0;
  static const radiusBadge = 6.0;
  static const radiusSmall = 8.0;
  static const radius = 10.0;
  static const radiusCard = 12.0;
  static const radiusLarge = 20.0;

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
          onPrimary: light ? Colors.white : const Color(0xFF00201A),
          primaryContainer: light
              ? const Color(0xFFD6EFE7)
              : const Color(0xFF1C3E37),
          onPrimaryContainer: light
              ? const Color(0xFF06322B)
              : const Color(0xFFC6EDE4),
          secondaryContainer: light
              ? const Color(0xFFDDEAE6)
              : const Color(0xFF243532),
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
    ButtonStyle button(CitusButtonVariant variant) =>
        CitusButton.styleFor(colors, text, tokens, variant);
    final menu = CitusMenu.styleFor(colors, tokens);
    final menuItem = CitusMenuItem.styleFor(colors, text, tokens);
    final input = CitusInput.decorationTheme(colors, text, tokens);
    // Dialogs and the pickers that open as dialogs.
    final dialogShape = RoundedRectangleBorder(
      borderRadius: const BorderRadius.all(
        Radius.circular(CitusTokens.radiusCard),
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
          borderRadius: BorderRadius.circular(radiusCard),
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
      ),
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
          borderRadius: BorderRadius.circular(radiusMark),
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
            top: Radius.circular(radiusLarge),
          ),
        ),
        dragHandleColor: tokens.input,
        dragHandleSize: const Size(32, 4),
      ),
      // The phone's bottom bar: a quiet surface, the place shown in a
      // lagoon tint with a bolder label.
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: colors.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        indicatorColor: colors.primaryContainer,
        indicatorShape: controlShape,
        overlayColor: wash,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            size: 22,
            color: states.contains(WidgetState.selected)
                ? colors.onPrimaryContainer
                : tokens.mutedForeground,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? text.labelMedium?.copyWith(
                  color: colors.onSurface,
                  fontWeight: FontWeight.w600,
                )
              : text.labelMedium?.copyWith(color: tokens.mutedForeground),
        ),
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
        borderRadius: const BorderRadius.all(Radius.circular(radiusMark)),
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
      // Switches: a lagoon track when on, a quiet one when off, a white
      // thumb, no outline.
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? colors.onPrimary
              : (light ? Colors.white : colors.onSurfaceVariant),
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? colors.primary
              : colors.surfaceContainerHighest,
        ),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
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
          borderRadius: BorderRadius.circular(radius),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 400),
        decoration: BoxDecoration(
          color: light ? const Color(0xF01E2B28) : const Color(0xF0DDE7E4),
          borderRadius: BorderRadius.circular(radiusBadge),
        ),
        textStyle: text.bodySmall?.copyWith(
          color: light ? Colors.white : CitusPalette.ink,
        ),
      ),
      scrollbarTheme: ScrollbarThemeData(
        radius: const Radius.circular(radiusMark),
        thickness: const WidgetStatePropertyAll(6),
        thumbColor: WidgetStatePropertyAll(
          colors.onSurface.withValues(alpha: 0.22),
        ),
      ),
      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusSmall),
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
          problem: const Color(0xFFFFB4A8),
        ),
        tokens,
        ListColors(
          background: colors.surfaceContainerLow,
          selected: colors.primaryContainer,
          indicator: colors.primary,
          checked: colors.primaryContainer,
          unreadDot: colors.primary,
        ),
      ],
    );
  }

  /// IBM Plex Sans at a scale for a dense, scannable mail app: body 14,
  /// headers in semibold with slightly tighter tracking.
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
      bodyLarge: tune(base.bodyLarge, size: 15, height: 1.5, spacing: 0),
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

/// Colors of the dark sidebar (the same in light and dark mode).
final class SidebarColors extends ThemeExtension<SidebarColors> {
  const SidebarColors({
    required this.background,
    required this.selected,
    required this.hover,
    required this.text,
    required this.muted,
    required this.badge,
    required this.onBadge,
    required this.indicator,
    required this.problem,
  });

  final Color background;
  final Color selected;
  final Color hover;
  final Color text;
  final Color muted;
  final Color badge;
  final Color onBadge;

  /// The bar beside the place shown.
  final Color indicator;

  /// Sync problems (readable on [background]).
  final Color problem;

  static SidebarColors of(BuildContext context) =>
      Theme.of(context).extension<SidebarColors>()!;

  @override
  SidebarColors copyWith() => this;

  @override
  SidebarColors lerp(SidebarColors? other, double t) => other ?? this;
}

/// Colors of the message list.
final class ListColors extends ThemeExtension<ListColors> {
  const ListColors({
    required this.background,
    required this.selected,
    required this.indicator,
    required this.checked,
    required this.unreadDot,
  });

  /// The list pane, a shade off the reader's white.
  final Color background;

  /// The row open in the reader.
  final Color selected;

  /// The bar at the left of the open row (as in the sidebar), so the row
  /// is marked by more than its tint.
  final Color indicator;

  /// Rows picked for a bulk action.
  final Color checked;
  final Color unreadDot;

  static ListColors of(BuildContext context) =>
      Theme.of(context).extension<ListColors>()!;

  @override
  ListColors copyWith() => this;

  @override
  ListColors lerp(ListColors? other, double t) => other ?? this;
}

/// The app's mark, as in the app icon (assets/icon/icon.svg): a
/// forward-leaning envelope ("citus" is Latin for fast) with a citrus flap,
/// on a flat lagoon tile. Drawn, so there is no image asset to load.
final class CitusMark extends StatelessWidget {
  const CitusMark({super.key, this.size = 24});

  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(size: Size.square(size), painter: const _MarkPainter()),
  );
}

final class _MarkPainter extends CustomPainter {
  const _MarkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    // The icon's own 512-unit drawing, scaled to fit.
    final scale = size.shortestSide / 512;
    canvas.save();
    canvas.scale(scale);

    // The tile (the icon's 16-unit margin dropped, so it fills the space).
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, 512, 512),
        const Radius.circular(120),
      ),
      Paint()..color = CitusPalette.lagoon,
    );

    // The envelope, leaning forward (skewX -14 degrees about the middle):
    // a citrus flap and a white body, the fold between them a gap.
    canvas.transform(
      Float64List.fromList([
        1, 0, 0, 0, //
        -0.2493, 1, 0, 0, //
        0, 0, 1, 0, //
        63.82, 0, 0, 1, //
      ]),
    );
    canvas.clipRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(140, 156, 372, 356),
        const Radius.circular(30),
      ),
    );
    canvas.drawPath(
      Path()..addPolygon(const [
        Offset(100, 100),
        Offset(412, 100),
        Offset(412, 127),
        Offset(256, 249),
        Offset(100, 127),
      ], true),
      Paint()..color = CitusPalette.citrus,
    );
    canvas.drawPath(
      Path()..addPolygon(const [
        Offset(100, 165),
        Offset(256, 287),
        Offset(412, 165),
        Offset(412, 400),
        Offset(100, 400),
      ], true),
      Paint()..color = Colors.white,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MarkPainter oldDelegate) => false;
}

/// Notices (snack bars) on a wide window: a compact card in the
/// bottom-right corner, not a bar across the whole window. Phones keep
/// the theme's notices, which already fit their width.
final class CompactNotices extends StatelessWidget {
  const CompactNotices({super.key, required this.child});

  final Widget child;

  /// From this window width notices are compact.
  static const minWidth = 840.0;

  /// The widest a compact notice gets.
  static const maxWidth = 400.0;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    if (width < minWidth) return child;
    final theme = Theme.of(context);
    const edge = CitusSpace.xl;
    return Theme(
      data: theme.copyWith(
        snackBarTheme: theme.snackBarTheme.copyWith(
          insetPadding: EdgeInsets.fromLTRB(
            width - edge - maxWidth,
            0,
            edge,
            edge,
          ),
        ),
      ),
      child: child,
    );
  }
}
