// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// A message that was sent, but whose copy in the Sent folder is missing.

import 'package:citusmail/src/features/compose/state/outbox_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import 'support/test_app.dart';

void main() {
  late TestApp app;
  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  OutboxEntry sent() {
    app.services.sender.send(
      Draft(
        accountId: app.store.accounts.all().single.id,
        to: const [MailAddress(localPart: 'bob', domain: 'x.example')],
        subject: 'Trip photos',
        body: 'Here they are.',
      ),
    );
    final entry = app.store.outbox.sends().single;
    app.store.outbox.updateAction(
      entry.id,
      (entry.action as SendAction).markAccepted(),
    );
    return app.store.outbox.byId(entry.id)!;
  }

  test('can\'t go back to compose', () {
    final entry = sent();
    expect(OutboxController.canEdit(entry), isFalse);
  });
}
