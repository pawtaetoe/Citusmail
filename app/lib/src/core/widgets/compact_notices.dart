// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

/// Notices (snack bars) on a wide window: a compact card centred at the
/// bottom, not a bar across the whole window. Phones keep the theme's
/// notices, which already fit their width.
final class CompactNotices extends StatelessWidget {
  const CompactNotices({super.key, required this.child});

  final Widget child;

  /// From this window width notices are compact.
  static const minWidth = 840.0;

  /// The widest a compact notice gets.
  static const maxWidth = 440.0;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.sizeOf(context).width < minWidth) return child;
    final theme = Theme.of(context);
    // A width and an inset are exclusive: the width centres the card.
    return Theme(
      data: theme.copyWith(
        snackBarTheme: theme.snackBarTheme.copyWith(width: maxWidth),
      ),
      child: child,
    );
  }
}
