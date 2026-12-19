// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/compose/state/device_drafts_controller.dart';
import 'package:citusmail/src/features/compose/ui/compose_page.dart';
import 'package:citusmail/src/features/inbox/ui/device_drafts_view.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/inbox/ui/sidebar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import 'support/controllers.dart';
import 'support/settle.dart';
import 'support/test_app.dart';

void main() {
  late TestApp app;
  late MailStore store;
  late DraftStore drafts;

  setUp(() async {
    app = await TestApp.create();
    store = app.store;
    drafts = DraftStore(store);
  });

  tearDown(() => app.dispose());

  /// An account whose server names no Drafts folder (no SPECIAL-USE).
  Account addBob() {
    final bob = store.accounts.add(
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
    store.mailboxes.replaceAll(bob.id, [
      ImapMailboxInfo(
        encodedName: 'INBOX',
        delimiter: '/',
        attributes: const {},
      ),
      ImapMailboxInfo(
        encodedName: 'Bob Projects',
        delimiter: '/',
        attributes: const {},
      ),
    ]);
    return bob;
  }

  /// Closes a draft for [account]: with no Drafts folder it stays here.
  Draft keep(Account account, String subject, {String body = ''}) {
    final saved = drafts.save(
      Draft(
        accountId: account.id,
        to: [MailAddress(localPart: 'dana', domain: 'garden.example')],
        subject: subject,
        body: body,
      ),
    );
    expect(drafts.close(saved), DraftOutcome.keptOnDevice);
    return saved;
  }

  group('DeviceDraftsController', () {
    test('lists, opens and deletes (with Undo) a kept draft', () {
      final bob = addBob();
      final c = Controllers(app);
      final controller = DeviceDraftsController(
        drafts,
        c.compose,
        refresh: c.refresh,
        notify: c.notify,
      );
      final first = keep(bob, 'Seed order', body: 'Tomatoes and beans');
      keep(bob, 'Shed key');

      expect(controller.of(bob.id).map((d) => d.subject), [
        'Seed order',
        'Shed key',
      ]);

      controller.open(first);
      expect(c.drafts.single.id, first.id);
      expect(c.drafts.single.body, 'Tomatoes and beans');

      controller.delete(first);
      expect(store.drafts.byId(first.id!), isNull);
      expect(controller.of(bob.id).map((d) => d.subject), ['Shed key']);
      expect(c.lastNotice, 'Draft deleted.');

      c.undoLast();
      expect(controller.of(bob.id).map((d) => d.subject), [
        'Shed key',
        'Seed order',
      ]);
    });

    test('a draft gone since the list was read is not opened', () {
      final bob = addBob();
      final c = Controllers(app);
      final controller = DeviceDraftsController(
        drafts,
        c.compose,
        refresh: c.refresh,
        notify: c.notify,
      );
      final draft = keep(bob, 'Seed order');
      drafts.discard(draft);

      controller.open(draft);
      expect(c.drafts, isEmpty);
      expect(c.lastNotice, 'This draft is no longer on this device.');
    });
  });

  group('mail screen', () {
    Future<void> show(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1400, 900);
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
    }

    Finder inSidebar(String text) =>
        find.descendant(of: find.byType(Sidebar), matching: find.text(text));

    /// The Drafts entry in [account]'s block (opened first).
    Future<Finder> draftsOf(WidgetTester tester, Account account) async {
      await tester.tap(
        find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              w.properties.label == 'Show folders of ${account.email}',
        ),
      );
      await tester.pumpAndSettle();
      return find.descendant(
        of: find.byKey(ValueKey('account-${account.id.value}')),
        matching: find.text('Drafts'),
      );
    }

    testWidgets('no Drafts entry while nothing is kept on the device', (
      tester,
    ) async {
      final bob = addBob();
      await show(tester);
      await settleMail(tester);
      expect(await draftsOf(tester, bob), findsNothing);
    });

    testWidgets('an account without a Drafts folder lists its kept drafts', (
      tester,
    ) async {
      final bob = addBob();
      keep(bob, 'Seed order', body: 'Tomatoes and beans');
      keep(bob, 'Shed key');
      // Alice has a Drafts folder: her drafts never show here.
      drafts.save(Draft(accountId: store.accounts.all().first.id));
      await show(tester);
      await settleMail(tester);

      final entry = await draftsOf(tester, bob);
      expect(entry, findsOneWidget);
      // Standard places come before the account's own folders.
      expect(
        tester.getTopLeft(entry).dy <
            tester.getTopLeft(inSidebar('Bob Projects')).dy,
        isTrue,
      );
      await tester.tap(entry);
      await settleMail(tester);
      expect(find.byType(DeviceDraftsView), findsOneWidget);
      expect(find.text(DeviceDraftsView.note), findsOneWidget);
      expect(find.text('Seed order'), findsOneWidget);
      expect(find.text('Shed key'), findsOneWidget);

      // Delete, then Undo.
      final seed = drafts.keptOnDevice(bob.id).first;
      await tester.tap(
        find.descendant(
          of: find.byKey(ValueKey('device-draft-${seed.id}')),
          matching: find.byTooltip('Delete draft'),
        ),
      );
      await tester.pump();
      expect(store.drafts.byId(seed.id!), isNull);
      expect(find.text('Seed order'), findsNothing);
      expect(find.text('Draft deleted.'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Undo'));
      await tester.pump();
      expect(drafts.keptOnDevice(bob.id).map((d) => d.subject), [
        'Shed key',
        'Seed order',
      ]);
      expect(find.text('Seed order'), findsOneWidget);

      // A tap opens the draft in compose.
      await tester.tap(find.text('Shed key'));
      await tester.pumpAndSettle();
      expect(find.byType(ComposePage), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ComposePage),
          matching: find.text('Shed key'),
        ),
        findsWidgets,
      );
    });

    testWidgets('the last draft deleted, the entry goes', (tester) async {
      final bob = addBob();
      keep(bob, 'Seed order');
      await show(tester);
      await settleMail(tester);
      final entry = await draftsOf(tester, bob);
      await tester.tap(entry);
      await settleMail(tester);
      await tester.tap(find.byTooltip('Delete draft'));
      await tester.pump();
      expect(drafts.keptOnDevice(bob.id), isEmpty);
      expect(find.text('No drafts on this device.'), findsOneWidget);
      expect(entry, findsNothing);
    });
  });
}
