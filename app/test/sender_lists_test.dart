// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/features/discover/state/whats_new_seen.dart';
import 'package:citusmail/src/features/organise/state/blocked_senders.dart';
import 'package:citusmail/src/features/organise/state/screened_senders.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_store/mail_store.dart';

import 'support/test_app.dart';

void main() {
  late TestApp app;

  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  test('blocked senders are listed and unblocked', () {
    final blocked = BlockedSenders(app.services);
    app.store.blocks.block(BlockKind.address, 'a@example.com');

    expect(blocked.all().single.value, 'a@example.com');

    blocked.unblock(blocked.all().single);

    expect(blocked.all(), isEmpty);
  });

  test('screened senders are let in, screened out and forgotten', () {
    final screened = ScreenedSenders(app.services);
    app.store.screener.decide(
      ScreenerKind.address,
      'a@example.com',
      ScreenerDecision.letIn,
    );

    screened.screenOut(screened.all().single);

    expect(screened.all().single.decision, ScreenerDecision.screenOut);

    screened.letIn(screened.all().single);

    expect(screened.all().single.decision, ScreenerDecision.letIn);

    screened.forget(screened.all().single);

    expect(screened.all(), isEmpty);
    expect(screened.outPlace, app.store.screener.outPlace);
  });

  test('the version seen is remembered', () {
    final seen = WhatsNewSeen(app.store);
    app.store.settings.delete(WhatsNewSeen.setting.key);

    expect(seen.version, isNull);

    seen.mark('0.6.1');

    expect(seen.version, '0.6.1');
  });
}
