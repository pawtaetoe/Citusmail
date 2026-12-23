// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import 'ui/ui.dart';

/// A spinner with one line under it saying what is going on, centred.
final class BusyIndicator extends StatelessWidget {
  const BusyIndicator(this.text, {super.key, this.top = 0, this.onCancel});

  final String text;

  /// Space above the spinner, for a page that is otherwise empty.
  final double top;

  /// Shown as a Cancel button when the wait can be stopped.
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: EdgeInsets.only(top: top),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(text, textAlign: TextAlign.center),
          if (onCancel case final cancel?) ...[
            const SizedBox(height: 24),
            CitusButton(
              variant: CitusButtonVariant.outline,
              onPressed: cancel,
              child: const Text('Cancel'),
            ),
          ],
        ],
      ),
    ),
  );
}
