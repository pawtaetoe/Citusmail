// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../theme/app_icons.dart';
import 'empty_state.dart';

/// What a page shows when its first load failed (`LoadFailed`): why, in
/// plain words, and a button to try again.
final class LoadFailedView extends StatelessWidget {
  const LoadFailedView({
    super.key,
    required this.reason,
    required this.onRetry,
  });

  /// `LoadFailed.reason`: already written for the user.
  final String reason;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => EmptyState(
    icon: AppIcons.problem,
    text: reason,
    action: 'Try again',
    onAction: onRetry,
  );
}
