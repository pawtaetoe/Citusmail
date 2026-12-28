// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import '../../../services/store_reader.dart';
import 'mail_location.dart';
import 'new_since_away.dart';
import 'same_content.dart';
import 'store_changes.dart';

/// One Smart Inbox section in the accordion.
final class SectionState {
  SectionState(this.section, {required this.expanded});

  final SmartSection section;
  SectionCount count = SectionCount.empty;
  bool expanded;

  /// Loaded messages, newest first (a few for a collapsed section, to name
  /// their senders).
  List<StoredMessage> messages = const [];

  bool get hasMore => messages.length < count.total;
}

/// A follow-up with its sent message, when that is on the device.
final class FollowUpRow {
  const FollowUpRow(this.followUp, this.message);

  final FollowUp followUp;
  final StoredMessage? message;
}

/// Where a search on one account's server stands.
enum ServerSearchStatus {
  /// Asked; waiting for the server.
  searching,

  /// Done: [ServerSearchState.found] more messages.
  done,

  /// No connection: only the mail on the device is shown.
  offline,

  /// The server could not search.
  failed,
}

/// A search on one account's server ("Search all of … on the server").
final class ServerSearchState {
  const ServerSearchState(this.status, {this.found = 0});

  final ServerSearchStatus status;

  /// Messages the server found that search on the device had not shown.
  final int found;
}

/// What a flat list read; [correction] only for a search.
typedef _FlatRead = ({
  List<StoredMessage> messages,
  Map<MessageId, List<MailAddress>> sentTo,
  String? correction,
});

/// What the message list shows, loaded a page at a time. Every query reads
/// an index, so the cost depends on what is on screen, not on the size of
/// the mailbox.
///
/// After a sync ([refreshAfterSync]) it reads again only when the store
/// changed, and a folder's or a search's rows are read off the UI
/// isolate, with [reads] (inline by default).
final class MessageListModel extends ChangeNotifier {
  MessageListModel(this._store, {StoreReader? reads})
    : _reads = reads ?? StoreReader.inline(_store),
      away = NewSinceAway(_store) {
    _collapsed = _readCollapsed();
  }

  final MailStore _store;
  final StoreReader _reads;

  /// How many times the shown rows were read, for tests.
  @visibleForTesting
  int rowReads = 0;

  /// The store's stamp at the last read of the rows.
  (int, int)? _readStamp;

  /// Bumped by every read of the rows: a read after a sync still running
  /// then is dropped (what it read may be older).
  int _generation = 0;
  bool _disposed = false;

  /// When the user was away, for "New since you were away".
  final NewSinceAway away;

  /// First page of an expanded section, and each "Show more".
  static const sectionPage = 5;
  static const sectionMore = 30;

  /// Messages read to name the senders of a collapsed section.
  static const collapsedPreview = 4;
  static const flatPage = 60;

  /// The inbox sections folded away, by name.
  static const collapsedSetting = StringListSetting('ui.collapsedSections');

  MailLocation _location = const InboxLocation();
  Set<SmartSection> _collapsed = const {};

  MailLocation get location => _location;

  /// The inbox is always the Smart Inbox: sections instead of one list.
  bool get showsSections => _location is InboxLocation;

  /// Smart Inbox: sections with mail, in order.
  List<SectionState> sections = const [];

  /// Smart Inbox: first-time senders waiting in the Screener.
  int screenerWaiting = 0;

  /// Smart Inbox: "New since you were away", at the very top. While it is
  /// there, its messages are not in their usual sections.
  AwayMail newSinceAway = AwayMail.none;
  Set<MessageId> _awayIds = const {};

  /// How many of [newSinceAway] show before "Show all".
  static const awayPage = 8;
  bool _awayShowAll = false;

  /// The messages of [newSinceAway] on screen.
  List<StoredMessage> get awayShown =>
      _awayShowAll || newSinceAway.messages.length <= awayPage
      ? newSinceAway.messages
      : newSinceAway.messages.sublist(0, awayPage);

  void showAllAway() {
    _awayShowAll = true;
    notifyListeners();
  }

  /// Whether [m] is in "New since you were away" (not its usual section).
  bool isAway(StoredMessage m) => _awayIds.contains(m.id);

