// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

/// Who read one of the user's messages, from a read receipt that came
/// back: [name] (null when it went to one person only), when, and the
/// receipt itself when it is still on the device.
final class ReadBy {
  const ReadBy({required this.name, required this.at, this.report});

  final String? name;
  final DateTime at;
  final StoredMessage? report;

  /// The read receipts of [message] that say it was displayed, oldest
  /// first, with the names it was sent to. Receipts saying it was deleted
  /// unread (or anything else) are left out: nothing is shown for them.
  static List<ReadBy> of(MailStore store, StoredMessage message) {
    final id = message.messageId;
    if (id == null) return const [];
    final read = [
      for (final r in store.receipts.forMessage(message.accountId, id))
        if (r.displayed) r,
    ];
    if (read.isEmpty) return const [];
    final recipients = [
      for (final kind in const ['to', 'cc', 'bcc'])
        ...store.messages.addresses(message.id, kind),
    ];
    final several =
        read.length > 1 ||
        {for (final a in recipients) a.address.toLowerCase()}.length > 1;
    return [
      for (final r in read)
        () {
          final reportId = store.receipts.reportFor(
            message.accountId,
            id,
            r.recipient,
          );
          final report = reportId == null
              ? null
              : store.messages.byId(reportId);
          return ReadBy(
            name: several ? _name(r.recipient, recipients, report) : null,
            at: r.at,
            report: report,
          );
        }(),
    ];
  }

  /// The name the message was sent to, else the one the receipt came
  /// from, else the address.
  static String _name(
    String address,
    List<MailAddress> recipients,
    StoredMessage? report,
  ) {
    String? named(MailAddress? a) {
      final name = a?.displayName?.trim();
      return a != null &&
              a.address.toLowerCase() == address &&
              name != null &&
              name.isNotEmpty
          ? name
          : null;
    }

    for (final a in recipients) {
      if (named(a) case final name?) return name;
    }
    return named(report?.from) ?? address;
  }
}
