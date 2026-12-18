// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/widgets/motion/motion.dart';
import '../../inbox/state/mail_controller.dart';
import '../../reader/ui/link_opener.dart';

/// Copies [text] and says "[what] copied".
Future<void> copyWithNotice(
  BuildContext context,
  String text,
  String what,
) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showNotice('$what copied');
}

/// Opens a link from an email, after asking (the link opener shows where it
/// goes first).
void openMailLink(BuildContext context, MailController controller, Uri url) =>
    LinkOpener.open(
      context,
      url,
      onMailto: controller.composeTo,
      safety: controller.services.linkSafety.check,
      offline: controller.offline.value.offline,
      virusTotal: controller.services.virusTotal.enabled
          ? controller.services.virusTotal.link
          : null,
    );
