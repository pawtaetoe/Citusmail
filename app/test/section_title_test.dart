// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/section_title.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('is a muted titleSmall with the given top space', (tester) async {
    final theme = CitusmailTheme.light();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: const Scaffold(body: SectionTitle('Upcoming', top: 24)),
      ),
    );
    final text = tester.widget<Text>(find.text('Upcoming'));
    expect(text.style?.color, theme.colorScheme.onSurfaceVariant);
    expect(text.style?.fontSize, theme.textTheme.titleSmall?.fontSize);
    final pad = tester.widget<Padding>(
      find
          .ancestor(of: find.text('Upcoming'), matching: find.byType(Padding))
          .first,
    );
    expect(pad.padding, const EdgeInsets.fromLTRB(4, 24, 4, 8));
  });
}
