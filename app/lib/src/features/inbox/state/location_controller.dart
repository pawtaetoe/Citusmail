// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import 'mail_location.dart';
import 'message_list_model.dart';
import 'selection_controller.dart';

/// How the sync of a view folder (Gmail's Starred, Important), started
/// when it was opened, stands.
enum ViewLoad {
  /// Not a view folder, or its sync finished.
  idle,

  /// Syncing: an empty list may just be mail on its way.
  loading,

  /// The sync failed: an empty list is not known to be empty.
  failed,
}

/// Where the user is (the inbox, a section, a folder, a search), and
/// showing more of that list: stored mail first, then older mail from the
/// server.
final class LocationController {
  LocationController(
    this._store,
    this._worker,
    this._list,
    this._selection, {
    required this._refresh,
  });

  final MailStore _store;
  final SyncWorker _worker;
  final MessageListModel _list;
  final SelectionController _selection;

  /// Re-reads the mail screen (after a view folder synced).
  final VoidCallback _refresh;
  bool _disposed = false;

  final location = ValueNotifier<MailLocation>(const InboxLocation());

  /// The sync of the view folder on screen.
  final viewLoad = ValueNotifier<ViewLoad>(ViewLoad.idle);

  /// Counts view syncs started: only the latest one's outcome shows.
  int _viewSyncs = 0;

  MailLocation _searchedFrom = const InboxLocation();

  /// Where the search on screen began; the Inbox if that folder is gone.
  MailLocation get searchedFrom => switch (_searchedFrom) {
    FolderLocation(:final mailboxId)
        when _store.mailboxes.byId(mailboxId) == null =>
      const InboxLocation(),
    final at => at,
  };

  void goTo(MailLocation target) {
    final from = location.value;
    if (target is SearchLocation && from is! SearchLocation) {
      _searchedFrom = from;
    }
    _selection.clear();
    location.value = target;
    _list.show(target);
    _viewSyncs++;
    viewLoad.value = ViewLoad.idle;
    _syncView();
  }

  /// Syncs the view folder on screen again, after its sync failed.
  void retryView() => _syncView();

  /// Views like Gmail's Starred are not synced in the background, only
  /// when opened.
  void _syncView() {
    final at = location.value;
    if (at is! FolderLocation) return;
    final mailbox = _store.mailboxes.byId(at.mailboxId);
    if (mailbox == null || !mailbox.isView) return;
    // The engine reports a failed sync as an event, not by throwing: a
    // sync that worked saved the folder's sync time.
    final before = mailbox.syncState.lastSyncAt;
    final started = ++_viewSyncs;
    viewLoad.value = ViewLoad.loading;
    unawaited(() async {
      var synced = false;
      try {
        await _worker.syncFolder(at.mailboxId);
        final after = _store.mailboxes.byId(at.mailboxId)?.syncState;
        synced = after?.lastSyncAt != null && after?.lastSyncAt != before;
      } on Object {
        // Offline or the worker is gone: the folder says so.
      }
      if (_disposed || started != _viewSyncs) return;
      viewLoad.value = synced ? ViewLoad.idle : ViewLoad.failed;
      if (synced) _refresh();
    }());
  }

  /// Searches for [text], keeping the filters chosen beside the search.
  void search(String text) => _search(text.trim(), exact: false);

  /// Searches for exactly what was typed, without correcting typos.
  void searchExactly(String text) => _search(text.trim(), exact: true);

  /// Searches [text] narrowed to [choices]; filters alone search too.
  void filter(SearchChoices choices, {required String text}) =>
      _show(SearchLocation(text, choices: choices));

  void _search(String text, {required bool exact}) {
    final at = location.value;
    final choices = at is SearchLocation ? at.choices : const SearchChoices();
    _show(SearchLocation(text, exact: exact, choices: choices));
  }

  /// Nothing to search for ends the search, or leaves the list as it is.
  void _show(SearchLocation search) {
    if (search.text.isNotEmpty || !search.choices.isEmpty) return goTo(search);
    clearSearch();
  }

  /// Back to where the search began.
  void clearSearch() {
    if (location.value is SearchLocation) goTo(searchedFrom);
  }

  /// Searches all of [accountId]'s mail on its server for the search on
  /// screen; what it finds joins the results (stored, so it opens and pins
  /// like any other). Offline, the results from the device stay, and the
  /// list says so.
  Future<void> searchOnServer(AccountId accountId) async {
    final at = location.value;
    if (at is! SearchLocation) return;
    if (_list.serverSearches[accountId]?.status ==
        ServerSearchStatus.searching) {
      return;
    }
    _list.serverSearchStarted(accountId);
    try {
      final found = await _worker.searchServer(
        accountId,
        at.text,
        filters: at.choices.filtersAt(DateTime.now()),
      );
      if (_disposed || location.value != at) return;
      _list.serverSearchFinished(accountId, found);
    } on SyncWorkerException catch (e) {
      if (_disposed || location.value != at) return;
      _list.serverSearchFailed(
        accountId,
        offline: e.failure.kind == SyncFailureKind.network,
      );
    }
  }

  /// Shows more of a flat list: stored messages first, then older mail
  /// from the server.
  Future<void> loadMore() async {
    if (_list.loadMoreStored() || _list.loadingOlder || _list.reachedEnd) {
      return;
    }
    final folders = _foldersToExtend(location.value);
    if (folders.isEmpty) {
      _list.setLoadingOlder(false, reachedEnd: true);
      return;
    }
    final at = location.value;
    _list.setLoadingOlder(true);
    var added = 0;
    var failed = false;
    try {
      for (final mailboxId in folders) {
        added += await _worker.fetchOlder(mailboxId);
      }
    } on Object catch (error, stack) {
      // Not the end: the footer offers to try again.
      failed = true;
      // Offline is expected; anything else is a bug worth reporting.
      if (error is! SyncWorkerException) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'citusmail',
            context: ErrorDescription('while loading older mail'),
          ),
        );
      }
    }
    // Moved on meanwhile: the list shows another place, with its own end.
    if (_disposed || location.value != at) return;
    _list.setLoadingOlder(
      false,
      reachedEnd: !failed && added == 0,
      failed: failed,
    );
    _list.loadMoreStored();
  }

  List<MailboxId> _foldersToExtend(MailLocation at) => switch (at) {
    FolderLocation(:final mailboxId) => [mailboxId],
    InboxLocation(:final accountId) ||
    SectionLocation(:final accountId) => _store.messages.inboxIds(
      accountIds: accountId == null ? null : [accountId],
    ),
    _ => const [],
  };

  void dispose() {
    _disposed = true;
    location.dispose();
    viewLoad.dispose();
  }
}
