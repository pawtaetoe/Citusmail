// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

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
    required this.ring,
    required this.problem,
    required this.synced,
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

  /// The keyboard focus ring (3:1 on [background]).
  final Color ring;

  /// Sync problems (readable on [background]).
  final Color problem;

  /// An account that synced (readable on [background]).
  final Color synced;

  static SidebarColors of(BuildContext context) =>
      Theme.of(context).extension<SidebarColors>()!;

  @override
  SidebarColors copyWith() => this;

  @override
  SidebarColors lerp(SidebarColors? other, double t) => other ?? this;
}

/// The spruce chrome of a phone header.
final class ChromeColors extends ThemeExtension<ChromeColors> {
  const ChromeColors({
    required this.background,
    required this.text,
    required this.muted,
    required this.field,
    required this.problem,
  });

  final Color background;
  final Color text;
  final Color muted;

  /// The fill of a search field on [background].
  final Color field;

  /// Sync problems (readable on [background]).
  final Color problem;

  static ChromeColors of(BuildContext context) =>
      Theme.of(context).extension<ChromeColors>()!;

  @override
  ChromeColors copyWith() => this;

  @override
  ChromeColors lerp(ChromeColors? other, double t) => other ?? this;
}

/// Status colors beside the color scheme's primary and error: success and
/// danger are solid (with their on-colors), warning is a tinted banner
/// background with its text color.
final class StatusColors extends ThemeExtension<StatusColors> {
  const StatusColors({
    required this.success,
    required this.onSuccess,
    required this.warning,
    required this.onWarning,
    required this.danger,
    required this.onDanger,
  });

  final Color success;
  final Color onSuccess;
  final Color warning;
  final Color onWarning;
  final Color danger;
  final Color onDanger;

  static StatusColors of(BuildContext context) =>
      Theme.of(context).extension<StatusColors>()!;

  @override
  StatusColors copyWith() => this;

  @override
  StatusColors lerp(StatusColors? other, double t) => other ?? this;
}

/// Colors of the message list.
final class ListColors extends ThemeExtension<ListColors> {
  const ListColors({
    required this.background,
    required this.selected,
    required this.indicator,
    required this.checked,
    required this.unreadDot,
    required this.archive,
    required this.onArchive,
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

  /// Behind a row swiped to archive, and its label.
  final Color archive;
  final Color onArchive;

  static ListColors of(BuildContext context) =>
      Theme.of(context).extension<ListColors>()!;

  @override
  ListColors copyWith() => this;

  @override
  ListColors lerp(ListColors? other, double t) => other ?? this;
}

/// Follow-up reminders: sent mail back with "No reply yet", and the
/// time a waiting one comes back.
final class FollowUpColors extends ThemeExtension<FollowUpColors> {
  const FollowUpColors({
    required this.accent,
    required this.badge,
    required this.onBadge,
  });

  /// The waiting time and its icon, on the list and reader surfaces.
  final Color accent;

  /// Behind the "No reply yet" badge, and its text.
  final Color badge;
  final Color onBadge;

  // Blues at least 4.5:1 for small text on every surface and the open
  // row; the badge is a soft fill with darker (or lighter) text.
  static const light = FollowUpColors(
    accent: Color(0xFF0B63B0),
    badge: Color(0xFFDCEAF8),
    onBadge: Color(0xFF0A4F91),
  );
  static const dark = FollowUpColors(
    accent: Color(0xFF6CB4F5),
    badge: Color(0xFF1A3450),
    onBadge: Color(0xFFBFDDFA),
  );

  /// The theme's, else [light] or [dark] by its brightness.
  static FollowUpColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<FollowUpColors>() ??
        (theme.brightness == Brightness.light ? light : dark);
  }

  @override
  FollowUpColors copyWith() => this;

  @override
  FollowUpColors lerp(FollowUpColors? other, double t) => other ?? this;
}
