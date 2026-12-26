// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:typed_data';

import 'package:citusmail/src/features/found/state/appointments_model.dart';
import 'package:citusmail/src/features/found/state/deliveries_model.dart';
import 'package:citusmail/src/features/found/state/events_model.dart';
import 'package:citusmail/src/features/found/state/trips_model.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/appointment_mail.dart';
import 'support/delivery_mail.dart';
import 'support/event_mail.dart';
import 'support/test_app.dart';
import 'support/trip_mail.dart';

void main() {
  late TestApp app;
  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  // Appends 25,000 characters to every downloaded body.
  void lengthenBodies() {
    final inbox = app.store.mailboxes.inbox(
      app.store.accounts.all().single.id,
    )!;
    for (var uid = 1; uid < 3000; uid++) {
      final message = app.store.messages.byUid(inbox.id, uid);
      if (message == null) continue;
      final raw = app.store.messages.body(message.id);
      if (raw == null) continue;
      app.store.messages.saveBody(
        message.id,
        Uint8List.fromList([
          ...raw,
          ...utf8.encode('<p>${'word ' * 5000}</p>\r\n'),
        ]),
        searchableText: '',
      );
    }
  }

  int longest(Iterable<String> texts) =>
      texts.fold(0, (most, t) => t.length > most ? t.length : most);

  test('events read at most 20,000 characters of a body', () async {
    final now = DateTime.now().toUtc();
    seedEvents(app.store, now: now);
    lengthenBodies();
    final found = await findEvents(app.store, now);
    expect(
      longest([
        for (final e in found.all)
          for (final r in e.records) r.email.text,
      ]),
      20000,
    );
  });

  test('appointments read at most 20,000 characters of a body', () async {
    final now = DateTime.now().toUtc();
    seedAppointments(app.store, now: now);
    lengthenBodies();
    final found = await findAppointments(app.store, now);
    expect(
      longest([
        for (final a in found.all)
          for (final r in a.records) r.email.text,
      ]),
      20000,
    );
  });

  test('deliveries read at most 20,000 characters of a body', () async {
    final now = DateTime.now().toUtc();
    seedDeliveries(app.store, now: now);
    lengthenBodies();
    final mail = await loadDeliveryMail(app.store, now);
    expect(longest([for (final e in mail.emails) e.text]), 20000);
  });

  test('trips read at most 20,000 characters of a body', () async {
    final now = DateTime.now().toUtc();
    seedTrips(app.store, now: now);
    lengthenBodies();
    final found = await findTrips(app.store, now);
    expect(
      longest([
        for (final b in found.all)
          for (final r in b.records) r.email.text,
      ]),
      20000,
    );
  });
}