  /// Smart Inbox: sent mail back with "No reply yet", at the top. Waiting
  /// for a reply: every follow-up, those back first.
  List<FollowUpRow> followUps = const [];

  /// Every other view: one list.
  List<StoredMessage> messages = const [];

  /// See [MessageRepository.sentRecipients].
  Map<MessageId, List<MailAddress>> sentTo = const {};

  /// Search: what was searched for instead, when some of [messages] were
  /// found with typos corrected ("receive" for "recieve").
  String? searchCorrection;

  /// Search: with fewer results on the device than this, each account
  /// offers to search all of its mail on the server.
  static const fewResults = SearchResults.enough;

  /// Search: the most results search on the device shows.
  static const searchLimit = 200;

  /// Search: how many of [messages] search on the device found (the rest
  /// came from the servers).
  int localResults = 0;

  /// Search: the searches on the servers for this search, by account id.
  Map<AccountId, ServerSearchState> serverSearches = const {};

  /// Search: the stored messages the servers found, newest first.
  List<MessageId> _serverFound = const [];

  /// Search: the device found [searchLimit] results, so there may be
  /// more than are shown.
  bool get searchCapped =>
      _location is SearchLocation &&
      !_isPagedSearch(_location) &&
      localResults >= searchLimit;

  /// Search: whether to offer searching the servers (the device found
  /// little, or more than it shows). They search every folder, so not for
  /// the inbox alone.
  bool get offersServerSearch => switch (_location) {
    SearchLocation(:final choices) =>
      choices.inbox == null && (localResults < fewResults || searchCapped),
    _ => false,
  };

  /// The inbox by filters alone ("2,269 unread") loads page by page, so it
  /// holds all that was counted.
  static bool _isPagedSearch(MailLocation location) => switch (location) {
    SearchLocation(text: '', :final choices) => choices.inbox != null,
    _ => false,
  };

  void serverSearchStarted(AccountId accountId) {
    serverSearches = {
      ...serverSearches,
      accountId: const ServerSearchState(ServerSearchStatus.searching),
    };
    notifyListeners();
  }

  /// The server of [accountId] found [ids] (stored by now), newest first:
  /// they join the results.
  void serverSearchFinished(AccountId accountId, List<MessageId> ids) {
    final shown = {for (final m in messages) m.id};
    _serverFound = [
      ..._serverFound,
      ...ids.where((id) => !_serverFound.contains(id)),
    ];
    serverSearches = {
      ...serverSearches,
      accountId: ServerSearchState(
        ServerSearchStatus.done,
        found: ids.where((id) => !shown.contains(id)).length,
      ),
    };
    _refresh(changed: true);
  }

  /// The search on [accountId]'s server did not happen: [offline], or the
  /// server could not search. The results from the device stay.
  void serverSearchFailed(AccountId accountId, {required bool offline}) {
    serverSearches = {
      ...serverSearches,
      accountId: ServerSearchState(
        offline ? ServerSearchStatus.offline : ServerSearchStatus.failed,
      ),
    };
    notifyListeners();
  }

  /// Snoozed: when each message comes back, by Message-ID.
  Map<String, DateTime> snoozedUntil = const {};
  bool reachedEnd = false;
  bool loadingOlder = false;

  /// The last fetch of older mail failed: the footer offers a retry.
  bool olderFailed = false;

  /// Messages in the order they appear (for keyboard moves and opening the
  /// next message after one is archived).
  List<StoredMessage> get visible => showsSections
      ? [
          ...awayShown,
          for (final f in followUps) ?f.message,
          for (final s in sections)
            if (s.expanded) ...s.messages,
        ]
      : location is FollowUpsLocation
      ? [for (final f in followUps) ?f.message]
      : messages;

  void show(MailLocation location) {
    _location = location;
    messages = const [];
    reachedEnd = false;
    loadingOlder = false;
    olderFailed = false;
    serverSearches = const {};
    _serverFound = const [];
    _refresh(changed: true);
  }

  /// Re-reads what is shown, keeping how much was loaded. Listeners hear
  /// of it only when something shown changed: after a sync that brought
  /// nothing new, nothing is built again.
  void refresh() => _refresh(changed: false);

