// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:citusmail/src/features/inbox/state/sidebar_folders.dart';
import 'package:citusmail/src/features/inbox/state/sidebar_open_set.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

StoredMailbox _box(
  String name, {
  String? delimiter = '/',
  bool selectable = true,
  SpecialUse? use,
}) => StoredMailbox(
  id: MailboxId(name.hashCode),
  accountId: const AccountId(1),
  name: name,
  encodedName: name,
  delimiter: delimiter,
  selectable: selectable,
  specialUse: use,
  syncState: const MailboxSyncState(),
);

void main() {
  group('sidebarFolders', () {
    test('standard folders first, the rest sorted with depth', () {
      final sent = _box('Sent Items', use: SpecialUse.sent);
      final trash = _box('Trash', use: SpecialUse.trash);
      final b = _box('b');
      final a = _box('A');
      final child = _box('A/child');
      final result = sidebarFolders([b, trash, child, a, sent]);
      expect(result.map((e) => e.$1?.name), [
        'Sent Items',
        'Trash',
        'A',
        'A/child',
        'b',
      ]);
      expect(result.map((e) => e.$2), [0, 0, 0, 1, 0]);
    });

    test('INBOX. prefix does not add depth', () {
      final result = sidebarFolders([
        _box('INBOX.Work', delimiter: '.'),
        _box('INBOX.Work.Deep', delimiter: '.'),
      ]);
      expect(result.map((e) => e.$2), [0, 1]);
    });

    test('an unselectable folder shows only with children', () {
      final result = sidebarFolders([
        _box('Empty', selectable: false),
        _box('Parent', selectable: false),
        _box('Parent/Kid'),
      ]);
      expect(result.map((e) => e.$1?.name), ['Parent', 'Parent/Kid']);
    });
  });

  group('SidebarOpenSet', () {
    late Directory directory;
    late MailStore store;

    setUp(() {
      directory = Directory.systemTemp.createTempSync('sidebar_open');
      store = MailStore.open(
        '${directory.path}/mail.db',
        DatabaseKey.generate(),
      );
    });
    tearDown(() {
      store.close();
      directory.deleteSync(recursive: true);
    });

    test('starts folded and remembers opened ids', () {
      final set = SidebarOpenSet(store.settings, SidebarOpenSet.groups);
      expect(set.contains('found'), isFalse);
      set.set('found', open: true);
      set.set('tools', open: true);
      set.set('tools', open: false);
      final again = SidebarOpenSet(store.settings, SidebarOpenSet.groups);
      expect(again.contains('found'), isTrue);
      expect(again.contains('tools'), isFalse);
    });
  });
}
