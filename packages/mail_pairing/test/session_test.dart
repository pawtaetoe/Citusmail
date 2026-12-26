// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:mail_pairing/mail_pairing.dart';
import 'package:test/test.dart';

const _googleTokens =
    '{"access":"ya29.a0-access","expires":1893456000000,"refresh":"1//0g-refresh"}';

AccountTransfer twoAccounts() => AccountTransfer(
  accounts: [
    const TransferredAccount(
      email: 'alice@posteo.example',
      displayName: 'Alice',
      username: 'alice@posteo.example',
      imap: TransferredServer('posteo.example', 993, 'tls'),
      smtp: TransferredServer('posteo.example', 465, 'tls'),
      signIn: PasswordSignIn('p4ssw0rd!'),
    ),
    const TransferredAccount(
      email: 'alice@gmail.example',
      username: 'alice@gmail.example',
      imap: TransferredServer('imap.gmail.com', 993, 'tls'),
      smtp: TransferredServer('smtp.gmail.com', 587, 'starttls'),
      signIn: OAuthSignIn(
        'google',
        tokens: _googleTokens,
        client: 'desktop-client.apps.googleusercontent.com',
      ),
    ),
  ],
  syncCode: '7KQ2-M9XD',
  syncAccount: 'alice@posteo.example',
);