  /// Whether a sync of [accountId] can change what is shown.
  bool concerns(AccountId accountId) =>
      _location.accountId == null || _location.accountId == accountId;

  /// [refresh] after a sync: nothing is read when the store did not
  /// change since the last read, and a folder's or a search's rows are
  /// read off the UI isolate (the Smart Inbox's few rows per section, and
  /// the short lists, here).
  Future<void> refreshAfterSync() async {
    final stamp = _changes.stamp;
    if (stamp == _readStamp) return;
    final location = _location;
    if (!_readsElsewhere(location)) {
      _refresh(changed: false);
      return;
    }
    final generation = ++_generation;
    rowReads++;
    _FlatRead read;
    try {
      read = await _reads.run(_flatTask(location, _wanted, DateTime.now()));
    } on Object catch (error) {
      if (_disposed || generation != _generation) return;
      // The helper isolate failed: read here instead.
      debugPrint('list read: ${error.runtimeType}');
      _refresh(changed: false);
      return;
    }
    if (_disposed || generation != _generation) return;
    _readStamp = stamp;
    final before = _Shown(this);
    _showFlat(location, read);
    if (!before.same(_Shown(this))) notifyListeners();
  }

  /// Lists whose rows [refreshAfterSync] reads off the UI isolate: the
  /// paged ones and searches.
  static bool _readsElsewhere(MailLocation location) => switch (location) {
    InboxLocation() ||
    OutboxLocation() ||
    SnoozedLocation() ||
    FollowUpsLocation() ||
    DeviceDraftsLocation() => false,
    SectionLocation() ||
    FolderLocation() ||
    PinsLocation() ||
    SearchLocation() => true,
  };

  /// Rows to read again: what is loaded, at least a page.
  int get _wanted => messages.length < flatPage ? flatPage : messages.length;

  void _refresh({required bool changed}) {
    _generation++;
    _readStamp = _changes.stamp;
    rowReads++;
    // The Outbox's entries and drafts on the device are read by the
    // screen itself.
    final before =
        changed ||
            _location is OutboxLocation ||
            _location is DeviceDraftsLocation
        ? null
        : _Shown(this);
    final location = _location;
    followUps = switch (location) {
      InboxLocation(:final accountId) => _followUps(
        returnedOnly: true,
        accountId: accountId,
      ),
      FollowUpsLocation() => _followUps(),
      _ => const [],
    };
    newSinceAway = showsSections
        ? away.mail(accountIds: _accounts(location.accountId))
        : AwayMail.none;
    _awayIds = newSinceAway.ids;
    if (newSinceAway.isEmpty) _awayShowAll = false;
    if (showsSections) {
      final counts = _withoutAway(sectionCounts(accountId: location.accountId));
      screenerWaiting = _store.screener.waitingCount(
        accountIds: _accounts(location.accountId),
      );
      final previous = {for (final s in sections) s.section: s};
      sections = [
        for (final section in SmartSection.values)
          // Waiting senders have their own entry (Screener), and snoozed
          // mail its own list (Snoozed): neither is a section.
          if (section != SmartSection.screener &&
              section != SmartSection.snoozed &&
              counts[section]!.total > 0)
            _loadSection(
              previous[section] ??
                  SectionState(
                    section,
                    expanded: !_collapsed.contains(section),
                  ),
              counts[section]!,
            ),
      ];
    } else {
      final snoozed = location is SnoozedLocation
          ? _store.snoozes.list()
          : const <SnoozedMessage>[];
      snoozedUntil = {
        for (final s in snoozed) s.snooze.messageId: s.snooze.until,
      };
      _showFlat(location, switch (location) {
        OutboxLocation() ||
        FollowUpsLocation() ||
        DeviceDraftsLocation() => _read(_store, const []),
        SnoozedLocation() => _read(_store, [
          for (final s in snoozed) s.message,
        ]),
        _ => _readFlat(_store, location, _wanted, DateTime.now()),
      });
    }
    if (before == null || !before.same(_Shown(this))) notifyListeners();
  }

