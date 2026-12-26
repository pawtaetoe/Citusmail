// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/widgets.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_trust/mail_trust.dart';

import '../../inbox/state/mail_controller.dart';
import 'link_opener.dart';

/// Opens a link from an email, after asking (the link opener shows where it
/// goes first). [trust] is the message's check report, when there is one.
Future<void> openMailLink(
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

/// Navigators with a found link still on its way to the screen or on it.
final _openingFoundLink = Expando<bool>();

/// Opens a link found in [emails], with the worst of their check reports.
/// The emails stay unread; one that can't be read is left out. Another tap
/// while one is being handled does nothing.
Future<void> openFoundLink(
  BuildContext context,
  MailController controller,
  Uri url, {
  required Iterable<StoredMessage?> emails,
}) async {
  // Kept by navigator: one that is torn down takes its mark with it.
  final navigator = Navigator.of(context, rootNavigator: true);
  if (_openingFoundLink[navigator] ?? false) return;
  _openingFoundLink[navigator] = true;
  try {
    await _openFoundLink(context, controller, url, emails);
  } finally {
    _openingFoundLink[navigator] = false;
  }
}

Future<void> _openFoundLink(
  BuildContext context,
  MailController controller,
  Uri url,
  Iterable<StoredMessage?> emails,
) async {
  TrustLevel levelFor(TrustReport report) =>
      report.level.max(report.link(url)?.level ?? TrustLevel.ok);
  TrustReport? worst;
  for (final email in emails.nonNulls) {
    try {
      final report = (await controller.readerFor(email, opened: false)).trust;
      if (worst == null || levelFor(report).index > levelFor(worst).index) {
        worst = report;
      }
    } on Object {
      // Not on the device and not reachable: the link is still checked.
    }
  }
  if (!context.mounted) return;
  await openMailLink(context, controller, url, trust: worst);
}
