// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// New-mail notifications go once their mail is read, archived, deleted
// or moved: here, by a notification button, or as a sync sees it on the
// server. The account's summary goes with the last of them.

import 'package:citusmail/src/background/background_notice_actions.dart';
import 'package:citusmail/src/features/security/state/app_lock.dart';
import 'package:citusmail/src/services/mail_notices.dart';
import 'package:citusmail/src/services/mail_notifier.dart';
import 'package:citusmail/src/services/notice_actions.dart';
import 'package:citusmail/src/services/secret_store.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import 'support/test_app.dart';

final class _FakePlugin implements FlutterLocalNotificationsPlugin {
  final shown = <(int, String?, NotificationDetails?)>[];
  final cancelled = <int>[];

  @override
  Future<void> show({
    required int id,
    String? title,
    String? body,
    NotificationDetails? notificationDetails,
    String? payload,
  }) async => shown.add((id, title, notificationDetails));

  @override
  Future<void> cancel({required int id, String? tag}) async =>
      cancelled.add(id);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _NoSecrets implements SecretStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late TestApp app;
  late MailStore store;
  late Account account;
  late _FakePlugin plugin;
  late int summary;
  setUp(() async {
    app = await TestApp.create();
    store = app.store;
    account = store.accounts.all().single;
    plugin = _FakePlugin();
    summary = MailNotices.summaryId(account.id);
  });
  tearDown(() => app.dispose());

  StoredMessage message(String subject) => store.messages
      .list(MessageQuery(mailboxIds: [store.mailboxes.inbox(account.id)!.id]))
      .singleWhere((m) => m.subject == subject);
  StoredMailbox archive() => store.mailboxes
      .forAccount(account.id)
      .singleWhere((b) => b.encodedName == 'Archive');
  int idOf(StoredMessage m) => MailNotices.idFor(m.id);

  Future<MailNotifier> announced(
    List<StoredMessage> mail, {
    NoticeLayout layout = NoticeLayout.grouped,
  }) async {
    final notifier = MailNotifier.forTesting(plugin, layout);
    await notifier.announce(
      store,
      account,
      NewMail(account.id, mail, total: mail.length),
    );
    plugin.shown.clear();
    return notifier;
  }

  test('read here: its notification goes, the summary updates', () async {
    final lunch = message('Lunch?');
    final parcel = message('Your parcel');
    final notifier = await announced([lunch, parcel]);
    MailActions(store).markRead([lunch]);
    await notifier.withdrawHandled(store, account.id);
    expect(plugin.cancelled, [idOf(lunch)]);
    // Still one new: reposted without a sound.
    final (id, title, details) = plugin.shown.single;
    expect(id, summary);
    expect(title, '1 new email');
    expect(details!.android!.silent, isTrue);
  });

  test('archived: the last one takes the summary with it', () async {
    final lunch = message('Lunch?');
    final parcel = message('Your parcel');
    final notifier = await announced([lunch, parcel]);
    MailActions(store).markRead([lunch]);
    await notifier.withdrawHandled(store, account.id);
    plugin.shown.clear();
    MailActions(store).move([parcel], archive());
    await notifier.withdrawHandled(store, account.id);
    expect(plugin.cancelled, [idOf(lunch), idOf(parcel), summary]);
    expect(plugin.shown, isEmpty);
  });

  test('deleted: one notification, no summary to touch', () async {
    final lunch = message('Lunch?');
    final notifier = await announced([lunch]);
    MailActions(store).delete([lunch]);
    await notifier.withdrawHandled(store, account.id);
    expect(plugin.cancelled, [idOf(lunch)]);
    expect(plugin.shown, isEmpty);
  });

