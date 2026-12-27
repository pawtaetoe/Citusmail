// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_compose/mail_compose.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_unsubscribe/mail_unsubscribe.dart';

import '../../../core/state/notice.dart';
import '../../../services/app_services.dart';
import '../../inbox/state/message_actions.dart';
import '../../reader/state/reader_controller.dart';
import '../../reader/state/reader_state.dart';
import 'queued_unsubscribes.dart';

/// Unsubscribing from the open message's list (one click, an email or a
/// web page), remembering it, and archiving the list's earlier mail.
final class UnsubscribeController {
  UnsubscribeController(
    this._services,
    this._reader,
    this._actions, {
    required this._notify,
    bool Function()? offline,
    this.onQueueChanged,
    DateTime Function()? now,
  }) : _offline = offline ?? _never,
       _now = now ?? DateTime.now;

  /// The one-click requests waiting for a connection changed (the
  /// "Offline" line counts them).
  final void Function()? onQueueChanged;

  final AppServices _services;
  final ReaderController _reader;
  final MessageActions _actions;
  final ShowNotice _notify;

  /// Whether no account can connect now: a one-click request then waits
  /// for the connection ([sendQueued]).
  final bool Function() _offline;
  final DateTime Function() _now;

  static bool _never() => false;

  MailStore get _store => _services.store;

  late final QueuedUnsubscribes _queued = QueuedUnsubscribes(_store);

  /// Whether a one-click unsubscription from [r]'s list waits for a
  /// connection.
  bool waitsForConnection(ReaderReady r) =>
      switch (ReaderController.listKey(r.message)) {
        final key? => _queued.waits(r.message.accountId, key),
        null => false,
      };

  /// Inbox mail from the same list as [r] (to offer archiving it).
  List<StoredMessage> sameList(ReaderReady r) => _store.messages.inboxFromList(
    r.message.accountId,
    listId: r.message.listId,
    fromAddress: r.message.listId == null ? r.message.from?.address : null,
  );

  /// Unsubscribes with [method]. One-click requests go out now, or,
  /// offline, once back online ([sendQueued]); an email goes through the
  /// outbox (so it also works offline). For a web page the caller opens
  /// it and then calls this to remember it. Returns null on success, or
  /// why it failed.
  Future<String?> unsubscribe(
    ReaderReady r,
    UnsubscribeMethod method, {
    bool archiveList = false,
  }) async {
    if (method case OneClickMethod(:final url)) {
      switch (await _services.oneClick.unsubscribe(url)) {
        case OneClickDone():
          break;
        // Offline: the same request waits for a connection.
        case OneClickFailed(unreachable: true) when _offline():
          return _queue(r, url, archiveList: archiveList);
        case OneClickFailed(:final reason):
          return reason;
      }
    }
    final problem = switch (method) {
      OneClickMethod() => null,
      EmailMethod(:final request) => _unsubscribeEmail(r, request),
      WebPageMethod() => null,
    };
    if (problem != null) return problem;
    final kind = switch (method) {
      OneClickMethod() => UnsubscribeKind.oneClick,
      EmailMethod() => UnsubscribeKind.email,
      WebPageMethod() => UnsubscribeKind.webPage,
    };
    final key = ReaderController.listKey(r.message);
    if (key != null) {
      final record = _store.unsubscriptions.record(
        accountId: r.message.accountId,
        listKey: key,
        listName: r.unsubscribe.listName,
        kind: kind,
      );
      // The one-click request may have outlived the screen: the
      // unsubscription is kept, but there is nothing left to show it on.
      if (_reader.disposed) return null;
      final reader = _reader.reader;
      if (reader.value case final ReaderReady open
          when open.message.id == r.message.id) {
        reader.value = open.copyWith(unsubscribed: record);
      }
    }
    if (_reader.disposed) return null;
    final name = r.unsubscribe.listName;
    final done = switch (kind) {
      UnsubscribeKind.webPage => 'Opened the unsubscribe page for $name',
      UnsubscribeKind.email => 'Unsubscribe email to $name is on its way',
      UnsubscribeKind.oneClick => 'Unsubscribed from $name',
    };
    _archiveOrNotify(r, done, archiveList: archiveList);
    return null;
  }

