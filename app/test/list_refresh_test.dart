// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// After sync events the message list is read again only when they
// concern what it shows and the store changed: once per burst, a
// folder's rows off the UI isolate.

import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/inbox/state/mail_location.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import 'support/test_app.dart';

void main() {
  late TestApp app;
  late MailController controller;
  late Account alice;
  late StoredMailbox inbox;
  var notified = 0;
  var uid = 100;

  setUp(() async {
    app = await TestApp.create(readsInIsolate: true);
    alice = app.store.accounts.all().single;
    inbox = app.store.mailboxes.inbox(alice.id)!;
    controller = MailController(app.services);
    controller.goTo(FolderLocation(inbox.id, alice.id));
    notified = 0;
    controller.list.addListener(() => notified++);
  });
  tearDown(() async {
    controller.dispose();
    await app.dispose();
  });

  MailStore store() => app.store;

  void synced(AccountId accountId) =>
      controller.syncStatusController.debugEvent(
        AccountSynced(
          accountId,
          AccountSyncReport(replay: const ReplayResult(), mailboxes: const {}),
        ),
      );

  /// Past the refresh delay, and the read off the UI isolate.
  Future<void> settle() => Future<void>.delayed(
    MailController.refreshDelay + const Duration(milliseconds: 300),
  );

  void arrive(StoredMailbox box, String subject) =>
      store().messages.upsertSummaries(box.id, [
        MessageSummary(
          uid: uid++,
          receivedAt: DateTime.utc(2026, 11, 1, 9, uid % 60),
          subject: subject,
          from: const MailAddress(localPart: 'carol', domain: 'x.example'),
        ),
      ]);

  List<String?> subjects() => [
    for (final m in controller.list.messages) m.subject,
  ];

  test('new mail for another account: the list is not read', () async {
    final bob = store().accounts.add(
      NewAccount(
        email: 'bob@citusmail.test',
        username: 'bob@citusmail.test',
        imap: ServerSettings(
          host: 'mail.citusmail.test',
          port: 993,
          security: ConnectionSecurity.implicitTls,
        ),
        smtp: ServerSettings(
          host: 'mail.citusmail.test',
          port: 465,
          security: ConnectionSecurity.implicitTls,
        ),
      ),
    );
    final bobInbox = store().mailboxes
        .replaceAll(bob.id, [
          ImapMailboxInfo(
            encodedName: 'INBOX',
            delimiter: '/',
            attributes: const {},
          ),
        ])
        .single;
    final reads = controller.list.rowReads;
    arrive(bobInbox, 'For Bob');
    synced(bob.id);
    await settle();
    expect(controller.list.rowReads, reads);
    expect(notified, 0);
  });

  test('a failed sync that stored nothing: the list is not read', () async {
    final reads = controller.list.rowReads;
    controller.syncStatusController.debugEvent(
      AccountSyncFailed(
        alice.id,
        const SyncFailure(SyncFailureKind.network, 'offline'),
      ),
    );
    await settle();
    expect(controller.list.rowReads, reads);
    expect(notified, 0);
  });

  test('a burst of events: one read, with all the new mail', () async {
    final reads = controller.list.rowReads;
    for (var i = 0; i < 10; i++) {
      arrive(inbox, 'New $i');
      synced(alice.id);
    }
    await settle();
    expect(controller.list.rowReads, reads + 1);
    expect(subjects(), containsAll([for (var i = 0; i < 10; i++) 'New $i']));
    expect(notified, 1);
  });

  test('a message read and one removed: the list shows it', () async {
    final lunch = controller.list.messages.firstWhere(
      (m) => m.subject == 'Lunch?',
    );
    expect(lunch.flags.seen, isFalse);
    store().messages.updateFlags(inbox.id, [
      (
        uid: lunch.uid,
        flags: MessageFlags.fromImap([r'\Seen']),
        modSeq: null,
      ),
    ]);
    store().messages.removeUids(inbox.id, [1]);
    synced(alice.id);
    await settle();
    expect(subjects(), isNot(contains('Hello there')));
    final read = controller.list.messages.firstWhere(
      (m) => m.subject == 'Lunch?',
    );
    expect(read.flags.seen, isTrue);
    expect(notified, 1);
  });

  test('the Smart Inbox shows new mail after a sync', () async {
    controller.goTo(const InboxLocation());
    arrive(inbox, 'Arrived just now');
    synced(alice.id);
    await settle();
    expect(
      [for (final m in controller.list.visible) m.subject],
      contains('Arrived just now'),
    );
  });
}
