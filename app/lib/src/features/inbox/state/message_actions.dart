// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import '../../../core/state/notice.dart';
import '../../../core/text/numbers.dart';
import '../../../services/app_services.dart';
import '../../organise/state/folder_controller.dart';
import '../../reader/state/reader_controller.dart';
import 'location_controller.dart';
import 'message_list_model.dart';
import 'selection_controller.dart';

/// What the user does to messages: pin, read, archive, move, delete,
/// "Report spam" and "Not spam", each with Undo. Moves leave the list the
/// same way for everyone ([remove]): the selection ends and, if the open
/// message left, the next one opens.
final class MessageActions {
  MessageActions(
    this._services,
    this._list,
    this._location,
    this._selection,
    this._reader, {
    required this._refresh,
    required this._notify,
  });

  final AppServices _services;
  final MessageListModel _list;
  final LocationController _location;
  final SelectionController _selection;
  final ReaderController _reader;

  /// Re-reads the mail screen after a change.
  final VoidCallback _refresh;
  final ShowNotice _notify;

  MailStore get _store => _services.store;

  /// While an action on thousands of messages runs in steps: what it is
  /// doing and how far it got ("Moving to Trash… 2,400 of 7,080"), for a
  /// notice that updates in place; null otherwise.
  final working = ValueNotifier<String?>(null);

  MailActions get _mail => _services.actions;

  void togglePin(List<StoredMessage> messages) {
    if (messages.isEmpty) return;
    final on = !messages.every((m) => m.flags.flagged);
    _changeFlags(
      messages,
      pin: true,
      on: on,
      done: on ? 'Pinned' : 'Unpinned',
      doing: on ? 'Pinning' : 'Unpinning',
    );
  }

  void toggleRead(List<StoredMessage> messages) {
    if (messages.isEmpty) return;
    final read = !messages.every((m) => m.flags.seen);
    _changeFlags(
      messages,
      pin: false,
      on: read,
      done: read ? 'Marked as read' : 'Marked as unread',
      doing: read ? 'Marking as read' : 'Marking as unread',
    );
  }

  /// Marks all unread mail of [section] as read, however much there is.
  void markSectionRead(SmartSection section) {
    final accountId = _location.location.value.accountId;
    var query = MessageQuery(
      inboxesOnly: true,
      accountIds: accountId == null ? null : [accountId],
      section: section,
      unreadOnly: true,
      limit: 500, // The most one page holds.
    );
    final unread = <StoredMessage>[];
    List<StoredMessage> page;
    do {
      page = _store.messages.list(query);
      // Shown in "New since you were away" instead.
      unread.addAll(page.where((m) => !_list.isAway(m)));
      if (page.isNotEmpty) query = query.after(page.last);
    } while (page.length == query.limit);
    markAllRead(unread);
  }

  /// Marks [unread] as read, always with Undo ("Mark all as read"). Does
  /// nothing while some of it is still being marked (a second tap): the
  /// first tap's Undo then covers it all.
  void markAllRead(List<StoredMessage> unread) {
    if (unread.isEmpty || unread.any((m) => _marking.contains(m.id))) return;
    _changeFlags(
      unread,
      pin: false,
      on: true,
      done: 'Marked as read',
      doing: 'Marking as read',
      alwaysUndo: true,
    );
  }

