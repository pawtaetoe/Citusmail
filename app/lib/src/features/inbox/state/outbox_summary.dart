// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

/// What an outbox row shows of the queued message: its subject and To.
final class OutboxSummary {
  const OutboxSummary({this.subject, this.to = const []});

  /// Parses the queued message once; no data gives an empty summary.
  factory OutboxSummary.of(OutboxEntry entry) {
    final data = entry.data;
    if (data == null) return const OutboxSummary();
    final headers = const MimeParser().parse(data);
    return OutboxSummary(
      subject: headers.subject,
      to: [for (final a in headers.to) a.address],
    );
  }

  final String? subject;
  final List<String> to;

  bool get hasSubject => subject?.trim().isNotEmpty == true;
}