  test('read on another device: the sync seeing it clears both', () async {
    final lunch = message('Lunch?');
    final parcel = message('Your parcel');
    final notifier = await announced([lunch, parcel]);
    // As a sync writes the server's flags.
    store.messages.updateFlags(store.mailboxes.inbox(account.id)!.id, [
      for (final m in [lunch, parcel])
        (uid: m.uid, flags: MessageFlags.fromImap([r'\Seen']), modSeq: null),
    ]);
    await notifier.withdrawHandled(store, account.id);
    expect(plugin.cancelled, [idOf(lunch), idOf(parcel), summary]);
  });

  test('nothing handled: nothing cancelled or posted', () async {
    final notifier = await announced([message('Lunch?')]);
    await notifier.withdrawHandled(store, account.id);
    await notifier.withdrawHandled(store, account.id);
    expect(plugin.cancelled, isEmpty);
    expect(plugin.shown, isEmpty);
  });

  test('each notification is taken down once', () async {
    final lunch = message('Lunch?');
    final notifier = await announced([lunch, message('Your parcel')]);
    MailActions(store).markRead([lunch]);
    await notifier.withdrawHandled(store, account.id);
    await notifier.withdrawHandled(store, account.id);
    expect(plugin.cancelled, [idOf(lunch)]);
  });

  test('app lock on: the summary still says only how many', () async {
    AppLock.enabledSetting.write(store.settings, true);
    final lunch = message('Lunch?');
    final notifier = await announced([lunch, message('Your parcel')]);
    MailActions(store).markRead([lunch]);
    await notifier.withdrawHandled(store, account.id);
    final (id, title, _) = plugin.shown.single;
    expect(id, summary);
    expect(title, 'New mail');
  });

  test('desktop: "And N more" stays until none is left', () async {
    final lunch = message('Lunch?');
    final parcel = message('Your parcel');
    final notifier = MailNotifier.forTesting(plugin, NoticeLayout.separate);
    // Two of three shown, the third under "And 1 more".
    await notifier.announce(
      store,
      account,
      NewMail(account.id, [lunch, parcel], total: 3),
    );
    plugin.shown.clear();
    MailActions(store).markRead([lunch]);
    await notifier.withdrawHandled(store, account.id);
    expect(plugin.cancelled, [idOf(lunch)]);
    expect(plugin.shown, isEmpty);
    MailActions(store).markRead([message('Your parcel')]);
    await notifier.withdrawHandled(store, account.id);
    expect(plugin.cancelled, [idOf(lunch), idOf(parcel), summary]);
  });

  test(
    'a button pressed with the app closed settles on its own connection',
    () async {
      final lunch = message('Lunch?');
      await announced([lunch]);
      final cleared = <AccountId>[];
      await BackgroundNoticeActions.run(
        NoticeAction.archive,
        lunch.id,
        open: () async => (MailStore.open(app.path, app.key), _NoSecrets()),
        handOff: (_, _) async => false,
        send: (_, _, _) async {},
        done: (other, accountId) async {
          cleared.add(accountId);
          await MailNotifier.forTesting(
            plugin,
            NoticeLayout.grouped,
          ).withdrawHandled(other, accountId);
        },
      );
      expect(cleared, [account.id]);
      expect(plugin.cancelled, [idOf(lunch)]);
    },
  );

  group('removing the account', () {
    String noted() =>
        StringSetting('notify.shown.${account.id.value}').read(store.settings);

    test('takes down its notifications and what was noted', () async {
      final lunch = message('Lunch?');
      final parcel = message('Your parcel');
      final notifier = await announced([lunch, parcel]);
      expect(noted(), isNotEmpty);
      await app.services.removeAccount(account, notifier: notifier);
      expect(plugin.cancelled, [idOf(lunch), idOf(parcel), summary]);
      expect(plugin.shown, isEmpty);
      expect(noted(), isEmpty);
      expect(store.accounts.all(), isEmpty);
    });

    test(
      'with no notifications shown here, what was noted still goes',
      () async {
        await announced([message('Lunch?')]);
        await app.services.removeAccount(account);
        expect(noted(), isEmpty);
      },
    );
  });
}
