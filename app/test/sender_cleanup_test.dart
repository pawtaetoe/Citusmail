// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/organise/ui/sender_cleanup_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import 'support/app_fonts.dart';
import 'support/test_app.dart';

void main() {
  late TestApp app;
  late StoredMailbox inbox;
  setUp(() async {
    app = await TestApp.create();
    final accountId = app.store.accounts.all().single.id;
    // A Trash folder, so deleting moves mail there (else it is for good).
    final boxes = app.store.mailboxes.replaceAll(accountId, [
      for (final b in app.store.mailboxes.forAccount(accountId))
        ImapMailboxInfo(
          encodedName: b.encodedName,
          delimiter: b.delimiter,
          attributes: {if (b.specialUse case final use?) '\\${use.name}'},
        ),
      ImapMailboxInfo(
        encodedName: 'Trash',
        delimiter: '/',
        attributes: const {r'\Trash'},
      ),
    ]);
    app.store.mailboxes.saveSyncState(
      boxes.firstWhere((b) => b.specialUse == SpecialUse.trash).id,
      const MailboxSyncState(uidValidity: 1, uidNext: 100),
    );
    inbox = app.store.mailboxes.inbox(accountId)!;
  });
  tearDown(() => app.dispose());

  /// Lets isolates (grouping) finish.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  /// [count] newsletters from [from], one a day, the first [opened] of
  /// them read, and the first [pinned] of them pinned.
  void seed(
    String from,
    String name, {
    required int uid,
    required int count,
    int opened = 0,
    int pinned = 0,
    int daysAgo = 1,
    StoredMailbox? into,
  }) {
    final now = DateTime.now().toUtc();
    app.store.messages.upsertSummaries((into ?? inbox).id, [
      for (var i = 0; i < count; i++)
        MessageSummary(
          uid: uid + i,
          receivedAt: now.subtract(Duration(days: daysAgo + i)),
          subject: '$name news ${i + 1}',
          from: MailAddress(
            displayName: name,
            localPart: from.split('@').first,
            domain: from.split('@').last,
          ),
          category: MessageCategory.newsletters,
          flags: MessageFlags.fromImap([
            if (i < opened) r'\Seen',
            if (i < pinned) r'\Flagged',
          ]),
          headers: {
            'list-unsubscribe': ['<https://${from.split('@').last}/u>'],
          },
        ),
    ]);
  }

  int inInbox(String from) => app.store.messages
      .inboxFromList(inbox.accountId, fromAddress: from)
      .length;

  Future<void> openCleanUp(WidgetTester tester, {bool phone = false}) async {
    tester.view.physicalSize = phone
        ? const Size(400, 860)
        : const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: MailShell(
          notifications: false,
          services: app.services,
          onAddAccount: () {},
          onAccountsChanged: () {},
        ),
      ),
    );
    await tester.pump();
    if (phone) {
      // A phone has a Tools tab of its own.
      await tester.tap(find.byTooltip('Found in your mail, and tools'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Clean up'),
        120,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(find.text('Clean up'));
      await tester.pumpAndSettle();
    } else {
      // In the sidebar's Tools, folded at first.
      await tester.tap(find.text('Tools'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Clean up'));
    await tester.pump();
    await settle(tester);
    await tester.pumpAndSettle();
  }

  testWidgets('ranks senders; people and own mail are never listed', (
    tester,
  ) async {
    seed('deals@megastore.example', 'MegaStore', uid: 300, count: 8);
    seed('weekly@paper.example', 'The Paper', uid: 400, count: 5, opened: 5);
    await openCleanUp(tester);

    expect(find.text('8 emails from 1 sender you rarely open'), findsOneWidget);
    expect(find.text('MegaStore'), findsOneWidget);
    expect(
      find.textContaining('8 emails in 3 months · none opened'),
      findsOneWidget,
    );
    expect(
      find.textContaining('5 emails in 3 months · all opened'),
      findsOneWidget,
    );
    expect(find.text('Can unsubscribe'), findsNWidgets(2));
    expect(
      tester.getTopLeft(find.text('MegaStore')).dy,
      lessThan(tester.getTopLeft(find.text('The Paper')).dy),
    );

    // All senders: not Carol, whom the user has written to.
    await tester.tap(find.text('All senders'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Stranger Danger'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Stranger Danger'), findsOneWidget);
    expect(find.text('Carol'), findsNothing);
  });

  testWidgets('Archive all from several senders, on a phone, with Undo', (
    tester,
  ) async {
    seed('deals@megastore.example', 'MegaStore', uid: 300, count: 6, pinned: 1);
    seed('weekly@paper.example', 'The Paper', uid: 400, count: 4);
    await openCleanUp(tester, phone: true);

    await tester.tap(find.text('MegaStore'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('The Paper'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);

    // The actions sit at the bottom, within thumb reach.
    final archive = find.byTooltip('Archive all');
    expect(tester.getCenter(archive).dy, greaterThan(760));
    await tester.tap(archive);
    await tester.pump();
    // The pinned one stays.
    expect(find.text('Archived 9 emails from 2 senders'), findsOneWidget);
    expect(inInbox('deals@megastore.example'), 1);
    expect(inInbox('weekly@paper.example'), 0);
    // One queued move for the whole folder, as the list's own archive.
    final queued = app.store.outbox.all(inbox.accountId);
    expect(queued, hasLength(1));
    expect((queued.single.action as MoveAction).uids, hasLength(9));

    await tester.pump(const Duration(milliseconds: 750));
    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(inInbox('deals@megastore.example'), 6);
    expect(inInbox('weekly@paper.example'), 4);
    await settle(tester);
    expect(find.text('MegaStore'), findsOneWidget);
  });

  testWidgets('Keep hides a sender, remembered, with Undo', (tester) async {
    seed('deals@megastore.example', 'MegaStore', uid: 300, count: 6);
    await openCleanUp(tester);

    await tester.tap(find.byTooltip('What to do with MegaStore'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep'));
    await tester.pumpAndSettle();
    expect(find.text('MegaStore won\'t be listed here'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('sender-deals@megastore.example')),
      findsNothing,
    );
    expect(app.store.settings.read('cleanup.kept'), 'deals@megastore.example');
    expect(find.text('Show 1 sender you keep'), findsOneWidget);
    // Its mail is untouched.
    expect(inInbox('deals@megastore.example'), 6);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('sender-deals@megastore.example')),
      findsOneWidget,
    );
    expect(app.store.settings.read('cleanup.kept'), '');
  });

  testWidgets('Delete all asks first and offers Undo', (tester) async {
    seed('deals@megastore.example', 'MegaStore', uid: 300, count: 3);
    await openCleanUp(tester);

    await tester.tap(find.byTooltip('What to do with MegaStore'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete all'));
    await tester.pumpAndSettle();
    expect(find.text('Delete 3 emails from MegaStore?'), findsOneWidget);
    await tester.tap(find.text('Move to Trash'));
    await tester.pump();
    expect(find.text('Moved 3 to Trash'), findsOneWidget);
    expect(inInbox('deals@megastore.example'), 0);
    await tester.pump(const Duration(milliseconds: 750));
    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(inInbox('deals@megastore.example'), 3);
  });

  testWidgets('Delete all takes mail from every folder, and the sender '
      'leaves the list; Undo brings both back', (tester) async {
    seed('deals@megastore.example', 'MegaStore', uid: 300, count: 3);
    seed('weekly@paper.example', 'The Paper', uid: 400, count: 4, pinned: 1);
    final archive = app.store.mailboxes.bySpecialUse(
      inbox.accountId,
      SpecialUse.archive,
    )!;
    final now = DateTime.now().toUtc();
    app.store.messages.upsertSummaries(archive.id, [
      for (var i = 0; i < 2; i++)
        MessageSummary(
          uid: 50 + i,
          receivedAt: now.subtract(Duration(days: 10 + i)),
          subject: 'MegaStore archived ${i + 1}',
          from: const MailAddress(
            displayName: 'MegaStore',
            localPart: 'deals',
            domain: 'megastore.example',
          ),
          category: MessageCategory.newsletters,
        ),
    ]);
    int inArchive() => app.store.messages.uids(archive.id).length;
    const megaStore = ValueKey('sender-deals@megastore.example');
    const paper = ValueKey('sender-weekly@paper.example');
    await openCleanUp(tester);
    expect(
      find.textContaining('5 emails in 3 months · none opened'),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('What to do with MegaStore'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete all'));
    await tester.pumpAndSettle();
    expect(find.text('Delete 5 emails from MegaStore?'), findsOneWidget);
    expect(find.textContaining('to Trash, from every folder'), findsOneWidget);
    await tester.tap(find.text('Move to Trash'));
    await tester.pump();
    expect(find.text('Moved 5 to Trash'), findsOneWidget);
    expect(inInbox('deals@megastore.example'), 0);
    expect(inArchive(), 0);
    // Gone from the list at once, without waiting for a sync.
    await settle(tester);
    expect(find.byKey(megaStore), findsNothing);

    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(inInbox('deals@megastore.example'), 3);
    expect(inArchive(), 2);
    await settle(tester);
    expect(find.byKey(megaStore), findsOneWidget);

    // Only a pinned email left: the sender isn't listed for it.
    await tester.tap(find.byTooltip('What to do with The Paper'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete all'));
    await tester.pumpAndSettle();
    expect(find.text('Delete 3 emails from The Paper?'), findsOneWidget);
    await tester.tap(find.text('Move to Trash'));
    await settle(tester);
    expect(inInbox('weekly@paper.example'), 1);
    expect(find.byKey(paper), findsNothing);
  });

  group('an account without a Trash folder', () {
    const megaStore = 'deals@megastore.example';

    /// A second account with only an inbox.
    StoredMailbox addInboxOnlyAccount() {
      const server = 'mail.citusmail.test';
      final bob = app.store.accounts.add(
        NewAccount(
          email: 'bob@citusmail.test',
          username: 'bob@citusmail.test',
          imap: ServerSettings(
            host: server,
            port: 993,
            security: ConnectionSecurity.implicitTls,
          ),
          smtp: ServerSettings(
            host: server,
            port: 465,
            security: ConnectionSecurity.implicitTls,
          ),
        ),
      );
      final box = app.store.mailboxes.replaceAll(bob.id, [
        ImapMailboxInfo(
          encodedName: 'INBOX',
          delimiter: '/',
          attributes: const {},
        ),
      ]).single;
      app.store.mailboxes.saveSyncState(
        box.id,
        const MailboxSyncState(uidValidity: 1, uidNext: 100),
      );
      return box;
    }

    int inBobsInbox(StoredMailbox box) =>
        app.store.messages.uids(box.id).length;

    Future<void> deleteAll(WidgetTester tester) async {
      await tester.tap(find.byTooltip('What to do with MegaStore'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete all'));
      await tester.pumpAndSettle();
    }

    testWidgets('Delete all never mentions Trash, and asks before deleting '
        'for good', (tester) async {
      final bobs = addInboxOnlyAccount();
      seed(megaStore, 'MegaStore', uid: 300, count: 3, into: bobs);
      await openCleanUp(tester);

      await deleteAll(tester);
      expect(
        find.textContaining(
          'All 3 emails are deleted forever, from every folder.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('to Trash'), findsNothing);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete forever?'), findsOneWidget);
      expect(find.textContaining('These 3 messages'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(inBobsInbox(bobs), 3);
      expect(app.store.outbox.all(bobs.accountId), isEmpty);

      await deleteAll(tester);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Deleted'), findsOneWidget);
      expect(inBobsInbox(bobs), 0);
    });

    testWidgets('next to one with Trash: both are said, and only what goes '
        'for good is counted', (tester) async {
      final bobs = addInboxOnlyAccount();
      seed(megaStore, 'MegaStore', uid: 300, count: 3);
      seed(megaStore, 'MegaStore', uid: 300, count: 2, into: bobs);
      await openCleanUp(tester);

      await deleteAll(tester);
      expect(
        find.textContaining(
          'All 5 emails go to Trash, from every folder, or are deleted '
          'forever where an account has no Trash folder.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.textContaining('These 2 messages'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Moved 3 to Trash, deleted 2 forever'), findsOneWidget);
      expect(inInbox(megaStore), 0);
      expect(inBobsInbox(bobs), 0);
    });
  });

  group('older mail than the card counts', () {
    const megaStore = 'deals@megastore.example';

    /// 4 emails in the last 3 months, 6 from long before.
    void seedOldAndNew() {
      seed(megaStore, 'MegaStore', uid: 300, count: 4);
      seed(megaStore, 'MegaStore', uid: 500, count: 6, daysAgo: 200);
    }

    /// How many of MegaStore's emails in the inbox are older than the
    /// card's 3 months.
    int olderInInbox() => app.store.messages
        .inboxFromList(inbox.accountId, fromAddress: megaStore)
        .where(
          (m) => m.receivedAt.isBefore(
            DateTime.now().subtract(const Duration(days: 100)),
          ),
        )
        .length;

    Future<void> deleteAll(WidgetTester tester) async {
      await tester.tap(find.byTooltip('What to do with MegaStore'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete all'));
      await tester.pumpAndSettle();
    }

    testWidgets('the card says its period; Delete states both numbers and '
        'each choice deletes exactly that', (tester) async {
      seedOldAndNew();
      await openCleanUp(tester);
      expect(
        find.textContaining('4 emails in 3 months · none opened'),
        findsOneWidget,
      );

      // Cancel takes nothing.
      await deleteAll(tester);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(inInbox(megaStore), 10);

      await deleteAll(tester);
      expect(find.text('Delete 10 emails from MegaStore?'), findsOneWidget);
      expect(
        find.text(
          '4 came in the last 3 months; 6 are older. They go to Trash, '
          'from every folder. Pinned emails stay where they are.',
        ),
        findsOneWidget,
      );
      expect(find.text('All 10'), findsOneWidget);
      await tester.tap(find.text('Only the last 3 months (4)'));
      await tester.pump();
      expect(find.text('Moved 4 to Trash'), findsOneWidget);
      expect(inInbox(megaStore), 6);
      expect(olderInInbox(), 6, reason: 'the older ones stay');
      await tester.pump(const Duration(milliseconds: 750));
      await tester.tap(find.text('Undo'));
      await tester.pump();
      expect(inInbox(megaStore), 10);

      await settle(tester);
      await deleteAll(tester);
      await tester.tap(find.text('All 10'));
      await tester.pump();
      expect(find.text('Moved 10 to Trash'), findsOneWidget);
      expect(inInbox(megaStore), 0);
    });

    testWidgets('Archive all asks when some of the inbox mail is older', (
      tester,
    ) async {
      seedOldAndNew();
      await openCleanUp(tester);
      await tester.tap(find.byTooltip('What to do with MegaStore'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Archive all'));
      await tester.pumpAndSettle();
      expect(find.text('Archive 10 emails from MegaStore?'), findsOneWidget);
      expect(
        find.textContaining(
          '4 came in the last 3 months; 6 are older. They move from your '
          'Inbox to Archive.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Only the last 3 months (4)'));
      await tester.pump();
      expect(find.text('Archived 4 emails from MegaStore'), findsOneWidget);
      expect(inInbox(megaStore), 6);
      expect(olderInInbox(), 6);
    });

    testWidgets('thousands of emails: counts with separators, deleted in '
        'steps with a notice that counts, and one Undo for all', (
      tester,
    ) async {
      seed(megaStore, 'MegaStore', uid: 300, count: 40);
      seed(megaStore, 'MegaStore', uid: 1000, count: 1200, daysAgo: 200);
      await openCleanUp(tester);
      expect(find.textContaining('40 emails in 3 months'), findsOneWidget);

      await deleteAll(tester);
      expect(find.text('Delete 1,240 emails from MegaStore?'), findsOneWidget);
      expect(
        find.textContaining('40 came in the last 3 months; 1,200 are older.'),
        findsOneWidget,
      );
      await tester.tap(find.text('All 1,240'));
      await tester.pump();
      // Underway: a notice says how far it got, and the app keeps
      // drawing between steps.
      expect(find.textContaining('Moving to Trash… '), findsOneWidget);
      expect(find.textContaining(' of 1,240'), findsOneWidget);
      // The first step is done and the frame drawn; the rest follow.
      expect(inInbox(megaStore), allOf(greaterThan(0), lessThan(1240)));
      var frames = 0;
      while (find.text('Moved 1,240 to Trash').evaluate().isEmpty) {
        await tester.pump(Duration.zero); // a frame, and the next step
        expect(++frames, lessThan(500));
      }
      expect(inInbox(megaStore), 0);
      // One queued delete for the folder, with every UID.
      final queued = app.store.outbox.all(inbox.accountId).single;
      expect((queued.action as DeleteAction).uids, hasLength(1240));

      await tester.pump(const Duration(milliseconds: 750));
      await tester.tap(find.text('Undo'));
      await tester.pump();
      while (inInbox(megaStore) < 1240) {
        await tester.pump(Duration.zero);
        expect(++frames, lessThan(1000));
      }
      await tester.pump();
      expect(app.store.outbox.all(inbox.accountId), isEmpty);
      await settle(tester);
      expect(find.textContaining('Putting back'), findsNothing);
      expect(find.byKey(const ValueKey('sender-$megaStore')), findsOneWidget);
    });
  });

  group('the actions at the bottom of a phone, whole at', () {
    // Real letter widths.
    setUpAll(loadAppFonts);

    // Width, text size, and the rows the five actions take.
    for (final (width, scale, rows) in [
      (320.0, 1.0, 1),
      (400.0, 1.0, 1),
      (320.0, 2.0, 2),
      (400.0, 2.0, 2),
    ]) {
      testWidgets('$width wide and $scale times the text', (tester) async {
        seed('deals@megastore.example', 'MegaStore', uid: 300, count: 6);
        tester.view.physicalSize = Size(width, 860);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final controller = MailController(app.services);
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: CitusmailTheme.light(),
            home: SenderCleanupPage(controller: controller),
          ),
        );
        await settle(tester);
        await tester.scrollUntilVisible(find.text('MegaStore'), 100);
        await tester.tap(find.text('MegaStore'));
        await tester.pumpAndSettle();

        final tops = <double>{};
        for (final label in [
          'Unsubscribe',
          'Archive all',
          'Delete all',
          'Block sender',
          'Keep',
        ]) {
          final button = find.byTooltip(label);
          final text = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.descendant(of: button, matching: find.text(label)),
              matching: find.byType(RichText),
            ),
          );
          expect(text.didExceedMaxLines, isFalse, reason: '"$label" is cut');
          expect(
            text.getMinIntrinsicWidth(double.infinity),
            lessThanOrEqualTo(text.size.width + 0.5),
            reason: '"$label" is broken in a word',
          );
          final box = tester.getRect(button);
          expect(box.width, greaterThanOrEqualTo(44));
          expect(box.height, greaterThanOrEqualTo(44));
          expect(box.bottom, lessThanOrEqualTo(860));
          tops.add(box.top);
        }
        expect(tops, hasLength(rows));
      });
    }
  });
}
