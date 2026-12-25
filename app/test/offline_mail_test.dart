// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// "Available offline": when it may run (Android: Wi-Fi, charging, the
// battery not low; a desktop: not on battery), the app's runs in
// batches, the Android work's gating, "Free up space", the reader on an
// email stored as text alone, and the "Offline" line.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:citusmail/src/background/background_offline.dart';
import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/compose/state/compose_starter.dart';
import 'package:citusmail/src/features/found/state/events_model.dart';
import 'package:citusmail/src/features/found/state/subscriptions_model.dart';
import 'package:citusmail/src/features/found/state/trips_model.dart';
import 'package:citusmail/src/features/inbox/state/mail_counts.dart';
import 'package:citusmail/src/features/inbox/state/mail_location.dart';
import 'package:citusmail/src/features/inbox/state/message_list_model.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/reader/state/reader_controller.dart';
import 'package:citusmail/src/features/reader/state/reader_state.dart';
import 'package:citusmail/src/features/settings/state/setting_id.dart';
import 'package:citusmail/src/features/settings/ui/offline_settings.dart';
import 'package:citusmail/src/features/settings/ui/settings_page.dart';
import 'package:citusmail/src/services/embedding_model.dart';
import 'package:citusmail/src/services/offline_mail.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:mail_trust/mail_trust.dart';
import 'package:mail_view/mail_view.dart';

import 'support/appointment_mail.dart';
import 'support/event_mail.dart';
import 'support/test_app.dart';
import 'support/trip_mail.dart';

/// Counts how often a server is asked for; reaches none.
final class _CountingConnector implements MailConnector {
  int imapCalls = 0;

  @override
  Future<ImapClient> imap(Account account) async {
    imapCalls++;
    throw const MailConnectionException('offline (test)');
  }

  @override
  Future<SmtpClient> smtp(Account account) async =>
      throw const MailConnectionException('offline (test)');

  @override
  Future<ManageSieveClient> sieve(Account account) async =>
      throw const MailConnectionException('offline (test)');
}

const _plugged = PowerState(charging: true, unmetered: true);

/// An email's text alone, as "Available offline" stores it: the header
/// and its text parts, without the PDF it came with.
Uint8List _textOnly(String subject) => Uint8List.fromList(
  utf8.encode(
    [
      'From: Carol <carol@x.example>',
      'Subject: $subject',
      'MIME-Version: 1.0',
      'Content-Type: multipart/mixed; boundary="b1"',
      '',
      '--b1',
      'Content-Type: multipart/alternative; boundary="b2"',
      '',
      '--b2',
      'Content-Type: text/plain; charset="utf-8"',
      '',
      'Lunch at noon? The menu is attached.',
      '--b2',
      'Content-Type: text/html; charset="utf-8"',
      '',
      '<p>Lunch at <b>noon</b>? The menu is attached.</p>',
      '--b2--',
      '',
      '--b1--',
      '',
    ].join('\r\n'),
  ),
);

