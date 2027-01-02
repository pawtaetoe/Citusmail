// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Pin, read, archive, move and delete with Undo, and the user's folders,
// on their own: the actions and folder controllers without the mail
// screen.

import 'package:citusmail/src/core/text/numbers.dart';
import 'package:citusmail/src/features/inbox/state/mail_location.dart';
import 'package:citusmail/src/features/organise/state/folder_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import 'support/controllers.dart';
import 'support/second_account.dart';
import 'support/test_app.dart';

void main() {
  late TestApp app;
  late Controllers c;
  setUp(() async {
    app = await TestApp.create();
    c = Controllers(app);
  });
  tearDown(() {
    c.dispose();
    return app.dispose();
  });

  bool inInbox(String subject) => c.store.messages
      .list(MessageQuery(mailboxIds: [c.box('INBOX').id]))
      .any((m) => m.subject == subject);

  group('MessageActions', () {
    test('one pinned quietly; several with Undo', () {
      c.actions.togglePin([c.message('Lunch?')]);
      expect(c.message('Lunch?').flags.flagged, isTrue);
      expect(c.notices, isEmpty);

      final two = [c.message('Lunch?'), c.message('Weekly deals')];
      c.actions.togglePin(two);
      expect(c.message('Weekly deals').flags.flagged, isTrue);
      expect(c.lastNotice, 'Pinned (2)');
      c.undoLast();
      expect(c.message('Weekly deals').flags.flagged, isFalse);
    });

    test('read and unread; the selection ends', () {
      final lunch = c.message('Lunch?');
      c.selection.toggle(lunch);
      c.actions.toggleRead([lunch]);
      expect(c.message('Lunch?').flags.seen, isTrue);
      expect(c.selection.selection.value, isEmpty);
      c.actions.toggleRead([c.message('Lunch?')]);
      expect(c.message('Lunch?').flags.seen, isFalse);
    });

    test('mark all read always offers Undo', () {
      c.actions.markAllRead([c.message('Lunch?')]);
      expect(c.lastNotice, 'Marked as read (1)');
      c.undoLast();
      expect(c.message('Lunch?').flags.seen, isFalse);
      c.actions.markAllRead(const []);
      expect(c.notices, hasLength(1), reason: 'nothing to mark');
    });

    test('archive with Undo', () {
      final lunch = c.message('Lunch?');
      expect(c.actions.archiveFor(lunch)?.encodedName, 'Archive');
      c.actions.archive([lunch]);
      expect(c.lastNotice, 'Archived');
      expect(inInbox('Lunch?'), isFalse);
      c.undoLast();
      expect(inInbox('Lunch?'), isTrue);
    });

    test('archiving mail already in Archive says so', () {
      c.store.messages.upsertSummaries(c.box('Archive').id, [
        MessageSummary(
          uid: 8,
          receivedAt: DateTime.utc(2026, 10, 21),
          subject: 'Filed away',
          from: const MailAddress(localPart: 'erin', domain: 'x.example'),
        ),
      ]);
      final filed = c.message('Filed away');
      expect(filed.mailboxId, c.actions.archiveFor(filed)!.id);
      c.actions.archive([filed]);
      expect(c.lastNotice, 'Already in Archive.');
      expect(c.store.messages.byId(filed.id), isNotNull);
    });

    test('archiving nothing says nothing', () {
      c.actions.archive(const []);
      expect(c.notices, isEmpty);
    });

    group('archiving mail of an account with no Archive folder', () {
      late StoredMessage lunch;
      late StoredMessage deals;
      setUp(() {
        lunch = c.message('Lunch?');
        deals = c.message('Weekly deals');
      });

      bool stored(StoredMessage m) => c.store.messages.byId(m.id) != null;

      test('one stays: the notice says so; Undo brings back the other', () {
        final bobs = addSecondAccount(app.store, subjects: ['Choir']);
        c.actions.archive([lunch, ...bobs]);
        expect(
          c.lastNotice,
          'Archived 1. 1 stayed: its account has no Archive folder.',
        );
        expect(stored(lunch), isFalse);
        expect(stored(bobs.single), isTrue);
        c.undoLast();
        expect(
          c.store.messages
              .list(const MessageQuery.inbox())
              .map((m) => m.subject),
          containsAll(['Lunch?', 'Choir']),
        );
      });

      test('a caller\'s own notice counts only what was archived', () {
        final bobs = addSecondAccount(app.store, subjects: ['Choir']);
        c.actions.archive([
          lunch,
          deals,
          ...bobs,
        ], done: (archived) => 'Archived $archived emails from Shop');
        expect(
          c.lastNotice,
          'Archived 2 emails from Shop. '
          '1 stayed: its account has no Archive folder.',
        );
      });

      test('several stay, of one account', () {
        final bobs = addSecondAccount(app.store, subjects: ['Choir', 'Tea']);
        c.actions.archive([lunch, deals, ...bobs]);
        expect(
          c.lastNotice,
          'Archived 2. 2 stayed: their account has no Archive folder.',
        );
      });

      test('several stay, of several accounts', () {
        final bobs = addSecondAccount(app.store, subjects: ['Choir']);
        final cleos = addSecondAccount(
          app.store,
          email: 'cleo@citusmail.test',
          subjects: ['Tea'],
        );
        c.actions.archive([lunch, ...bobs, ...cleos]);
        expect(
          c.lastNotice,
          'Archived 1. 2 stayed: their accounts have no Archive folder.',
        );
      });

      test('all stay: one account, then two', () {
        final bobs = addSecondAccount(app.store, subjects: ['Choir']);
        final cleos = addSecondAccount(
          app.store,
          email: 'cleo@citusmail.test',
          subjects: ['Tea'],
        );
        c.actions.archive(bobs);
        expect(c.lastNotice, 'There is no Archive folder for this account.');
        c.actions.archive([...bobs, ...cleos]);
        expect(c.lastNotice, 'There is no Archive folder for these accounts.');
        expect([...bobs, ...cleos].every(stored), isTrue);
      });

      test('one is in Archive already, one stays', () {
        c.store.messages.upsertSummaries(c.box('Archive').id, [
          MessageSummary(
            uid: 8,
            receivedAt: DateTime.utc(2026, 10, 21),
            subject: 'Filed away',
            from: const MailAddress(localPart: 'erin', domain: 'x.example'),
          ),
        ]);
        final filed = c.message('Filed away');
        final bobs = addSecondAccount(app.store, subjects: ['Choir']);
        c.actions.archive([filed, ...bobs]);
        expect(
          c.lastNotice,
          '1 already in Archive. '
          '1 stayed: its account has no Archive folder.',
        );
      });
    });

    test('the open message leaving opens the next one', () async {
      final visible = c.list.visible;
      final first = visible.first;
      await c.reader.open(first);
      c.actions.moveTo([first], c.box('Projects'));
      expect(c.lastNotice, 'Moved to Projects');
      await Future<void>.delayed(Duration.zero);
      expect(c.reader.selected?.id, visible[1].id);
      expect(c.list.visible.map((m) => m.id), isNot(contains(first.id)));
    });

    test('no Trash: deleting is for good', () {
      final lunch = c.message('Lunch?');
      expect(c.actions.isInTrash(lunch), isFalse);
      expect(c.actions.deletesForever(lunch), isTrue);
      c.actions.delete([lunch]);
      expect(c.lastNotice, 'Deleted');
    });

    test('some to Trash and some for good: the notice says both', () {
      final trash = c.store.mailboxes
          .replaceAll(c.accountId, [
            for (final name in ['INBOX', 'Trash'])
              ImapMailboxInfo(
                encodedName: name,
                delimiter: '/',
                attributes: {if (name == 'Trash') r'\Trash'},
              ),
          ])
          .firstWhere((b) => b.specialUse == SpecialUse.trash);
      c.store.mailboxes.saveSyncState(
        trash.id,
        const MailboxSyncState(uidValidity: 1, uidNext: 100),
      );
      c.store.messages.upsertSummaries(trash.id, [
        MessageSummary(
          uid: 9,
          receivedAt: DateTime.utc(2026, 10, 21),
          subject: 'Thrown away',
          from: const MailAddress(localPart: 'erin', domain: 'x.example'),
        ),
      ]);
      c.actions.delete([c.message('Lunch?'), c.message('Thrown away')]);
      expect(c.lastNotice, 'Moved 1 to Trash, deleted 1 forever');
      c.undoLast();

      // "Move to Trash" deletes nothing for good.
      c.actions.moveToTrash([c.message('Lunch?'), c.message('Thrown away')]);
      expect(
        c.lastNotice,
        'Moved 1 to Trash. 1 stayed: it would be deleted forever.',
      );
      expect(inInbox('Lunch?'), isFalse);
      c.undoLast();
      expect(inInbox('Lunch?'), isTrue);
      c.actions.moveToTrash([c.message('Lunch?')]);
      expect(c.lastNotice, 'Moved to Trash');
      c.undoLast();
      c.actions.moveToTrash([c.message('Thrown away')]);
      expect(c.lastNotice, startsWith('To delete it forever, '));
      expect(c.message('Thrown away').mailboxId, trash.id);
    });

    test('"Not spam" moves Junk mail back to the inbox', () {
      c.store.messages.upsertSummaries(c.box('Junk').id, [
        MessageSummary(
          uid: 7,
          receivedAt: DateTime.utc(2026, 10, 21),
          subject: 'Not junk',
          from: const MailAddress(localPart: 'erin', domain: 'x.example'),
        ),
      ]);
      final junk = c.message('Not junk');
      expect(c.actions.isInJunk(junk), isTrue);
      c.actions.notSpam([junk, c.message('Weekly deals')]);
      expect(c.lastNotice, 'Not spam. Moved to Inbox.');
      expect(c.store.messages.byId(junk.id), isNull);
    });

    test('"Report spam" moves mail to its account\'s Spam folder', () {
      final lunch = c.message('Lunch?');
      expect(c.actions.canReportSpam(lunch), isTrue);
      c.actions.reportSpam([lunch]);
      expect(c.lastNotice, 'Moved to Spam');
      expect(inInbox('Lunch?'), isFalse);
      c.undoLast();
      expect(inInbox('Lunch?'), isTrue);
    });

    test('"Report spam" leaves mail without a Spam folder, and says so', () {
      final lunch = c.message('Lunch?');
      final stays = addSecondAccount(c.store, subjects: ['Stays']).single;
      expect(c.actions.canReportSpam(stays), isFalse);
      c.actions.reportSpam([lunch, stays]);
      expect(c.lastNotice, 'Moved 1 to Spam. 1 stayed.');
      expect(c.store.messages.byId(stays.id), isNotNull);
    });

    test('"Report spam" is not for the user\'s own mail, nor for Spam', () {
      for (final (i, name) in ['Sent', 'Drafts', 'Junk'].indexed) {
        c.store.messages.upsertSummaries(c.box(name).id, [
          MessageSummary(
            uid: 70 + i,
            receivedAt: DateTime.utc(2026, 10, 21),
            subject: 'In $name',
          ),
        ]);
        expect(
          c.actions.canReportSpam(c.message('In $name')),
          isFalse,
          reason: name,
        );
      }
    });

    test('"Always move here" adds a rule and moves', () {
      final projects = c.box('Projects');
      c.actions.moveAlways(c.message('Lunch?'), projects);
      expect(c.lastNotice, 'Moved to Projects');
      expect(inInbox('Lunch?'), isFalse);
      final rules = c.store.folderRules.forMailbox(projects.id);
      expect(rules.single.value, 'carol@x.example');
    });

    test('a section marked read, the account being viewed only', () {
      c.location.goTo(InboxLocation(accountId: c.accountId));
      c.actions.markSectionRead(SmartSection.general);
      expect(c.lastNotice, startsWith('Marked as read ('));
    });
  });

  group('thousands at once (select all in a big folder)', () {
    /// 1,500 newsletters in the inbox.
    List<StoredMessage> seedMany() {
      final inbox = c.box('INBOX');
      final now = DateTime.now().toUtc();
      for (var start = 0; start < 1500; start += 500) {
        c.store.messages.upsertSummaries(inbox.id, [
          for (var i = start; i < start + 500; i++)
            MessageSummary(
              uid: 1000 + 3 * i,
              receivedAt: now.subtract(Duration(minutes: 10 + i)),
              subject: 'Offer $i',
              from: const MailAddress(localPart: 'deals', domain: 'shop.test'),
            ),
        ]);
      }
      return c.store.messages.inboxFromList(
        c.accountId,
        fromAddress: 'deals@shop.test',
        limit: 5000,
      );
    }

    /// What [MessageActions.working] said, in order.
    List<String?> watchWorking() {
      final said = <String?>[];
      void listener() => said.add(c.actions.working.value);
      c.actions.working.addListener(listener);
      addTearDown(() => c.actions.working.removeListener(listener));
      return said;
    }

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 2000 && !done(); i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(done(), isTrue);
    }

    int offers() => c.store.messages
        .inboxFromList(c.accountId, fromAddress: 'deals@shop.test', limit: 5000)
        .length;

    test('archive goes in steps, saying how far it got; one Undo', () async {
      final mail = seedMany();
      expect(mail, hasLength(1500));
      final said = watchWorking();
      c.actions.archive(mail);
      // The first step is done at once; the rest follow, a step a turn.
      expect(said.first, 'Archiving… 0 of 1,500');
      expect(offers(), allOf(greaterThan(0), lessThan(1500)));
      await until(() => c.lastNotice == 'Archived 1,500');
      expect(said.last, isNull, reason: 'the progress notice is done');
      expect(said, contains('Archiving… 1,500 of 1,500'));
      expect(said.where((s) => s != null).length, greaterThan(3));
      expect(offers(), 0);
      final move = c.store.outbox.all(c.accountId).single.action as MoveAction;
      expect(move.uids, hasLength(1500));

      said.clear();
      c.undoLast();
      await until(() => offers() == 1500 && c.actions.working.value == null);
      expect(said.first, 'Putting back… 0 of 1,500');
      expect(c.store.outbox.all(c.accountId), isEmpty);
    });

    test('mark all read goes in steps; one flag change; Undo', () async {
      final mail = seedMany();
      final said = watchWorking();
      c.actions.toggleRead(mail);
      await until(() => c.lastNotice == 'Marked as read (1,500)');
      expect(said.first, 'Marking as read… 0 of 1,500');
      bool allRead() => c.store.messages
          .inboxFromList(
            c.accountId,
            fromAddress: 'deals@shop.test',
            limit: 5000,
          )
          .every((m) => m.flags.seen);
      expect(allRead(), isTrue);
      final flags =
          c.store.outbox.all(c.accountId).single.action as SetFlagsAction;
      expect(flags.uids, hasLength(1500));

      c.undoLast();
      await until(() => c.actions.working.value == null && !allRead());
      expect(
        c.store.messages
            .inboxFromList(c.accountId, fromAddress: 'deals@shop.test')
            .any((m) => m.flags.seen),
        isFalse,
      );
    });

    /// [count] unread messages of the General section, a minute apart but
    /// for every third, which shares its time with the one before.
    void seedGeneral(int count) {
      final now = DateTime.now().toUtc();
      c.store.messages.upsertSummaries(c.box('INBOX').id, [
        for (var i = 0; i < count; i++)
          MessageSummary(
            uid: 20000 + i,
            receivedAt: now.subtract(
              Duration(minutes: 10 + (i % 3 == 2 ? i - 1 : i)),
            ),
            subject: 'Note $i',
            from: const MailAddress(localPart: 'erin', domain: 'x.example'),
          ),
      ]);
    }

    int unread(SmartSection section) =>
        c.store.messages.sectionCounts()[section]?.unread ?? 0;

    test('a section with over 500 unread is marked read whole; Undo', () async {
      seedGeneral(1203);
      final before = unread(SmartSection.general);
      final others = unread(SmartSection.newsletters);
      expect(before, greaterThanOrEqualTo(1203));
      expect(others, greaterThan(0));

      c.actions.markSectionRead(SmartSection.general);
      await until(() => c.notices.isNotEmpty);
      expect(c.lastNotice, 'Marked as read (${grouped(before)})');
      expect(unread(SmartSection.general), 0);
      expect(unread(SmartSection.newsletters), others, reason: 'untouched');

      c.undoLast();
      await until(
        () =>
            c.actions.working.value == null &&
            unread(SmartSection.general) == before,
      );
    });

    test('a second tap on "Mark all" is ignored: one Undo for all', () async {
      seedGeneral(1203);
      final before = unread(SmartSection.general);
      final others = unread(SmartSection.newsletters);

      c.actions.markSectionRead(SmartSection.general);
      expect(unread(SmartSection.general), greaterThan(0));
      c.actions.markSectionRead(SmartSection.general);
      // Another section's button still works meanwhile.
      c.actions.markSectionRead(SmartSection.newsletters);
      expect(unread(SmartSection.newsletters), 0);
      await until(() => c.actions.working.value == null);
      await Future<void>.delayed(Duration.zero);
      expect(c.notices, hasLength(2));
      expect(c.lastNotice, 'Marked as read (${grouped(before)})');
      expect(unread(SmartSection.general), 0);

      c.undoLast();
      await until(
        () =>
            c.actions.working.value == null &&
            unread(SmartSection.general) == before,
      );
      expect(unread(SmartSection.newsletters), 0, reason: 'not its Undo');
      expect(others, greaterThan(0));

      // Once done, the button works again.
      c.actions.markSectionRead(SmartSection.general);
      await until(() => unread(SmartSection.general) == 0);
    });

    test(
      'two actions in steps at once: the progress ends with the last',
      () async {
        final deals = seedMany();
        final inbox = c.box('INBOX');
        final now = DateTime.now().toUtc();
        c.store.messages.upsertSummaries(inbox.id, [
          for (var i = 0; i < 400; i++)
            MessageSummary(
              uid: 9000 + i,
              receivedAt: now.subtract(Duration(minutes: 10 + i)),
              subject: 'News $i',
              from: const MailAddress(localPart: 'news', domain: 'paper.test'),
            ),
        ]);
        List<StoredMessage> news() => c.store.messages.inboxFromList(
          c.accountId,
          fromAddress: 'news@paper.test',
          limit: 5000,
        );
        final said = watchWorking();
        c.actions.archive(deals);
        c.actions.toggleRead(news());
        await until(
          () =>
              offers() == 0 &&
              news().every((m) => m.flags.seen) &&
              c.actions.working.value == null,
        );
        expect(
          said.where((s) => s == null),
          hasLength(1),
          reason: 'shown until both were done',
        );
        expect(said.last, isNull);
      },
    );

    test('up to the step size, an action is still done at once', () {
      final mail = seedMany().take(MailActions.stepsAbove).toList();
      c.actions.archive(mail);
      expect(c.lastNotice, 'Archived 200');
      expect(offers(), 1300);
    });
  });

  group('FolderController', () {
    late FolderController folders;
    setUp(() {
      folders = FolderController(
        c.store,
        app.services.worker,
        c.location,
        c.counts,
      );
    });
    tearDown(() => folders.dispose());

    test('rules only for folders that can hold them', () {
      expect(FolderController.canHaveRules(c.box('Projects')), isTrue);
      expect(FolderController.canHaveRules(c.box('INBOX')), isFalse);
      expect(FolderController.canHaveRules(c.box('Sent')), isFalse);
      expect(FolderController.canHaveRules(c.box('Drafts')), isFalse);
    });

    test('move targets leave out the message\'s own folder', () {
      final targets = folders.moveTargets(c.message('Lunch?'));
      expect(targets.map((b) => b.encodedName), contains('Projects'));
      expect(targets.map((b) => b.encodedName), isNot(contains('INBOX')));
    });

    test('a rule is added, refused with a reason, and removed', () {
      final projects = c.box('Projects');
      expect(
        folders.addRule(projects, RuleField.fromAddress, 'not an address'),
        'Enter an email address.',
      );
      expect(
        folders.addRule(projects, RuleField.fromAddress, 'carol@x.example'),
        isNull,
      );
      final rule = folders.rulesFor(projects.id).single;
      folders.removeRule(rule);
      expect(folders.rulesFor(projects.id), isEmpty);
    });

    test('a refused name is worded, whatever the error says', () {
      expect(
        FolderController.refusedName('contains the folder separator "/"'),
        'Folder names can\'t contain "/" on this server.',
      );
      expect(
        FolderController.refusedName('contains the folder separator'),
        'Folder names can\'t contain this server\'s separator.',
      );
      expect(
        FolderController.refusedName(null),
        'That can\'t be a folder name.',
      );
    });

    test('a refused folder is worded without the server\'s text', () {
      expect(
        FolderController.notCreated(
          const SyncWorkerException(
            SyncFailure(SyncFailureKind.server, 'NO [CANNOT] mailbox x1'),
          ),
        ),
        'The server didn\'t create the folder. Try again.',
      );
    });

    test('creating a folder offline says so', () async {
      expect(
        await folders.createFolder(c.accountId, 'Receipts'),
        'Folders can only be created while online.',
      );
      expect(c.location.location.value, const InboxLocation());
    });
  });
}