  /// Says [done]; with [archiveList], also archives the list's earlier mail.
  void _archiveOrNotify(
    ReaderReady r,
    String done, {
    required bool archiveList,
  }) {
    final earlier = archiveList ? sameList(r) : const <StoredMessage>[];
    if (earlier.isNotEmpty) {
      _actions.archive(
        earlier,
        done: (archived) => '$done. Archived $archived.',
      );
    } else {
      _notify(done);
    }
  }

  /// Offline: the one-click request waits for a connection; the list's
  /// earlier mail is archived now (that waits in the outbox). Null when
  /// queued, else why it can't be.
  String? _queue(ReaderReady r, Uri url, {required bool archiveList}) {
    final key = ReaderController.listKey(r.message);
    if (key == null) {
      return 'Unsubscribing needs a connection. Try again once you\'re '
          'online.';
    }
    final name = r.unsubscribe.listName;
    _queued.add(
      QueuedUnsubscribe(
        url: url,
        accountId: r.message.accountId,
        listKey: key,
        listName: name,
        at: _now(),
      ),
    );
    onQueueChanged?.call();
    // The open message says it waits.
    if (!_reader.disposed) _reader.refreshOpen();
    final done =
        'You\'re offline: you\'ll be unsubscribed from $name once '
        'you\'re back online';
    _archiveOrNotify(r, done, archiveList: archiveList);
    return null;
  }

  /// Back online: sends the one-click requests that waited, and says how
  /// each went. One that still can't reach its list's server waits for
  /// the next time, for [QueuedUnsubscribes.keepFor] at most.
  Future<void> sendQueued() async {
    for (final q in _queued.all) {
      if (_offline()) return;
      final result = await _services.oneClick.unsubscribe(q.url);
      switch (result) {
        case OneClickDone():
          _queued.remove(q);
          onQueueChanged?.call();
          _store.unsubscriptions.record(
            accountId: q.accountId,
            listKey: q.listKey,
            listName: q.listName,
            kind: UnsubscribeKind.oneClick,
          );
          if (_reader.disposed) return;
          if (_reader.reader.value case final ReaderReady open
              when open.message.accountId == q.accountId &&
                  ReaderController.listKey(open.message) == q.listKey) {
            _reader.reader.value = open.copyWith(
              unsubscribed: _reader.unsubscriptionFor(open.message),
            );
          }
          _notify('Unsubscribed from ${q.listName}');
        case OneClickFailed(:final reason, :final unreachable):
          if (unreachable &&
              _now().difference(q.at) < QueuedUnsubscribes.keepFor) {
            continue;
          }
          _queued.remove(q);
          onQueueChanged?.call();
          if (!_reader.disposed) {
            _notify('Couldn\'t unsubscribe from ${q.listName}: $reason');
          }
      }
    }
  }

  /// Queues the email; null on success, or why it can't be sent.
  String? _unsubscribeEmail(ReaderReady r, MailtoRequest request) {
    final at = request.address.lastIndexOf('@');
    try {
      final pending = _services.sender.send(
        Draft(
          accountId: r.message.accountId,
          to: [
            MailAddress(
              localPart: request.address.substring(0, at),
              domain: request.address.substring(at + 1),
            ),
          ],
          subject: request.sentSubject,
          body: request.sentBody,
        ),
      );
      _services.worker.syncFoldersAt(
        pending.mailboxesByAccount,
        pending.undoUntil,
      );
      return null;
    } on ComposeException {
      return 'Couldn\'t write the unsubscribe email: its address isn\'t usable.';
    }
  }
}
