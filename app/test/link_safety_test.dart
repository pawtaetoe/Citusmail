// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/organise/ui/unsubscribe_dialog.dart';
import 'package:citusmail/src/features/reader/ui/link_opener.dart';
import 'package:citusmail/src/features/reader/ui/open_mail_link.dart';
import 'package:citusmail/src/features/settings/ui/advanced_settings_page.dart';
import 'package:citusmail/src/services/link_safety.dart';
import 'package:citusmail/src/services/secret_store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_lookup/mail_lookup.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';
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

  /// Answers the browser launcher's calls with [handler].
  void onLaunch(
    WidgetTester tester,
    Future<Object?> Function(MethodCall call) handler,
  ) {
    const launcher = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(launcher, handler);
    addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));
  }

  /// Opens the Unsubscribe dialog for [message].
  Future<void> showDialogFor(WidgetTester tester, StoredMessage message) async {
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
  }

  /// Opens the Unsubscribe dialog of a list that unsubscribes on [page].
  Future<void> showUnsubscribe(WidgetTester tester, Uri page) async {
    final message = app.seedFixture(
      'newsletters/web-link-only-unsubscribe.eml',
      subject: 'Weekly',
      uid: 80,
    );
    app.store.messages.saveBody(
      message.id,
      utf8.encode(
        'From: News <news@${page.host}>\r\n'
        'List-Unsubscribe: <$page>\r\n'
        '\r\nHello\r\n',
      ),
      searchableText: 'Hello',
    );
    await showDialogFor(tester, message);
  }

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

  const linkNotChecked = 'Google Safe Browsing couldn\'t check this link.';

  const linkOffline =
      'You\'re offline, so Google Safe Browsing can\'t check this link. '
      'It needs a connection.';

  for (final (what, on, offline, said) in [
    ('on but without an answer', true, false, linkNotChecked),
    ('off', false, false, null),
    ('on while offline', true, true, linkOffline),
    ('off while offline', false, true, null),
  ]) {
    testWidgets('a link opened with the check $what', (tester) async {
      LinkSafety.setting.write(app.store.settings, on);
      final controller = MailController(app.services);
      addTearDown(controller.dispose);
      if (offline) {
        controller.syncStatusController.debugEvent(
          AccountSyncFailed(
            app.store.accounts.all().single.id,
            const SyncFailure(SyncFailureKind.network, 'offline'),
          ),
        );
      }
      expect(controller.offline.value.offline, offline);
      await tester.pumpWidget(
        MaterialApp(
          theme: CitusmailTheme.light(),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => openMailLink(
                context,
                controller,
                Uri.parse('https://shop.example/'),
              ),
              child: const Text('link'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('link'));
      await tester.pumpAndSettle();
      expect(find.text('Open this link?'), findsOneWidget);
      for (final line in [linkNotChecked, linkOffline]) {
        expect(find.text(line), line == said ? findsOneWidget : findsNothing);
      }
    });
  }

  testWidgets('a checked link has nothing to say about the check', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => LinkOpener.open(
              context,
              Uri.parse('https://shop.example/'),
              onMailto: (_) {},
              safety: (_) async => const SafeBrowsingVerdict(null),
            ),
            child: const Text('link'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('link'));
    await tester.pumpAndSettle();
    expect(find.text('Open this link?'), findsOneWidget);
    expect(find.text(linkNotChecked), findsNothing);
  });

  const pageNotChecked = 'Google Safe Browsing couldn\'t check this page.';

  testWidgets('an unsubscribe page that couldn\'t be checked says so before '
      'it opens, at one tap', (tester) async {
    final launched = <MethodCall>[];
    onLaunch(tester, (call) async {
      launched.add(call);
      return true;
    });
    LinkSafety.setting.write(app.store.settings, true);
    await showUnsubscribe(tester, Uri.parse('https://shop.example/leave'));
    expect(find.text(pageNotChecked), findsOneWidget);
    expect(launched, isEmpty);

    await tester.tap(find.text('Open page'));
    await tester.pumpAndSettle();
    expect(launched, hasLength(1));
    expect(find.byType(UnsubscribeDialog), findsNothing);
  });

  testWidgets('a tap on an unsubscribe page waits for its check, and a notice '
      'says when it gave no answer', (tester) async {
    final launched = <MethodCall>[];
    onLaunch(tester, (call) async {
      launched.add(call);
      return true;
    });
    LinkSafety.setting.write(app.store.settings, true);
    final keyRead = Completer<void>();
    (app.services.secrets as MemorySecrets).onRead = (key) =>
        key == LinkSafety.keychainKey ? keyRead.future : Future.value();
    await showUnsubscribe(tester, Uri.parse('https://shop.example/leave'));
    expect(find.text(pageNotChecked), findsNothing, reason: 'still checking');
    await tester.tap(find.text('Open page'));
    await tester.pump(const Duration(seconds: 1));
    expect(launched, isEmpty);

    keyRead.complete();
    await tester.pumpAndSettle();
    expect(launched, hasLength(1));
    expect(find.byType(UnsubscribeDialog), findsNothing);
    expect(find.text(pageNotChecked), findsOneWidget);
  });

  testWidgets('a page offered after one-click fails is checked then', (
    tester,
  ) async {
    LinkSafety.setting.write(app.store.settings, true);
    final message = app.seedFixture(
      'newsletters/one-click-unsubscribe.eml',
      subject: 'Weekly',
      uid: 80,
    );
    // Without the address for an unsubscribe email, the page is next.
    app.store.messages.saveBody(
      message.id,
      utf8.encode(
        utf8
            .decode(app.store.messages.body(message.id)!)
            .replaceFirst(RegExp(r',\r\n <mailto:[^>]*>'), ''),
      ),
      searchableText: 'Weekly',
    );
    await showDialogFor(tester, message);
    expect(find.text(pageNotChecked), findsNothing);
    await tester.tap(find.text('Unsubscribe'));
    await tester.pumpAndSettle();
    expect(find.text('Open page'), findsOneWidget);
    expect(find.text(pageNotChecked), findsOneWidget);
  });

  testWidgets('an unsubscribe page opens at once with the check off', (
    tester,
  ) async {
    final launched = <MethodCall>[];
    onLaunch(tester, (call) async {
      launched.add(call);
      return true;
    });
    await showUnsubscribe(tester, Uri.parse('https://shop.example/leave'));
    expect(find.text(pageNotChecked), findsNothing);
    await tester.tap(find.text('Open page'));
    await tester.pumpAndSettle();
    expect(launched, hasLength(1));
    expect(find.byType(UnsubscribeDialog), findsNothing);
    expect(find.text(pageNotChecked), findsNothing);
  });

  group('with a site on Google\'s list', () {
    late _Google google;
    setUp(() async {
      google = await _Google.start();
      await app.dispose();
      app = await TestApp.create(web: google.web);
    });
    tearDown(() => google.close());

    for (final (moment, answered) in [
      ('while its check runs', false),
      ('after its check', true),
    ]) {
      testWidgets('a listed unsubscribe page tapped $moment is not opened', (
        tester,
      ) async {
        final launched = <MethodCall>[];
        onLaunch(tester, (call) async {
          launched.add(call);
          return true;
        });
        await tester.runAsync(
          () => app.services.linkSafety.enable(
            ownKey: 'AIzaSyD-0123456789abcdefghijklmnopqrstu',
          ),
        );
        app.services.linkSafety.stop();
        // Lets the check's requests run, up to two seconds.
        Future<void> pumpUntil(bool Function() done) async {
          for (var i = 0; i < 40 && !done(); i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 50)),
            );
            await tester.pump(const Duration(milliseconds: 50));
          }
        }

        final page = Uri.parse('https://phish.example/');
        await showUnsubscribe(tester, page);
        if (answered) {
          // Asked after the dialog, so answered after it.
          SafeBrowsingVerdict? verdict;
          app.services.linkSafety.check(page).then((v) => verdict = v).ignore();
          await pumpUntil(() => verdict != null);
          expect(verdict?.threat, ThreatType.socialEngineering);
        }
        await tester.tap(find.text('Open page'));
        final refused = find.textContaining('The page wasn\'t opened.');
        await pumpUntil(() => refused.evaluate().isNotEmpty);
        expect(refused, findsOneWidget);
        expect(find.text(pageNotChecked), findsNothing);

        // Asked again: still refused.
        await tester.tap(find.text('Open page'));
        await tester.pumpAndSettle();
        expect(refused, findsOneWidget);
        expect(launched, isEmpty);
      });
    }
  });

  testWidgets('a page the launcher can\'t open says so and frees the dialog', (
    tester,
  ) async {
    onLaunch(
      tester,
      (call) async => throw PlatformException(code: 'Launch Error'),
    );
    await showUnsubscribe(tester, Uri.parse('https://shop.example/leave'));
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
