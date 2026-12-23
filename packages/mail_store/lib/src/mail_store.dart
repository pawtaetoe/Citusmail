// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';

import 'database/database_key.dart';
import 'database/mail_database.dart';
import 'model/outbox.dart';
import 'repository/account_repository.dart';
import 'repository/app_data_sync_repository.dart';
import 'repository/block_repository.dart';
import 'repository/draft_repository.dart';
import 'repository/folder_rule_repository.dart';
import 'repository/image_sender_repository.dart';
import 'repository/mailbox_repository.dart';
import 'repository/message_repository.dart';
import 'repository/outbox_repository.dart';
import 'repository/receipt_repository.dart';
import 'repository/screener_repository.dart';
import 'repository/search_words_repository.dart';
import 'repository/settings_repository.dart';
import 'repository/sign_off_repository.dart';
import 'repository/snooze_repository.dart';
import 'repository/unsubscribe_repository.dart';
import 'repository/vector_repository.dart';

/// The app's local mail storage: one encrypted database with a repository
/// per kind of data.
final class MailStore {
  MailStore._(this.database)
    : accounts = AccountRepository(database),
      mailboxes = MailboxRepository(database),
      messages = MessageRepository(database),
      outbox = OutboxRepository(database),
      settings = SettingsRepository(database),
      drafts = DraftRepository(database),
      folderRules = FolderRuleRepository(database),
      unsubscriptions = UnsubscribeRepository(database),
      blocks = BlockRepository(database),
      imageSenders = ImageSenderRepository(database),
      appDataSync = AppDataSyncRepository(database),
      receipts = ReceiptRepository(database),
      screener = ScreenerRepository(database),
      snoozes = SnoozeRepository(database),
      signOffs = SignOffRepository(database),
      searchWords = SearchWordsRepository(database),
      vectors = VectorRepository(database);

  /// Opens (or creates) the store at [path], encrypted with [key].
  /// See [MailDatabase.open] for the errors it can raise.
  static MailStore open(String path, DatabaseKey key) =>
      MailStore._(MailDatabase.open(path, key));

  final MailDatabase database;
  final AccountRepository accounts;
  final MailboxRepository mailboxes;
  final MessageRepository messages;
  final OutboxRepository outbox;
  final SettingsRepository settings;
  final DraftRepository drafts;
  final FolderRuleRepository folderRules;
  final UnsubscribeRepository unsubscriptions;
  final BlockRepository blocks;
  final ImageSenderRepository imageSenders;
  final AppDataSyncRepository appDataSync;
  final ReceiptRepository receipts;
  final ScreenerRepository screener;
  final SnoozeRepository snoozes;
  final SignOffRepository signOffs;

  /// The words search corrects typos against.
  final SearchWordsRepository searchWords;

  /// What each email is about, as on-device embedding vectors, and those
  /// the user's corrections keep.
  final VectorRepository vectors;

  /// The folders the queued changes [entryIds] touch on the server, per
  /// account: all a sync after them needs to look at. A delete also
  /// touches the account's Trash, where the message goes. Every queued
  /// change's account is named, if only with no folders (a send with no
  /// Sent folder), so a sync after it still sends the queue.
  Map<AccountId, Set<MailboxId>> foldersOfQueued(Iterable<int> entryIds) {
    final folders = <AccountId, Set<MailboxId>>{};
    for (final entry in outbox.byIds(entryIds)) {
      final trash = entry.action is DeleteAction
          ? mailboxes.bySpecialUse(entry.accountId, SpecialUse.trash)?.id
          : null;
      final ids = switch (entry.action) {
        MoveAction(:final mailboxId, :final targetMailboxId) => [
          mailboxId,
          targetMailboxId,
        ],
        UidAction(:final mailboxId) => [mailboxId, ?trash],
        AppendAction(:final mailboxId) ||
        RemoveDraftAction(:final mailboxId) => [mailboxId],
        SendAction(:final sentMailboxId, :final replaces) => [
          ?sentMailboxId,
          ?replaces?.mailboxId,
        ],
      };
      (folders[entry.accountId] ??= {}).addAll(ids);
    }
    return folders;
  }

  /// Runs [action] atomically across repositories.
  T transaction<T>(T Function() action) => database.transaction(action);

  void close() => database.close();
}
