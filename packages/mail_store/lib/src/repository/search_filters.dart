// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';

import 'search_query.dart';
import 'section_sql.dart';

/// The inbox of one account, or of every account ([accountId] null).
typedef InboxScope = ({AccountId? accountId});

/// What a search is narrowed to, besides its text. All set filters must
/// match; with no text, the filters alone choose the messages.
final class SearchFilters {
  /// [from] is part of the sender's name or address (typed text, literal).
  /// [after] is inclusive, [before] exclusive.
  SearchFilters({
    String? from,
    this.hasAttachment = false,
    this.unread = false,
    this.after,
    this.before,
    this.inbox,
  }) : from = _cleanFrom(from);

  const SearchFilters.none()
    : from = null,
      inbox = null,
      hasAttachment = false,
      unread = false,
      after = null,
      before = null;

  final String? from;
  final bool hasAttachment;
  final bool unread;
  final DateTime? after;
  final DateTime? before;

  /// Only what the Smart Inbox's sections list and count: not snoozed
  /// mail, the Screener's or read receipts.
  final InboxScope? inbox;

  bool get isEmpty =>
      from == null &&
      inbox == null &&
      !hasAttachment &&
      !unread &&
      after == null &&
      before == null;

  static String? _cleanFrom(String? from) {
    final cleaned = from == null ? '' : SearchQuery.normalizeTerm(from);
    return cleaned.isEmpty ? null : cleaned;
  }

  /// An FTS5 MATCH expression that narrows [from] by the index (the
  /// participants column also holds recipients: [condition] refines it),
  /// or null if the index can't help.
  String? ftsMatch() => switch (from) {
    final f? when f.runes.length >= 3 =>
      'participants : ${SearchQuery.ftsWord(f)}',
    _ => null,
  };

  /// A WHERE condition (with its arguments) on messages `m`, or null if
  /// nothing is filtered.
  (String, List<Object?>)? condition() {
    final parts = <String>[];
    final args = <Object?>[];
    if (from case final f?) {
      final pattern = SearchQuery.likePattern(f);
      parts.add(
        "(m.from_name LIKE ? ESCAPE '\\' OR m.from_address LIKE ? ESCAPE '\\')",
      );
      args.addAll([pattern, pattern]);
    }
    if (unread) parts.add('(m.flags & 1) = 0');
    if (hasAttachment) parts.add('m.has_attachments = 1');
    if (after case final a?) {
      parts.add('m.received_at >= ?');
      args.add(a.toUtc().millisecondsSinceEpoch);
    }
    if (before case final b?) {
      parts.add('m.received_at < ?');
      args.add(b.toUtc().millisecondsSinceEpoch);
    }
    if (inbox case (:final accountId)) {
      parts.add(
        'm.mailbox_id IN (SELECT id FROM mailboxes '
        "WHERE upper(encoded_name) = 'INBOX'"
        '${accountId == null ? '' : ' AND account_id = ?'}) '
        "AND m.section NOT IN ('snoozed', 'screener') "
        "AND NOT (m.section = 'notifications' "
        'AND ${SectionSql.readReceipt('m')})',
      );
      if (accountId != null) args.add(accountId.value);
    }
    return parts.isEmpty ? null : (parts.join(' AND '), args);
  }

  @override
  bool operator ==(Object other) =>
      other is SearchFilters &&
      other.from == from &&
      other.hasAttachment == hasAttachment &&
      other.unread == unread &&
      other.after == after &&
      other.before == before &&
      other.inbox == inbox;

  @override
  int get hashCode =>
      Object.hash(from, hasAttachment, unread, after, before, inbox);
}
