// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

part of 'mailbox_synchronizer.dart';

/// How a folder was synchronised.
enum SyncMethod {
  /// First sync, or after the server reset the folder (UIDVALIDITY).
  full,

  /// QRESYNC (RFC 7162): removals and changes come with SELECT.
  qresync,

  /// CONDSTORE: changed flags by mod-sequence, removals by UID search.
  condstore,

  /// Plain IMAP: all flags in the cached range, removals by UID search.
  plain,

  /// Not opened: the folder's counters on the server (LIST-STATUS) showed
  /// nothing changed since the last sync.
  unchanged,
}

/// What a folder sync changed.
final class MailboxSyncResult {
  const MailboxSyncResult({
    required this.method,
    this.added = 0,
    this.updated = 0,
    this.removed = 0,
    this.wasReset = false,
    this.backfilled = 0,
    this.removedMessageIds = const [],
  });

  final SyncMethod method;

  /// New messages.
  final int added;

  /// Older messages downloaded to reach back to [KeepMail]'s date.
  final int backfilled;
  final int updated;
  final int removed;

  /// The server's UIDVALIDITY changed and the cache was rebuilt.
  final bool wasReset;

  /// Message-IDs of the [removed] messages that had one (up to
  /// [MailboxSynchronizer.maxNotedRemovals]).
  final List<String> removedMessageIds;

  bool get hasChanges => added + updated + removed + backfilled > 0 || wasReset;

  MailboxSyncResult _reset() => MailboxSyncResult(
    method: method,
    added: added,
    updated: updated,
    removed: removed,
    wasReset: true,
    backfilled: backfilled,
    removedMessageIds: removedMessageIds,
  );

  @override
  String toString() =>
      'MailboxSyncResult(${method.name}, +$added ~$updated -$removed'
      '${backfilled > 0 ? ' <$backfilled' : ''}${wasReset ? ', reset' : ''})';
}
