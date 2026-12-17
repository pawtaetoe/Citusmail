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
