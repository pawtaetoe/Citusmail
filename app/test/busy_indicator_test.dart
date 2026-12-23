// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/widgets/busy_indicator.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows a spinner and its line', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: BusyIndicator('Working…'))),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Working…'), findsOneWidget);
  });

  testWidgets('top pushes the spinner down', (tester) async {
    Future<double> spinnerTop(double top) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: BusyIndicator('Working…', top: top),
            ),
          ),
        ),
      );
      return tester.getTopLeft(find.byType(CircularProgressIndicator)).dy;
    }

    final flush = await spinnerTop(0);
    expect(await spinnerTop(48), flush + 48);
  });
}
