// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../theme/spacing.dart';
import 'stacking_row.dart';

/// One time to pick in a sheet (snooze, send later, remind me): its label,
/// with [time] at the end, or under it where large text leaves no room.
final class TimeChoiceTile extends StatelessWidget {
  const TimeChoiceTile({
    super.key,
    required this.icon,
    required this.label,
    required this.time,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String time;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final time = Text(
      this.time,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = StackingRow.isNarrow(
          context,
          constraints.maxWidth - 2 * CitusSpace.xl,
        );
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: CitusSpace.xl),
          leading: Icon(icon),
          title: Text(label),
          subtitle: narrow ? time : null,
          trailing: narrow ? null : time,
          onTap: onTap,
        );
      },
    );
  }
}
