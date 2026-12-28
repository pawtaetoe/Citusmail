// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Search only sees the mail kept on the device. When it finds little, each
// account offers to search all of its mail on the server; what that finds
// joins the results. Offline, the results from the device stay, and the
// list says why nothing more came.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/inbox/state/mail_location.dart';
import 'package:citusmail/src/features/inbox/state/message_list_model.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/inbox/ui/message_list_pane.dart';
import 'package:citusmail/src/features/inbox/ui/server_search_line.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import 'support/second_account.dart';
import 'support/test_app.dart';

void main() {
  late TestApp app;
  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  const offer = 'Search all of alice@citusmail.test on the server';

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

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
  }

  MessageListModel listOf(WidgetTester tester) => tester
      .widget<MessageListPane>(find.byType(MessageListPane))
      .controller
      .list;

  /// Lets the sync worker (another isolate) answer.
  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
  }

  StoredMailbox archive() => app.store.mailboxes.bySpecialUse(
    app.store.accounts.all().single.id,
    SpecialUse.archive,
  )!;

  testWidgets('offline: the results on the device stay, and the list says '
      'so', (tester) async {
    await show(tester);
    await search(tester, 'parcel');
    expect(find.text('Your parcel'), findsOneWidget);
    expect(find.text(offer), findsOneWidget);

    await tester.tap(find.text(offer));
    await tester.pump();
    expect(
      find.text('Searching alice@citusmail.test on the server…'),
      findsOneWidget,
    );
    final offline = find.textContaining('You\'re offline');
    await waitFor(tester, offline);
    expect(offline, findsOneWidget);
    expect(find.textContaining('results on this device'), findsOneWidget);
    expect(find.text('Your parcel'), findsOneWidget, reason: 'kept');
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text(offer), findsNothing);
  });

  testWidgets('nothing found on the device: the offer is under the search, '
      'above "No messages found."', (tester) async {
    await show(tester);
    await search(tester, 'redemption');
    expect(find.text('No messages found.'), findsOneWidget);
    expect(find.text(offer), findsOneWidget);

    // Another search: offered again, from the start.
    await search(tester, 'lunch');
    expect(find.text('Lunch?'), findsOneWidget);
    expect(find.text(offer), findsOneWidget);
  });

  group('several accounts share one line', () {
    late AccountId alice;
    late AccountId bob;
    late AccountId carol;
    late StoredMessage rent;
    late StoredMessage invoice;
    setUp(() {
      [rent] = addSecondAccount(app.store, subjects: ['Rent']);
      [invoice] = addSecondAccount(
        app.store,
        email: 'carol@citusmail.test',
        subjects: ['Invoice'],
      );
      [alice, bob, carol] = [for (final a in app.store.accounts.all()) a.id];
    });

    Finder inLine(Pattern text) => find.descendant(
      of: find.byType(ServerSearchLine),
      matching: find.textContaining(text),
    );

    testWidgets('one offer asks every account, and one line follows it', (
      tester,
    ) async {
      await show(tester);
      await search(tester, 'parcel');
      expect(inLine(''), findsOneWidget);
      await tester.tap(find.text('Search all 3 accounts on the server'));
      await tester.pump();
      expect(listOf(tester).serverSearches.keys, {alice, bob, carol});
      expect(find.text('Searching 3 accounts on the server…'), findsOneWidget);
      expect(inLine(''), findsOneWidget);

      await waitFor(tester, find.textContaining('You\'re offline'));
      expect(find.textContaining('You\'re offline'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    });

    testWidgets('what they found is added up, once all answered', (
      tester,
    ) async {
      await show(tester);
      await search(tester, 'redemption');
      final list = listOf(tester);
      for (final id in [alice, bob, carol]) {
        list.serverSearchStarted(id);
      }
      list
        ..serverSearchFinished(alice, const [])
        ..serverSearchFinished(bob, [rent.id]);
      await tester.pump();
      expect(
        find.text('Searching carol@citusmail.test on the server…'),
        findsOneWidget,
      );
      list.serverSearchFinished(carol, [invoice.id]);
      await tester.pump();
      expect(find.text('2 more from the server.'), findsOneWidget);
      expect(inLine(''), findsOneWidget);
    });

    testWidgets('nothing found anywhere is said once', (tester) async {
      await show(tester);
      await search(tester, 'redemption');
      final list = listOf(tester);
      for (final id in [alice, bob, carol]) {
        list.serverSearchFinished(id, const []);
      }
      await tester.pump();
      expect(find.text('Nothing more on the server.'), findsOneWidget);
      expect(inLine(''), findsOneWidget);
    });

    testWidgets('one server that cannot search is named, and only it is '
        'tried again', (tester) async {
      await show(tester);
      await search(tester, 'parcel');
      final list = listOf(tester)
        ..serverSearchFinished(alice, const [])
        ..serverSearchFinished(carol, const [])
        ..serverSearchFailed(bob, offline: true);
      await tester.pump();
      expect(
        find.text('Couldn\'t search bob@citusmail.test on the server.'),
        findsOneWidget,
      );
      expect(find.textContaining('You\'re offline'), findsNothing);
      expect(find.text('Nothing more on the server.'), findsNothing);

      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(list.serverSearches[bob]!.status, ServerSearchStatus.searching);
      expect(list.serverSearches[alice]!.status, ServerSearchStatus.done);
      await waitFor(tester, find.textContaining('Couldn\'t search'));
    });
  });

  testWidgets('no offer when the device finds enough', (tester) async {
    app.store.messages.upsertSummaries(archive().id, [
      for (var i = 0; i < MessageListModel.fewResults; i++)
        MessageSummary(
          uid: 10 + i,
          receivedAt: DateTime.utc(2026, 9, 1 + i),
          subject: 'Quarterly report $i',
        ),
    ]);
    await show(tester);
    await search(tester, 'quarterly');
    expect(find.textContaining('Quarterly report'), findsWidgets);
    expect(find.text(offer), findsNothing);
  });

  testWidgets('more than search on the device shows: the list says so, '
      'not "No older messages", and the server is still offered', (
    tester,
  ) async {
    const found = MessageListModel.searchLimit + 50;
    app.store.messages.upsertSummaries(archive().id, [
      for (var i = 0; i < found; i++)
        MessageSummary(
          uid: 100 + i,
          receivedAt: DateTime.utc(2025, 1, 1).add(Duration(hours: i)),
          subject: 'Alpha minutes $i',
        ),
    ]);
    await show(tester);
    await search(tester, 'alpha');
    final list = listOf(tester);
    expect(list.messages, hasLength(MessageListModel.searchLimit));
    expect(list.searchCapped, isTrue);
    expect(find.text(offer), findsOneWidget);

    final footer = find.textContaining(
      'Showing the first ${MessageListModel.searchLimit} matches',
    );
    await tester.scrollUntilVisible(
      footer,
      2000,
      scrollable: find
          .descendant(
            of: find.byType(MessageListPane),
            matching: find.byType(Scrollable),
          )
          .last,
    );
    expect(footer, findsOneWidget);
    expect(find.text('No older messages'), findsNothing);
    expect(find.text(offer), findsOneWidget, reason: 'above the results');
  });

  testWidgets('what the server found joins the results, and opens', (
    tester,
  ) async {
    await show(tester);
    await search(tester, 'redemption');
    expect(find.text('No messages found.'), findsOneWidget);

    // As the worker leaves it: the booking's summary, stored in the
    // Archive. Its words ("redemption" is in the body) are not on the
    // device.
    app.store.messages.upsertSummaries(archive().id, [
      MessageSummary(
        uid: 40,
        receivedAt: DateTime.utc(2026, 3, 14),
        subject: 'Booking confirmed: SQ 322',
        from: const MailAddress(
          displayName: 'Singapore Airlines',
          localPart: 'noreply',
          domain: 'air.example',
        ),
      ),
    ]);
    final booking = app.store.messages.byUid(archive().id, 40)!;
    final list = listOf(tester);
    final accountId = app.store.accounts.all().single.id;
    list
      ..serverSearchStarted(accountId)
      ..serverSearchFinished(accountId, [booking.id]);
    await tester.pump();
    expect(find.text('Booking confirmed: SQ 322'), findsOneWidget);
    expect(find.text('No messages found.'), findsNothing);
    expect(find.text('1 more from the server.'), findsOneWidget);
    expect(list.localResults, 0);

    await tester.tap(find.text('Booking confirmed: SQ 322'));
    await tester.pump();
    final controller = tester
        .widget<MessageListPane>(find.byType(MessageListPane))
        .controller;
    expect(controller.selected?.id, booking.id);

    // A new search starts without it (still open in the reader).
    await search(tester, 'parcel');
    expect(controller.list.messages.map((m) => m.subject), ['Your parcel']);
    expect(
      find.descendant(
        of: find.byType(MessageListPane),
        matching: find.text('Booking confirmed: SQ 322'),
      ),
      findsNothing,
    );
    expect(controller.location.value, const SearchLocation('parcel'));
    expect(find.text(offer), findsOneWidget);
  });
}
