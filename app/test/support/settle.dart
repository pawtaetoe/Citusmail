// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/features/reader/state/reader_state.dart';
import 'package:citusmail/src/features/reader/ui/reader_pane.dart';
import 'package:flutter_test/flutter_test.dart';

/// Lets real isolates (the sync worker, message parsing) finish: a fixed
/// pause, then on until no email is still loading (at most 5 s).
Future<void> settleMail(WidgetTester tester) async {
  // The state, not a loading widget, whose look can change.
  bool loading() => tester
      .widgetList<ReaderPane>(find.byType(ReaderPane))
      .any((pane) => pane.controller.reader.value is ReaderLoading);
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 400)),
  );
  await tester.pump(const Duration(milliseconds: 200));
  for (var i = 0; i < 46 && loading(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}
