// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:typed_data';

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/compose/state/compose_controller.dart';
import 'package:citusmail/src/features/compose/state/send_warnings.dart';
import 'package:citusmail/src/features/compose/ui/compose_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_protocol/mail_protocol.dart';

import 'support/test_app.dart';

const _juno = MailAddress(
  displayName: 'Juno Marsh',
  localPart: 'juno',
  domain: 'lanternworks.example',
);

final _plan = DraftAttachment(
  fileName: 'route-plan.pdf',
  mimeType: 'application/pdf',
  bytes: Uint8List.fromList([1, 2, 3]),
);

Draft _draft({
  String subject = 'Route plan',
  String body = 'Here is the plan.',
  List<DraftAttachment> attachments = const [],
}) => Draft(
  accountId: const AccountId(1),
  to: const [_juno],
  subject: subject,
  body: body,
  attachments: attachments,
);

void main() {
  group('SendWarnings.of', () {
    test('a subject and no mention of a file: none', () {
      expect(SendWarnings.of(_draft()), isEmpty);
    });

    test('an empty subject', () {
      expect(SendWarnings.of(_draft(subject: '')), {SendWarning.noSubject});
    });

    test('a subject of spaces only', () {
      expect(SendWarnings.of(_draft(subject: '   ')), {SendWarning.noSubject});
    });

    for (final body in [
      'I have attached the route plan.',
      'Attachment: route plan',
      'Please find the plan enclosed.',
      'See the file for the times.',
      'I am attaching the map.',
    ]) {
      test('"$body" with nothing attached', () {
        expect(SendWarnings.of(_draft(body: body)), {SendWarning.noAttachment});
      });
    }

    test('a file mentioned and one attached: none', () {
      expect(
        SendWarnings.of(
          _draft(body: 'The plan is attached.', attachments: [_plan]),
        ),
        isEmpty,
      );
    });

    test('a file mentioned only in quoted lines: none', () {
      expect(
        SendWarnings.of(
          _draft(body: 'Thanks, got it.\n> I attached the plan.\n>> Old'),
        ),
        isEmpty,
      );
    });

    test('a file mentioned only in the quoted original below: none', () {
      expect(
        SendWarnings.of(
          _draft(
            body:
                'Thanks, got it.\n\nOn Tue, Juno wrote:\nThe plan is '
                'attached.',
          ),
        ),
        isEmpty,
      );
    });

    test('a word that only contains "attach" does not count', () {
      expect(
        SendWarnings.of(_draft(body: 'Can you attach a lamp to the bow?')),
        isEmpty,
      );
    });

    test('both at once', () {
      expect(SendWarnings.of(_draft(subject: '', body: 'Map attached.')), {
        SendWarning.noSubject,
        SendWarning.noAttachment,
      });
    });
  });

  group('sending from the compose window', () {
    late TestApp app;
    setUp(() async => app = await TestApp.create());
    tearDown(() => app.dispose());

    Future<List<ComposeResult?>> open(WidgetTester tester, Draft draft) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = ComposeController(
        app.services,
        draft.copyWith(accountId: app.store.accounts.all().single.id),
      );
      addTearDown(c.dispose);
      final results = <ComposeResult?>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: CitusmailTheme.light(),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => results.add(
                await Navigator.of(context).push<ComposeResult>(
                  MaterialPageRoute(builder: (_) => ComposePage(controller: c)),
                ),
              ),
              child: const Text('Compose'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Compose'));
      await tester.pumpAndSettle();
      return results;
    }

    testWidgets('no subject: asked, and Cancel keeps writing', (tester) async {
      final results = await open(tester, _draft(subject: ''));
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();
      expect(find.text('Send without a subject?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(ComposePage), findsOneWidget);
      expect(results, isEmpty);
    });

    testWidgets('both slips in one question, and Send anyway sends', (
      tester,
    ) async {
      final results = await open(
        tester,
        _draft(subject: '', body: 'The map is attached.'),
      );
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();
      expect(find.text('Send this message?'), findsOneWidget);
      expect(
        find.text(
          'It has no subject.\n'
          'It mentions an attachment, but nothing is attached.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Send anyway'));
      await tester.pumpAndSettle();
      expect(results.single, isA<ComposeSent>());
    });

    testWidgets('a file mentioned and attached: sent without asking', (
      tester,
    ) async {
      final results = await open(
        tester,
        _draft(body: 'The map is attached.', attachments: [_plan]),
      );
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();
      expect(find.text('Send anyway'), findsNothing);
      expect(results.single, isA<ComposeSent>());
    });
  });
}
