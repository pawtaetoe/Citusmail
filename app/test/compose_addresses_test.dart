// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/ui/ui.dart';
import 'package:citusmail/src/features/compose/state/compose_controller.dart';
import 'package:citusmail/src/features/compose/ui/compose_page.dart';
import 'package:citusmail/src/features/compose/ui/recipient_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import 'support/app_fonts.dart';
import 'support/test_app.dart';

/// Who a message goes to: every address shows whole, none hides, and each
/// can be told apart and removed.
void main() {
  late TestApp app;
  setUpAll(loadAppFonts);
  setUp(() async {
    app = await TestApp.create();
    // A second account, so the From line shows.
    final first = app.store.accounts.all().single;
    app.store.accounts.add(
      NewAccount(
        email: 'alice.work@greenfield.example',
        username: 'alice.work',
        imap: first.imap,
        smtp: first.smtp,
      ),
    );
  });
  tearDown(() => app.dispose());

  const long = MailAddress(
    localPart: 'maximiliane.featherstonehaugh',
    domain: 'international-research-council.example',
  );
  const north = MailAddress(
    displayName: 'Alex Kim',
    localPart: 'alex.kim',
    domain: 'northwind.example',
  );
  const south = MailAddress(
    displayName: 'Alex Kim',
    localPart: 'alex.kim',
    domain: 'southwind.example',
  );
  const sam = MailAddress(localPart: 'sam', domain: 'x.example');
  List<MailAddress> many(String prefix) => [
    for (var i = 1; i <= 8; i++)
      MailAddress(localPart: '$prefix.number$i', domain: 'studio.example'),
  ];

  Future<ComposeController> show(
    WidgetTester tester, {
    List<MailAddress> to = const [],
    List<MailAddress> cc = const [],
    List<MailAddress> bcc = const [],
    String quote = '',
  }) async {
    final controller = ComposeController(
      app.services,
      Draft(
        accountId: app.store.accounts.all().first.id,
        to: to,
        cc: cc,
        bcc: bcc,
        quote: quote,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: ComposePage(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    });
    return controller;
  }

  Finder row(String label) =>
      find.byWidgetPredicate((w) => w is RecipientField && w.label == label);

  Finder field(String label) =>
      find.descendant(of: row(label), matching: find.byType(EditableText));

  Finder remove(MailAddress a) => find.byTooltip('Remove ${a.address}');

  String shown(MailAddress a) => a.named(a.displayName);

  testWidgets('long, similar and many addresses show whole at any width and '
      'text size', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 900);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final to = [long, north, south];
    final cc = many('carbon');
    final bcc = [sam, ...many('blind')];
    await show(tester, to: to, cc: cc, bcc: bcc);

    void whole(Finder text, String where, double width) {
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: text, matching: find.byType(RichText)),
      );
      expect(paragraph.didExceedMaxLines, isFalse, reason: where);
      final rect = tester.getRect(text);
      expect(rect.left, greaterThanOrEqualTo(0), reason: where);
      expect(rect.right, lessThanOrEqualTo(width), reason: where);
    }

    for (var width = 320.0; width <= 2560; width += width < 720 ? 40 : 160) {
      for (final scale in [1.0, 1.5, 2.0]) {
        final at = '${width.round()} at $scale';
        tester.view.physicalSize = Size(width, 900);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: at);
        for (final a in [...to, ...cc, ...bcc]) {
          final text = find.text(shown(a), skipOffstage: false);
          expect(text, findsOne, reason: '$a, $at');
          whole(text, '$a, $at', width);
        }
        for (final label in ['From', 'To', 'Cc', 'Bcc']) {
          final text = find.text(label, skipOffstage: false);
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: text,
              matching: find.byType(RichText),
              skipOffstage: false,
            ),
          );
          expect(
            paragraph.getMaxIntrinsicWidth(double.infinity),
            lessThanOrEqualTo(paragraph.size.width),
            reason: '$label, $at',
          );
        }
      }
    }
  });

  testWidgets('"Cc · Bcc" ends an empty To line and leaves the chips\' '
      'width', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final c = await show(tester);
    final button = find.widgetWithText(CitusButton, 'Cc · Bcc');
    expect(tester.getRect(button).right, 390 - 16);
    expect(tester.getCenter(button).dy, tester.getCenter(find.text('To')).dy);

    c.to.add(long);
    await tester.pumpAndSettle();
    final chip = tester.getRect(find.byType(CitusChip));
    expect(chip.right, 390 - 16, reason: 'the whole width');
    expect(tester.getRect(button).top, greaterThanOrEqualTo(chip.bottom));
  });

  testWidgets('"Cc · Bcc" never hides an address or typed text', (
    tester,
  ) async {
    final c = await show(tester, to: [north]);
    final toggle = find.text('Cc · Bcc');

    // Empty fields still open and close.
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(row('Bcc'), findsOne);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(row('Bcc'), findsNothing);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.enterText(field('Bcc'), 'maya@');
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(row('Bcc'), findsOne, reason: 'half-typed');

    // Only a space: nothing to see, so nothing to keep open for.
    await tester.enterText(field('Bcc'), ' ');
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(row('Bcc'), findsNothing);
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    await tester.enterText(field('Bcc'), 'sam@x.example,');
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(c.bcc.addresses, [sam]);
    expect(find.text('sam@x.example'), findsOne, reason: 'still shown');
  });

  testWidgets('removing one removes exactly that one', (tester) async {
    final c = await show(
      tester,
      to: [north, south],
      cc: [sam, long],
      bcc: many('blind').sublist(0, 2),
    );
    await tester.tap(remove(south).first);
    await tester.pumpAndSettle();
    // Both "Alex Kim"s differ only in the address.
    expect(c.to.addresses, [north]);
    expect(c.cc.addresses, [sam, long]);
    expect(c.bcc.addresses, many('blind').sublist(0, 2));

    await tester.tap(remove(sam));
    await tester.tap(remove(many('blind')[1]));
    await tester.pumpAndSettle();
    expect(c.to.addresses, [north]);
    expect(c.cc.addresses, [long]);
    expect(c.bcc.addresses, many('blind').sublist(0, 1));
  });

  testWidgets('each address is removable by keyboard and screen reader', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final c = await show(tester, to: [north], cc: [sam], bcc: [long]);
    for (final a in [north, sam, long]) {
      expect(
        tester.getSemantics(remove(a)),
        isSemantics(
          isButton: true,
          isFocusable: true,
          hasTapAction: true,
          tooltip: 'Remove ${a.address}',
        ),
      );
    }

    bool focused(MailAddress a) {
      final context = FocusManager.instance.primaryFocus?.context;
      return context != null &&
          context.findAncestorWidgetOfExactType<Tooltip>()?.message ==
              'Remove ${a.address}';
    }

    for (var i = 0; i < 40 && !focused(sam); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(focused(sam), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(c.to.addresses, [north]);
    expect(c.cc.addresses, isEmpty);
    expect(c.bcc.addresses, [long]);
    semantics.dispose();
  });

  testWidgets('half-typed and invalid addresses stay in sight, not added', (
    tester,
  ) async {
    final c = await show(tester, to: [north]);
    await tester.tap(find.text('Cc · Bcc'));
    await tester.pumpAndSettle();
    await tester.enterText(field('Cc'), 'maya@');
    await tester.enterText(field('Bcc'), 'sam@x.example');
    // Leaving the field: the invalid text stays, with why.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(c.cc.addresses, isEmpty);
    expect(find.text('maya@'), findsOne);
    expect(find.text('Not an email address'), findsOne);
    expect(c.bcc.addresses, [sam]);
    expect(c.readyToSend(), isFalse);
    expect(c.problems, {ComposeProblem.invalidRecipient});
    await tester.pumpAndSettle();
  });

  testWidgets('the field keeps focus as addresses come and go', (tester) async {
    final c = await show(tester);
    await tester.enterText(field('To'), 'sam@x.example,');
    await tester.pumpAndSettle();
    bool focused() =>
        tester.widget<EditableText>(field('To')).focusNode.hasFocus;
    expect(focused(), isTrue);
    c.to.remove(sam);
    await tester.pumpAndSettle();
    expect(focused(), isTrue);
  });

  testWidgets('typed text turned into an address elsewhere leaves the field', (
    tester,
  ) async {
    final c = await show(tester);
    await tester.enterText(field('To'), 'sam@x.example');
    // As Send does, with the field still focused.
    c.to.commit();
    await tester.pumpAndSettle();
    expect(c.to.addresses, [sam]);
    expect(tester.widget<EditableText>(field('To')).controller.text, isEmpty);
    // Removed, it doesn't come back when the field is left.
    await tester.tap(remove(sam));
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(c.to.addresses, isEmpty);
  });

  testWidgets('the recipient and quote fields have names', (tester) async {
    final semantics = tester.ensureSemantics();
    await show(tester, cc: [sam], quote: '> Earlier text');
    for (final label in ['To', 'Cc', 'Bcc']) {
      expect(
        tester.getSemantics(field(label)),
        isSemantics(isTextField: true, label: label),
      );
    }
    expect(
      tester.getSemantics(
        find.descendant(
          of: find.byKey(const ValueKey('compose-quote')),
          matching: find.byType(EditableText),
        ),
      ),
      isSemantics(isTextField: true, label: 'Quoted text'),
    );
    semantics.dispose();
  });

  testWidgets('a focused bare field has the focus ring', (tester) async {
    await show(tester, to: [sam], quote: '> Earlier text');
    Finder written(Finder of) =>
        find.descendant(of: of, matching: find.byType(EditableText));
    final fields = {
      'To': field('To'),
      'Subject': written(find.widgetWithText(TextField, 'Subject')),
      'body': written(find.widgetWithText(TextField, 'Write your message')),
      'quote': written(find.byKey(const ValueKey('compose-quote'))),
    };
    bool ringed(Finder editable) {
      final ring = find.ancestor(
        of: editable,
        matching: find.byType(CitusFocusRing),
      );
      if (ring.evaluate().isEmpty) return false;
      final paint = find.descendant(
        of: ring.first,
        matching: find.byType(CustomPaint),
      );
      return tester.widget<CustomPaint>(paint.first).foregroundPainter != null;
    }

    for (final MapEntry(key: name, value: editable) in fields.entries) {
      await tester.tap(editable);
      await tester.pumpAndSettle();
      for (final other in fields.entries) {
        expect(ringed(other.value), other.key == name, reason: name);
      }
    }
  });
}
