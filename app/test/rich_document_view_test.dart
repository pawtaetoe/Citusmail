// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:typed_data';

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/reader/ui/rich_document_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_view/mail_view.dart';

/// A real 1 x 1 PNG.
final _png = base64.decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

final _confirm = Uri.parse('https://shop.example/confirm?t=1');

void main() {
  late List<Uri> opened;
  late List<Uri> fetched;

  setUp(() {
    opened = [];
    fetched = [];
  });

  Future<void> show(
    WidgetTester tester,
    Inline inline, {
    bool images = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: Scaffold(
          body: BlockView(
            block: ParagraphBlock([inline]),
            onLink: opened.add,
            images: images
                ? (url) async {
                    fetched.add(url);
                    return Uint8List.fromList(_png);
                  }
                : null,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  group('a linked image while images are blocked', () {
    testWidgets('its description is a link, and the image never loads', (
      tester,
    ) async {
      await show(
        tester,
        RemoteImageInline(
          Uri.parse('https://cdn.shop.example/button.png'),
          alt: 'Confirm subscription',
          link: _confirm,
        ),
      );
      await tester.tap(find.textContaining('[Confirm subscription]'));
      expect(opened, [_confirm]);
      expect(fetched, isEmpty);
    });

    testWidgets('with no description, it says where it goes', (tester) async {
      final semantics = tester.ensureSemantics();
      await show(
        tester,
        RemoteImageInline(
          Uri.parse('https://cdn.shop.example/button.png'),
          link: _confirm,
        ),
      );
      expect(find.textContaining('[link: shop.example]'), findsOneWidget);
      expect(
        find.semantics.byLabel('[link: shop.example]').evaluate().single,
        isSemantics(isLink: true, hasTapAction: true),
      );
      await tester.tap(find.textContaining('[link: shop.example]'));
      expect(opened, [_confirm]);
      expect(fetched, isEmpty);
      semantics.dispose();
    });

    testWidgets('an unlinked image with no description shows nothing', (
      tester,
    ) async {
      await show(
        tester,
        RemoteImageInline(Uri.parse('https://cdn.shop.example/spacer.png')),
      );
      expect(find.textContaining('['), findsNothing);
    });
  });

  testWidgets('a loaded linked image is a link a screen reader can name', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await show(
      tester,
      RemoteImageInline(
        Uri.parse('https://cdn.shop.example/order.png'),
        width: 120,
        height: 40,
        link: _confirm,
      ),
      images: true,
    );
    await tester.pumpAndSettle();
    expect(fetched, hasLength(1));
    final node = find.bySemanticsLabel('Link to shop.example');
    expect(node, findsOneWidget);
    expect(
      tester.getSemantics(node),
      isSemantics(
        label: 'Link to shop.example',
        isLink: true,
        hasTapAction: true,
      ),
    );
    tester.semantics.tap(find.semantics.byLabel('Link to shop.example'));
    expect(opened, [_confirm]);
    semantics.dispose();
  });

  testWidgets('an embedded linked image uses its description as the name', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await show(
      tester,
      ImageInline(
        Uint8List.fromList(_png),
        mimeType: 'image/png',
        alt: 'View order',
        width: 120,
        height: 40,
        link: _confirm,
      ),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('View order')),
      isSemantics(label: 'View order', isLink: true),
    );
    expect(find.bySemanticsLabel('Link to shop.example'), findsNothing);
    semantics.dispose();
  });

  testWidgets('a right-to-left paragraph lays out right to left', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: Scaffold(
          body: BlockView(
            block: ParagraphBlock(const [
              TextRun('שלום עולם'),
            ], direction: WritingDirection.rtl),
            onLink: (_) {},
          ),
        ),
      ),
    );
    expect(
      Directionality.of(tester.element(find.text('שלום עולם'))),
      TextDirection.rtl,
    );
  });
}
