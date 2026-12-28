// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Focuses the control holding [inside] as the keyboard does, and expects
/// one focus ring, drawn around it.
Future<void> expectKeyboardRing(WidgetTester tester, Finder inside) async {
  // A key with no action; Shift alone shows no ring.
  await tester.sendKeyEvent(LogicalKeyboardKey.f6);
  Focus.of(tester.element(inside)).requestFocus();
  await tester.pump();
  await tester.pump();
  final ring = find.byWidgetPredicate(
    (w) =>
        w is CustomPaint &&
        '${w.foregroundPainter.runtimeType}' == '_RingPainter',
  );
  expect(ring, findsOneWidget);
  expect(
    tester.getRect(ring).expandToInclude(tester.getRect(inside)),
    tester.getRect(ring),
  );
}
