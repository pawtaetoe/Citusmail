// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The periodic background check: full syncs end within their time, so
// Android never stops the check before it records its result; and due
// follow-ups are claimed even with notifications off.

import 'dart:async';

import 'package:citusmail/src/background/background_mail.dart';
import 'package:citusmail/src/services/mail_notifier.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import 'support/test_app.dart';

final _server = ServerSettings(
  host: 'mail.citusmail.test',
  port: 993,
  security: ConnectionSecurity.implicitTls,
);

Account _account(int id) => Account(
  id: AccountId(id),
  email: 'user$id@citusmail.test',
  username: 'user$id@citusmail.test',
  imap: _server,
  smtp: _server,
  sortOrder: id,
  createdAt: DateTime.utc(2026),
);

final _report = AccountSyncReport(
  replay: const ReplayResult(),
  mailboxes: const {},
);

void main() {
  group('full syncs', () {
    final accounts = [_account(1), _account(2), _account(3)];

    Future<({bool ok, Set<AccountId> timedOut})> run(
      Future<AccountSyncReport?> Function(AccountId id) sync, {
      Duration budget = const Duration(minutes: 4),
      bool Function()? stop,
      List<AccountId>? synced,
    }) => BackgroundMail.fullSyncs(
      accounts,
      sync,
      budget: budget,
      stop: stop ?? () => false,
      onSynced: (account, _) async => synced?.add(account.id),
    );

    test('every account in turn, all well', () async {
      final synced = <AccountId>[];
      final result = await run((_) async => _report, synced: synced);
      expect(result.ok, isTrue);
      expect(result.timedOut, isEmpty);
      expect(synced, [AccountId(1), AccountId(2), AccountId(3)]);
    });

    test('one that fails fails the check; the others still sync', () async {
      final synced = <AccountId>[];
      final result = await run(
        (id) async => id == AccountId(2) ? null : _report,
        synced: synced,
      );
      expect(result.ok, isFalse);
      expect(result.timedOut, isEmpty);
      expect(synced, [AccountId(1), AccountId(3)]);
    });

    test('one that runs past the budget is given up on, '
        'and none starts after it', () async {
      final started = <AccountId>[];
      final never = Completer<AccountSyncReport?>();
      final result = await run((id) {
        started.add(id);
        return id == AccountId(2) ? never.future : Future.value(_report);
      }, budget: const Duration(milliseconds: 50));
      expect(result.ok, isFalse);
      expect(result.timedOut, {AccountId(2)});
      expect(started, [AccountId(1), AccountId(2)]);
    });

    test('no budget left: none starts', () async {
      final started = <AccountId>[];
      final result = await run((id) async {
        started.add(id);
        return _report;
      }, budget: Duration.zero);
      expect(result.ok, isTrue);
      expect(started, isEmpty);
    });

    test('the app started: stops before the next account', () async {
      final started = <AccountId>[];
      final result = await run((id) async {
        started.add(id);
        return _report;
      }, stop: () => started.isNotEmpty);
      expect(result.ok, isTrue);
      expect(started, [AccountId(1)]);
    });
  });

  group('follow-ups due', () {
    late TestApp app;
    setUp(() async => app = await TestApp.create());
    tearDown(() => app.dispose());

    test('without a notifier (notifications off): claimed, '
        'so none is posted later', () async {
      final store = app.store;
      final sentFolder = store.mailboxes.bySpecialUse(
        store.accounts.all().single.id,
        SpecialUse.sent,
      )!;
      store.messages.upsertSummaries(sentFolder.id, [
        MessageSummary(
          uid: 20,
          receivedAt: DateTime.utc(2026, 11, 1, 10),
          sentAt: DateTime.utc(2026, 11, 1, 10),
          subject: 'Quote for the kitchen',
          from: const MailAddress(localPart: 'alice', domain: 'citusmail.test'),
          to: const [
            MailAddress(localPart: 'ana', domain: 'buildright.example'),
          ],
          messageId: 'quote.kitchen@citusmail.test',
          flags: MessageFlags.fromImap([r'\Seen']),
        ),
      ]);
      final followUps = FollowUpReminders(store);
      final sent = store.messages
          .byMessageId(sentFolder.id, 'quote.kitchen@citusmail.test')
          .single;
      followUps.remind(
        followUps.forMessage(sent, DateTime.utc(2026, 11, 4, 8)),
      );

      await MailNotifier.followUpsDue(
        store,
        null,
        now: DateTime.utc(2026, 11, 4, 9),
      );

      expect(followUps.returned(), hasLength(1), reason: 'back in the inbox');
      expect(followUps.claimUnnotified(), isEmpty, reason: 'claimed');
    });
  });
}
