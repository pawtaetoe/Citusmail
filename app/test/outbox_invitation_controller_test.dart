// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The outbox and send later, invitations and the accounts' order on
// their own: their controllers without the mail screen.

import 'package:citusmail/src/features/accounts/state/account_order.dart';
import 'package:citusmail/src/features/compose/state/outbox_controller.dart';
import 'package:citusmail/src/features/compose/state/send_later_times.dart';
import 'package:citusmail/src/features/reader/state/invitation_controller.dart';
import 'package:citusmail/src/features/reader/state/reader_state.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:mail_view/mail_view.dart';

import 'support/controllers.dart';
import 'support/test_app.dart';

/// Wednesday 4 November 2026, 9:10 in the morning.
final _now = DateTime(2026, 11, 4, 9, 10);
final _thursday8 = DateTime(2026, 11, 5, 8);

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

  group('OutboxController', () {
    late OutboxController outbox;
    setUp(() {
      SendLaterTimes.clock = () => _now;
      outbox = OutboxController(
        app.services,
        c.followUps,
        c.compose,
        refresh: c.refresh,
        notify: c.notify,
      );
    });
    tearDown(() => SendLaterTimes.clock = DateTime.now);

    ScheduledSend scheduleOne() {
      app.services.sender.schedule(
        Draft(
          accountId: c.accountId,
          to: [const MailAddress(localPart: 'bob', domain: 'x.example')],
          subject: 'Quarterly numbers',
          body: 'Here they are, as promised.',
        ),
        _thursday8,
        now: _now,
      );
      return outbox.scheduledSends.all().single;
    }

    test('scheduled mail waits in the outbox', () {
      final s = scheduleOne();
      expect(outbox.outbox, hasLength(1));
      expect(s.at.toLocal(), _thursday8);
    });

    test('another time: it waits for that, and says so', () {
      final s = scheduleOne();
      final friday = DateTime(2026, 11, 6, 8);
      outbox.rescheduleSend(s, friday, 'Sends Friday morning');
      expect(c.lastNotice, 'Sends Friday morning');
      expect(outbox.scheduledSends.all().single.at.toLocal(), friday);
    });

    test('keep writing: it goes back to the compose window', () {
      final s = scheduleOne();
      outbox.editScheduled(s);
      expect(c.drafts.single.subject, 'Quarterly numbers');
      expect(outbox.scheduledSends.all(), isEmpty);
    });

    test('don\'t send: kept as a draft', () {
      final s = scheduleOne();
      outbox.cancelScheduled(s);
      expect(c.lastNotice, startsWith('It won\'t be sent.'));
      expect(outbox.scheduledSends.all(), isEmpty);
    });

    test('send now, and Undo puts it back at its time', () {
      final s = scheduleOne();
      outbox.sendScheduledNow(s);
      expect(c.lastNotice, 'Sending…');
      expect(outbox.scheduledSends.all(), isEmpty);
      c.undoLast();
      expect(outbox.scheduledSends.all().single.at.toLocal(), _thursday8);
    });

    group('how a sent message gets on', () {
      late PendingSend pending;
      late AcceptedSend send;
      final shown = <String>[];
      final failed = SyncFailure(SyncFailureKind.network, 'no route');
      setUp(() {
        shown.clear();
        pending = app.services.sender.send(
          Draft(
            accountId: c.accountId,
            to: [const MailAddress(localPart: 'bob', domain: 'example.com')],
            subject: 'Trip photos',
          ),
          now: _now,
        );
        final entry = outbox.outbox.single;
        send = (id: entry.id, createdAt: entry.createdAt);
      });

      void event(SyncEvent event) => outbox.announceProgress(event, shown.add);
      AccountSynced synced([Set<AcceptedSend> accepted = const {}]) =>
          AccountSynced(
            c.accountId,
            AccountSyncReport(
              replay: const ReplayResult(),
              mailboxes: const {},
            ),
            accepted: accepted,
          );

      test('"Sent" once, when the server took it', () {
        outbox.expectSent(pending);
        event(synced());
        expect(shown, isEmpty, reason: 'only queued');
        event(synced({send}));
        event(synced({send}));
        expect(shown, ['Sent']);
      });

      test('"Sent" also when the sync failed afterwards', () {
        outbox.expectSent(pending);
        event(AccountSyncFailed(c.accountId, failed, accepted: {send}));
        expect(shown, ['Sent']);
      });

      test('undone, refused or not sent here: no "Sent"', () {
        event(synced({send}));
        outbox.expectSent(pending);
        app.services.store.outbox.markFailed(send.id, 'Refused');
        event(synced());
        app.services.sender.undo(pending);
        event(synced());
        // A later message under the same id.
        event(synced({(id: send.id, createdAt: DateTime.utc(2030))}));
        expect(shown, isEmpty);
      });

      test('offline: told once that it waits, not before it was due', () {
        outbox.expectSent(pending);
        event(AccountSyncFailed(c.accountId, failed));
        expect(shown, isEmpty, reason: 'Undo is still offered');
        SendLaterTimes.clock = () => _now.add(const Duration(minutes: 1));
        event(AccountSyncFailed(c.accountId, failed));
        event(AccountSyncFailed(c.accountId, failed));
        expect(shown, [
          'Waiting for a connection. Your message is in the Outbox.',
        ]);
      });

      test('told while sending that it waits: not told again', () {
        outbox.expectSent(pending, offline: true);
        SendLaterTimes.clock = () => _now.add(const Duration(minutes: 1));
        event(AccountSyncFailed(c.accountId, failed));
        expect(shown, isEmpty);
      });
    });

    /// A message sent at once whose send the server refused.
    OutboxEntry failOne() {
      app.services.sender.send(
        Draft(
          accountId: c.accountId,
          to: [const MailAddress(localPart: 'bob', domain: 'x.example')],
          cc: [const MailAddress(localPart: 'carol', domain: 'x.example')],
          subject: 'Trip photos',
          body: 'Here they are.',
          attachments: [
            DraftAttachment(
              fileName: 'beach.jpg',
              mimeType: 'image/jpeg',
              bytes: Uint8List.fromList([1, 2, 3]),
            ),
          ],
        ),
        now: _now,
      );
      final entry = outbox.outbox.single;
      app.services.store.outbox.markFailed(entry.id, 'Recipient rejected');
      return outbox.outbox.single;
    }

    test('a failed send is told about once', () {
      final entry = failOne();
      final shown = <(String, VoidCallback?)>[];
      void show(String message, VoidCallback? open) =>
          shown.add((message, open));
      outbox.announceFailures(show);
      outbox.announceFailures(show);
      expect(shown, hasLength(1));
      expect(shown.single.$1, startsWith('“Trip photos” wasn\'t sent.'));
      // Open takes it back to compose.
      shown.single.$2!();
      expect(c.drafts.single.subject, 'Trip photos');
      expect(outbox.outbox.where((e) => e.id == entry.id), isEmpty);
    });

    test('a failed message goes back to compose with its content', () {
      final entry = failOne();
      expect(OutboxController.canEdit(entry), isTrue);
      outbox.editFailed(entry);
      final draft = c.drafts.single;
      expect(draft.to.single.address, 'bob@x.example');
      expect(draft.cc.single.address, 'carol@x.example');
      expect(draft.subject, 'Trip photos');
      expect(draft.body, contains('Here they are.'));
      expect(draft.attachments.single.fileName, 'beach.jpg');
      expect(draft.attachments.single.bytes, [1, 2, 3]);
      expect(outbox.outbox, isEmpty);
    });

    test('deleting a failed message can be undone', () {
      final entry = failOne();
      outbox.discardSend(entry);
      expect(outbox.outbox, isEmpty);
      expect(c.lastNotice, 'Message deleted.');
      c.undoLast();
      final back = outbox.outbox.single;
      expect(back.state, OutboxState.failed);
      expect(back.data, entry.data);
    });
  });

  group('InvitationController', () {
    late InvitationController invitations;
    setUp(() {
      invitations = InvitationController(
        app.services,
        refresh: c.refresh,
        notify: c.notify,
      );
    });
    tearDown(() => invitations.dispose());

    Future<ReaderReady> openInvite() async {
      final message = app.seedFixture(
        '../invites/outlook-teams-request.eml',
        subject: 'Q4 roadmap review',
        uid: 70,
        receivedAt: DateTime.now().toUtc(),
      );
      return c.reader.readerFor(message);
    }

    test('accepting tells the organizer, with Undo', () async {
      final r = await openInvite();
      final invite = r.view.invite!;
      expect(
        invitations.ownAttendee(r.message, invite)?.email,
        'alice@citusmail.test',
      );
      var changes = 0;
      invitations.changed.addListener(() => changes++);

      expect(invitations.answer(r, CalendarAnswer.accepted), isNull);
      expect(c.lastNotice, 'Accepted. Telling Ana Lima…');
      expect(invitations.answers.of(invite), CalendarAnswer.accepted);
      final queued = app.store.outbox.sends().single;
      expect((queued.action as SendAction).recipients, [
        'ana.lima@contoso.example',
      ]);
      expect(changes, 1);

      c.undoLast();
      expect(app.store.outbox.sends(), isEmpty);
      expect(invitations.answers.of(invite), isNull);
      expect(changes, 2);
    });

    test('a message that isn\'t an invitation can\'t be answered', () async {
      final r = await c.reader.readerFor(c.message('Hello there'));
      expect(
        invitations.answer(r, CalendarAnswer.accepted),
        'This invitation can\'t be answered.',
      );
    });
  });

  group('AccountOrder', () {
    test('reordering notifies', () {
      final order = AccountOrder(app.store);
      addTearDown(order.dispose);
      var changes = 0;
      order.changed.addListener(() => changes++);
      order.reorder([c.accountId]);
      expect(changes, 1);
      expect(app.store.accounts.all().single.id, c.accountId);
    });
  });
}
