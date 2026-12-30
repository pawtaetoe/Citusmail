// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The provenance panel: what it says about the sender, and folding.

import 'dart:convert';

import 'package:citusmail/src/core/theme/app_icons.dart';
import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/reader/ui/provenance_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_trust/mail_trust.dart';

import 'support/app_fonts.dart';
import 'support/test_app.dart';

const _verified = 'Verified by your mail server';
const _unknown =
    'Not verified. No check from your mail server confirms shop.example';
const _failed =
    'Your mail server couldn\'t confirm this came from shop.example';
const _summary =
    '1 tracker blocked · 1 image held back · 1 link carries tracking tags';

void main() {
  late TestApp app;
  late MailController controller;
  late StoredMessage message;

  setUpAll(loadAppFonts);
  setUp(() async {
    app = await TestApp.create();
    message = app.seedFixture(
      'newsletters/one-click-unsubscribe.eml',
      subject: 'Sale',
      uid: 70,
    );
    controller = MailController(app.services);
  });
  tearDown(() async {
    controller.dispose();
    await app.dispose();
  });

  Future<ReaderReady> open(WidgetTester tester) async {
    await tester.runAsync(
      () => controller.open(app.store.messages.byId(message.id)!),
    );
    return controller.reader.value as ReaderReady;
  }

  // A message from dave@x.example, without a body.
  StoredMessage fromDave() {
    final inbox = app.store.mailboxes.inbox(message.accountId)!;
    return app.store.messages.byUid(inbox.id, 5)!;
  }

  ReaderReady checked(
    ReaderReady ready, {
    bool verified = false,
    TrustLevel? warning,
    TrustLevel? failed,
    StoredMessage? listed,
  }) => ReaderReady(
    listed ?? ready.message,
    ready.view,
    to: ready.to,
    cc: ready.cc,
    unsubscribe: ready.unsubscribe,
    trust: TrustReport(
      verified: verified,
      findings: [
        if (warning != null)
          TrustFinding(FindingKind.uncheckedLinks, warning, 'Careful.'),
        if (failed != null)
          TrustFinding(FindingKind.failedVerification, failed, 'Failed.'),
      ],
    ),
  );

  Future<void> show(
    WidgetTester tester,
    ReaderReady? reader, {
    double width = 500,
    double scale = 1,
  }) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ProvenancePanel(
              controller: controller,
              message: reader?.message ?? message,
              reader: reader,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  final shield = find.byIcon(AppIcons.privacy);
  final warningIcon = find.byIcon(AppIcons.warning);
  final from = find.text('news@shop.example');

  testWidgets('verified: the words with the shield', (tester) async {
    await show(tester, checked(await open(tester), verified: true));
    expect(find.text(_verified), findsOneWidget);
    expect(shield, findsOneWidget);
    expect(find.text('Always from this sender'), findsOneWidget);
    expect(from, findsOneWidget);
  });

  testWidgets('verified with a warning: no shield', (tester) async {
    await show(
      tester,
      checked(await open(tester), verified: true, warning: TrustLevel.caution),
    );
    expect(find.text(_verified), findsOneWidget);
    expect(shield, findsNothing);
    expect(from, findsOneWidget);
  });

  for (final level in [TrustLevel.caution, TrustLevel.danger]) {
    testWidgets('failed, ${level.name}', (tester) async {
      await show(tester, checked(await open(tester), failed: level));
      expect(find.text(_failed), findsOneWidget);
      expect(warningIcon, findsOneWidget);
      expect(find.text(_verified), findsNothing);
      expect(shield, findsNothing);
      expect(find.text('Always from this sender'), findsNothing);
      final danger = level == TrustLevel.danger;
      expect(find.text('Load images'), danger ? findsNothing : findsOneWidget);
      expect(
        find.text('Images are hidden because this message may be a scam.'),
        danger ? findsOneWidget : findsNothing,
      );
      expect(from, findsOneWidget);
    });
  }

  testWidgets('unknown: says not verified', (tester) async {
    await show(tester, checked(await open(tester)));
    expect(find.text(_unknown), findsOneWidget);
    expect(shield, findsNothing);
    expect(warningIcon, findsNothing);
    expect(find.text('Always from this sender'), findsNothing);
  });

  // The same mail from the user's own address, in Sent and in the inbox.
  for (final sent in [true, false]) {
    testWidgets('own address, ${sent ? 'in Sent' : 'received'}', (
      tester,
    ) async {
      final mailboxes = app.store.mailboxes;
      final account = message.accountId;
      final folder = sent
          ? mailboxes.bySpecialUse(account, SpecialUse.sent)!
          : mailboxes.inbox(account)!;
      app.store.messages.upsertSummaries(folder.id, [
        MessageSummary(
          uid: 80,
          receivedAt: DateTime.utc(2026, 10, 22),
          subject: 'Hello',
          from: const MailAddress(localPart: 'alice', domain: 'citusmail.test'),
          flags: MessageFlags.fromImap([r'\Seen']),
          headers: const {},
        ),
      ]);
      final mail = app.store.messages.byUid(folder.id, 80)!;
      app.store.messages.saveBody(
        mail.id,
        utf8.encode('From: alice@citusmail.test\r\n\r\nHello.\r\n'),
        searchableText: 'Hello.',
      );
      await tester.runAsync(() => controller.open(mail));
      await show(tester, controller.reader.value as ReaderReady);
      expect(find.text('alice@citusmail.test'), findsOneWidget);
      expect(
        find.textContaining('Not verified'),
        sent ? findsNothing : findsOneWidget,
      );
      expect(find.text(_verified), findsNothing);
      expect(shield, findsNothing);
    });
  }

  testWidgets('verified for another address than the one shown', (
    tester,
  ) async {
    final ready = checked(
      await open(tester),
      verified: true,
      listed: fromDave(),
    );
    await show(tester, ready);
    expect(find.text('dave@x.example'), findsOneWidget);
    expect(find.text(_verified), findsNothing);
    expect(shield, findsNothing);
    expect(
      find.text(
        'Not verified. No check from your mail server confirms x.example',
      ),
      findsOneWidget,
    );
    expect(find.text('Always from this sender'), findsNothing);
  });

  testWidgets('no icons at all: no empty column beside the text', (
    tester,
  ) async {
    final plain = fromDave();
    app.store.messages.saveBody(
      plain.id,
      utf8.encode('From: dave@x.example\r\n\r\nHello.\r\n'),
      searchableText: 'Hello.',
    );
    await tester.runAsync(() => controller.open(plain));
    await show(tester, controller.reader.value as ReaderReady);
    expect(shield, findsNothing);
    // The card's own padding.
    expect(tester.getTopLeft(find.text('From')).dx, 16);

    // In line with the facts, icon 20 and gap 12 further in.
    await show(tester, checked(await open(tester)));
    expect(tester.getTopLeft(find.text('From')).dx, 48);
  });

  testWidgets('the first read shows every line', (tester) async {
    await show(tester, await open(tester));
    expect(find.text('1 tracker blocked'), findsOneWidget);
    expect(find.text('track.shop.example'), findsOneWidget);
    expect(find.text('1 image held back'), findsOneWidget);
    expect(find.text('1 link carries tracking tags'), findsOneWidget);
    expect(find.text(_summary), findsNothing);
  });

  testWidgets('a later read folds, unfolds and folds again', (tester) async {
    await open(tester);
    await show(tester, await open(tester));
    expect(from, findsOneWidget);
    expect(find.text(_verified), findsOneWidget);
    expect(find.text(_summary), findsOneWidget);
    expect(find.text('track.shop.example'), findsNothing);
    expect(find.text('Load images'), findsOneWidget);
    expect(find.text('Always from this sender'), findsNothing);
    expect(find.text('Image settings'), findsNothing);

    await tester.tap(find.text(_summary));
    await tester.pump();
    expect(find.text('track.shop.example'), findsOneWidget);
    expect(find.text('Always from this sender'), findsOneWidget);
    expect(find.text('Image settings'), findsOneWidget);

    await tester.tap(find.text(_summary));
    await tester.pump();
    expect(find.text('track.shop.example'), findsNothing);
  });

  testWidgets('folded, a possible scam keeps its warnings', (tester) async {
    await open(tester);
    final ready = checked(
      await open(tester),
      failed: TrustLevel.danger,
    ).copyWith(readBefore: true);
    await show(tester, ready);
    expect(find.text(_failed), findsOneWidget);
    expect(
      find.text('Images are hidden because this message may be a scam.'),
      findsOneWidget,
    );
    expect(find.text('Load images'), findsNothing);
  });

  testWidgets('the From line shows before the message is read', (tester) async {
    await show(tester, null);
    expect(find.text('From'), findsOneWidget);
    expect(from, findsOneWidget);
    expect(find.textContaining('verified'), findsNothing);
  });

  testWidgets('fits 320 wide with 200% text', (tester) async {
    await open(tester);
    final ready = await open(tester);
    await show(tester, ready, width: 320, scale: 2);
    await tester.tap(find.text(_summary));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
