// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/widgets/motion/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late ScaffoldMessengerState messenger;

  Future<void> pump(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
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
}