  /// Pins ([pin]) or marks read, or the opposite when not [on]: at once,
  /// or in steps for more than [MailActions.stepsAbove] messages.
  void _changeFlags(
    List<StoredMessage> messages, {
    required bool pin,
    required bool on,
    required String done,
    required String doing,
    bool alwaysUndo = false,
  }) {
    if (messages.length <= MailActions.stepsAbove) {
      final receipt = pin
          ? _mail.markFlagged(messages, flagged: on)
          : _mail.markRead(messages, read: on);
      _afterFlags(receipt, done, messages.length, alwaysUndo: alwaysUndo);
      return;
    }
    _selection.clear();
    final marking = pin
        ? const <MessageId>{}
        : {for (final m in messages) m.id};
    _marking.addAll(marking);
    unawaited(() async {
      final FlagReceipt receipt;
      try {
        receipt = await _inSteps(
          doing,
          messages.length,
          (progress) => pin
              ? _mail.markFlaggedInSteps(
                  messages,
                  flagged: on,
                  progress: progress,
                )
              : _mail.markReadInSteps(messages, read: on, progress: progress),
        );
      } finally {
        _marking.removeAll(marking);
      }
      _afterFlags(receipt, done, messages.length, alwaysUndo: alwaysUndo);
    }());
  }

  /// The messages being marked read or unread in steps now.
  final _marking = <MessageId>{};

  void _afterFlags(
    FlagReceipt receipt,
    String done,
    int count, {
    bool alwaysUndo = false,
  }) {
    _syncFoldersOf(receipt);
    _selection.clear();
    _refresh();
    if (count > 1 || alwaysUndo) {
      _notify(
        '$done (${grouped(count)})',
        undo: () {
          if (count <= MailActions.stepsAbove) {
            _mail.undo(receipt);
            _refresh();
            return;
          }
          unawaited(() async {
            await _inSteps(
              'Undoing',
              receipt.changed.length,
              (progress) => _mail.undoInSteps(receipt, progress: progress),
            );
            _syncFoldersOf(receipt);
            _refresh();
          }());
        },
      );
    }
  }

  /// Sends a flag change up, syncing only the folders it touched.
  void _syncFoldersOf(FlagReceipt receipt) =>
      _services.worker.requestFolderSync(receipt.mailboxesByAccount);

  /// Runs an action in steps, saying what it does and how far it got in
  /// [working] ("[doing]… 2,400 of 7,080"). While several run (archiving
  /// one sender's mail while another's is marked read), the newest says
  /// how far it got, and [working] ends when the last one is done.
  Future<T> _inSteps<T>(
    String doing,
    int total,
    Future<T> Function(StepProgress progress) run,
  ) async {
    final step = Object();
    _stepping.add(step);
    void show(int done) {
      if (identical(_stepping.last, step)) {
        working.value = '$doing… ${grouped(done)} of ${grouped(total)}';
      }
    }

    show(0);
    try {
      return await run((done, _) => show(done));
    } finally {
      _stepping.remove(step);
      if (_stepping.isEmpty) working.value = null;
    }
  }

  /// The actions running in steps, the newest last.
  final _stepping = <Object>[];

  /// The account's Archive folder, if it has one. On Gmail, archiving
  /// means moving to All Mail (the message leaves the inbox, nothing else).
  StoredMailbox? archiveFor(StoredMessage m) => archiveFolder(m.accountId);

  /// The Archive folder of [accountId], if it has one.
  StoredMailbox? archiveFolder(AccountId accountId) => _folder((
    'archive',
    accountId,
  ), () => MailActions.archiveFolder(_store, accountId));

  bool isInTrash(StoredMessage m) =>
      _mailbox(m.mailboxId)?.specialUse == SpecialUse.trash;

  /// Whether deleting [m] removes it for good: it is in Trash, or its
  /// account has no Trash folder (the server then deletes it at once).
  bool deletesForever(StoredMessage m) =>
      isInTrash(m) ||
      _folder(
            ('trash', m.accountId),
            () => _store.mailboxes.bySpecialUse(m.accountId, SpecialUse.trash),
          ) ==
          null;

  bool isInJunk(StoredMessage m) =>
      _mailbox(m.mailboxId)?.specialUse == SpecialUse.junk;

  /// The folder [m] is in (rows ask as they are built).
  StoredMailbox? folderOf(StoredMessage m) => _mailbox(m.mailboxId);

  StoredMailbox? _mailbox(MailboxId id) =>
      _folder(id, () => _store.mailboxes.byId(id));