void main() {
  final loopback = [InternetAddress.loopbackIPv4];
  final received = <AccountTransfer>[];

  Future<List<TransferResult>> receive(AccountTransfer t) async {
    received.add(t);
    return [
      TransferResult(t.accounts[0].email, TransferOutcome.added),
      TransferResult(
        t.accounts[1].email,
        TransferOutcome.failed,
        detail: 'Google didn\'t accept the sign-in.',
      ),
    ];
  }

  setUp(received.clear);

  Future<PairingHost> host({
    Duration networkWindow = const Duration(minutes: 5),
    Duration fileWindow = const Duration(minutes: 15),
  }) => PairingHost.start(
    computerName: 'alice-laptop',
    clients: const {'google': 'desktop-client.apps.googleusercontent.com'},
    receive: receive,
    addresses: loopback,
    networkWindow: networkWindow,
    fileWindow: fileWindow,
    handshakeTimeout: const Duration(seconds: 2),
  );

  test('transfers two accounts over the network, end to end', () async {
    final computer = await host();
    final states = <PairingHostState>[];
    final sub = computer.changes.listen(states.add);
    final offer = PairingOffer.decode(computer.offer.encode())!;
    final phone = await PairingClient.connect(offer, phoneName: 'Pixel 8');
    expect(phone.computerName, 'alice-laptop');
    expect(
      phone.clients['google'],
      'desktop-client.apps.googleusercontent.com',
    );
    await until(() => computer.state is HostConnected);
    final connected = computer.state as HostConnected;
    expect(connected.phoneName, 'Pixel 8');
    expect(connected.checkCode, phone.checkCode);

    final results = await phone.send(twoAccounts());
    expect(results.map((r) => r.outcome), [
      TransferOutcome.added,
      TransferOutcome.failed,
    ]);
    expect(results[1].detail, contains('Google'));
    final got = received.single;
    expect((got.accounts[0].signIn as PasswordSignIn).password, 'p4ssw0rd!');
    final oauth = got.accounts[1].signIn as OAuthSignIn;
    expect(oauth.tokens, _googleTokens);
    expect(oauth.client, 'desktop-client.apps.googleusercontent.com');
    expect(got.syncCode, '7KQ2-M9XD');
    await until(() => computer.state is HostFinished);
    expect(computer.state, isA<HostFinished>());
    expect(states.whereType<HostReceiving>().single.count, 2);
    expect(computer.isOver, isTrue);
    await sub.cancel();
  });

  test('one transfer only: a second phone can\'t connect', () async {
    final computer = await host();
    final offer = computer.offer;
    final first = await PairingClient.connect(offer, phoneName: 'A');
    await expectLater(
      PairingClient.connect(offer, phoneName: 'B'),
      throwsA(isA<PairingException>()),
    );
    await first.send(twoAccounts());
    await expectLater(
      PairingClient.connect(offer, phoneName: 'C'),
      throwsA(
        isA<PairingException>().having(
          (e) => e.problem,
          'problem',
          PairingProblem.unreachable,
        ),
      ),
    );
    await expectLater(
      computer.openFile(PairingFile.seal(offer, twoAccounts())),
      throwsA(isA<PairingFileException>()),
    );
    expect(received, hasLength(1));
  });

  test('a wrong token is refused, and the code stays open', () async {
    final computer = await host();
    final real = computer.offer;
    final wrongToken = PairingOffer(
      addresses: real.addresses,
      port: real.port,
      publicKey: real.publicKey,
      token: List.filled(16, 9),
    );
    await expectLater(
      PairingClient.connect(wrongToken, phoneName: 'Intruder'),
      throwsA(
        isA<PairingException>().having(
          (e) => e.problem,
          'problem',
          PairingProblem.refused,
        ),
      ),
    );
    expect(computer.state, isA<HostWaiting>());
    final phone = await PairingClient.connect(real, phoneName: 'Pixel');
    expect(phone.computerName, 'alice-laptop');
    await phone.cancel();
    await until(() => computer.state is HostFailed);
    expect((computer.state as HostFailed).problem, HostProblem.cancelled);
  });

  test('a wrong computer key is refused (nobody in the middle)', () async {
    final computer = await host();
    final real = computer.offer;
    final otherKey = PairingOffer(
      addresses: real.addresses,
      port: real.port,
      publicKey: X25519.publicKey(X25519.newPrivateKey()),
      token: real.token,
    );
    await expectLater(
      PairingClient.connect(otherKey, phoneName: 'Pixel'),
      throwsA(isA<PairingException>()),
    );
    expect(computer.state, isA<HostWaiting>());
    await computer.close();
  });

  test('too many wrong tries close the code', () async {
    final computer = await host();
    final real = computer.offer;
    for (var i = 0; i < PairingHost.maxFailedTries; i++) {
      await expectLater(
        PairingClient.connect(
          PairingOffer(
            addresses: real.addresses,
            port: real.port,
            publicKey: real.publicKey,
            token: List.filled(16, i),
          ),
          phoneName: 'Guess $i',
        ),
        throwsA(isA<PairingException>()),
      );
    }
    await until(() => computer.state is HostFailed);
    expect((computer.state as HostFailed).problem, HostProblem.tooManyTries);
    await expectLater(
      PairingClient.connect(real, phoneName: 'Pixel'),
      throwsA(isA<PairingException>()),
    );
  });

  test('a tampered message ends the connection', () async {
    final computer = await host();
    final offer = computer.offer;
    // A phone whose second message is changed on the way.
    final socket = await Socket.connect(offer.addresses.first, offer.port);
    final phoneKey = X25519.publicKey(X25519.newPrivateKey());
    void frame(List<int> bytes) {
      final n = bytes.length;
      socket.add([n >> 24 & 255, n >> 16 & 255, n >> 8 & 255, n & 255]);
      socket.add(bytes);
    }

    frame([...'CMPAIR'.codeUnits, 1, ...phoneKey]);
    frame(Uint8List(40)..[0] = 1);
    final closed = Completer<void>();
    socket.listen((_) {}, onDone: closed.complete);
    await closed.future.timeout(const Duration(seconds: 5));
    socket.destroy();
    expect(computer.state, isA<HostWaiting>());
    await computer.close();
  });

  test('a phone that drops after connecting ends it', () async {
    final computer = await host();
    final phone = await _RawPhone.connect(computer.offer);
    phone.sendHello();
    await until(() => computer.state is HostConnected);
    expect((computer.state as HostConnected).phoneName, 'Raw');
    phone.socket.destroy();
    await until(() => computer.state is HostFailed);
    expect((computer.state as HostFailed).problem, HostProblem.connectionLost);
  });

  test('a phone still shaking hands loses to a faster one', () async {
    final computer = await host();
    final slow = await _RawPhone.connect(computer.offer);
    final fast = await PairingClient.connect(computer.offer, phoneName: 'B');
    final closed = slow.closed();
    slow.sendHello();
    await closed;
    expect((computer.state as HostConnected).phoneName, 'B');
    await fast.cancel();
    await until(() => computer.state is HostFailed);
  });

  test('connections that aren\'t a phone don\'t count as tries', () async {
    final computer = await host();
    final offer = computer.offer;
    for (var i = 0; i <= PairingHost.maxFailedTries; i++) {
      final socket = await Socket.connect(offer.addresses.first, offer.port);
      final closed = Completer<void>();
      socket.listen((_) {}, onDone: closed.complete);
      socket.add([0, 0, 0, 3, 1, 2, 3]);
      await closed.future.timeout(const Duration(seconds: 5));
      socket.destroy();
    }
    expect(computer.state, isA<HostWaiting>());
    await computer.close();
  });

  test('the network part expires; then a file still opens', () async {
    final computer = await host(
      networkWindow: const Duration(milliseconds: 200),
    );
    final offer = computer.offer;
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect((computer.state as HostWaiting).listening, isFalse);
    await expectLater(
      PairingClient.connect(offer, phoneName: 'Late'),
      throwsA(
        isA<PairingException>().having(
          (e) => e.problem,
          'problem',
          PairingProblem.unreachable,
        ),
      ),
    );
    final results = await computer.openFile(
      PairingFile.seal(offer, twoAccounts()),
    );
    expect(results, hasLength(2));
    expect((computer.state as HostFinished).fromFile, isTrue);
  });

  test('an expired code opens no file', () async {
    final computer = await host(
      networkWindow: const Duration(milliseconds: 100),
      fileWindow: const Duration(milliseconds: 200),
    );
    final file = PairingFile.seal(computer.offer, twoAccounts());
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(computer.state, isA<HostExpired>());
    await expectLater(
      computer.openFile(file),
      throwsA(
        isA<PairingFileException>().having(
          (e) => e.problem,
          'problem',
          PairingFileProblem.expired,
        ),
      ),
    );
    expect(received, isEmpty);
  });

  test('a damaged file leaves the code open for another try', () async {
    final computer = await host();
    final file = PairingFile.seal(computer.offer, twoAccounts());
    final damaged = Uint8List.fromList(file)..[file.length - 5] ^= 0x40;
    await expectLater(
      computer.openFile(damaged),
      throwsA(isA<PairingFileException>()),
    );
    expect(computer.state, isA<HostWaiting>());
    expect(await computer.openFile(file), hasLength(2));
  });

  test('a phone that can\'t reach the computer says so', () async {
    final computer = await host();
    final port = computer.offer.port;
    await computer.close();
    final offer = PairingOffer(
      addresses: loopback,
      port: port,
      publicKey: computer.offer.publicKey,
      token: computer.offer.token,
    );
    await expectLater(
      PairingClient.connect(offer, phoneName: 'Pixel'),
      throwsA(
        isA<PairingException>().having(
          (e) => e.problem,
          'problem',
          PairingProblem.unreachable,
        ),
      ),
    );
  });
}

