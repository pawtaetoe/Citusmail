// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The account named on a phone's rows: whole while the line has room.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/inbox/ui/message_tile.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_store/mail_store.dart';

import 'support/app_fonts.dart';
import 'support/second_account.dart';
import 'support/settle.dart';
import 'support/test_app.dart';

void main() {
  late TestApp app;

  setUpAll(loadAppFonts);
  setUp(() async {
    app = await TestApp.create();
    addSecondAccount(
      app.store,
      email: 'office@greenfield.example',
      subjects: ['Tea'],
    );
  });
  tearDown(() => app.dispose());

  /// One row, in a phone's width, with [snippet] or [code] as last line.
  Future<RenderParagraph> pumpRow(
    WidgetTester tester, {
    String? snippet,
    String? code,
    double text = 1,
    bool hover = false,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const account = 'greenfield.example.com';
    Widget page(Widget child) => MaterialApp(
      theme: CitusmailTheme.light(platform: TargetPlatform.linux),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(text)),
        child: child!,
      ),
      home: child,
    );
    await tester.pumpWidget(
      page(
        MailShell(
          notifications: false,
          services: app.services,
          onAddAccount: () {},
          onAccountsChanged: () {},
        ),
      ),
    );
    await settleMail(tester);
    final MailController c = tester
        .widget<MessageTile>(find.byType(MessageTile).first)
        .controller;
    final base = MessageTile.prototype;
    await tester.pumpWidget(
      page(
        Material(
          child: Align(
            alignment: Alignment.topCenter,
            child: MessageTile(
              message: StoredMessage(
                id: base.id,
                mailboxId: base.mailboxId,
                accountId: base.accountId,
                uid: 1,
                receivedAt: base.receivedAt,
                size: 0,
                flags: MessageFlags.none,
                hasAttachments: false,
                category: code == null
                    ? MessageCategory.general
                    : MessageCategory.codes,
                categorySource: CategorySource.rule,
                subject: 'Subject',
                snippet: snippet,
                code: code,
              ),
              controller: c,
              open: false,
              checked: false,
              selecting: false,
              account: account,
            ),
          ),
        ),
      ),
    );
    if (hover) {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(
        location: tester.getCenter(find.byType(MessageTile)),
      );
      await tester.pump();
    }
    expect(tester.takeException(), isNull);
    return tester.renderObject(find.text(account));
  }

  const long = 'The minutes of the last meeting, and the plan for the spring';

  for (final (name, snippet, code, text, hover, whole) in [
    ('a short preview', 'See you there', null, 1.0, false, true),
    ('no preview', null, null, 1.0, false, true),
    ('no preview, 200% text', null, null, 2.0, false, true),
    ('a code', null, '482913', 1.0, false, true),
    ('hover buttons', 'See you there', null, 1.0, true, true),
    ('a long preview, 200% text', long, null, 2.0, false, false),
  ]) {
    testWidgets('$name: the account is ${whole ? 'whole' : 'cut'}', (
      tester,
    ) async {
      final account = await pumpRow(
        tester,
        snippet: snippet,
        code: code,
        text: text,
        hover: hover,
      );
      expect(account.didExceedMaxLines, !whole);
      // Even when cut, it keeps its 40% beside the preview.
      expect(account.size.width, greaterThan(100));
      expect(
        tester.getRect(find.byType(MessageTile)).right,
        greaterThan(tester.getRect(find.text('greenfield.example.com')).right),
      );
    });
  }
}
