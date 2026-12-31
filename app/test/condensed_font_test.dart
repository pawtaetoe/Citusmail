// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the Condensed family is bundled and narrower', (tester) async {
    double width(String family) {
      final painter = TextPainter(
        text: TextSpan(
          text: 'Monday, December 28, 2026',
          style: TextStyle(fontFamily: family, fontSize: 14),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      addTearDown(painter.dispose);
      return painter.width;
    }

    await tester.runAsync(() async {
      final manifest =
          jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
      for (final family in [
        CitusmailTheme.fontFamily,
        CitusmailTheme.condensedFamily,
      ]) {
        final entry = manifest.cast<Map<String, dynamic>>().singleWhere(
          (e) => e['family'] == family,
        );
        final fonts = (entry['fonts'] as List).cast<Map<String, dynamic>>();
        if (family == CitusmailTheme.condensedFamily) {
          expect(fonts.map((f) => f['weight']), [500, 600, 700]);
        }
        final loader = FontLoader(family);
        for (final font in fonts) {
          loader.addFont(rootBundle.load(font['asset'] as String));
        }
        await loader.load();
      }
    });

    expect(
      width(CitusmailTheme.condensedFamily),
      lessThan(width(CitusmailTheme.fontFamily) * 0.95),
    );
  });
}
