// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Accounts whose server refused the password, and what clears that.

import 'dart:async';

import 'package:citusmail/src/services/account_attention.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import 'support/test_app.dart';

const _one = AccountId(1);
const _two = AccountId(2);

AccountSyncFailed _failed(AccountId id, SyncFailureKind kind) =>
    AccountSyncFailed(id, SyncFailure(kind, 'x'));

void main() {
  group('AccountAttention', () {
    late StreamController<SyncEvent> events;
    late AccountAttention attention;
    setUp(() {
      events = StreamController<SyncEvent>();
      attention = AccountAttention(events.stream);
    });
    tearDown(() async {
      await attention.dispose();
      await events.close();
    });

    Future<void> send(SyncEvent event) async {
      events.add(event);
      await pumpEventQueue();
    }

    test('nothing needs attention before any sync', () {
      expect(attention.accounts.value, isEmpty);
      expect(attention.needs(_one), isFalse);
    });

    test('a refused login marks that account only', () async {
      var changes = 0;
      attention.accounts.addListener(() => changes++);
      await send(_failed(_one, SyncFailureKind.authentication));
      expect(attention.accounts.value, {_one});
      expect(attention.needs(_two), isFalse);
      expect(changes, 1);

      // The same refusal again tells no one.
      await send(_failed(_one, SyncFailureKind.authentication));
      expect(changes, 1);
    });

    for (final kind in [
      SyncFailureKind.network,
      SyncFailureKind.security,
      SyncFailureKind.server,
    ]) {
      test('a ${kind.name} failure marks nothing', () async {
        await send(_failed(_one, kind));
        expect(attention.accounts.value, isEmpty);
      });
    }

    test('stays through later starts and other failures', () async {
      await send(_failed(_one, SyncFailureKind.authentication));
      await send(const AccountSyncStarted(_one));
      await send(_failed(_one, SyncFailureKind.network));
      expect(attention.needs(_one), isTrue);
    });

    test('a sync that works clears that account only', () async {
      await send(_failed(_one, SyncFailureKind.authentication));
      await send(_failed(_two, SyncFailureKind.authentication));
      await send(
        AccountSynced(
          _one,
          AccountSyncReport(replay: const ReplayResult(), mailboxes: const {}),
        ),
      );
      expect(attention.accounts.value, {_two});
    });

    test('clear takes the account off; an unmarked one is a no-op', () async {
      await send(_failed(_one, SyncFailureKind.authentication));
      var changes = 0;
      attention.accounts.addListener(() => changes++);
      attention.clear(_two);
      expect(changes, 0);
      attention.clear(_one);
      expect(attention.accounts.value, isEmpty);
      expect(changes, 1);
    });
  });

  group('in the app services', () {
    late TestApp app;
    setUp(() async => app = await TestApp.create());
    tearDown(() => app.dispose());

    test('a new password clears it and sync carries on', () async {
      final services = app.services;
      final account = services.store.accounts.all().single;
      services.attention.debugEvent(
        _failed(account.id, SyncFailureKind.authentication),
      );
      expect(services.attention.needs(account.id), isTrue);

      await services.replaceSecret(account, 'new password');
      expect(await services.secrets.read(account.keychainKey), 'new password');
      // The test server is offline: that failure is not the password's.
      expect(services.attention.needs(account.id), isFalse);
    });

    test('removing the account clears it', () async {
      final services = app.services;
      final account = services.store.accounts.all().single;
      services.attention.debugEvent(
        _failed(account.id, SyncFailureKind.authentication),
      );
      await services.removeAccount(account);
      expect(services.attention.accounts.value, isEmpty);
    });
  });
}