  /// Shows [read], the rows of the flat list at [location].
  void _showFlat(MailLocation location, _FlatRead read) {
    searchCorrection = read.correction;
    messages = read.messages;
    sentTo = read.sentTo;
    if (location is SearchLocation) {
      localResults = messages.length;
      if (_serverFound.isNotEmpty) {
        messages = _withServerFound(messages);
        _addSentTo(messages.skip(localResults));
      }
    }
    if (_isPagedSearch(location)) {
      reachedEnd = messages.length < flatPage;
    } else if (location is SearchLocation ||
        location is SnoozedLocation ||
        location is FollowUpsLocation) {
      reachedEnd = true;
    }
  }

  void _addSentTo(Iterable<StoredMessage> more) {
    sentTo = {
      ...sentTo,
      ..._store.messages.sentRecipients([for (final m in more) m.id]),
    };
  }

  /// [_readFlat] as a [StoreTask] (it holds only plain values).
  static StoreTask<_FlatRead> _flatTask(
    MailLocation location,
    int wanted,
    DateTime now,
  ) =>
      (store) => _readFlat(store, location, wanted, now);

  /// The first [wanted] rows of a paged list, or a search's results.
  static _FlatRead _readFlat(
    MailStore store,
    MailLocation location,
    int wanted,
    DateTime now,
  ) {
    switch (location) {
      case SearchLocation(:final choices) when _isPagedSearch(location):
        return _read(
          store,
          store.messages.search(
            '',
            limit: wanted,
            filters: choices.filtersAt(now),
          ),
        );
      case SearchLocation(:final text, exact: true, :final choices):
        return _read(
          store,
          store.messages.search(
            text,
            limit: searchLimit,
            filters: choices.filtersAt(now),
          ),
        );
      case SearchLocation(:final text, :final choices):
        final found = store.messages.searchForgiving(
          text,
          limit: searchLimit,
          filters: choices.filtersAt(now),
        );
        return _read(store, found.messages, correction: found.correctedText);
      default:
        return _read(
          store,
          store.messages.list(_query(location, limit: wanted)),
        );
    }
  }

  static _FlatRead _read(
    MailStore store,
    List<StoredMessage> messages, {
    String? correction,
  }) => (
    messages: messages,
    sentTo: store.messages.sentRecipients([for (final m in messages) m.id]),
    correction: correction,
  );

  /// [local] results, then those only the servers found, newest first
  /// (still on the device: not deleted since).
  List<StoredMessage> _withServerFound(List<StoredMessage> local) {
    final shown = {for (final m in local) m.id};
    final more = [
      for (final id in _serverFound)
        if (!shown.contains(id)) ?_store.messages.byId(id),
    ]..sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
    return [...local, ...more];
  }

  SectionState _loadSection(SectionState state, SectionCount count) {
    state.count = count;
    final loaded = state.messages.length;
    final wanted = !state.expanded
        ? collapsedPreview
        : (loaded < sectionPage ? sectionPage : loaded);
    state.messages = _listSection(state.section, limit: wanted);
    return state;
  }

  /// A page of [section], without the messages in "New since you were
  /// away".
  List<StoredMessage> _listSection(
    SmartSection section, {
    StoredMessage? before,
    required int limit,
  }) {
    final away = newSinceAway.messages.where((m) => m.section == section);
    final page = _store.messages.list(
      MessageQuery.smart(
        section,
        accountIds: _accounts(_location.accountId),
        before: before,
        limit: limit + away.length,
      ),
    );
    if (away.isEmpty) return page;
    return page.where((m) => !_awayIds.contains(m.id)).take(limit).toList();
  }

  /// Section counts without the messages in "New since you were away".
  Map<SmartSection, SectionCount> _withoutAway(
    Map<SmartSection, SectionCount> counts,
  ) {
    if (newSinceAway.isEmpty) return counts;
    SectionCount without(SmartSection section, SectionCount count) {
      final moved = [
        for (final m in newSinceAway.messages)
          if (m.section == section) m,
      ];
      return SectionCount(
        count.total - moved.length,
        count.unread - moved.where((m) => !m.flags.seen).length,
      );
    }

    return {
      for (final MapEntry(key: section, value: count) in counts.entries)
        section: without(section, count),
    };
  }

