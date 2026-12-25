// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/ui/ui.dart';

/// Send, with "Send later" attached on its right (a split button): the
/// clock, or a long press on Send, offers the times.
final class SendButton extends StatelessWidget {
  const SendButton({
    super.key,
    required this.onSend,
    required this.onSendLater,
    this.iconOnly = false,
    this.compact = false,
    this.size = CitusSize.md,
  });

  final VoidCallback onSend;
  final VoidCallback onSendLater;
  final bool iconOnly;
  final bool compact;
  final CitusSize size;

  @override
  Widget build(BuildContext context) {
    const radius = Radius.circular(CitusTokens.radiusControl);
    const left = RoundedRectangleBorder(
      borderRadius: BorderRadius.horizontal(left: radius),
    );
    // One control: both halves give a little under the finger.
    return PressScale(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (iconOnly)
            CitusButton.icon(
              tooltip: 'Send',
              icon: AppIcons.send,
              variant: CitusButtonVariant.primary,
              compact: compact,
              size: size,
              shape: left,
              onPressed: onSend,
              onLongPress: onSendLater,
            )
          else
            CitusButton(
              icon: AppIcons.send,
              compact: compact,
              size: size,
              shape: left,
              onPressed: onSend,
              onLongPress: onSendLater,
              child: const Text('Send'),
            ),
          const SizedBox(width: 2),
          CitusButton.icon(
            key: const ValueKey('send-later'),
            tooltip: 'Send later',
            icon: AppIcons.sendLater,
            variant: CitusButtonVariant.primary,
            compact: compact,
            size: size,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.horizontal(right: radius),
            ),
            onPressed: onSendLater,
          ),
        ],
      ),
    );
  }
}
