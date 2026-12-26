// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The card on its own: the order of its lines, and a scam invitation.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/reader/ui/invitation_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_trust/mail_trust.dart';

import 'support/test_app.dart';

void main() {
  late TestApp app;
  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  testWidgets('header, details, then why answering is off', (tester) async {
    final message = app.seedFixture(
      '../invites/outlook-teams-request.eml',
      subject: 'Q4 roadmap review',
      uid: 70,
    );
    final controller = MailController(app.services);
    addTearDown(controller.dispose);
    final read = (await tester.runAsync(() => controller.readerFor(message)))!;
    final scam = ReaderReady(
      read.message,
      read.view,
      to: read.to,
      cc: read.cc,
      unsubscribe: read.unsubscribe,
      trust: TrustReport(
        findings: [
          TrustFinding(FindingKind.values.first, TrustLevel.danger, 'Scam.'),
        ],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: InvitationCard(
              controller: controller,
              reader: scam,
              invite: read.view.invite!,
            ),
          ),
        ),
      ),
    );

    double top(String text) => tester.getTopLeft(find.textContaining(text)).dy;
    final order = [
      top('Invitation'),
      top('Thu, 12 Nov'),
      top('Room 4.12'),
      top('Ana Lima invited you'),
      top('Answering is off'),
      top('Join on Teams'),
    ];
    expect(order, [...order]..sort());
    expect(find.bySemanticsLabel(RegExp('^Invitation')), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Accept'), findsNothing);
  });
}
