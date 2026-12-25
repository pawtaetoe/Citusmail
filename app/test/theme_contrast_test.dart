// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:math' as math;

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/ui/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// WCAG 2 contrast ratio between two opaque colours.
double contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  for (final (name, theme) in [
    ('light', CitusmailTheme.light()),
    ('dark', CitusmailTheme.dark()),
  ]) {
    final c = theme.colorScheme;
    final tokens = theme.extension<CitusTokens>()!;
    final backgrounds = {
      'surface': c.surface,
      'surfaceContainerLowest': c.surfaceContainerLowest,
      'surfaceContainerLow': c.surfaceContainerLow,
      'surfaceContainer': c.surfaceContainer,
      'surfaceContainerHigh': c.surfaceContainerHigh,
    };

    test('$name: secondary text is AA on every surface it sits on', () {
      for (final MapEntry(key: bg, value: color) in backgrounds.entries) {
        for (final (fg, text) in [
          ('onSurface', c.onSurface),
          ('onSurfaceVariant', c.onSurfaceVariant),
          ('mutedForeground', tokens.mutedForeground),
        ]) {
          expect(
            contrast(text, color),
            greaterThanOrEqualTo(4.5),
            reason: '$fg on $bg',
          );
        }
      }
    });

    test('$name: follow-up text and badge are AA', () {
      final f = theme.extension<FollowUpColors>()!;
      final list = theme.extension<ListColors>()!;
      // The waiting time sits on the list, the reader and the open row.
      for (final MapEntry(key: bg, value: color) in {
        ...backgrounds,
        'open row': list.selected,
      }.entries) {
        expect(
          contrast(f.accent, color),
          greaterThanOrEqualTo(4.5),
          reason: 'accent on $bg',
        );
      }
      expect(contrast(f.onBadge, f.badge), greaterThanOrEqualTo(4.5));
      expect(f.badge.a, 1, reason: 'opaque, so the ratio holds anywhere');
    });
  }

  for (final (brightness, expected) in [
    (Brightness.light, FollowUpColors.light),
    (Brightness.dark, FollowUpColors.dark),
  ]) {
    testWidgets('follow-up colours without the extension: ${brightness.name}', (
      tester,
    ) async {
      late FollowUpColors found;
      await tester.pumpWidget(
        Theme(
          data: ThemeData(brightness: brightness),
          child: Builder(
            builder: (context) {
              found = FollowUpColors.of(context);
              return const SizedBox();
            },
          ),
        ),
      );
      expect(found, same(expected));
    });
  }

  test('the app themes carry the follow-up colours', () {
    expect(
      CitusmailTheme.light().extension<FollowUpColors>(),
      same(FollowUpColors.light),
    );
    expect(
      CitusmailTheme.dark().extension<FollowUpColors>(),
      same(FollowUpColors.dark),
    );
  });

  test('light secondary text has headroom for thin strokes', () {
    final c = CitusmailTheme.light().colorScheme;
    expect(contrast(c.onSurfaceVariant, c.surface), greaterThan(8));
    expect(
      contrast(c.onSurfaceVariant, c.surfaceContainerLow),
      greaterThan(7.5),
    );
  });
}
