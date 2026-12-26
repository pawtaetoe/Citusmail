// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

/// Whether a message matches a rule.
abstract final class RuleMatcher {
  static bool matches(
    FolderRule rule,
    StoredMessage message,
    List<MailAddress> recipients,
  ) {
    final value = rule.value;
    return switch (rule.field) {
      RuleField.fromAddress => message.from?.address.toLowerCase() == value,
      RuleField.fromDomain => switch (message.from?.domain.toLowerCase()) {
        final domain? => domain == value || domain.endsWith('.$value'),
        null => false,
      },
      RuleField.toAddress => recipients.any(
        (a) => a.address.toLowerCase() == value,
      ),
      RuleField.subject => (message.subject ?? '').toLowerCase().contains(
        value,
      ),
    };
  }
}
