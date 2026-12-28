// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/motion/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late ScaffoldMessengerState messenger;

  Future<void> pump(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      theme: CitusmailTheme.light(),
      home: Scaffold(
        body: Builder(
          builder: (context) {
            messenger = ScaffoldMessenger.of(context);
            return const SizedBox();
          },
        ),
      ),
    ),
  );

  testWidgets('shows the text and goes away by itself', (tester) async {
    await pump(tester);
    messenger.showNotice('Copied');
    await tester.pump();
    expect(find.text('Copied'), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Copied'), findsNothing);
  });

  testWidgets('replaces the notice on screen', (tester) async {
    await pump(tester);
    messenger.showNotice('First');
    await tester.pump();
    messenger.showNotice('Second');
    await tester.pumpAndSettle();

    expect(find.text('First'), findsNothing);
    expect(find.text('Second'), findsOneWidget);
  });

  testWidgets('with an action it still goes away by itself', (tester) async {
    await pump(tester);
    var pressed = false;
    messenger.showNotice(
      'Deleted',
      action: SnackBarAction(label: 'Undo', onPressed: () => pressed = true),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    expect(find.text('Deleted'), findsNothing);
    expect(pressed, isFalse);
  });

  group('for assistive technology', () {
    void assisted(WidgetTester tester) {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
    }

    testWidgets('Undo stays until it is closed', (tester) async {
      assisted(tester);
      await pump(tester);
      messenger.showUndo(content: const Text('Hidden'), onUndo: () {});
      await tester.pumpAndSettle();
      await tester.pump(const Duration(minutes: 5));
      await tester.pumpAndSettle();
      expect(find.text('Hidden'), findsOneWidget);
      expect(find.byKey(const ValueKey('undo-ring')), findsNothing);

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Hidden'), findsNothing);
    });

    testWidgets('Undo that stops working goes when it does', (tester) async {
      assisted(tester);
      await pump(tester);
      messenger.showUndo(
        content: const Text('Sending…'),
        onUndo: () {},
        limit: const Duration(seconds: 10),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(find.text('Sending…'), findsNothing);
    });
  });
}
