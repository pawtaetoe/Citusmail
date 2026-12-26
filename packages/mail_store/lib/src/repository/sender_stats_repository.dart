// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';

import '../database/mail_database.dart';
import '../model/message.dart';
import 'message_sql.dart';

/// Adds up received mail per sender (see [MessageRepository.senderStats]).
final class SenderStatsRepository {
  SenderStatsRepository(this._db);

  final MailDatabase _db;

  List<SenderStats> senderStats(DateTime since) {
    const from =
        '${MessageSql.from} WHERE m.received_at >= ? AND m.from_address IS NOT NULL '
        "AND (b.special_use IS NULL OR b.special_use NOT IN ('sent', 'drafts', 'trash', 'junk')) ";
    final at = since.toUtc().millisecondsSinceEpoch;
    // Per address and display name; the bare columns (id, from_address)
    // come from the row with the newest received_at, as SQLite defines
    // for a query with one max().
    final rows = _db.select(
      'SELECT lower(m.from_address) AS address, m.from_name AS name, '
      'count(*) AS n, sum((m.flags & 1) != 0) AS opened, '
      "sum(m.category = 'newsletters') AS newsletters, "
      "sum(m.category = 'notifications') AS notifications, "
      'max(m.received_at) AS last, m.id AS newest_id, m.from_address AS spelled '
      '$from AND (m.flags & ${MessageFlags.flaggedBit}) = 0 AND ${MessageSql.notACopy} '
      'GROUP BY lower(m.from_address), m.from_name',
      [at],
    );
    // The newest message with unsubscribe headers, per address.
    final unsubscribe = {
      for (final row in _db.select(
        'SELECT lower(m.from_address) AS address, max(m.received_at) AS last, m.id AS newest_id '
        '$from AND ${MessageSql.notACopy} '
        'AND EXISTS (SELECT 1 FROM message_headers h '
        "WHERE h.message_id = m.id AND h.name = 'list-unsubscribe') "
        'GROUP BY lower(m.from_address)',
        [at],
      ))
        row['address'] as String: (
          MessageId(row['newest_id'] as int),
          row['last'] as int,
        ),
    };
    final byAddress = <String, _SenderTotals>{};
    for (final row in rows) {
      final totals = byAddress.putIfAbsent(
        row['address'] as String,
        _SenderTotals.new,
      );
      final n = row['n'] as int;
      final last = row['last'] as int;
      totals.count += n;
      totals.opened += row['opened'] as int;
      totals.newsletters += row['newsletters'] as int;
      totals.notifications += row['notifications'] as int;
      if (last > totals.last) {
        totals.last = last;
        totals.newestId = MessageId(row['newest_id'] as int);
        totals.spelled = row['spelled'] as String;
      }
      final name = (row['name'] as String?)?.trim();
      if (name != null && name.isNotEmpty) {
        totals.names.update(name, (c) => c + n, ifAbsent: () => n);
      }
    }
    final stats = [
      for (final MapEntry(key: address, value: t) in byAddress.entries)
        SenderStats(
          from: MessageSql.address(t.mostUsedName, t.spelled)!,
          count: t.count,
          opened: t.opened,
          newsletters: t.newsletters,
          notifications: t.notifications,
          last: DateTime.fromMillisecondsSinceEpoch(t.last, isUtc: true),
          newestId: t.newestId,
          unsubscribeId: unsubscribe[address]?.$1,
          unsubscribeAt: switch (unsubscribe[address]?.$2) {
            final ms? => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
            null => null,
          },
        ),
    ];
    stats.sort((a, b) {
      final byCount = b.count.compareTo(a.count);
      if (byCount != 0) return byCount;
      final byLast = b.last.compareTo(a.last);
      return byLast != 0 ? byLast : a.from.address.compareTo(b.from.address);
    });
    return stats;
  }
}

/// One sender's received mail, added up by the store (see
/// [MessageRepository.senderStats]). What the Clean up page counts.
final class SenderStats {
  const SenderStats({
    required this.from,
    required this.count,
    required this.opened,
    required this.newsletters,
    required this.notifications,
    required this.last,
    required this.newestId,
    this.unsubscribeId,
    this.unsubscribeAt,
  });

  /// The address as the newest message spelt it, with the display name
  /// used most (or none).
  final MailAddress from;

  /// How many messages, and how many of them were opened.
  final int count;
  final int opened;

  /// How many are newsletters, and notifications.
  final int newsletters;
  final int notifications;

  /// When the newest came, and its stored id.
  final DateTime last;
  final MessageId newestId;

  /// The newest message with a `List-Unsubscribe` header, if any, and
  /// when it came.
  final MessageId? unsubscribeId;
  final DateTime? unsubscribeAt;
}

/// Running totals of one address while [MessageRepository.senderStats]
/// adds up its rows (one per display name).
final class _SenderTotals {
  int count = 0, opened = 0, newsletters = 0, notifications = 0;
  int last = -1;
  MessageId newestId = const MessageId(0);
  String spelled = '';
  final names = <String, int>{};

  String? get mostUsedName {
    String? best;
    var most = 0;
    for (final MapEntry(key: name, value: n) in names.entries) {
      if (n > most) {
        best = name;
        most = n;
      }
    }
    return best;
  }
}