  /// Opens or closes a section; remembered across restarts.
  void toggleSection(SmartSection section) {
    final state = sections.where((s) => s.section == section).firstOrNull;
    if (state == null) return;
    state.expanded = !state.expanded;
    _collapsed = {
      for (final s in sections)
        if (!s.expanded) s.section,
      // Keep sections that are empty now as they were.
      for (final c in _collapsed)
        if (!sections.any((s) => s.section == c)) c,
    };
    collapsedSetting.write(_store.settings, [
      for (final s in _collapsed) s.name,
    ]);
    _loadSection(state, state.count);
    notifyListeners();
  }

  void showMoreInSection(SmartSection section) {
    final state = sections.where((s) => s.section == section).firstOrNull;
    if (state == null || !state.hasMore) return;
    final more = _listSection(
      section,
      before: state.messages.lastOrNull,
      limit: sectionMore,
    );
    state.messages = [...state.messages, ...more];
    notifyListeners();
  }

  /// The next page of stored messages; false if there are none (the caller
  /// may then fetch older mail from the server).
  bool loadMoreStored() {
    if (reachedEnd || messages.isEmpty || showsSections) return false;
    final page = switch (_location) {
      SearchLocation(:final choices) => _store.messages.search(
        '',
        limit: flatPage,
        filters: choices.filtersAt(DateTime.now()),
        after: messages.last,
      ),
      final location => _store.messages.list(
        _query(location, before: messages.last),
      ),
    };
    if (page.isEmpty) return false;
    // A read after a sync still running would drop this page.
    _generation++;
    messages = [...messages, ...page];
    _addSentTo(page);
    notifyListeners();
    return true;
  }

  void setLoadingOlder(
    bool loading, {
    bool reachedEnd = false,
    bool failed = false,
  }) {
    loadingOlder = loading;
    olderFailed = failed;
    if (reachedEnd) this.reachedEnd = true;
    notifyListeners();
  }

  static MessageQuery _query(
    MailLocation location, {
    StoredMessage? before,
    int limit = flatPage,
  }) => switch (location) {
    InboxLocation(:final accountId) => MessageQuery.inbox(
      accountIds: _accounts(accountId),
      before: before,
      limit: limit,
    ),
    SectionLocation(:final section, :final accountId) => MessageQuery.smart(
      section,
      accountIds: _accounts(accountId),
      before: before,
      limit: limit,
    ),
    FolderLocation(:final mailboxId) => MessageQuery(
      mailboxIds: [mailboxId],
      before: before,
      limit: limit,
    ),
    PinsLocation() => MessageQuery(
      flaggedOnly: true,
      before: before,
      limit: limit,
    ),
    SearchLocation() ||
    OutboxLocation() ||
    SnoozedLocation() ||
    FollowUpsLocation() ||
    DeviceDraftsLocation() => throw StateError('not paged'),
  };

  /// Follow-ups (of [accountId], or every account) with their sent
  /// messages: those back with "No reply yet" first, most recent first,
  /// then the ones waiting, soonest due first.
  List<FollowUpRow> _followUps({
    bool returnedOnly = false,
    AccountId? accountId,
  }) {
    final reminders = FollowUpReminders(_store);
    return [
      for (final f in [
        ...reminders.returned(),
        if (!returnedOnly) ...reminders.waiting(),
      ])
        if (accountId == null || f.accountId == accountId)
          FollowUpRow(f, reminders.sentCopy(f)),
    ];
  }

  late final _changes = StoreChanges(_store);
  (int, int)? _countsStamp;
  final _counts = <AccountId?, Map<SmartSection, SectionCount>>{};
  Map<MailboxId, Map<SmartSection, SectionCount>>? _byInbox;

  /// The Smart Inbox section counts of [accountId] (or every account),
  /// counted again only when something in the store changed since. Every
  /// inbox is counted in one pass; each account's counts and the unified
  /// inbox's are added up from those.
  Map<SmartSection, SectionCount> sectionCounts({AccountId? accountId}) {
    final stamp = _changes.stamp;
    if (stamp != _countsStamp) {
      _counts.clear();
      _byInbox = null;
      _countsStamp = stamp;
    }
    return _counts[accountId] ??= () {
      final byInbox = _byInbox ??= _store.messages.sectionCountsByInbox();
      final inboxes = accountId == null
          ? byInbox.keys
          : _store.messages.inboxIds(accountIds: [accountId]);
      return MessageRepository.addSectionCounts([
        for (final id in inboxes) ?byInbox[id],
      ]);
    }();
  }