  /// Folders looked up while the list is built: every row asks which
  /// folder it is in and where it would be archived, so each is read
  /// once for all the rows built together, not once per row. Forgotten as
  /// soon as that work is done (the sync worker commits only between), or
  /// as soon as anything is written here.
  Map<Object, StoredMailbox?>? _folders;
  int _foldersAt = -1;

  StoredMailbox? _folder(Object key, StoredMailbox? Function() read) {
    final writes = _store.database.writeCount;
    if (writes != _foldersAt) _folders = null;
    _foldersAt = writes;
    final folders = _folders ??= () {
      scheduleMicrotask(() => _folders = null);
      return <Object, StoredMailbox?>{};
    }();
    return folders.containsKey(key) ? folders[key] : (folders[key] = read());
  }

  /// "Not spam": back to each account's inbox. Moving mail out of Spam is
  /// how Gmail and other providers learn it isn't spam.
  void notSpam(List<StoredMessage> messages) {
    final byAccount = <AccountId, List<StoredMessage>>{};
    for (final m in messages) {
      if (isInJunk(m)) byAccount.putIfAbsent(m.accountId, () => []).add(m);
    }
    final moves = <Removal>[
      for (final MapEntry(key: accountId, value: group) in byAccount.entries)
        if (_store.mailboxes.inbox(accountId) case final inbox?)
          (messages: group, target: inbox),
    ];
    if (moves.isEmpty) return;
    final count = byAccount.values.fold(0, (sum, g) => sum + g.length);
    remove(
      moves,
      count == 1
          ? 'Not spam. Moved to Inbox.'
          : 'Not spam. Moved ${grouped(count)} to Inbox.',
      doing: 'Moving to Inbox',
    );
  }

  /// Whether [m] can go to its account's Spam folder: there is one, and
  /// it isn't there yet nor the user's own mail (Sent, Drafts).
  bool canReportSpam(StoredMessage m) =>
      switch (_mailbox(m.mailboxId)?.specialUse) {
        SpecialUse.junk || SpecialUse.sent || SpecialUse.drafts => false,
        _ => _junkFolder(m.accountId) != null,
      };

  StoredMailbox? _junkFolder(AccountId accountId) => _folder((
    'junk',
    accountId,
  ), () => _store.mailboxes.bySpecialUse(accountId, SpecialUse.junk));

  /// "Report spam": to each account's own Spam folder, which is how the
  /// provider learns it is spam. Nothing goes to anyone else.
  void reportSpam(List<StoredMessage> messages) {
    final byAccount = <AccountId, List<StoredMessage>>{};
    for (final m in messages) {
      if (canReportSpam(m)) byAccount.putIfAbsent(m.accountId, () => []).add(m);
    }
    if (byAccount.isEmpty) return;
    final count = byAccount.values.fold(0, (sum, g) => sum + g.length);
    final stayed = messages.length - count;
    final moved = count == 1 && stayed == 0
        ? 'Moved to Spam'
        : 'Moved ${grouped(count)} to Spam';
    remove(
      [
        for (final MapEntry(key: accountId, value: group) in byAccount.entries)
          (messages: group, target: _junkFolder(accountId)!),
      ],
      stayed == 0 ? moved : '$moved. ${grouped(stayed)} stayed.',
      doing: 'Moving to Spam',
    );
  }

