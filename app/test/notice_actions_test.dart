// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Archive, Mark as read and Delete on new-mail notifications: the
// buttons offered, what each does to the store and the outbox, and the
// background path Android takes with the app closed.

import 'dart:isolate';
import 'dart:ui';

import 'package:citusmail/src/background/background_notice_actions.dart';
import 'package:citusmail/src/features/security/state/app_lock.dart';
import 'package:citusmail/src/services/app_settings.dart';
import 'package:citusmail/src/services/mail_notices.dart';
import 'package:citusmail/src/services/mail_notifier.dart';
import 'package:citusmail/src/services/notice_actions.dart';
import 'package:citusmail/src/services/secret_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import 'support/test_app.dart';

final class _NoSecrets implements SecretStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// TestApp's folders, plus (or without) a Trash and an Archive.
void _folders(
  MailStore store,
  AccountId id, {
  required bool trash,
  required bool archive,
}) {
  ImapMailboxInfo f(String name, [String? use]) =>
      ImapMailboxInfo(encodedName: name, delimiter: '/', attributes: {?use});
  store.mailboxes.replaceAll(id, [
    f('INBOX'),
    f('Drafts', r'\Drafts'),
    f('Sent', r'\Sent'),
    if (archive) f('Archive', r'\Archive'),
    f('Junk', r'\Junk'),
    f('Projects'),
    if (trash) f('Trash', r'\Trash'),
  ]);
  for (final b in store.mailboxes.forAccount(id)) {
    store.mailboxes.saveSyncState(
      b.id,
      const MailboxSyncState(uidValidity: 1, uidNext: 100),
    );
  }
}

