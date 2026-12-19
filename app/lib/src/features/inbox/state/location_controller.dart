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

  void goTo(MailLocation target) {
    _selection.clear();
    location.value = target;
    _list.show(target);
    // Views like Gmail's Starred are not synced in the background.
    if (target case FolderLocation(:final mailboxId)
        when _store.mailboxes.byId(mailboxId)?.isView ?? false) {
      unawaited(
        _worker
            .syncFolder(mailboxId)
            .then((_) {
              if (!_disposed) _refresh();
            })
            .catchError((Object _) {}),
      );
    }
  }

  /// Searches for [text], keeping the filters chosen beside the search.
  void search(String text) => _search(text.trim(), exact: false);

  /// Searches for exactly what was typed, without correcting typos.
  void searchExactly(String text) => _search(text.trim(), exact: true);

  /// Narrows the search on screen to [choices]; filters alone (nothing
  /// typed) search too.
  void filter(SearchChoices choices) {
    final at = location.value;
    final text = at is SearchLocation ? at.text : '';
    goTo(
      text.isEmpty && choices.isEmpty
          ? const InboxLocation()
          : SearchLocation(text, choices: choices),
    );
  }

  void _search(String text, {required bool exact}) {
    final at = location.value;
    final choices = at is SearchLocation ? at.choices : const SearchChoices();
    goTo(
      text.isEmpty && choices.isEmpty
          ? const InboxLocation()
          : SearchLocation(text, exact: exact, choices: choices),
    );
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
  }
}
