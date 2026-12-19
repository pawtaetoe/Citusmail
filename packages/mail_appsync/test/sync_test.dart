// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:mail_appsync/mail_appsync.dart';
import 'package:test/test.dart';

SyncRecord _r(
  String key, {
  required int at,
  String device = 'a',
  bool deleted = false,
  Map<String, Object?> data = const {'x': 1},
}) => SyncRecord(
  key: key,
  kind: RecordKind.block,
  changedAt: at,
  device: device,
  data: data,
  deleted: deleted,
);

void main() {
  group('SyncCode', () {
    test('round-trips, 27 characters in groups of four', () {
      final code = SyncCode.generate(Random(1));
      final text = code.toString();
      expect(
        text,
        matches(RegExp(r'^([0-9A-HJKMNP-TV-Z]{4}-){6}[0-9A-HJKMNP-TV-Z]{3}$')),
      );
      expect(SyncCode.parse(text), code);
    });

    test('reading is forgiving about case, spaces and lookalikes', () {
      final code = SyncCode.generate(Random(2));
      final text = code.toString();
      final sloppy = text
          .toLowerCase()
          .replaceAll('-', ' ')
          .replaceAll('0', 'o')
          .replaceAll('1', 'l');
      expect(SyncCode.parse(sloppy), code);
    });

    test('typing mistakes are caught', () {
      final text = SyncCode.generate(Random(3)).toString();
      final chars = text.split('');
      var caught = 0;
      for (var i = 0; i < chars.length; i++) {
        if (chars[i] == '-') continue;
        final wrong = [...chars]..[i] = chars[i] == 'A' ? 'B' : 'A';
        if (SyncCode.parse(wrong.join()) == null) caught++;
      }
      expect(caught, greaterThanOrEqualTo(20), reason: 'the check char');
      expect(SyncCode.parse(text.substring(1)), isNull);
      expect(SyncCode.parse('${text}X'), isNull);
      expect(SyncCode.parse('UUUU-UUUU-UUUU-UUUU-UUUU-UUUU-UUU'), isNull);
      expect(SyncCode.parse(''), isNull);
    });

    test('keys differ per code and are stable', () {
      final a = SyncCode.generate(Random(4));
      final b = SyncCode.generate(Random(5));
      expect(a.keys.encryptionKey, hasLength(32));
      expect(a.keys.syncId, hasLength(32));
      expect(a.keys.syncId, SyncCode.parse(a.toString())!.keys.syncId);
      expect(a.keys.syncId, isNot(b.keys.syncId));
      expect(a.keys.encryptionKey, isNot(b.keys.encryptionKey));
    });
  });

  group('merging', () {
    test('the later change wins, deletions included', () {
      final merged = SyncSnapshot.merge([
        SyncSnapshot(
          device: 'a',
          createdAt: 0,
          records: [
            _r('k1', at: 10),
            _r('k2', at: 10),
            _r('k3', at: 30, deleted: true),
          ],
        ),
        SyncSnapshot(
          device: 'b',
          createdAt: 0,
          records: [
            _r('k1', at: 20, device: 'b', data: {'x': 2}),
            _r('k2', at: 15, device: 'b', deleted: true),
            _r('k3', at: 20, device: 'b'),
            _r('k4', at: 5, device: 'b'),
          ],
        ),
      ]);
      expect(merged['k1']!.data['x'], 2);
      expect(merged['k2']!.deleted, isTrue);
      expect(merged['k3']!.deleted, isTrue, reason: 'deleted later');
      expect(merged['k4']!.device, 'b');
    });

    test('ties are decided the same way on every device', () {
      final add = _r('k', at: 10, device: 'a');
      final remove = _r('k', at: 10, device: 'b', deleted: true);
      expect(SyncRecord.newer(add, remove).deleted, isTrue);
      expect(SyncRecord.newer(remove, add).deleted, isTrue);
      final x = _r('k', at: 10, device: 'x', data: {'v': 'x'});
      final y = _r('k', at: 10, device: 'y', data: {'v': 'y'});
      expect(SyncRecord.newer(x, y), same(y));
      expect(SyncRecord.newer(y, x), same(y));
    });
  });

  group('SnapshotSealer', () {
    final keys = SyncCode.generate(Random(6)).keys;
    final snapshot = SyncSnapshot(
      device: 'device-1',
      createdAt: 1761300000000,
      records: [
        _r('block:address:news@shop.example', at: 5, device: 'device-1'),
        _r('images:a@b.example', at: 6, device: 'device-1', deleted: true),
      ],
    );

    test('seal and open', () {
      final sealed = SnapshotSealer(keys).seal(snapshot);
      expect(ascii.decode(sealed.sublist(0, 7)), 'CMSYNC1');
      expect(
        utf8.decode(sealed, allowMalformed: true),
        isNot(contains('news@shop')),
      );
      final opened = SnapshotSealer(keys).open(sealed, device: 'device-1');
      expect(opened.createdAt, snapshot.createdAt);
      expect(
        opened.records.map((r) => r.key),
        snapshot.records.map((r) => r.key),
      );
      expect(opened.records.last.deleted, isTrue);
      expect(opened.records.first.data, {'x': 1});
    });

    test('a fresh nonce every time', () {
      final a = SnapshotSealer(keys).seal(snapshot);
      final b = SnapshotSealer(keys).seal(snapshot);
      expect(a.sublist(7, 19), isNot(b.sublist(7, 19)));
    });

    test('another code, another device or a change is refused', () {
      final sealed = SnapshotSealer(keys).seal(snapshot);
      final otherKeys = SyncCode.generate(Random(7)).keys;
      expect(
        () => SnapshotSealer(otherKeys).open(sealed, device: 'device-1'),
        throwsA(isA<AuthenticationFailed>()),
      );
      expect(
        () => SnapshotSealer(keys).open(sealed, device: 'device-2'),
        throwsA(isA<AuthenticationFailed>()),
        reason: 'stored under another device id',
      );
      final bent = Uint8List.fromList(sealed)..[30] ^= 1;
      expect(
        () => SnapshotSealer(keys).open(bent, device: 'device-1'),
        throwsA(isA<AuthenticationFailed>()),
      );
      expect(
        () => SnapshotSealer(keys)
            .open(Uint8List.fromList(utf8.encode('hello')), device: 'device-1'),
        throwsFormatException,
      );
    });
  });

  test('a preference record round-trips, its value and time intact', () {
    final keys = SyncCode.generate(Random(3)).keys;
    final snapshot = SyncSnapshot(
      device: 'phone',
      createdAt: 1761300000000,
      records: [
        SyncRecord(
          key: 'pref:["reminders.on"]',
          kind: RecordKind.preference,
          changedAt: 1761299999000,
          device: 'phone',
          data: {'key': 'reminders.on', 'value': 'off'},
        ),
        SyncRecord(
          key: 'pref:["cleanup.kept","news@shop.example"]',
          kind: RecordKind.preference,
          changedAt: 1761299998000,
          device: 'phone',
          deleted: true,
        ),
      ],
    );
    final opened = SnapshotSealer(keys)
        .open(SnapshotSealer(keys).seal(snapshot), device: 'phone');
    final [value, removed] = opened.records;
    expect(value.kind, RecordKind.preference);
    expect(value.key, 'pref:["reminders.on"]');
    expect(value.changedAt, 1761299999000);
    expect(value.data, {'key': 'reminders.on', 'value': 'off'});
    expect(removed.kind, RecordKind.preference);
    expect(removed.deleted, isTrue);
    expect(
      SyncRecord.fromJson(jsonDecode(jsonEncode(value.toJson()))).data,
      value.data,
    );
  });

  test('records reject junk', () {
    for (final json in [
      null,
      'x',
      {'k': 'a'},
      {'k': 'a', 't': 'nope', 'at': 1, 'dev': 'd'},
      {'k': 1, 't': 'block', 'at': 1, 'dev': 'd'},
      {'k': 'a', 't': 'block', 'at': '1', 'dev': 'd'},
    ]) {
      expect(
        () => SyncRecord.fromJson(json),
        throwsFormatException,
        reason: '$json',
      );
    }
    expect(() => _r('', at: 1), throwsArgumentError);
    expect(() => _r('x' * 601, at: 1), throwsArgumentError);
  });

  group('accounts', () {
    final keys = SyncCode.generate(Random(6)).keys;
    const allowed = {
      'email',
      'displayName',
      'username',
      'imap',
      'smtp',
      'oauthProvider',
      'order',
    };
    Map<String, Object?> server(String host) => {
      'host': host,
      'port': 993,
      'security': 'tls',
    };
    final withSecrets = <String, Object?>{
      'email': 'alice@example.com',
      'displayName': 'Alice',
      'username': 'alice',
      'imap': {...server('imap.example.com'), 'password': 'hunter2'},
      'smtp': server('smtp.example.com'),
      'oauthProvider': 'google',
      'order': 2,
      'password': 'hunter2',
      'tokens': {'access': 'at-123', 'refresh': 'rt-456'},
      'clientSecret': 'cs-789',
    };
    SyncRecord account(int at, {bool deleted = false}) => SyncRecord(
      key: 'account:["alice@example.com"]',
      kind: RecordKind.account,
      changedAt: at,
      device: 'a',
      data: deleted ? const {} : SyncedAccount.fromJson(withSecrets).toJson(),
      deleted: deleted,
    );
    Uint8List sealRaw(Map<String, Object?> body) {
      final nonce = Uint8List(ChaCha20Poly1305.nonceLength);
      final sealed = ChaCha20Poly1305.encrypt(
        keys.encryptionKey,
        nonce,
        utf8.encode(jsonEncode(body)),
        aad: [
          ...ascii.encode('CMSYNC1'),
          ...ascii.encode(keys.syncId),
          0,
          ...utf8.encode('a'),
        ],
      );
      return Uint8List.fromList([
        ...ascii.encode('CMSYNC1'),
        ...nonce,
        ...sealed,
      ]);
    }

    Map<String, Object?> decrypt(Uint8List bytes) {
      final header = 7 + ChaCha20Poly1305.nonceLength;
      final json = ChaCha20Poly1305.decrypt(
        keys.encryptionKey,
        bytes.sublist(7, header),
        bytes.sublist(header),
        aad: [
          ...ascii.encode('CMSYNC1'),
          ...ascii.encode(keys.syncId),
          0,
          ...utf8.encode('a'),
        ],
      );
      return jsonDecode(utf8.decode(json)) as Map<String, Object?>;
    }

    test('round-trips its settings', () {
      final a = SyncedAccount.fromJson(withSecrets);
      final back = SyncedAccount.fromJson(a.toJson());
      expect(back.email, 'alice@example.com');
      expect(back.displayName, 'Alice');
      expect(back.username, 'alice');
      expect(back.imap.host, 'imap.example.com');
      expect(back.imap.port, 993);
      expect(back.imap.security, 'tls');
      expect(back.smtp.host, 'smtp.example.com');
      expect(back.oauthProvider, 'google');
      expect(back.order, 2);
    });

    test('never serialises a secret', () {
      final a = SyncedAccount.fromJson(withSecrets);
      expect(a.toJson().keys.toSet(), everyElement(isIn(allowed)));
      expect((a.toJson()['imap']! as Map).keys.toSet(), {
        'host',
        'port',
        'security',
      });
      final sealer = SnapshotSealer(keys, random: Random(1));
      final bytes = sealer.seal(
        SyncSnapshot(device: 'a', createdAt: 1, records: [account(5)]),
      );
      final plain = jsonEncode(decrypt(bytes));
      for (final secret in ['hunter2', 'at-123', 'rt-456', 'cs-789']) {
        expect(plain, isNot(contains(secret)));
      }
      for (final key in ['password', 'tokens', 'clientSecret']) {
        expect(plain, isNot(contains(key)));
      }
    });

    test('rejects a malformed account', () {
      expect(
        () => SyncedAccount.fromJson({...withSecrets, 'email': 3}),
        throwsFormatException,
      );
      expect(
        () => SyncedAccount.fromJson({...withSecrets, 'imap': 'x'}),
        throwsFormatException,
      );
    });

    test('are sealed apart from the records older versions read', () {
      final sealer = SnapshotSealer(keys, random: Random(1));
      final bytes = sealer.seal(
        SyncSnapshot(
          device: 'a',
          createdAt: 1,
          records: [_r('block:["x@example.com"]', at: 1), account(5)],
        ),
      );
      final body = decrypt(bytes);
      // An older version reads only `r`, where every kind is one it knows.
      expect([for (final r in body['r']! as List) (r as Map)['t']], ['block']);
      expect(
        [for (final r in body['x']! as List) (r as Map)['t']],
        ['account'],
      );
      final back = sealer.open(bytes, device: 'a');
      expect(back.records.map((r) => r.kind), [
        RecordKind.block,
        RecordKind.account,
      ]);
      expect(
        SyncedAccount.fromJson(back.records.last.data).email,
        'alice@example.com',
      );
    });

    test('a kind from a later version is skipped, the rest opens', () {
      final sealer = SnapshotSealer(keys);
      final known = _r('block:["x@example.com"]', at: 1).toJson();
      const unknown = {
        'k': 'later:1',
        't': 'fromTheFuture',
        'at': 1,
        'dev': 'a',
        'd': {'x': 1},
      };
      final back = sealer.open(
        sealRaw({
          'v': 1,
          'dev': 'a',
          'at': 1,
          'r': [known, unknown],
          'x': [unknown],
        }),
        device: 'a',
      );
      expect(back.records.map((r) => r.key), ['block:["x@example.com"]']);
    });

    test('a snapshot without the account list still opens', () {
      final back = SnapshotSealer(keys).open(
        sealRaw({
          'v': 1,
          'dev': 'a',
          'at': 1,
          'r': [_r('block:["x@example.com"]', at: 1).toJson()],
        }),
        device: 'a',
      );
      expect(back.records, hasLength(1));
    });

    test('a later removal wins the merge', () {
      final live = account(5);
      final gone = account(9, deleted: true);
      expect(SyncRecord.newer(live, gone), same(gone));
      expect(SyncRecord.newer(gone, live), same(gone));
    });
  });
}
