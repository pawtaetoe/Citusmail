// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/app_icons.dart';
import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/ui/ui.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_store/mail_store.dart';

import 'support/test_app.dart';

void main() {
  late TestApp app;
  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  StoredMailbox projects() => app.store.mailboxes
      .forAccount(app.store.accounts.all().single.id)
      .firstWhere((m) => m.encodedName == 'Projects');

  Future<void> show(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: MailShell(
          notifications: false,
          services: app.services,
          onAddAccount: () {},
          onAccountsChanged: () {},
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('a folder\'s rules can be added, checked and removed', (
    tester,
  ) async {
    await show(tester);
    await tester.tap(find.text('Projects'));
    await tester.pump();
    await tester.tap(find.byTooltip('Folder rules'));
    await tester.pumpAndSettle();
    expect(find.text('No rules yet.'), findsOneWidget);

    // A bad address is pointed out.
    await tester.enterText(find.byType(TextField).last, 'not-an-address');
    await tester.tap(find.text('Add rule'));
    await tester.pump();
    expect(find.text('Enter an email address.'), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, 'Orders@Shop.example');
    await tester.tap(find.text('Add rule'));
    await tester.pump();
    expect(find.text('From orders@shop.example'), findsOneWidget);
    expect(
      app.store.folderRules.forMailbox(projects().id).single.field,
      RuleField.fromAddress,
    );

    await tester.tap(find.byTooltip('Remove rule'));
    await tester.pump();
    expect(app.store.folderRules.forMailbox(projects().id), isEmpty);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
  });

  testWidgets('a removed rule keeps its place, with Undo', (tester) async {
    List<String> stored() => [
      for (final r in app.store.folderRules.forMailbox(projects().id)) r.value,
    ];
    for (final value in ['first', 'second']) {
      app.store.folderRules.add(
        accountId: projects().accountId,
        mailboxId: projects().id,
        field: RuleField.subject,
        value: value,
      );
    }
    await show(tester);
    await tester.tap(find.text('Projects'));
    await tester.pump();
    await tester.tap(find.byTooltip('Folder rules'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Remove rule').first);
    await tester.pumpAndSettle();
    expect(stored(), ['second']);
    expect(find.text('Removed'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Subject contains "first"')).dy,
      lessThan(tester.getTopLeft(find.text('Subject contains "second"')).dy),
    );

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(stored(), ['first', 'second']);
    expect(find.text('Removed'), findsNothing);
  });

  testWidgets('removing a rule by keyboard moves the focus to its Undo, and '
      'back', (tester) async {
    for (final value in ['first', 'second']) {
      app.store.folderRules.add(
        accountId: projects().accountId,
        mailboxId: projects().id,
        field: RuleField.subject,
        value: value,
      );
    }
    await show(tester);
    await tester.tap(find.text('Projects'));
    await tester.pump();
    await tester.tap(find.byTooltip('Folder rules'));
    await tester.pumpAndSettle();

    bool focused(Finder button) => identical(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<CitusButton>(),
      tester.widget(button),
    );
    final remove = find.widgetWithIcon(CitusButton, AppIcons.delete);
    final undo = find.widgetWithText(CitusButton, 'Undo');
    for (var i = 0; i < 20 && !focused(remove.last); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(focused(remove.last), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(focused(undo), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(undo, findsNothing);
    expect(focused(remove.last), isTrue);
  });

  testWidgets('a rule added after a removal has its own focus', (tester) async {
    app.store.folderRules.add(
      accountId: projects().accountId,
      mailboxId: projects().id,
      field: RuleField.subject,
      value: 'first',
    );
    await show(tester);
    await tester.tap(find.text('Projects'));
    await tester.pump();
    await tester.tap(find.byTooltip('Folder rules'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove rule'));
    await tester.pumpAndSettle();
    // The database gives it the removed one's id.
    await tester.enterText(find.byType(TextField).last, 'new@shop.example');
    await tester.tap(find.text('Add rule'));
    await tester.pumpAndSettle();

    final nodes = [
      for (final button in tester.widgetList<CitusButton>(
        find.byType(CitusButton),
      ))
        ?button.focusNode,
    ];
    expect(nodes.toSet(), hasLength(nodes.length));
  });

  testWidgets('the inbox, Drafts and Sent have no rules button', (
    tester,
  ) async {
    await show(tester);
    for (final folder in ['Sent', 'Drafts']) {
      await tester.tap(find.text(folder));
      await tester.pump();
      expect(find.byTooltip('Folder rules'), findsNothing, reason: folder);
    }
  });

  testWidgets('Move with "always" files the sender from now on', (
    tester,
  ) async {
    await show(tester);
    await tester.tap(find.text('Newsletters')); // collapsed at first
    await tester.pumpAndSettle(); // unfolded
    await tester.tap(find.text('Weekly deals'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Move to folder (V)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Always move mail from news@shop.example here'));
    await tester.pump();
    await tester.tap(find.widgetWithText(ListTile, 'Projects'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final rule = app.store.folderRules.forMailbox(projects().id).single;
    expect(rule.field, RuleField.fromAddress);
    expect(rule.value, 'news@shop.example');
    final move = app.store.outbox
        .all(rule.accountId)
        .whereType<OutboxEntry>()
        .map((e) => e.action)
        .whereType<MoveAction>()
        .single;
    expect(move.targetMailboxId, projects().id);
    expect(find.text('Weekly deals'), findsNothing, reason: 'left the inbox');
  });

  testWidgets('creating a folder offline says so', (tester) async {
    await show(tester);
    await tester.tap(find.byTooltip(RegExp('^Options for ')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New folder'));
    await tester.pumpAndSettle();
    FilledButton create() => tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Create'),
    );
    expect(create().onPressed, isNull, reason: 'no name yet');
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Receipts');
    await tester.pump();
    await tester.tap(find.text('Create'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await tester.pump();
    expect(
      find.text('Folders can only be created while online.'),
      findsOneWidget,
    );

    // Names the server would refuse are pointed out as they are typed,
    // and Create stays off.
    for (final (name, reason) in [
      ('star*', 'Folder names can\'t contain %, *, ", \\ or line breaks.'),
      ('Inbox', 'Inbox already exists.'),
      ('a//b', 'Give each folder between two / a name.'),
      ('x' * 101, 'Use at most 100 characters for each folder.'),
      (
        'Line\rbreak',
        'Folder names can\'t contain %, *, ", \\ or line breaks.',
      ),
    ]) {
      await tester.enterText(find.widgetWithText(TextField, 'Name'), name);
      await tester.pumpAndSettle();
      expect(find.text(reason), findsOneWidget, reason: name);
      expect(create().onPressed, isNull, reason: name);
    }
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testWidgets('a good name with spaces around it goes on to the server', (
    tester,
  ) async {
    await show(tester);
    await tester.tap(find.byTooltip(RegExp('^Options for ')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New folder'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Name'),
      '  Trips / 2026  ',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('can\'t'), findsNothing);
    await tester.tap(find.text('Create'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await tester.pump();
    // Offline in tests: the server is never reached, but the name was
    // accepted here.
    expect(
      find.text('Folders can only be created while online.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });
}
