// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/organise/ui/unsubscribe_dialog.dart';
import 'package:citusmail/src/features/reader/ui/link_opener.dart';
import 'package:citusmail/src/features/settings/ui/advanced_settings_page.dart';
import 'package:citusmail/src/services/link_safety.dart';
import 'package:citusmail/src/services/secret_store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_lookup/mail_lookup.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_web/mail_web.dart';

import 'support/test_app.dart';

final class _Secrets implements SecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

final class _LockedSecrets implements SecretStore {
  @override
  Future<String?> read(String key) => throw PlatformException(code: 'locked');

  @override
  Future<void> write(String key, String value) async {}

  @override
  Future<void> delete(String key) async {}
}

/// Google's API on 127.0.0.1, with one listed URL.
final class _Google {
  _Google._(this._socket);

  static Future<_Google> start() async =>
      _Google._(await ServerSocket.bind(InternetAddress.loopbackIPv4, 0))
        .._listen();

  final ServerSocket _socket;
  final paths = <String>[];

  static final listed = Uint8List.fromList(
    sha256.convert(utf8.encode('phish.example/')).bytes,
  );
  static final prefix = Uint8List.sublistView(listed, 0, 4);

  void _listen() => _socket.listen((client) {
    final got = BytesBuilder();
    client.listen((data) {
      got.add(data);
      final text = latin1.decode(got.toBytes());
      final end = text.indexOf('\r\n\r\n');
      if (end < 0) return;
      final length = int.parse(
        RegExp(r'Content-Length: (\d+)').firstMatch(text)!.group(1)!,
      );
      if (text.length < end + 4 + length) return;
      final path = text.split(' ')[1];
      paths.add(path);
      final answer = path.contains('threatListUpdates')
          ? {
              'listUpdateResponses': [
                {
                  'threatType': 'SOCIAL_ENGINEERING',
                  'responseType': 'FULL_UPDATE',
                  'additions': [
                    {
                      'rawHashes': {
                        'prefixSize': 4,
                        'rawHashes': base64.encode(prefix),
                      },
                    },
                  ],
                  'newClientState': 'czE=',
                  'checksum': {
                    'sha256': base64.encode(sha256.convert(prefix).bytes),
                  },
                },
              ],
              'minimumWaitDuration': '1800s',
            }
          : {
              'matches': [
                {
                  'threatType': 'SOCIAL_ENGINEERING',
                  'threat': {'hash': base64.encode(listed)},
                  'cacheDuration': '300s',
                },
              ],
            };
      final body = utf8.encode(jsonEncode(answer));
      client
        ..add(
          latin1.encode(
            'HTTP/1.1 200 OK\r\nContent-Length: ${body.length}\r\n\r\n',
          ),
        )
        ..add(body)
        ..close();
    });
  });

  WebClient get web => WebClient(
    resolver: (_) async => [InternetAddress('142.250.1.95')],
    connector: (host, address, port, timeout) => MailSocket.connect(
      ServerEndpoint(
        host,
        _socket.port,
        ConnectionSecurity.startTls,
        connectAddress: '127.0.0.1',
      ),
    ),
  );

  Future<void> close() => _socket.close();
}