void main() {
  group('when it may run', () {
    test('Android: only on Wi-Fi, while charging, the battery not low and '
        'battery saving off', () {
      Duration? pace({
        bool charging = true,
        bool? unmetered = true,
        bool low = false,
        bool saving = false,
      }) => offlinePace(
        PowerState(
          charging: charging,
          unmetered: unmetered,
          batteryLow: low,
          powerSave: saving,
        ),
        android: true,
      );
      expect(pace(), isNotNull);
      expect(pace(charging: false), isNull, reason: 'unplugged');
      expect(pace(unmetered: false), isNull, reason: 'mobile data');
      expect(pace(unmetered: null), isNull, reason: 'the network unknown');
      expect(pace(low: true), isNull, reason: 'battery low');
      expect(pace(saving: true), isNull, reason: 'battery saving');
      expect(offlinePace(PowerState.unknown, android: true), isNull);
    });

    test('a desktop: briskly on mains, slowly when it cannot tell, never on '
        'battery', () {
      expect(
        offlinePace(const PowerState(charging: true), android: false),
        const Duration(seconds: 1),
      );
      expect(
        offlinePace(PowerState.unknown, android: false),
        const Duration(seconds: 5),
      );
      expect(
        offlinePace(const PowerState(charging: false), android: false),
        isNull,
      );
      expect(
        offlinePace(
          const PowerState(charging: true, powerSave: true),
          android: false,
        ),
        isNull,
      );
    });
  });

  group('the app', () {
    late TestApp app;
    setUp(() async => app = await TestApp.create());
    tearDown(() => app.dispose());

    test('batches while the power allows, over the chosen range, newest '
        'first; it stops when unplugged and goes on from there', () async {
      final now = DateTime.utc(2026, 11, 29, 12);
      final asked = <({DateTime? since, int? max})>[];
      var left = 100;
      var power = _plugged;
      late final OfflineMail offline;
      offline = OfflineMail(
        app.store,
        android: true,
        now: () => now,
        batch: 25,
        power: () async => power,
        prefetch: ({since, max}) async {
          asked.add((since: since, max: max));
          final fetched = left < max! ? left : max;
          left -= fetched;
          // Unplugged after the second batch.
          if (asked.length == 2) power = const PowerState(charging: false);
          return PrefetchResult(
            fetched: fetched,
            left: left,
            stoppedEarly: false,
          );
        },
        free: (_) async => 0,
      );
      addTearDown(offline.dispose);
      expect(offline.range, OfflineRange.quarter, reason: 'the default');

      expect(await offline.run(), 50);
      expect(asked, hasLength(2));
      expect(asked.first.since, now.subtract(const Duration(days: 90)));
      expect(asked.first.max, 25);

      // Plugged in again: it goes on with the rest.
      power = _plugged;
      offline.range = OfflineRange.month;
      expect(await offline.run(), 50);
      expect(asked.last.since, now.subtract(const Duration(days: 30)));
      expect(left, 0);
      expect(offline.fetched, 100);
    });

    test('off, or on mobile data: nothing is downloaded', () async {
      var calls = 0;
      var power = const PowerState(charging: true, unmetered: false);
      final offline = OfflineMail(
        app.store,
        android: true,
        power: () async => power,
        prefetch: ({since, max}) async {
          calls++;
          return PrefetchResult.none;
        },
        free: (_) async => 0,
      );
      addTearDown(offline.dispose);
      expect(await offline.run(), 0);
      expect(calls, 0, reason: 'mobile data');
      power = _plugged;
      OfflineRange.setting.write(app.store.settings, OfflineRange.off);
      expect(await offline.run(), 0);
      expect(calls, 0, reason: 'off');
    });

    /// [OfflineMail] on [app] with [power], its changes from [changes]
    /// and syncs from [events]; [prefetch] counts the batches.
    ({OfflineMail offline, List<int> batches}) withPower(
      PowerState Function() power, {
      required StreamController<void> changes,
      required StreamController<SyncEvent> events,
      int left = 50,
      void Function(int batch)? during,
    }) {
      final batches = <int>[];
      final offline = OfflineMail(
        app.store,
        android: true,
        power: () async => power(),
        powerChanges: () => changes.stream,
        prefetch: ({since, max}) async {
          batches.add(batches.length + 1);
          during?.call(batches.length);
          final fetched = left < max! ? left : max;
          left -= fetched;
          return PrefetchResult(
            fetched: fetched,
            left: left,
            stoppedEarly: false,
          );
        },
        free: (_) async => 0,
        batch: 10,
        delay: const Duration(milliseconds: 1),
        firstDelay: const Duration(milliseconds: 1),
      );
      addTearDown(offline.dispose);
      offline.start(events.stream);
      return (offline: offline, batches: batches);
    }

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 500 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(done(), isTrue);
    }

    test('paused off the charger, it starts again when the phone is '
        'plugged in, and listens for that only while paused', () async {
      final changes = StreamController<void>.broadcast();
      addTearDown(changes.close);
      final events = StreamController<SyncEvent>.broadcast();
      addTearDown(events.close);
      var power = const PowerState(charging: false, unmetered: true);
      final (:offline, :batches) = withPower(
        () => power,
        changes: changes,
        events: events,
      );

      await until(() => offline.activity == OfflineActivity.paused);
      expect(offline.paused, OfflinePause.charging);
      expect(batches, isEmpty);
      expect(changes.hasListener, isTrue);

      // Plugged in: Android says so, and the rest is downloaded.
      power = _plugged;
      changes.add(null);
      await until(() => offline.activity == OfflineActivity.done);
      expect(batches, hasLength(5));
      expect(offline.fetched, 50);
      expect(offline.paused, isNull);
      expect(changes.hasListener, isFalse, reason: 'not paused any more');
    });

    test('paused on a computer on battery, the next sync (even without new '
        'mail) tries again', () async {
      final changes = StreamController<void>.broadcast();
      addTearDown(changes.close);
      final events = StreamController<SyncEvent>.broadcast();
      addTearDown(events.close);
      var power = const PowerState(charging: true, unmetered: false);
      final (:offline, :batches) = withPower(
        () => power,
        changes: changes,
        events: events,
      );
      await until(() => offline.activity == OfflineActivity.paused);
      expect(offline.paused, OfflinePause.wifi);

      power = _plugged;
      final inbox = app.store.mailboxes.inbox(
        app.store.accounts.all().single.id,
      )!;
      events.add(
        AccountSynced(
          app.store.accounts.all().single.id,
          AccountSyncReport(
            replay: const ReplayResult(),
            mailboxes: {
              inbox.id: const MailboxSyncResult(method: SyncMethod.qresync),
            },
          ),
        ),
      );
      await until(() => offline.activity == OfflineActivity.done);
      expect(batches, hasLength(5));
    });

    test(
      'turned off during a run, it stops after the batch under way',
      () async {
        final changes = StreamController<void>.broadcast();
        addTearDown(changes.close);
        final events = StreamController<SyncEvent>.broadcast();
        addTearDown(events.close);
        late final OfflineMail offline;
        final run = withPower(
          () => _plugged,
          changes: changes,
          events: events,
          during: (batch) {
            if (batch == 2) offline.range = OfflineRange.off;
          },
        );
        offline = run.offline;
        await until(() => run.batches.length >= 2 && !offline.running);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(run.batches, [1, 2], reason: 'none after Off');
        expect(offline.activity, OfflineActivity.idle);

        // On again: it goes on with the rest.
        offline.range = OfflineRange.quarter;
        await until(() => offline.activity == OfflineActivity.done);
        expect(run.batches, hasLength(5));
      },
    );

    test(
      'no server reached: failed, and tried again after the next sync',
      () async {
        var reachable = false;
        final offline = OfflineMail(
          app.store,
          android: true,
          power: () async => _plugged,
          prefetch: ({since, max}) async => reachable
              ? PrefetchResult.none
              : const PrefetchResult(
                  fetched: 0,
                  left: 10,
                  stoppedEarly: false,
                  unreachable: 1,
                ),
          free: (_) async => 0,
        );
        addTearDown(offline.dispose);
        await offline.run();
        expect(offline.activity, OfflineActivity.failed);
        reachable = true;
        await offline.run();
        expect(offline.activity, OfflineActivity.done);
      },
    );

    test('only an email that can\'t be read left: done, not failed', () async {
      final offline = OfflineMail(
        app.store,
        android: true,
        power: () async => _plugged,
        prefetch: ({since, max}) async =>
            const PrefetchResult(fetched: 0, left: 1, stoppedEarly: false),
        free: (_) async => 0,
      );
      addTearDown(offline.dispose);
      await offline.run();
      expect(offline.activity, OfflineActivity.done);
    });

    test('"Free up space" keeps the emails opened in the last 30 days, and '
        'whole messages', () async {
      final inbox = app.store.mailboxes.inbox(
        app.store.accounts.all().single.id,
      )!;
      MessageId id(int uid) => app.store.messages.byUid(inbox.id, uid)!.id;
      for (final uid in [2, 3, 4]) {
        app.store.messages.saveBody(
          id(uid),
          _textOnly('Message $uid'),
          searchableText: 'text $uid',
          textOnly: true,
        );
      }
      app.store.messages.markOpened(id(2));
      app.store.messages.markOpened(
        id(3),
        at: DateTime.now().subtract(const Duration(days: 40)),
      );
      final offline = app.services.offlineMail;
      final before = await offline.space();
      expect(before.count, 3);
      expect(before.bytes, greaterThan(0));

      expect(await offline.freeUpSpace(), 2);
      expect(app.store.messages.body(id(2)), isNotNull, reason: 'opened now');
      expect(app.store.messages.body(id(3)), isNull, reason: 'long ago');
      expect(app.store.messages.body(id(4)), isNull, reason: 'never opened');
      expect(
        app.store.messages.fullBody(id(1)),
        isNotNull,
        reason: 'a whole message stays',
      );
      expect(app.store.messages.byId(id(4)), isNotNull, reason: 'the email');
      expect((await offline.space()).count, 1);
    });

    test('the reader shows an email stored as text alone, with its files '
        'listed and not downloaded', () async {
      final list = MessageListModel(app.store)..show(const InboxLocation());
      addTearDown(list.dispose);
      final counts = CountsController(
        app.store,
        list,
        FollowUpReminders(app.store),
      );
      addTearDown(counts.dispose);
      final compose = ComposeStarter(
        app.services,
        accountInView: () => null,
        notify: (_, {undo}) {},
      );
      addTearDown(compose.dispose);
      final reader = ReaderController(
        app.services,
        list,
        counts,
        compose,
        refresh: () {},
      );
      addTearDown(reader.dispose);
      final inbox = app.store.mailboxes.inbox(
        app.store.accounts.all().single.id,
      )!;
      final lunch = app.store.messages.byUid(inbox.id, 2)!;
      app.store.messages.saveBody(
        lunch.id,
        _textOnly('Lunch?'),
        searchableText: 'Lunch at noon',
        textOnly: true,
      );
      app.store.messages.setHeader(lunch.id, FilePart.storedHeader, [
        const FilePart(
          name: 'menu.pdf',
          mimeType: 'application/pdf',
          size: 52000,
        ).encode(),
      ]);

      await reader.open(lunch);
      final ready = reader.reader.value as ReaderReady;
      expect(ready.textOnly, isTrue);
      expect(ready.trust.attachment('menu.pdf'), isNull);
      expect(ready.view.body.plainText, contains('Lunch at noon?'));
      expect(ready.view.attachments, isEmpty);
      expect([for (final f in ready.files) f.name], ['menu.pdf']);

      // A risky file, listed but not downloaded, is checked by its name.
      app.store.messages.setHeader(lunch.id, FilePart.storedHeader, [
        const FilePart(
          name: 'menu.pdf.exe',
          mimeType: 'application/octet-stream',
          size: 52000,
        ).encode(),
      ]);
      final risky = await reader.readerFor(lunch);
      expect(risky.trust.attachment('menu.pdf.exe'), isNotNull);
      expect(risky.trust.level, isNot(TrustLevel.ok));

      // The whole message can't be downloaded (offline): the text stays.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final still = reader.reader.value as ReaderReady;
      expect(still.textOnly, isTrue);
      expect(app.store.messages.isTextOnly(lunch.id), isTrue);
      // Opened now: "Free up space" keeps it.
      expect(await app.services.offlineMail.freeUpSpace(), 0);
      expect(app.store.messages.body(lunch.id), isNotNull);
    });
  });

  group('the Found pages', () {
    late TestApp app;
    setUp(() async => app = await TestApp.create());
    tearDown(() => app.dispose());

    /// Stores [text] as the text alone of the email with [subject].
    void textOf(String subject, String text) {
      final m = app.store.messages
          .list(const MessageQuery(limit: 1000))
          .firstWhere((m) => m.subject == subject);
      final raw = [
        'From: ${m.from!.displayName} <${m.from!.address}>',
        'Subject: $subject',
        'MIME-Version: 1.0',
        'Content-Type: multipart/alternative; boundary="b"',
        '',
        '--b',
        'Content-Type: text/plain; charset="utf-8"',
        '',
        text,
        '--b',
        'Content-Type: text/html; charset="utf-8"',
        '',
        '<p>$text</p>',
        '--b--',
        '',
      ].join('\r\n');
      app.store.messages.saveBody(
        m.id,
        Uint8List.fromList(utf8.encode(raw)),
        searchableText: text,
        textOnly: true,
      );
    }

    test('Events, Trips and Subscriptions read the text kept for offline '
        'reading, not only the preview', () async {
      final now = DateTime.now().toUtc();
      seedEvents(app.store, now: now);
      seedTrips(app.store, now: now);
      final inbox = app.store.mailboxes.inbox(
        app.store.accounts.all().single.id,
      )!;
      app.store.messages.upsertSummaries(inbox.id, [
        for (final (i, daysAgo) in [5, 35, 65].indexed)
          MessageSummary(
            uid: 300 + i,
            receivedAt: now.subtract(Duration(days: daysAgo)),
            subject: 'Your StreamFlix receipt',
            from: const MailAddress(
              displayName: 'StreamFlix',
              localPart: 'info',
              domain: 'mailer.streamflix.example',
            ),
            snippet: 'Your membership has been renewed.',
          ),
      ]);

      // From the previews alone.
      final events = await findEvents(app.store, now);
      expect(events.all.map((e) => e.title), isNot(contains('Swan Lake')));
      final ballet = events.toRead.single;
      var subscriptions = await findSubscriptions(
        app.store,
        now,
        monthlyRenewals: true,
      );
      expect(
        subscriptions.all.where(
          (s) => s.company.contains('streamflix') && s.amount != null,
        ),
        isEmpty,
        reason: 'no price in the previews',
      );

      // Their text, downloaded ahead of time.
      textOf(
        'Your e-tickets for Swan Lake',
        'Your booking is confirmed. Swan Lake, ${appointmentDayText(now, 10)} '
            'at 7:00 PM. Booking reference: CB-55120. Venue: Royal Hall.',
      );
      expect(app.store.messages.isTextOnly(ballet), isTrue);
      for (final m in app.store.messages.list(
        const MessageQuery(limit: 1000),
      )) {
        if (m.subject == 'Your StreamFlix receipt') {
          app.store.messages.saveBody(
            m.id,
            Uint8List.fromList(
              utf8.encode(
                'From: StreamFlix <info@mailer.streamflix.example>\r\n'
                'Subject: Your StreamFlix receipt\r\n'
                'Content-Type: text/plain; charset=utf-8\r\n\r\n'
                'Your membership has been renewed. Total S\$17.98\r\n',
              ),
            ),
            searchableText: 'Total S\$17.98',
            textOnly: true,
          );
        }
      }
      textOf(
        'Expedia travel confirmation - Hotel in Hong Kong',
        'Your trip is booked! Hotel Lumen, Hong Kong. Itinerary number: '
            '7301234567. Check-in: ${tripDayText(now, 10)}. Check-out: '
            '${tripDayText(now, 13)}.',
      );

      final after = await findEvents(app.store, now);
      expect(after.all.map((e) => e.title), contains('Swan Lake'));
      expect(after.toRead, isEmpty, reason: 'nothing left to download');
      subscriptions = await findSubscriptions(
        app.store,
        now,
        monthlyRenewals: true,
      );
      expect(
        subscriptions.all
            .firstWhere((s) => s.company.contains('streamflix'))
            .amount
            ?.toString(),
        contains('17.98'),
      );
      final trips = await findTrips(app.store, now);
      expect(
        trips.toRead,
        isNot(contains(app.store.messages.search('Hotel Lumen').single.id)),
      );
    });
  });

  group('Settings', () {
    late TestApp app;
    setUp(() async => app = await TestApp.create());
    tearDown(() => app.dispose());

    test('the subtitle says what it is doing', () {
      String state(
        OfflineActivity activity, {
        OfflineRange range = OfflineRange.quarter,
        OfflinePause? paused,
        bool android = true,
        bool kept = false,
      }) => OfflineMailSettings.state(
        range,
        activity,
        paused: paused,
        android: android,
        kept: kept,
      );
      expect(
        state(OfflineActivity.done, range: OfflineRange.off),
        'Off. Emails you haven\'t opened show only their preview without a '
        'connection.',
      );
      expect(
        state(OfflineActivity.idle, range: OfflineRange.off, kept: true),
        'Off. The text already downloaded stays until you free up space.',
      );
      expect(
        state(OfflineActivity.idle),
        'Read recent mail in full without a connection. Never attachments.',
      );
      expect(
        state(OfflineActivity.downloading),
        'Downloading the text of your mail. Never attachments.',
      );
      expect(
        state(OfflineActivity.done),
        'Ready: mail from the last 90 days opens in full without a '
        'connection.',
      );
      expect(
        state(OfflineActivity.done, range: OfflineRange.all),
        'Ready: all your mail opens in full without a connection.',
      );
      expect(
        state(OfflineActivity.failed),
        'Couldn\'t reach your mail server. Tries again after the next sync.',
      );
      final paused = {
        OfflinePause.chargingOnWifi:
            'Paused until the phone is charging on Wi-Fi.',
        OfflinePause.charging: 'Paused until the phone is charging.',
        OfflinePause.wifi: 'Paused on mobile data. Waits for Wi-Fi.',
        OfflinePause.batterySaver: 'Paused while battery saver is on.',
        OfflinePause.batteryLow: 'Paused while the battery is low.',
      };
      for (final MapEntry(:key, :value) in paused.entries) {
        expect(state(OfflineActivity.paused, paused: key), value);
      }
      expect(
        state(
          OfflineActivity.paused,
          paused: OfflinePause.charging,
          android: false,
        ),
        'Paused while on battery. Starts again when plugged in.',
      );
    });

    test('why it waits', () {
      OfflinePause? pause(PowerState power, {bool android = true}) =>
          offlinePause(power, android: android);
      expect(pause(_plugged), isNull);
      expect(
        pause(const PowerState(charging: false, unmetered: false)),
        OfflinePause.chargingOnWifi,
      );
      expect(
        pause(const PowerState(charging: false, unmetered: true)),
        OfflinePause.charging,
      );
      expect(
        pause(const PowerState(charging: true, unmetered: false)),
        OfflinePause.wifi,
      );
      expect(
        pause(
          const PowerState(charging: true, unmetered: true, powerSave: true),
        ),
        OfflinePause.batterySaver,
      );
      expect(
        pause(
          const PowerState(charging: true, unmetered: true, batteryLow: true),
        ),
        OfflinePause.batteryLow,
      );
      expect(pause(PowerState.unknown, android: false), isNull);
      expect(
        pause(const PowerState(charging: false), android: false),
        OfflinePause.charging,
      );
    });

    testWidgets('the tile shows it paused as soon as Settings opens', (
      tester,
    ) async {
      final offline = OfflineMail(
        app.store,
        android: true,
        power: () async => const PowerState(charging: false, unmetered: true),
        prefetch: ({since, max}) async => PrefetchResult.none,
        free: (_) async => 0,
      );
      addTearDown(offline.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: CitusmailTheme.light(),
          home: Scaffold(
            body: OfflineMailSettings(
              offline: offline,
              explained: (summary, _) => Text(summary),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Paused until the phone is charging.'), findsOneWidget);
    });

    testWidgets('"Available offline": how far back, the space it takes and '
        '"Free up space"', (tester) async {
      final inbox = app.store.mailboxes.inbox(
        app.store.accounts.all().single.id,
      )!;
      for (final uid in [2, 3]) {
        app.store.messages.saveBody(
          app.store.messages.byUid(inbox.id, uid)!.id,
          Uint8List.fromList(List.filled(300 * 1024, 0x61)),
          searchableText: '',
          textOnly: true,
        );
      }
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: CitusmailTheme.light(),
          home: SettingsPage(
            services: app.services,
            isAndroid: false,
            show: SettingId.offlineMail,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Available offline'), findsWidgets);
      expect(find.text('Last 90 days'), findsOneWidget, reason: 'the default');
      expect(find.text('Offline mail: 600 KB'), findsOneWidget);

      // A longer range (a shorter one removes the older text itself,
      // offline_prune_test).
      await tester.ensureVisible(find.text('Last 90 days'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Last 90 days'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Last year').last);
      await tester.pumpAndSettle();
      expect(OfflineRange.read(app.store), OfflineRange.year);
      expect(find.text('Offline mail: 600 KB'), findsOneWidget);

      // Free up space: done in the worker.
      await tester.ensureVisible(find.byKey(const ValueKey('offline-free')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('offline-free')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 500)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Offline mail: 0 B'), findsOneWidget);
      expect(find.text('Freed 600 KB'), findsOneWidget);
      expect(app.store.messages.textOnlySpace().count, 0);
    });
  });

  group('the Android work', () {
    late TestApp app;
    setUp(() async => app = await TestApp.create());
    tearDown(() => app.dispose());

    test('nothing connects unless the phone is on Wi-Fi and charging, with '
        'the battery not low, and it is on', () async {
      final connector = _CountingConnector();
      final engine = SyncEngine(app.store, connector);
      addTearDown(engine.dispose);
      app.store.messages.upsertSummaries(
        app.store.mailboxes.inbox(app.store.accounts.all().single.id)!.id,
        [
          MessageSummary(
            uid: 40,
            subject: 'Recent',
            receivedAt: DateTime.now().toUtc(),
          ),
        ],
      );

      var asked = 0;
      for (final power in const [
        PowerState(charging: false, unmetered: true),
        PowerState(charging: true, unmetered: false),
        PowerState(charging: true, unmetered: true, batteryLow: true),
        PowerState(charging: true, unmetered: true, powerSave: true),
      ]) {
        final result = await BackgroundOffline.run(
          app.store,
          engine,
          power: () async {
            asked++;
            return power;
          },
        );
        expect(result.fetched, 0);
        expect(result.stoppedEarly, isTrue, reason: '$power');
      }
      expect(asked, 4, reason: 'asked before the first batch');
      expect(connector.imapCalls, 0);

      // All of it holds: it tries (the server can't be reached here).
      final tried = await BackgroundOffline.run(
        app.store,
        engine,
        power: () async => _plugged,
      );
      expect(connector.imapCalls, greaterThan(0));
      expect(tried.unreachable, 1);
      expect(tried.left, greaterThan(0), reason: 'left for the next run');

      // Off: the phone isn't even asked.
      OfflineRange.setting.write(app.store.settings, OfflineRange.off);
      final calls = connector.imapCalls;
      final off = await BackgroundOffline.run(
        app.store,
        engine,
        power: () async {
          asked++;
          return _plugged;
        },
      );
      expect(off.fetched, 0);
      expect(asked, 4);
      expect(connector.imapCalls, calls);
    });
  });

  group('the "Offline" line', () {
    late TestApp app;
    setUp(() async => app = await TestApp.create());
    tearDown(() => app.dispose());

    Future<void> show(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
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
      // The worker's first sync can't reach the server.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 600)),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }

    void queue(int count) {
      final account = app.store.accounts.all().single;
      final inbox = app.store.mailboxes.inbox(account.id)!;
      for (var i = 0; i < count; i++) {
        app.store.outbox.enqueue(
          account.id,
          SetFlagsAction(
            mailboxId: inbox.id,
            uidValidity: 1,
            uids: [i + 1],
            add: [r'\Seen'],
          ),
        );
      }
    }

    testWidgets('says how many changes will sync', (tester) async {
      queue(3);
      await show(tester, const Size(1400, 900));
      expect(find.text('Offline · 3 changes will sync'), findsOneWidget);
    });

    testWidgets('and on the phone\'s tabs without a list', (tester) async {
      queue(1);
      await show(tester, const Size(400, 860));
      expect(find.text('Offline · 1 change will sync'), findsOneWidget);
      await tester.tap(find.text('Tools'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Offline · 1 change will sync'), findsOneWidget);
    });
  });
}
