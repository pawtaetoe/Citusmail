// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// A page whose first load failed says why and offers to try again,
// instead of loading for good.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/load_failed_view.dart';
import 'package:citusmail/src/core/widgets/skeleton_rows.dart';
import 'package:citusmail/src/features/found/ui/deliveries_page.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/organise/ui/privacy_report_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/test_app.dart';

void main() {
  Future<void> show(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(theme: CitusmailTheme.light(), home: page),
    );
  }

  /// Lets the page's load finish.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('the shared view: the reason, and a button that retries', (
    tester,
  ) async {
    var retries = 0;
    await show(
      tester,
      Scaffold(
        body: LoadFailedView(
          reason: "Couldn't read this from your mail on this device.",
          onRetry: () => retries++,
        ),
      ),
    );
    expect(
      find.text("Couldn't read this from your mail on this device."),
      findsOneWidget,
    );
    await tester.tap(find.text('Try again'));
    expect(retries, 1);
  });

  group('pages', () {
    late TestApp app;
    setUp(() async => app = await TestApp.create());
    tearDown(() => app.dispose());

    // Fails while [broken]: the pages read the time first.
    var broken = true;
    final now = DateTime.utc(2026, 11, 4, 12);
    DateTime clock() => broken ? throw StateError('disk error') : now;
    setUp(() => broken = true);

    Future<void> failThenRetry(WidgetTester tester, Widget page) async {
      await show(tester, page);
      await settle(tester);
      // Reported, as any failed load is.
      expect(tester.takeException(), isA<StateError>());
      expect(find.byType(LoadFailedView), findsOneWidget);
      expect(find.byType(SkeletonRows), findsNothing);
      expect(find.textContaining('disk error'), findsNothing);
      expect(find.textContaining("Couldn't read"), findsOneWidget);

      broken = false;
      await tester.tap(find.text('Try again'));
      await settle(tester);
      expect(find.byType(LoadFailedView), findsNothing);
      expect(find.text('Try again'), findsNothing);
    }

    testWidgets('Deliveries', (tester) async {
      final controller = MailController(app.services);
      await failThenRetry(
        tester,
        DeliveriesPage(controller: controller, now: clock),
      );
      expect(find.byType(SkeletonRows), findsNothing);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    });

    testWidgets('Privacy report', (tester) async {
      await failThenRetry(
        tester,
        PrivacyReportPage(services: app.services, now: clock),
      );
      expect(find.text('Privacy report'), findsWidgets);
    });
  });
}
