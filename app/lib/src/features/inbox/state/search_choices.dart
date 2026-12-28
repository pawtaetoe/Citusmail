// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_store/mail_store.dart';

/// When mail arrived, as offered by the search's date filter.
enum SearchPeriod {
  week('Last 7 days'),
  month('Last 30 days'),
  year('Last year'),
  olderThanYear('Older than a year');

  const SearchPeriod(this.label);

  final String label;
}

/// The filters chosen beside a search: from whom, unread, with files,
/// when, only the inbox. Dates stay relative, so "last 7 days" moves with
/// the clock.
final class SearchChoices {
  const SearchChoices({
    this.inbox,
    this.from,
    this.unread = false,
    this.hasAttachment = false,
    this.period,
  });

  /// Only this inbox; null searches every folder.
  final InboxScope? inbox;
  final String? from;
  final bool unread;
  final bool hasAttachment;
  final SearchPeriod? period;

  bool get isEmpty =>
      inbox == null &&
      from == null &&
      !unread &&
      !hasAttachment &&
      period == null;

  SearchChoices inEveryFolder() => SearchChoices(
    from: from,
    unread: unread,
    hasAttachment: hasAttachment,
    period: period,
  );

  SearchChoices withFrom(String? from) => SearchChoices(
    inbox: inbox,
    from: from,
    unread: unread,
    hasAttachment: hasAttachment,
    period: period,
  );

  SearchChoices withUnread(bool unread) => SearchChoices(
    inbox: inbox,
    from: from,
    unread: unread,
    hasAttachment: hasAttachment,
    period: period,
  );

  SearchChoices withAttachment(bool hasAttachment) => SearchChoices(
    inbox: inbox,
    from: from,
    unread: unread,
    hasAttachment: hasAttachment,
    period: period,
  );

  SearchChoices withPeriod(SearchPeriod? period) => SearchChoices(
    inbox: inbox,
    from: from,
    unread: unread,
    hasAttachment: hasAttachment,
    period: period,
  );

  /// The store's filters, with the period counted back from [now].
  SearchFilters filtersAt(DateTime now) {
    final yearAgo = DateTime(now.year - 1, now.month, now.day);
    return SearchFilters(
      inbox: inbox,
      from: from,
      unread: unread,
      hasAttachment: hasAttachment,
      after: switch (period) {
        SearchPeriod.week => now.subtract(const Duration(days: 7)),
        SearchPeriod.month => now.subtract(const Duration(days: 30)),
        SearchPeriod.year => yearAgo,
        SearchPeriod.olderThanYear || null => null,
      },
      before: period == SearchPeriod.olderThanYear ? yearAgo : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SearchChoices &&
      other.inbox == inbox &&
      other.from == from &&
      other.unread == unread &&
      other.hasAttachment == hasAttachment &&
      other.period == period;

  @override
  int get hashCode => Object.hash(inbox, from, unread, hasAttachment, period);
}