  /// Archives per account; says how many stayed for lack of a folder.
  /// [done] words the notice for the number archived.
  void archive(
    List<StoredMessage> messages, {
    String Function(int archived)? done,
  }) {
    if (messages.isEmpty) return;
    final byAccount = <AccountId, List<StoredMessage>>{};
    final noArchive = <StoredMessage>[];
    var alreadyArchived = 0;
    for (final m in messages) {
      final archive = archiveFor(m);
      if (archive == null) {
        noArchive.add(m);
      } else if (archive.id == m.mailboxId) {
        alreadyArchived++;
      } else {
        byAccount.putIfAbsent(m.accountId, () => []).add(m);
      }
    }
    final oneWithout = noArchive.map((m) => m.accountId).toSet().length == 1;
    final stayed = switch (noArchive.length) {
      0 => '',
      1 => '1 stayed: its account has no Archive folder.',
      final n when oneWithout =>
        '${grouped(n)} stayed: their account has no Archive folder.',
      final n => '${grouped(n)} stayed: their accounts have no Archive folder.',
    };
    if (byAccount.isEmpty) {
      _notify(switch ((alreadyArchived, noArchive.length)) {
        (0, _) =>
          'There is no Archive folder for '
              '${oneWithout ? 'this account' : 'these accounts'}.',
        (_, 0) => 'Already in Archive.',
        (final n, _) => '${grouped(n)} already in Archive. $stayed',
      });
      return;
    }
    final count = byAccount.values.fold(0, (sum, g) => sum + g.length);
    final archived =
        done?.call(count) ??
        (count == 1 && noArchive.isEmpty
            ? 'Archived'
            : 'Archived ${grouped(count)}');
    remove(
      [
        for (final MapEntry(key: accountId, value: group) in byAccount.entries)
          (messages: group, target: archiveFolder(accountId)!),
      ],
      stayed.isEmpty ? archived : '$archived. $stayed',
      doing: 'Archiving',
    );
  }

  void moveTo(List<StoredMessage> messages, StoredMailbox target) => remove(
    [(messages: messages, target: target)],
    'Moved to ${_folderName(target)}',
    doing: 'Moving to ${_folderName(target)}',
  );

  /// Moves to Trash (or deletes for good when already in Trash, or the
  /// account has none; the caller confirms that).
  void delete(List<StoredMessage> messages) {
    final forever = messages.where(deletesForever).length;
    final toTrash = messages.length - forever;
    remove(
      [(messages: messages, target: null)],
      switch ((toTrash, forever)) {
        (0, _) => 'Deleted',
        (1, 0) => 'Moved to Trash',
        (_, 0) => 'Moved ${grouped(toTrash)} to Trash',
        _ =>
          'Moved ${grouped(toTrash)} to Trash, '
              'deleted ${grouped(forever)} forever',
      },
      doing: forever == 0 ? 'Moving to Trash' : 'Deleting',
    );
  }

  /// Moves to Trash what can go there; says how many stayed because they
  /// would be deleted for good.
  void moveToTrash(List<StoredMessage> messages) {
    final toTrash = messages.where((m) => !deletesForever(m)).toList();
    final stayed = messages.length - toTrash.length;
    if (toTrash.isEmpty) return explainDeleteForever(messages);
    if (stayed == 0) return delete(toTrash);
    remove(
      [(messages: toTrash, target: null)],
      'Moved ${grouped(toTrash.length)} to Trash. ${grouped(stayed)} stayed: '
      '${stayed == 1 ? 'it' : 'they'} would be deleted forever.',
      doing: 'Moving to Trash',
    );
  }

  /// Swipes and keys never delete for good: says which button does.
  /// [toOpen]: the button shows once the message is open.
  void explainDeleteForever(
    List<StoredMessage> messages, {
    bool toOpen = false,
  }) {
    final total = messages.length;
    final forever = messages.where(deletesForever).length;
    _notify(
      toOpen
          ? 'To delete it forever, open it and choose Delete forever.'
          : forever < total
          ? '${grouped(forever)} of these ${grouped(total)} messages would be '
                'deleted forever. To delete them all, use the Delete button.'
          : 'To delete ${total == 1 ? 'it' : 'them'} forever, use the '
                'Delete forever button.',
    );
  }

