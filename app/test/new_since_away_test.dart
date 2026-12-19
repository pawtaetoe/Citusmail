// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/features/inbox/state/new_since_away.dart';
import 'package:citusmail/src/features/inbox/ui/new_since_away_section.dart';
import 'package:citusmail/src/services/app_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import 'support/away_mail.dart';
import 'support/test_app.dart';

MailAddress _address(String a, [String? name]) => MailAddress(
  displayName: name,
  localPart: a.split('@').first,
  domain: a.split('@').last,
);

/// Alice closed the app on Tuesday evening and opened it again on
/// Wednesday morning.
final _left = DateTime.utc(2026, 11, 3, 18, 30);
final _back = DateTime.utc(2026, 11, 4, 8, 5);

void main() {
  late TestApp app;
  setUp(() async => app = await TestApp.create());
  tearDown(() {
    NewSinceAway.clock = DateTime.now;
    return app.dispose();
  });

  MailStore store() => app.store;
  StoredMailbox inbox() =>
      store().mailboxes.inbox(store().accounts.all().single.id)!;
  NewSinceAway away() => NewSinceAway(store());
  List<String> subjects(AwayMail mail) => [
    for (final m in mail.messages) m.subject ?? '',
  ];

  void seedNight() => seedAwayMail(store(), left: _left, back: _back);

  AwayMail backAt(DateTime at) {
    final a = away()..wentAway(_left);
    expect(a.cameBack(at), isTrue);
    return a.mail();
  }

  group('which mail', () {
    test('received after leaving, up to coming back', () {
      seedNight();
      final mail = backAt(_back);
      expect(subjects(mail), [
        'Standup moved to 10',
        'Contract draft, v3',
        'Dinner on Friday?',
      ]);
      expect(mail.since, _left);
      // Read elsewhere: still listed, shown as read.
      expect(mail.unread, 2);
    });

    test('not her own mail, blocked senders, the Screener or codes', () {
      seedNight();
      expect(
        store().messages
            .list(const MessageQuery.inbox(limit: 100))
            .firstWhere((m) => m.subject!.startsWith('Quick question'))
            .section,
        SmartSection.screener,
      );
      final mail = backAt(_back);
      for (final left in [
        'Passport number for the booking',
        'You have been selected!!!',
        'Quick question about your next move',
        'Your sign-in code',
      ]) {
        expect(subjects(mail), isNot(contains(left)));
      }
      final codes = store().messages
          .list(const MessageQuery.smart(SmartSection.codes))
          .map((m) => m.subject);
      expect(codes, contains('Your sign-in code'));
    });

    test('newsletters and notifications are only counted', () {
      seedNight();
      final mail = backAt(_back);
      expect(mail.newsletters, 2);
      expect(mail.notifications, 1);
      expect(subjects(mail), isNot(contains('Stories picked for you')));
    });

    test('the boundaries: after leaving, until coming back', () {
      final window = AwayWindow(_left, _back);
      expect(window.contains(_left), isFalse);
      expect(window.contains(_left.add(const Duration(seconds: 1))), isTrue);
      expect(window.contains(_back), isTrue);
      expect(window.contains(_back.add(const Duration(seconds: 1))), isFalse);
    });

    test('nothing new: no section', () {
      final mail = backAt(_back);
      expect(mail.isEmpty, isTrue);
      expect(mail.since, isNull);
    });

    test('only newsletters: no section', () {
      store().messages.upsertSummaries(inbox().id, [
        MessageSummary(
          uid: 60,
          receivedAt: DateTime.utc(2026, 11, 4, 3),
          subject: 'This week in gardening',
          from: _address('news@garden.example', 'Garden Weekly'),
          category: MessageCategory.newsletters,
        ),
      ]);
      expect(backAt(_back).isEmpty, isTrue);
    });
  });

  group('when it resets', () {
    test('the very first run has no section', () {
      final a = away();
      expect(a.cameBack(_back), isFalse);
      expect(a.window, isNull);
    });

    test('back after more than a minute: the section is rebuilt', () {
      final a = away()..wentAway(_left);
      expect(a.cameBack(_back), isTrue);
      expect(a.window!.since, _left);
      expect(a.window!.until, _back);

      // Away again for an hour.
      final later = _back.add(const Duration(hours: 2));
      a.wentAway(later);
      expect(a.cameBack(later.add(const Duration(hours: 1))), isTrue);
      expect(a.window!.since, later);
    });

    test('back after 30 seconds: the section stays as it was', () {
      final a = away()..wentAway(_left);
      a.cameBack(_back);
      final glance = _back.add(const Duration(minutes: 20));
      a.wentAway(glance);
      expect(a.cameBack(glance.add(const Duration(seconds: 30))), isFalse);
      expect(a.window!.since, _left);
      expect(a.window!.until, _back);
    });

    test('leaving survives the app being closed', () {
      away().wentAway(_left);
      expect(store().settings.read(NewSinceAway.awaySetting.key), isNotNull);
      // A fresh start reads what was kept, and forgets it.
      NewSinceAway.clock = () => _back;
      final a = away();
      expect(a.cameBack(), isTrue);
      expect(a.window!.since, _left);
      expect(store().settings.read(NewSinceAway.awaySetting.key), isNull);
    });

    test('a long day back: later mail is not paged through', () {
      seedNight();
      final a = away()..wentAway(_left);
      a.cameBack(_back);
      // A thousand messages came in since she is back (more than the
      // section ever pages through).
      store().messages.upsertSummaries(inbox().id, [
        for (var i = 0; i < 1000; i++)
          MessageSummary(
            uid: 5000 + i,
            receivedAt: _back.add(Duration(minutes: i + 1)),
            subject: 'Later $i',
            from: _address('bob@x.example', 'Bob'),
          ),
      ]);
      final mail = a.mail();
      expect(subjects(mail), [
        'Standup moved to 10',
        'Contract draft, v3',
        'Dinner on Friday?',
      ]);
      expect(a.mail(), same(mail), reason: 'nothing changed: kept');

      // Read on the phone: listed again, with the new state.
      final dinner = mail.messages.last;
      store().messages.updateFlags(inbox().id, [
        (uid: dinner.uid, flags: const MessageFlags(1), modSeq: null),
      ]);
      expect(a.mail().unread, mail.unread - 1);
    });

    test('going away twice keeps the first time', () {
      final a = away()..wentAway(_left);
      a.wentAway(_left.add(const Duration(hours: 3)));
      a.cameBack(_back);
      expect(a.window!.since, _left);
    });

    test('Done clears it until the next time', () {
      seedNight();
      final a = away()..wentAway(_left);
      a.cameBack(_back);
      expect(a.mail().isEmpty, isFalse);
      a.done();
      expect(a.window, isNull);
      expect(a.mail().isEmpty, isTrue);
      // Nothing changed on the messages themselves.
      final dinner = store().messages
          .list(const MessageQuery.inbox(limit: 100))
          .firstWhere((m) => m.subject == 'Dinner on Friday?');
      expect(dinner.flags.seen, isFalse);
      expect(
        dinner.section,
        SmartSection.important,
      ); // Carol: she writes to her
    });

    test('with the setting off there is no section', () {
      seedNight();
      AppSettings(store()).newSinceAway = false;
      final a = away()..wentAway(_left);
      a.cameBack(_back);
      expect(a.mail().isEmpty, isTrue);
      AppSettings(store()).newSinceAway = true;
      expect(subjects(a.mail()), hasLength(3));
    });
  });

  testWidgets('"since yesterday" across the night clocks go forward', (
    tester,
  ) async {
    // 8 Mar 2026: New York's 23-hour day.
    NewSinceAway.clock = () => DateTime(2026, 3, 9, 8);
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    String since(DateTime when) => NewSinceAwayText.sinceWhen(context, when);
    expect(since(DateTime(2026, 3, 8, 7)), 'since yesterday');
    expect(since(DateTime(2026, 3, 8, 23, 30)), 'since yesterday');
    expect(since(DateTime(2026, 3, 7, 22)), 'since Mar 7');
  });
}
