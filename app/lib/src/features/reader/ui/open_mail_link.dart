// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/widgets.dart';
import 'package:mail_trust/mail_trust.dart';

import '../../inbox/state/mail_controller.dart';
import 'link_opener.dart';

/// Opens a link from an email, after asking (the link opener shows where it
/// goes first). [trust] is the message's check report, when there is one.
void openMailLink(
  BuildContext context,
  MailController controller,
  Uri url, {
  TrustReport? trust,
}) => LinkOpener.open(
  context,
  url,
  onMailto: controller.composeTo,
  trust: trust,
  safety: controller.services.linkSafety.check,
  offline: controller.offline.value.offline,
  virusTotal: controller.services.virusTotal.enabled
      ? controller.services.virusTotal.link
      : null,
);