  /// "Always move mail from this sender here", then moves this message.
  void moveAlways(StoredMessage message, StoredMailbox target) {
    final from = message.from?.address;
    if (from != null && FolderController.canHaveRules(target)) {
      try {
        _store.folderRules.add(
          accountId: target.accountId,
          mailboxId: target.id,
          field: RuleField.fromAddress,
          value: from,
        );
      } on ArgumentError {
        // An address a rule can't hold: just move this one.
      }
    }
    moveTo([message], target);
  }

  /// Removes messages from the list with [removals] (moves, or deletes
  /// where the target is null), opens the next message if the open one
  /// left, and offers Undo for a few seconds ([alsoUndo] reverses
  /// anything else the action did). More than [MailActions.stepsAbove]
  /// messages go in steps, saying how far they got ([doing], in
  /// [working]), so the app keeps drawing; Undo then goes in steps too.
  void remove(
    List<Removal> removals,
    String done, {
    VoidCallback? alsoUndo,
    String doing = 'Moving',
  }) {
    final open = _reader.selected;
    final visible = _list.visible;
    final total = removals.fold(0, (sum, r) => sum + r.messages.length);
    if (total <= MailActions.stepsAbove) {
      final receipts = [
        for (final r in removals)
          switch (r.target) {
            final target? => _mail.move(r.messages, target),
            null => _mail.delete(r.messages),
          },
      ];
      _afterRemoval(receipts, open, visible, done, alsoUndo, inSteps: false);
      return;
    }
    _selection.clear();
    unawaited(() async {
      final receipts = await _inSteps(
        doing,
        total,
        (progress) => _mail.removeInSteps(removals, progress: progress),
      );
      _afterRemoval(receipts, open, visible, done, alsoUndo, inSteps: true);
    }());
  }

  void _afterRemoval(
    List<RemovalReceipt> receipts,
    StoredMessage? open,
    List<StoredMessage> visible,
    String done,
    VoidCallback? alsoUndo, {
    required bool inSteps,
  }) {
    final removedIds = {
      for (final r in receipts)
        for (final row in r.snapshot.messages) MessageId(row['id']! as int),
    };
    for (final receipt in receipts) {
      _services.worker.syncFoldersAt(
        receipt.mailboxesByAccount,
        receipt.undoUntil,
      );
    }
    _selection.clear();
    leaveList(open, visible, removedIds);
    void undone(bool all) {
      _refresh();
      if (!all) _notify('Too late to undo: the change reached the server.');
    }

    _notify(
      done,
      undo: () {
        alsoUndo?.call();
        if (!inSteps) return undone(receipts.every(_mail.undo));
        unawaited(() async {
          var all = true;
          final count = receipts.fold(
            0,
            (sum, r) => sum + r.snapshot.messages.length,
          );
          await _inSteps('Putting back', count, (progress) async {
            var before = 0;
            for (final r in receipts) {
              final back = await _mail.undoInSteps(
                r,
                progress: (d, _) => progress(before + d, count),
              );
              if (!back) all = false;
              before += r.snapshot.messages.length;
            }
          });
          undone(all);
        }());
      },
    );
  }

  /// After [removedIds] left the list: refreshes, and if [open] was one
  /// of them, opens the next message (or the one before). [visible] is
  /// the list as it was before.
  void leaveList(
    StoredMessage? open,
    List<StoredMessage> visible,
    Set<MessageId> removedIds,
  ) {
    StoredMessage? next;
    if (open != null && removedIds.contains(open.id)) {
      final index = visible.indexWhere((m) => m.id == open.id);
      next = [
        ...visible.skip(index + 1),
        ...visible.take(index < 0 ? 0 : index).toList().reversed,
      ].where((m) => !removedIds.contains(m.id)).firstOrNull;
      _reader.close();
    }
    _refresh();
    if (next != null) unawaited(_reader.open(next));
  }

  static String _folderName(StoredMailbox m) =>
      m.isInbox ? 'Inbox' : m.name.split(m.delimiter ?? '/').last;
}