  static List<AccountId>? _accounts(AccountId? accountId) =>
      accountId == null ? null : [accountId];

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Set<SmartSection> _readCollapsed() {
    final stored = collapsedSetting.readOrNull(_store.settings);
    if (stored == null) {
      // First run: the inbox opens on what needs attention.
      return const {SmartSection.notifications, SmartSection.newsletters};
    }
    return {for (final name in stored) ?SmartSection.values.asNameMap()[name]};
  }
}

/// What the list shows, copied, to tell whether a refresh changed any of
/// it.
final class _Shown {
  _Shown(MessageListModel list)
    : location = list.location,
      sections = [
        for (final s in list.sections)
          (s.section, s.expanded, s.count.total, s.count.unread, s.messages),
      ],
      screenerWaiting = list.screenerWaiting,
      away = list.newSinceAway,
      awayShown = list.awayShown.length,
      followUps = list.followUps,
      messages = list.messages,
      searchCorrection = list.searchCorrection,
      localResults = list.localResults,
      serverSearches = list.serverSearches,
      snoozedUntil = list.snoozedUntil,
      reachedEnd = list.reachedEnd,
      loadingOlder = list.loadingOlder,
      olderFailed = list.olderFailed;

  final MailLocation location;
  final List<(SmartSection, bool, int, int, List<StoredMessage>)> sections;
  final int screenerWaiting;
  final AwayMail away;
  final int awayShown;
  final List<FollowUpRow> followUps;
  final List<StoredMessage> messages;
  final String? searchCorrection;
  final int localResults;
  final Map<AccountId, ServerSearchState> serverSearches;
  final Map<String, DateTime> snoozedUntil;
  final bool reachedEnd;
  final bool loadingOlder;
  final bool olderFailed;

  bool same(_Shown o) =>
      location == o.location &&
      screenerWaiting == o.screenerWaiting &&
      awayShown == o.awayShown &&
      searchCorrection == o.searchCorrection &&
      localResults == o.localResults &&
      reachedEnd == o.reachedEnd &&
      loadingOlder == o.loadingOlder &&
      olderFailed == o.olderFailed &&
      identical(serverSearches, o.serverSearches) &&
      mapEquals(snoozedUntil, o.snoozedUntil) &&
      _sameSections(o) &&
      _sameAway(o.away) &&
      _sameFollowUps(o.followUps) &&
      sameMessages(messages, o.messages);

  bool _sameSections(_Shown o) {
    if (sections.length != o.sections.length) return false;
    for (var i = 0; i < sections.length; i++) {
      final (s, e, t, u, m) = sections[i];
      final (os, oe, ot, ou, om) = o.sections[i];
      if (s != os || e != oe || t != ot || u != ou || !sameMessages(m, om)) {
        return false;
      }
    }
    return true;
  }

  bool _sameAway(AwayMail o) =>
      identical(away, o) ||
      (away.since == o.since &&
          away.newsletters == o.newsletters &&
          away.notifications == o.notifications &&
          sameMessages(away.messages, o.messages));

  bool _sameFollowUps(List<FollowUpRow> o) {
    if (followUps.length != o.length) return false;
    for (var i = 0; i < o.length; i++) {
      final a = followUps[i].followUp, b = o[i].followUp;
      if (a.messageId != b.messageId ||
          a.accountId != b.accountId ||
          a.due != b.due ||
          a.sentAt != b.sentAt ||
          a.subject != b.subject ||
          a.returnedAt != b.returnedAt ||
          a.notified != b.notified ||
          !listEquals(
            [for (final r in a.recipients) r.toString()],
            [for (final r in b.recipients) r.toString()],
          ) ||
          !sameMessage(followUps[i].message, o[i].message)) {
        return false;
      }
    }
    return true;
  }
}
