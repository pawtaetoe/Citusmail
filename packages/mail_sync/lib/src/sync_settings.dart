// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// Tuning for message sync.
final class SyncSettings {
  const SyncSettings({
    this.initialWindow = 500,
    this.fetchBatch = 100,
    this.checkBatch = 1000,
    this.backfillBatch = 500,
    this.connections = 3,
    this.writeBatch = 25,
  });

  /// Newest messages downloaded on a folder's first sync. Older ones
  /// follow on later syncs, [backfillBatch] at a time, back to what
  /// [KeepMail] says; and on demand with [MailboxSynchronizer.fetchOlder].
  final int initialWindow;

  /// Messages per FETCH of summaries. Between two, the sync hands its
  /// connection to the user's work waiting for one ([SyncLease]), so it
  /// waits for one FETCH at most.
  final int fetchBatch;

  /// Stored messages whose flags (without change tracking) or presence on
  /// the server are compared per command, the user's work going first
  /// between two as between FETCHes.
  final int checkBatch;

  /// Summaries in the first stored transaction. Later ones are sized by
  /// time ([WriteSteps]): while the sync writes, a write from the screen
  /// (marking read, archiving) waits for one short transaction at most,
  /// on any device.
  final int writeBatch;

  /// Older messages downloaded per folder per sync, until the folder
  /// reaches back to [KeepMail]'s date.
  final int backfillBatch;

  /// Connections per account during a sync: folders are synced side by
  /// side, the inbox first. Servers allow a handful per account (Gmail
  /// 15, Outlook about 16, shared by all devices), so the extra ones are
  /// opened only while the account's `ConnectionBudget` has room (IDLE
  /// and opening messages count in it too).
  final int connections;
}
