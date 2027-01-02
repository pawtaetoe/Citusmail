// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/avatar.dart';
import 'package:citusmail/src/core/widgets/empty_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (scale, width) in [(1.0, 64.0), (2.0, 64.0 * 1.4)]) {
    testWidgets('a blank stamp with the icon, at $scale text', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: CitusmailTheme.light(),
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: const Scaffold(
              body: EmptyState(icon: Icons.mail_outline, text: 'Nothing here.'),
            ),
          ),
        ),
      );
      final stamp = find.byType(Avatar);
      expect(tester.widget<Avatar>(stamp).icon, Icons.mail_outline);
      expect(tester.getSize(stamp).width, closeTo(width, 0.01));
      expect(tester.getSize(stamp).height, closeTo(width * 6 / 5, 0.01));
      expect(find.text('Nothing here.'), findsOneWidget);
    });
  }

  testWidgets('no word breaks on a narrow phone at twice the text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: const MediaQuery(
          data: MediaQueryData(
            size: Size(320, 640),
            textScaler: TextScaler.linear(2),
          ),
          child: Scaffold(
            body: EmptyState(
              icon: Icons.event_outlined,
              text: 'No appointments found',
            ),
          ),
        ),
      ),
    );
    final text = tester.renderObject<RenderParagraph>(
      find.text('No appointments found'),
    );
    final word = text.getBoxesForSelection(
      const TextSelection(baseOffset: 3, extentOffset: 15),
    );
    expect(word, hasLength(1));
  });

  testWidgets('a hint and an action, when given', (tester) async {
    var checked = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: Scaffold(
          body: EmptyState(
            icon: Icons.inbox_outlined,
            text: 'Your inbox is empty.',
            hint: 'Nothing new has arrived.',
            action: 'Check for new mail',
            onAction: () => checked++,
          ),
        ),
      ),
    );
    expect(find.text('Nothing new has arrived.'), findsOneWidget);
    await tester.tap(find.text('Check for new mail'));
    expect(checked, 1);
  });
}