void main() {
  late TestApp app;
  late MailStore store;
  late AccountId account;
  setUp(() async {
    app = await TestApp.create();
    store = app.store;
    account = store.accounts.all().single.id;
    _folders(store, account, trash: true, archive: true);
  });
  tearDown(() => app.dispose());

  StoredMessage message(String subject) => store.messages
      .list(MessageQuery(mailboxIds: [store.mailboxes.inbox(account)!.id]))
      .singleWhere((m) => m.subject == subject);
  List<OutboxAction> queued() => [
    for (final e in store.outbox.all(account)) e.action,
  ];
  AccountId? perform(NoticeAction action, MessageId id) =>
      NoticeActions(store, MailActions(store)).perform(action, id);

  group('NoticeAction ids', () {
    test('each button round-trips through its id', () {
      for (final action in NoticeAction.values) {
        final parsed = NoticeAction.parse(action.idFor(MessageId(4242)));
        expect(parsed?.action, action);
        expect(parsed?.messageId, MessageId(4242));
      }
    });

    test('anything else is not a button', () {
      for (final id in [
        null,
        '',
        'message:4242',
        'copy:4242:482913',
        'archive:',
        'archive:12a',
        'archive:1234567890123456',
        'spam:4242',
        ' read:4242',
      ]) {
        expect(NoticeAction.parse(id), isNull, reason: '$id');
      }
    });
  });

  group('buttons offered', () {
    test('Archive and Delete only where there is a folder for them', () {
      expect(NoticeAction.availableIn(store, account), NoticeAction.values);
      _folders(store, account, trash: false, archive: false);
      expect(NoticeAction.availableIn(store, account), [NoticeAction.read]);
    });

    MailNotice notice({String code = ''}) {
      final m = message('Lunch?');
      return MailNotice(
        id: MailNotices.idFor(m.id),
        title: 'Carol',
        body: 'Lunch?',
        messageId: m.id,
        code: code.isEmpty ? null : code,
      );
    }

    List<String> labels(MailNotice n) => [
      for (final a in MailNotifier.detailsFor(
        store.accounts.all().single,
        n,
        actions: NoticeAction.values,
      ).android!.actions!)
        a.title,
    ];

    test('a message: Archive, Mark as read, Delete on every system', () {
      final m = message('Lunch?');
      final details = MailNotifier.detailsFor(
        store.accounts.all().single,
        notice(),
        actions: NoticeAction.values,
      );
      final ids = [for (final a in NoticeAction.values) a.idFor(m.id)];
      expect([for (final a in details.android!.actions!) a.id], ids);
      expect(
        details.android!.actions!.every(
          (a) => !a.showsUserInterface && a.cancelNotification,
        ),
        isTrue,
      );
      expect([for (final a in details.linux!.actions) a.key], ids);
      expect([for (final a in details.windows!.actions) a.arguments], ids);
    });

    test('with a code: Copy code first, three buttons at most', () {
      expect(labels(notice(code: '482913')), [
        'Copy code',
        'Archive',
        'Mark as read',
      ]);
    });

    test('a summary gets no buttons', () {
      final summary = MailNotice(
        id: MailNotices.summaryId(account),
        title: '2 new emails',
        body: 'Carol, Shop',
        lines: const ['Carol  Lunch?', 'Shop  Weekly deals'],
        isSummary: true,
      );
      expect(labels(summary), isEmpty);
    });
  });

  group('NoticeActions.perform', () {
    test('Archive moves it to Archive and queues the move', () {
      final m = message('Lunch?');
      expect(perform(NoticeAction.archive, m.id), account);
      expect(store.messages.byId(m.id), isNull);
      expect(queued().single, isA<MoveAction>());
    });

    test('Mark as read marks it and queues the flag', () {
      final m = message('Lunch?');
      expect(perform(NoticeAction.read, m.id), account);
      expect(store.messages.byId(m.id)!.flags.seen, isTrue);
      expect(queued().single, isA<SetFlagsAction>());
    });

    test('Mark as read on read mail changes nothing', () {
      final m = message('Lunch?');
      MailActions(store).markRead([m]);
      final before = queued().length;
      expect(perform(NoticeAction.read, m.id), isNull);
      expect(queued(), hasLength(before));
    });

    test('Delete moves it to Trash and queues it', () {
      final m = message('Lunch?');
      expect(perform(NoticeAction.delete, m.id), account);
      expect(store.messages.byId(m.id), isNull);
      expect(queued(), hasLength(1));
    });

    test('no Archive or Trash folder: nothing happens', () {
      _folders(store, account, trash: false, archive: false);
      final m = message('Lunch?');
      expect(perform(NoticeAction.archive, m.id), isNull);
      expect(perform(NoticeAction.delete, m.id), isNull);
      expect(store.messages.byId(m.id), isNotNull);
      expect(queued(), isEmpty);
    });

    test('a message already gone: nothing happens', () {
      for (final action in NoticeAction.values) {
        expect(perform(action, MessageId(987654)), isNull);
      }
      expect(queued(), isEmpty);
    });
  });

  group('BackgroundNoticeActions (app closed)', () {
    late List<AccountId> sent;
    setUp(() => sent = []);

    Future<void> run(NoticeAction action, MessageId id, {bool opens = true}) =>
        BackgroundNoticeActions.run(
          action,
          id,
          // A connection of its own, as the background engine has.
          open: () async =>
              opens ? (MailStore.open(app.path, app.key), _NoSecrets()) : null,
          handOff: (_, _) async => false,
          send: (_, _, accountId) async => sent.add(accountId),
        );

    test('acts on the store and sends the change to the server', () async {
      final m = message('Lunch?');
      await run(NoticeAction.archive, m.id);
      expect(sent, [account]);
      expect(store.messages.byId(m.id), isNull);
      expect(queued().single, isA<MoveAction>());
    });

    test('presses one after another all reach the store', () async {
      final lunch = message('Lunch?');
      final deals = message('Weekly deals');
      await Future.wait([
        run(NoticeAction.read, lunch.id),
        run(NoticeAction.delete, deals.id),
      ]);
      expect(sent, [account, account]);
      expect(store.messages.byId(lunch.id)!.flags.seen, isTrue);
      expect(store.messages.byId(deals.id), isNull);
    });

    test('nothing changed: nothing sent', () async {
      await run(NoticeAction.archive, MessageId(987654));
      expect(sent, isEmpty);
    });

    test('no store yet: nothing happens', () async {
      await run(NoticeAction.read, message('Lunch?').id, opens: false);
      expect(sent, isEmpty);
      expect(message('Lunch?').flags.seen, isFalse);
    });

    test('notifications off: nothing happens', () async {
      AppSettings(store).notifications = false;
      await run(NoticeAction.read, message('Lunch?').id);
      expect(sent, isEmpty);
      expect(message('Lunch?').flags.seen, isFalse);
    });

    test('app lock on: nothing happens', () async {
      AppLock.enabledSetting.write(store.settings, true);
      await run(NoticeAction.read, message('Lunch?').id);
      expect(sent, isEmpty);
      expect(message('Lunch?').flags.seen, isFalse);
    });

    test('a failing send leaves later presses working', () async {
      final lunch = message('Lunch?');
      final failed = BackgroundNoticeActions.run(
        NoticeAction.read,
        lunch.id,
        open: () async => (MailStore.open(app.path, app.key), _NoSecrets()),
        handOff: (_, _) async => false,
        send: (_, _, _) async => throw StateError('offline'),
      );
      await expectLater(failed, throwsStateError);
      await run(NoticeAction.archive, message('Weekly deals').id);
      expect(sent, [account]);
      // The change stays queued for the next sync.
      expect(store.messages.byId(lunch.id)!.flags.seen, isTrue);
    });

    test('taken by the app: nothing done here', () async {
      final m = message('Lunch?');
      await BackgroundNoticeActions.run(
        NoticeAction.read,
        m.id,
        open: () async => (MailStore.open(app.path, app.key), _NoSecrets()),
        handOff: (_, _) async => true,
        send: (_, _, accountId) async => sent.add(accountId),
      );
      expect(sent, isEmpty);
      expect(message('Lunch?').flags.seen, isFalse);
    });
  });

  group('AppNoticeActions (app open)', () {
    late List<(NoticeAction, MessageId)> handled;
    setUp(() {
      handled = [];
      AppNoticeActions.handleWith((action, id) async {
        handled.add((action, id));
        perform(action, id);
      });
    });
    tearDown(() {
      AppNoticeActions.appSyncing(false);
      AppNoticeActions.handleWith(null);
    });

    test('while the app syncs, it takes the button', () async {
      AppNoticeActions.appSyncing(true);
      final m = message('Lunch?');
      expect(await AppNoticeActions.handOff(NoticeAction.read, m.id), isTrue);
      expect(handled, [(NoticeAction.read, m.id)]);
      expect(message('Lunch?').flags.seen, isTrue);
    });

    test('app not syncing: the background acts', () async {
      AppNoticeActions.appSyncing(true);
      AppNoticeActions.appSyncing(false);
      final m = message('Lunch?');
      expect(await AppNoticeActions.handOff(NoticeAction.read, m.id), isFalse);
      expect(handled, isEmpty);
    });

    test('a failing app answers no', () async {
      AppNoticeActions.handleWith((_, _) async => throw StateError('db'));
      AppNoticeActions.appSyncing(true);
      final m = message('Lunch?');
      expect(await AppNoticeActions.handOff(NoticeAction.read, m.id), isFalse);
    });

    test('a stale name times out to the background', () async {
      final dead = ReceivePort()..close();
      IsolateNameServer.registerPortWithName(
        dead.sendPort,
        'citusmail/notice-actions',
      );
      addTearDown(
        () =>
            IsolateNameServer.removePortNameMapping('citusmail/notice-actions'),
      );
      final pressed = AppNoticeActions.handOff(
        NoticeAction.read,
        message('Lunch?').id,
        timeout: const Duration(milliseconds: 50),
      );
      expect(await pressed, isFalse);
      expect(handled, isEmpty);
    });
  });
}