/// A phone driven one message at a time; its key is already sent.
final class _RawPhone {
  _RawPhone._(this.socket, this._toComputer);

  final Socket socket;
  final SealedDirection _toComputer;
  final _done = Completer<void>();

  static Future<_RawPhone> connect(PairingOffer offer) async {
    // Destroyed after the test.
    // ignore: close_sinks
    final socket = await Socket.connect(offer.addresses.first, offer.port);
    addTearDown(socket.destroy);
    final privateKey = X25519.newPrivateKey();
    final phoneKey = X25519.publicKey(privateKey);
    final keys = PairingKeys.derive(
      sharedSecret: X25519.sharedSecret(privateKey, offer.publicKey),
      token: offer.token,
      computerKey: offer.publicKey,
      phoneKey: phoneKey,
    );
    final phone = _RawPhone._(socket, SealedDirection(keys.toComputer));
    socket.listen((_) {}, onDone: phone._done.complete);
    phone._frame([...'CMPAIR'.codeUnits, PairingOffer.version, ...phoneKey]);
    return phone;
  }

  // Message type 1 is hello.
  void sendHello() => _frame(_toComputer.seal(1, {'device': 'Raw'}));

  // Completes when the computer closes the connection.
  Future<void> closed() => _done.future.timeout(const Duration(seconds: 5));

  void _frame(List<int> bytes) {
    final n = bytes.length;
    socket.add([n >> 24 & 255, n >> 16 & 255, n >> 8 & 255, n & 255]);
    socket.add(bytes);
  }
}

/// Waits until [done] (the other end's socket events arrive in their own
/// time, later on a busy machine), failing after a few seconds.
Future<void> until(bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) fail('timed out waiting');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