void main() {
  late TestApp app;
  late Directory dir;
  setUp(() async {
    app = await TestApp.create();
    dir = Directory.systemTemp.createTempSync('link_safety');
  });
  tearDown(() async {
    await app.dispose();
    dir.deleteSync(recursive: true);
  });

  test(
    'off by default; on with the user\'s own key; lists kept in a file',
    () async {
      final google = await _Google.start();
      addTearDown(google.close);
      final secrets = _Secrets();
      final file = File('${dir.path}/safebrowsing.bin');
      LinkSafety safety() => LinkSafety(
        app.store,
        secrets,
        google.web,
        listFile: file,
        builtInKey: '',
      );
      final s = safety();
      expect(s.enabled, isFalse);
      expect(await s.check(Uri.parse('http://phish.example/')), isNull);
      expect(google.paths, isEmpty, reason: 'nothing sent while off');

      expect(await s.enable(ownKey: 'short'), contains('API key'));
      expect(s.enabled, isFalse);

      const key = 'AIzaSyD-0123456789abcdefghijklmnopqrstu';
      expect(await s.enable(ownKey: key), isNull);
      expect(s.enabled, isTrue);
      expect(secrets.values[LinkSafety.keychainKey], key);
      expect(
        google.paths.single,
        startsWith('/v4/threatListUpdates:fetch?key='),
      );
      expect(file.existsSync(), isTrue);
      expect(s.status, startsWith('Lists updated'));

      // A fresh start reads the lists from the file.
      final again = safety();
      expect(
        (await again.check(Uri.parse('http://phish.example/')))?.threat,
        ThreatType.socialEngineering,
      );
      expect(
        (await again.check(Uri.parse('https://good.example/')))?.listed,
        isFalse,
      );
      s.stop();

      await again.disable();
      expect(again.enabled, isFalse);
      expect(file.existsSync(), isFalse);
    },
  );

  test('a key store that refuses the read gives no verdict', () async {
    final s = LinkSafety(
      app.store,
      _LockedSecrets(),
      WebClient(),
      builtInKey: '',
    );
    LinkSafety.setting.write(app.store.settings, true);
    expect(await s.check(Uri.parse('https://phish.example/')), isNull);
  });

  testWidgets('a listed link gets a danger warning before it opens', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => LinkOpener.open(
              context,
              Uri.parse('https://phish.example/login'),
              onMailto: (_) {},
              safety: (_) async =>
                  const SafeBrowsingVerdict(ThreatType.socialEngineering),
            ),
            child: const Text('link'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('link'));
    await tester.pumpAndSettle();
    expect(find.text('Open this link anyway?'), findsOneWidget);
    expect(find.textContaining('deceptive (phishing)'), findsOneWidget);
    expect(find.text('Don\'t open'), findsOneWidget);
  });

  group('with a site on Google\'s list', () {
    late _Google google;
    setUp(() async {
      google = await _Google.start();
      await app.dispose();
      app = await TestApp.create(web: google.web);
    });
    tearDown(() => google.close());

    testWidgets('a listed unsubscribe page is not opened', (tester) async {
      const launcher = MethodChannel('plugins.flutter.io/url_launcher');
      final launched = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launcher, (
        call,
      ) async {
        launched.add(call);
        return true;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          launcher,
          null,
        ),
      );
      await tester.runAsync(
        () => app.services.linkSafety.enable(
          ownKey: 'AIzaSyD-0123456789abcdefghijklmnopqrstu',
        ),
      );
      app.services.linkSafety.stop();

      final message = app.seedFixture(
        'newsletters/web-link-only-unsubscribe.eml',
        subject: 'Weekly',
        uid: 80,
      );
      app.store.messages.saveBody(
        message.id,
        utf8.encode(
          'From: News <news@phish.example>\r\n'
          'List-Unsubscribe: <https://phish.example/>\r\n'
          '\r\nHello\r\n',
        ),
        searchableText: 'Hello',
      );
      final controller = MailController(app.services);
      addTearDown(controller.dispose);
      final ready = (await tester.runAsync(
        () => controller.readerFor(message),
      ))!;
      await tester.pumpWidget(
        MaterialApp(
          theme: CitusmailTheme.light(),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  UnsubscribeDialog.show(context, controller, ready),
              child: const Text('list'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('list'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open page'));
      final refused = find.textContaining('The page wasn\'t opened.');
      for (var i = 0; i < 40 && refused.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(refused, findsOneWidget);
      expect(launched, isEmpty);
    });
  });

  testWidgets('a page the launcher can\'t open says so and frees the dialog', (
    tester,
  ) async {
    const launcher = MethodChannel('plugins.flutter.io/url_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      launcher,
      (call) async => throw PlatformException(code: 'Launch Error'),
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        launcher,
        null,
      ),
    );
    final message = app.seedFixture(
      'newsletters/web-link-only-unsubscribe.eml',
      subject: 'Weekly',
      uid: 80,
    );
    app.store.messages.saveBody(
      message.id,
      utf8.encode(
        'From: News <news@shop.example>\r\n'
        'List-Unsubscribe: <https://shop.example/leave>\r\n'
        '\r\nHello\r\n',
      ),
      searchableText: 'Hello',
    );
    final controller = MailController(app.services);
    addTearDown(controller.dispose);
    final ready = (await tester.runAsync(() => controller.readerFor(message)))!;
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  UnsubscribeDialog.show(context, controller, ready),
              child: const Text('list'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('list'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open page'));
    await tester.pumpAndSettle();
    expect(find.text('No app could open this link.'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(UnsubscribeDialog), findsNothing);
  });

  testWidgets('Settings asks before turning it on, and explains', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(home: AdvancedSettingsPage(services: app.services)),
    );
    expect(find.textContaining('checked on this device only'), findsOneWidget);
    await tester.tap(find.text('Check links with Google Safe Browsing'));
    await tester.pumpAndSettle();
    expect(find.text('Check links with Google Safe Browsing?'), findsOneWidget);
    expect(find.textContaining('the link itself never is'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(app.services.linkSafety.enabled, isFalse);
  });
}
