// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';

import 'package:citusmail/src/services/app_settings.dart';
import 'package:citusmail/src/services/mail_notices.dart';
import 'package:citusmail/src/services/mail_notifier.dart';
import 'package:citusmail/src/services/notice_previews.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import 'support/test_app.dart';

typedef _Shown = ({int id, String? body, NotificationDetails details});

final class _FakePlugin implements FlutterLocalNotificationsPlugin {
  final shown = <_Shown>[];

  @override
  Future<void> show({
    required int id,
    String? title,
    String? body,
    NotificationDetails? notificationDetails,
    String? payload,
  }) async => shown.add((id: id, body: body, details: notificationDetails!));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// What swiping down on an Android notification shows.
String? _expanded(_Shown shown) =>
    switch (shown.details.android!.styleInformation) {
      BigTextStyleInformation(:final bigText) => bigText,
      _ => null,
    };

void main() {
  late TestApp app;
  late Account account;
  late StoredMessage lunch; // Without a preview, as from most servers.
  late _FakePlugin plugin;
  late MailNotifier notifier;
  final asked = <MessageId>[];

  void save(MessageId id, String text, {String type = 'text/plain'}) =>
      app.store.messages.saveBody(
        id,
        utf8.encode(
          'Subject: Lunch?\r\nContent-Type: $type; charset=utf-8\r\n'
          '\r\n$text\r\n',
        ),
        searchableText: text,
        textOnly: true,
      );

  NoticeTextLoader answering(String text, {String type = 'text/plain'}) =>
      (id) async {
        asked.add(id);
        save(id, text, type: type);
      };

  NewMail mail(List<StoredMessage> messages) =>
      NewMail(account.id, messages, total: messages.length);

  setUp(() async {
    app = await TestApp.create();
    account = app.store.accounts.all().single;
    final inbox = app.store.mailboxes.inbox(account.id)!;
    lunch = app.store.messages.byUid(inbox.id, 2)!;
    plugin = _FakePlugin();
    notifier = MailNotifier.forTesting(plugin, NoticeLayout.grouped);
    asked.clear();
  });
  tearDown(() => app.dispose());

  test('the text is downloaded and shown when swiped down', () async {
    await notifier.announce(
      app.store,
      account,
      mail([lunch]),
      loadText: answering(
        '<p>Shall we eat at one?</p><p>My treat.</p>',
        type: 'text/html',
      ),
    );
    expect(asked, [lunch.id]);
    expect(plugin.shown.single.body, 'Lunch?');
    expect(
      _expanded(plugin.shown.single),
      'Lunch?\nShall we eat at one? My treat.',
    );
  });

  test('text on the device is not downloaded again', () async {
    save(lunch.id, 'Shall we eat at one?');
    await notifier.announce(
      app.store,
      account,
      mail([lunch]),
      loadText: answering('Something else'),
    );
    expect(asked, isEmpty);
    expect(_expanded(plugin.shown.single), 'Lunch?\nShall we eat at one?');
  });

  test('offline: still announced, without text', () async {
    await notifier.announce(
      app.store,
      account,
      mail([lunch]),
      loadText: (id) => throw const MailConnectionException('offline'),
    );
    expect(plugin.shown.single.body, 'Lunch?');
    expect(_expanded(plugin.shown.single), isNull);
  });

  test('nothing is downloaded with previews off or the app lock on', () async {
    AppSettings(app.store).notificationPreviews = false;
    await notifier.announce(
      app.store,
      account,
      mail([lunch]),
      loadText: answering('Secret'),
    );
    AppSettings(app.store).notificationPreviews = true;
    app.store.settings.write('lock.enabled', 'on');
    await notifier.announce(
      app.store,
      account,
      mail([lunch]),
      loadText: answering('Secret'),
    );
    expect(asked, isEmpty);
    expect(plugin.shown, hasLength(2));
    expect(plugin.shown.map(_expanded), [null, null]);
  });

  test('mail archived while its text downloads is not announced', () async {
    await notifier.announce(
      app.store,
      account,
      mail([lunch]),
      loadText: (id) async {
        save(id, 'Shall we eat at one?');
        MailActions(app.store)
            .move([lunch], MailActions.archiveFolder(app.store, account.id)!);
      },
    );
    expect(plugin.shown, isEmpty);
  });

  test('a code found in the text gets its Copy code button', () async {
    await notifier.announce(
      app.store,
      account,
      mail([lunch]),
      loadText: (id) async {
        save(id, 'Use 482913 to sign in.');
        app.store.messages.setCode(id, '482913');
      },
    );
    expect(
      plugin.shown.single.details.android!.actions!.first.title,
      'Copy code',
    );
  });

  test('a slow server holds the notification up only so long', () async {
    final texts = await NoticePreviews.of(
      app.store,
      [lunch],
      load: (_) => Completer<void>().future,
      patience: const Duration(milliseconds: 20),
    );
    expect(texts, isEmpty);
  });

  test('text that takes too long to read is left out', () async {
    save(lunch.id, 'Shall we eat at one?');
    final texts = await NoticePreviews.of(app.store, [
      lunch,
    ], patience: Duration.zero);
    expect(texts, isEmpty);
  });

  test('long text is cut at a word; padding characters are dropped', () async {
    await notifier.announce(
      app.store,
      account,
      mail([lunch]),
      loadText: answering('Hello\u200B\u034F ${'word ' * 200}'),
    );
    final preview = _expanded(plugin.shown.single)!.split('\n').last;
    expect(preview, startsWith('Hello word word'));
    expect(preview, endsWith('word…'));
    expect(
      preview.length,
      inInclusiveRange(400, MailNotices.expandedPreviewLength + 1),
    );
  });
}
