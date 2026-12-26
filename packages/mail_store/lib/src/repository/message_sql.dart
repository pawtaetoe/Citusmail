// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';
import 'package:sqlite3/sqlite3.dart';

import '../model/mailbox.dart';
import '../model/message.dart';

/// SQL pieces and row mapping shared by the repositories that read messages.
abstract final class MessageSql {
  static const columns =
      'm.id, m.mailbox_id, b.account_id, m.uid, m.message_id_header, m.in_reply_to, '
      'm.thread_references, m.subject, m.from_name, m.from_address, m.sent_at, m.received_at, m.size, '
      'm.flags, m.keywords, m.mod_seq, m.has_attachments, m.category, m.category_source, m.snippet, m.list_id, m.section, m.code, m.listed_at';
  static const from = 'FROM messages m JOIN mailboxes b ON b.id = m.mailbox_id';

  static String placeholders(int count) => List.filled(count, '?').join(', ');

  /// Leaves out the extra copies Gmail-style servers show in All Mail,
  /// Starred and Important, so lists across folders (pins, search) show
  /// each message once: a copy there is hidden when the same message is in
  /// an ordinary folder of the account, and a Starred or Important copy
  /// also when it is in All Mail.
  static final notACopy = () {
    final uses = StoredMailbox.copyUses.map((u) => "'$u'").join(', ');
    return '(b.special_use IS NULL OR b.special_use NOT IN ($uses) '
        'OR m.message_id_header IS NULL OR NOT EXISTS ('
        'SELECT 1 FROM messages d JOIN mailboxes db ON db.id = d.mailbox_id '
        'WHERE d.message_id_header = m.message_id_header '
        'AND db.account_id = b.account_id AND d.id != m.id '
        'AND (db.special_use IS NULL OR db.special_use NOT IN ($uses) '
        "OR (db.special_use = 'all' AND b.special_use != 'all'))))";
  }();

  /// Splits a stored `MailAddress.address` back into its parts, undoing
  /// the quoting of a local part such as `"john doe"`, so that `.address`
  /// gives back exactly the stored text.
  static MailAddress? address(String? name, String? address) {
    if (address == null) return null;
    final at = address.lastIndexOf('@');
    var local = at > 0 ? address.substring(0, at) : address;
    if (local.length >= 2 && local.startsWith('"') && local.endsWith('"')) {
      local = local
          .substring(1, local.length - 1)
          .replaceAllMapped(RegExp(r'\\(.)'), (m) => m.group(1)!);
    }
    return MailAddress(
      displayName: name,
      localPart: local,
      domain: at > 0 ? address.substring(at + 1) : '',
    );
  }

  /// A row of [columns].
  static StoredMessage fromRow(Row row) {
    final from = address(
      row['from_name'] as String?,
      row['from_address'] as String?,
    );
    final sentAt = row['sent_at'] as int?;
    final references = (row['thread_references'] as String?) ?? '';
    final keywords = (row['keywords'] as String)
        .split(' ')
        .where((k) => k.isNotEmpty)
        .toSet();
    return StoredMessage(
      id: MessageId(row['id'] as int),
      mailboxId: MailboxId(row['mailbox_id'] as int),
      accountId: AccountId(row['account_id'] as int),
      uid: row['uid'] as int,
      messageId: row['message_id_header'] as String?,
      inReplyTo: row['in_reply_to'] as String?,
      references: references.isEmpty ? const [] : references.split(' '),
      subject: row['subject'] as String?,
      from: from,
      sentAt: sentAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(sentAt, isUtc: true),
      receivedAt: DateTime.fromMillisecondsSinceEpoch(
        row['received_at'] as int,
        isUtc: true,
      ),
      size: row['size'] as int,
      flags: MessageFlags(row['flags'] as int, Set.unmodifiable(keywords)),
      modSeq: row['mod_seq'] as int?,
      hasAttachments: row['has_attachments'] == 1,
      category: MessageCategory.fromStorage(row['category'] as String),
      categorySource: CategorySource.values.byName(
        row['category_source'] as String,
      ),
      snippet: row['snippet'] as String?,
      listId: row['list_id'] as String?,
      section: SmartSection.values.byName(row['section'] as String),
      code: row['code'] as String?,
      listedAt: DateTime.fromMillisecondsSinceEpoch(
        row['listed_at'] as int,
        isUtc: true,
      ),
    );
  }
}
