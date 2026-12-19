// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/features/compose/state/compose_controller.dart';
import 'package:citusmail/src/features/compose/ui/recipient_field.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';

void main() {
  const robin = MailAddress(
    localPart: 'robin.vale',
    domain: 'example.com',
    displayName: 'Robin Vale',
  );

  var looked = <String>[];

  Future<RecipientList> show(
    WidgetTester tester, {
    List<MailAddress> others = const [],
  }) async {
    looked = [];
    final list = RecipientList(const []);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              RecipientField(
                label: 'To',
                list: list,
                autofocus: true,
                suggest: (text) {
                  looked.add(text);
                  return [
                    if ('robin vale robin.vale@example.com'.contains(
                      text.toLowerCase(),
                    ))
                      robin,
                    for (final other in others)
                      if ('$other'.contains(text.toLowerCase())) other,
                  ];
                },
              ),
              const TextField(),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    return list;
  }

  testWidgets(
    'picking a suggestion adds it',
    (tester) async {
      final platform = defaultTargetPlatform;
      final list = await show(tester);
      await tester.enterText(find.byType(TextField).first, 'rob');
      await tester.pump(RecipientField.pause);
      await tester.pump();
      expect(find.text('Robin Vale'), findsOneWidget);

      final gesture = await tester.createGesture(
        kind: platform == TargetPlatform.linux
            ? PointerDeviceKind.mouse
            : PointerDeviceKind.touch,
      );
      await gesture.down(tester.getCenter(find.text('Robin Vale')));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(list.addresses, [robin]);
      expect(list.invalid, isNull, reason: 'no "Not an email address"');
      expect(find.text('Not an email address'), findsNothing);
    },
    variant: TargetPlatformVariant(const {
      TargetPlatform.android,
      TargetPlatform.linux,
      TargetPlatform.windows,
    }),
  );

  testWidgets('suggestions are looked up once typing pauses', (tester) async {
    await show(tester);
    final field = find.byType(TextField).first;
    for (final typed in ['ro', 'rob', 'robi', 'robin']) {
      await tester.enterText(field, typed);
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(looked, isEmpty, reason: 'nothing while typing');
    await tester.pump(RecipientField.pause);
    await tester.pump();
    expect(looked, ['robin']);
    expect(find.text('Robin Vale'), findsOneWidget);
  });

  group('keys in the suggestions', () {
    const ash = MailAddress(localPart: 'robin.ash', domain: 'example.com');

    Future<RecipientList> suggestRob(WidgetTester tester) async {
      final list = await show(tester, others: const [ash]);
      await tester.enterText(find.byType(TextField).first, 'rob');
      await tester.pump(RecipientField.pause);
      await tester.pump();
      return list;
    }

    ListTile tile(WidgetTester tester, String text) =>
        tester.widget<ListTile>(find.widgetWithText(ListTile, text).first);

    testWidgets('Enter picks the highlighted one', (tester) async {
      final list = await suggestRob(tester);
      expect(tile(tester, 'Robin Vale').selected, isTrue);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(list.addresses, [robin]);
      expect(find.text('Not an email address'), findsNothing);
    });

    testWidgets('the arrows move a highlight drawn in theme colours', (
      tester,
    ) async {
      final list = await suggestRob(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      final highlighted = tile(tester, 'robin.ash@example.com');
      final colors = Theme.of(tester.element(find.byType(RecipientField)))
          .colorScheme;
      expect(highlighted.selected, isTrue);
      expect(highlighted.selectedTileColor, colors.primaryContainer);
      expect(highlighted.selectedColor, colors.onPrimaryContainer);
      expect(tile(tester, 'Robin Vale').selected, isFalse);

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(list.addresses, [ash]);
    });

    testWidgets('an address already added is not offered again', (
      tester,
    ) async {
      final list = await suggestRob(tester);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField).first);
      await tester.enterText(find.byType(TextField).first, 'rob');
      await tester.pump(RecipientField.pause);
      await tester.pump();
      expect(find.widgetWithText(ListTile, 'Robin Vale'), findsNothing);
      expect(find.widgetWithText(ListTile, 'robin.ash@example.com'), findsOne);
      expect(list.addresses, [robin]);
    });

    testWidgets('Esc hides the suggestions and keeps the text', (tester) async {
      final list = await suggestRob(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byType(ListTile), findsNothing);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        'rob',
      );
      expect(list.addresses, isEmpty);
    });
  });

  group('pasted lists', () {
    List<String>? commit(String text) {
      final list = RecipientList(const [])..pending = text;
      return list.commit() ? [for (final a in list.addresses) '$a'] : null;
    }

    test('separated by semicolons, as Outlook copies them', () {
      expect(commit('j@x.example; a@y.example'), [
        'j@x.example',
        'a@y.example',
      ]);
      expect(commit('Doe, John <j@x.example>; Smith, Ann <a@y.example>;'), [
        'Doe, John <j@x.example>',
        'Smith, Ann <a@y.example>',
      ]);
      expect(commit('"Doe, John" <j@x.example>, ann@y.example'), [
        'Doe, John <j@x.example>',
        'ann@y.example',
      ]);
    });

    test('text that is not a list of addresses is refused', () {
      expect(commit('j@x.example a@y.example'), isNull);
      expect(commit('John Doe'), isNull);
    });

    test('IDN domains are kept; addresses mail can\'t go to say why', () {
      expect(commit('Jürgen <j@münchen.de>'), ['Jürgen <j@münchen.de>']);
      final list = RecipientList(const [])..pending = 'jürgen@example.com';
      expect(list.commit(), isFalse);
      expect(list.problem, contains('before the @'));
      expect(list.invalid, 'jürgen@example.com');
      // One of several: which one is named.
      list.pending = 'a@x.example, jürgen@example.com';
      expect(list.commit(), isFalse);
      expect(list.problem, startsWith('jürgen@example.com: '));
      expect(list.addresses, isEmpty, reason: 'nothing added from the list');
      list.pending = 'a@x.example';
      expect(list.problem, isNull, reason: 'typing clears it');
    });

    test('a pasted list is bounded', () {
      final many = [for (var i = 0; i <= 500; i++) 'p$i@x.example'].join(', ');
      final list = RecipientList(const [])..pending = many;
      expect(list.commit(), isFalse);
      expect(list.problem, 'At most 500 addresses in one field.');
      list.pending = 'a@x.example, ' * 10000;
      expect(list.commit(), isFalse);
      expect(list.problem, 'That is more text than a list of addresses.');
      expect(list.addresses, isEmpty);
    });
  });

  testWidgets('the reason shows under the field', (tester) async {
    final list = await show(tester);
    await tester.enterText(find.byType(TextField).first, 'jürgen@example.com,');
    await tester.pump();
    expect(list.addresses, isEmpty);
    expect(find.textContaining('before the @'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'nope,');
    await tester.pump();
    expect(find.text('Not an email address'), findsOneWidget);
    await tester.pump(RecipientField.pause);
  });
}
