// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

final sieveCerts = Directory('../../test-server/.generated/certs');
final haveSieveCerts = File('${sieveCerts.path}/mail.crt').existsSync();

/// Opens a logged-in client to [server], as the app does.
Future<ManageSieveClient> openFakeSieve(
  FakeSieveServer server,
  Account account,
) async {
  final client = await ManageSieveClient.connect(
    ServerEndpoint(
      'mail.citusmail.test',
      server.port,
      ConnectionSecurity.implicitTls,
      connectAddress: '127.0.0.1',
    ),
    tls: TlsSettings.trustOnly(
      File('${sieveCerts.path}/ca.crt').readAsBytesSync(),
    ),
  );
  await client.authenticate(account.username, 'pw');
  return client;
}

/// A ManageSieve server over implicit TLS that keeps scripts in memory.
final class FakeSieveServer {
  FakeSieveServer._(this._server);

  /// [sieve]: the Sieve extensions it offers, space separated.
  static Future<FakeSieveServer> start({String sieve = 'fileinto'}) async {
    final context = SecurityContext()
      ..useCertificateChain('${sieveCerts.path}/mail.crt')
      ..usePrivateKey('${sieveCerts.path}/mail.key');
    final server = FakeSieveServer._(
      await SecureServerSocket.bind(InternetAddress.loopbackIPv4, 0, context),
    );
    server._sieve = sieve;
    server._listen();
    return server;
  }

  final SecureServerSocket _server;
  late String _sieve;
  final scripts = <String, String>{};
  String? active;
  int sessions = 0;

  /// Called when the next PUTSCRIPT arrives; the script is stored and
  /// answered once its future completes.
  Future<void> Function()? beforeNextPut;

  int get port => _server.port;

  void _listen() => _server.listen((socket) {
    sessions++;
    socket.add(
      utf8.encode(
        '"IMPLEMENTATION" "Fake"\r\n"SIEVE" "$_sieve"\r\n'
        '"SASL" "PLAIN"\r\n"VERSION" "1.0"\r\nOK\r\n',
      ),
    );
    var buffer = Uint8List(0);
    String? pending;
    socket.listen(
      (data) {
        buffer = Uint8List.fromList([...buffer, ...data]);
        while (true) {
          if (pending != null) {
            final n = int.parse(
              RegExp(r'\{(\d+)\+\}$').firstMatch(pending!)!.group(1)!,
            );
            if (buffer.length < n + 2) return;
            final script = utf8.decode(buffer.sublist(0, n));
            buffer = buffer.sublist(n + 2);
            final name = RegExp(r'"([^"]*)"').firstMatch(pending!)!.group(1)!;
            pending = null;
            void store() {
              scripts[name] = script;
              socket.add(utf8.encode('OK\r\n'));
            }

            final gate = beforeNextPut;
            beforeNextPut = null;
            if (gate == null) {
              store();
            } else {
              unawaited(gate().then((_) => store()));
            }
            continue;
          }
          final end = buffer.indexOf(0x0A);
          if (end < 0) return;
          final line = utf8.decode(buffer.sublist(0, end)).trimRight();
          buffer = buffer.sublist(end + 1);
          if (RegExp(r'\{\d+\+\}$').hasMatch(line)) {
            pending = line;
            continue;
          }
          final arg = RegExp(r'"([^"]*)"').firstMatch(line)?.group(1);
          final reply = switch (line.split(' ').first) {
            'AUTHENTICATE' => 'OK\r\n',
            'LISTSCRIPTS' => [
              for (final name in scripts.keys)
                '"$name"${name == active ? ' ACTIVE' : ''}\r\n',
              'OK\r\n',
            ].join(),
            'SETACTIVE' => () {
              active = arg!.isEmpty ? null : arg;
              return 'OK\r\n';
            }(),
            'DELETESCRIPT' => () {
              if (arg == active) return 'NO (ACTIVE) "active"\r\n';
              scripts.remove(arg);
              return 'OK\r\n';
            }(),
            'GETSCRIPT' => switch (scripts[arg]) {
              final script? =>
                '{${utf8.encode(script).length}}\r\n$script\r\nOK\r\n',
              null => 'NO (NONEXISTENT) "no such script"\r\n',
            },
            'LOGOUT' => 'OK\r\n',
            _ => 'NO "unknown"\r\n',
          };
          socket.add(utf8.encode(reply));
        }
      },
      onError: (_) {},
      onDone: socket.destroy,
    );
  }, onError: (Object _) {});

  Future<void> close() => _server.close();
}
