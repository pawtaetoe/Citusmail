// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/found/ui/how_found_dialog.dart';
import 'package:citusmail/src/features/settings/ui/feature_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/test_app.dart';

void main() {
  late TestApp app;
  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  Future<void> open(WidgetTester tester, {bool withServices = true}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => HowFoundDialog.show(
              context,
              text: 'Hand-written how text.',
              services: withServices ? app.services : null,
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets('shows the title, the text and the read-ahead switch', (
    tester,
  ) async {
    await open(tester);

    expect(find.text('How is this found?'), findsOneWidget);
    expect(find.text('Hand-written how text.'), findsOneWidget);
    expect(find.byType(AutoReadSwitch), findsOneWidget);
  });

  testWidgets('without services it has no switch', (tester) async {
    await open(tester, withServices: false);

    expect(find.text('Hand-written how text.'), findsOneWidget);
    expect(find.byType(AutoReadSwitch), findsNothing);
  });

  testWidgets('OK closes it', (tester) async {
    await open(tester);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(find.text('How is this found?'), findsNothing);
  });
}
