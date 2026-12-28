// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';

import '../database/mail_database.dart';
import '../model/message.dart';
import 'message_sql.dart';
import 'search_filters.dart';
import 'search_query.dart';
import 'search_words.dart';
import 'search_words_repository.dart';

/// Full-text and filtered search over messages (see
/// [MessageRepository.search]).
final class MessageSearchRepository {
  MessageSearchRepository(this._db, this._words);

  final MailDatabase _db;
  final SearchWordsRepository _words;

  List<StoredMessage> search(
    String text, {
    required int limit,
    required SearchFilters filters,
    StoredMessage? after,
  }) {
    final query = SearchQuery.parse(text);
    if (query == null && filters.isEmpty) return const [];
    return _search(query, filters, limit.clamp(1, 500), after: after);
  }

  SearchResults searchForgiving(
    String text, {
    required int limit,
    required SearchFilters filters,
  }) {
    final query = SearchQuery.parse(text);
    final capped = limit.clamp(1, 500);
    if (query == null) {
      return SearchResults(
        filters.isEmpty ? const [] : _search(null, filters, capped),
      );
    }
    final exact = _search(query, filters, capped);
    if (exact.length >= SearchResults.enough) return SearchResults(exact);
    final corrections = <int, List<String>>{};
    for (final (i, term) in query.terms.indexed) {
      if (!SearchWords.isCorrectable(term) || _findsEnough(term)) continue;
      if (_words.correct(term) case final c?) corrections[i] = c.words;
    }
    if (corrections.isEmpty) return SearchResults(exact);
    final seen = {for (final m in exact) m.id};
    final more = [
      for (final m in _search(
        query.withCorrections(corrections),
        filters,
        capped + exact.length,
      ))
        if (!seen.contains(m.id)) m,
    ];
    if (more.isEmpty) return SearchResults(exact);
    return SearchResults(
      [...exact, ...more].take(capped).toList(growable: false),
      exactCount: exact.length,
      correctedText: query.correctedText(corrections),
    );
  }

  List<MessageId> matching(List<MessageId> ids, SearchFilters filters) {
    final condition = filters.condition();
    if (condition == null || ids.isEmpty) return ids;
    final (sql, args) = condition;
    final allowed = {
      for (final row in _db.select(
        'SELECT m.id FROM messages m WHERE m.id IN '
        '(${MessageSql.placeholders(ids.length)}) AND $sql',
        [for (final id in ids) id.value, ...args],
      ))
        row.columnAt(0) as int,
    };
    return [
      for (final id in ids)
        if (allowed.contains(id.value)) id,
    ];
  }

  /// Whether [term] alone finds [SearchResults.enough] messages: then it
  /// is no typo, even if it is not a word of subjects or senders.
  bool _findsEnough(String term) =>
      (_db
              .select(
                'SELECT count(*) FROM (SELECT 1 FROM message_search '
                'WHERE message_search MATCH ? LIMIT ?)',
                [SearchQuery.ftsWord(term), SearchResults.enough],
              )
              .first
              .columnAt(0)
          as int) >=
      SearchResults.enough;

  /// Words of 3+ characters (and a long enough sender) go through the
  /// trigram index; shorter ones are a substring match on subject and
  /// sender. Filters alone walk messages_by_date, newest first.
  List<StoredMessage> _search(
    SearchQuery? query,
    SearchFilters filters,
    int limit, {
    StoredMessage? after,
  }) {
    final indexed = query != null && query.usesIndex;
    final match = [
      if (indexed) query.toFtsMatch(),
      ?filters.ftsMatch(),
    ].map((e) => '($e)').join(' AND ');
    final where = <String>[];
    final args = <Object?>[];
    if (match.isNotEmpty) {
      where.add('message_search MATCH ?');
      args.add(match);
    }
    if (query != null && !indexed) {
      final (sql, likeArgs) = query.toLikeCondition(const [
        'm.subject',
        'm.from_name',
        'm.from_address',
      ]);
      where.add(sql);
      args.addAll(likeArgs);
    }
    if (filters.condition() case (final sql, final filterArgs)) {
      where.add(sql);
      args.addAll(filterArgs);
    }
    if (after != null) {
      where.add('(m.received_at < ? OR (m.received_at = ? AND m.id < ?))');
      final at = after.receivedAt.millisecondsSinceEpoch;
      args.addAll([at, at, after.id.value]);
    }
    final join = match.isEmpty
        ? ''
        : 'JOIN message_search s ON s.rowid = m.id ';
    return _db
        .select(
          'SELECT ${MessageSql.columns} ${MessageSql.from} $join'
          'WHERE ${where.join(' AND ')} AND ${MessageSql.notACopy} '
          'ORDER BY m.received_at DESC, m.id DESC LIMIT ?',
          [...args, limit],
        )
        .map(MessageSql.fromRow)
        .toList(growable: false);
  }
}

/// What a search found ([MessageRepository.searchForgiving]).
final class SearchResults {
  SearchResults(this.messages, {int? exactCount, this.correctedText})
    : exactCount = exactCount ?? messages.length;

  /// Fewer exact matches than this, and typos are corrected.
  static const enough = 5;

  /// The exact matches first, newest first, then those found with the
  /// corrections, newest first.
  final List<StoredMessage> messages;

  /// How many of [messages], from the start, match what was typed.
  final int exactCount;

  /// What was searched for with the corrections ("receive invoice" for
  /// "recieve invoice"), when some of [messages] were found that way.
  final String? correctedText;

  bool get corrected => correctedText != null;
}
