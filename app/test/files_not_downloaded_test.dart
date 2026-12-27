// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:citusmail/src/core/text/mail_text.dart';
import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/reader/ui/files_not_downloaded.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:mail_trust/mail_trust.dart';
import 'package:mail_view/mail_view.dart';

/// An invented email with one attachment.
final _whole = MessageView.parse(
  Uint8List.fromList(
    utf8.encode(
      'From: ana@example.test\r\n'
      'To: ben@example.test\r\n'
      'Subject: Notes\r\n'
      'MIME-Version: 1.0\r\n'
      'Content-Type: multipart/mixed; boundary="b"\r\n'
      '\r\n'
      '--b\r\n'
      'Content-Type: text/plain\r\n'
      '\r\n'
      'See the notes.\r\n'
      '--b\r\n'
      'Content-Type: text/plain; name="notes.txt"\r\n'
      'Content-Disposition: attachment; filename="notes.txt"\r\n'
      '\r\n'
      'Invented notes.\r\n'
      '--b--\r\n',
    ),
  ),
);

/// An invented email with two different files of one name.
final _sameNames = MessageView.parse(
  Uint8List.fromList(
    utf8.encode(
      'From: ana@example.test\r\n'
      'To: ben@example.test\r\n'
      'Subject: Scans\r\n'
      'MIME-Version: 1.0\r\n'
      'Content-Type: multipart/mixed; boundary="b"\r\n'
      '\r\n'
      '--b\r\n'
      'Content-Type: text/plain\r\n'
      '\r\n'
      'Two scans.\r\n'
      '--b\r\n'
      'Content-Type: application/pdf; name="scan.pdf"\r\n'
      'Content-Disposition: attachment; filename="scan.pdf"\r\n'
      '\r\n'
      'first\r\n'
      '--b\r\n'
      'Content-Type: application/pdf; name="scan.pdf"\r\n'
      'Content-Disposition: attachment; filename="scan.pdf"\r\n'
      '\r\n'
      'second\r\n'
      '--b--\r\n',
    ),
  ),
);

/// An invented email that shows an image of the same name as its files.
final _shownImage = MessageView.parse(
  Uint8List.fromList(
    utf8.encode(
      [
        'From: ana@example.test',
        'Subject: Drawings',
        'MIME-Version: 1.0',
        'Content-Type: multipart/mixed; boundary="b"',
        '',
        '--b',
        'Content-Type: text/html',
        '',
        '<p>Two drawings.</p><img src="cid:logo">',
        '--b',
        'Content-Type: image/png; name="image.png"',
        'Content-ID: <logo>',
        '',
        'logo',
        for (final content in ['first', 'second']) ...[
          '--b',
          'Content-Type: image/png; name="image.png"',
          'Content-Disposition: attachment; filename="image.png"',
          '',
          content,
        ],
        '--b--',
        '',
      ].join('\r\n'),
    ),
  ),
);

final class _Harness {
  _Harness([MessageView? email, List<FilePart>? files])
    : email = email ?? _whole,
      files = files ?? FilePart.listFromView(email ?? _whole);

  final List<FilePart> files;

  final MessageView email;
  final calls = <Completer<MessageView?>>[];
  final saved = <AttachmentView>[];
  var offline = false;

  Future<void> show(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      theme: CitusmailTheme.light(),
      home: Scaffold(
        body: FilesNotDownloaded(
          files: files,
          trust: TrustReport.empty,
          offline: () => offline,
          download: () {
            final call = Completer<MessageView?>();
            calls.add(call);
            return call.future;
          },
          usesOAuth: () => false,
          onDownloaded: saved.add,
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('nothing downloads without a tap', (tester) async {
    final harness = _Harness();
    await harness.show(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('notes.txt'), findsOneWidget);
    expect(harness.calls, isEmpty);
  });

  testWidgets('one tap shows progress, then hands over the file', (
    tester,
  ) async {
    final harness = _Harness();
    await harness.show(tester);
    await tester.tap(find.textContaining('notes.txt'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.tap(find.textContaining('notes.txt'));
    await tester.pump();
    expect(harness.calls, hasLength(1));

    harness.calls.single.complete(_whole);
    await tester.pump();
    expect(harness.saved.single.fileName, 'notes.txt');
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('of two files with one name, the tapped one is handed over', (
    tester,
  ) async {
    final harness = _Harness(_sameNames);
    await harness.show(tester);
    await tester.tap(find.textContaining('scan.pdf').last);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    harness.calls.single.complete(_sameNames);
    await tester.pump();
    expect(utf8.decode(harness.saved.single.bytes()).trim(), 'second');

    await tester.tap(find.textContaining('scan.pdf').first);
    await tester.pump();
    harness.calls.last.complete(_sameNames);
    await tester.pump();
    expect(utf8.decode(harness.saved.last.bytes()).trim(), 'first');
  });

  testWidgets('an image the text shows does not shift files of its name', (
    tester,
  ) async {
    FilePart image(int size, {bool cid = false}) => FilePart(
      name: 'image.png',
      mimeType: 'image/png',
      size: size,
      hasContentId: cid,
    );
    // Listed by the server with the image, or from the downloaded email.
    for (final files in [
      [image(100, cid: true), image(200000), image(300000)],
      [image(200000), image(300000)],
    ]) {
      final harness = _Harness(_shownImage, files);
      await harness.show(tester);
      final chips = find.textContaining('image.png');
      expect(chips, findsNWidgets(2));
      for (final chip in [chips.first, chips.last]) {
        await tester.tap(chip);
        await tester.pump();
        harness.calls.last.complete(_shownImage);
        await tester.pump();
      }
      expect(
        [for (final a in harness.saved) utf8.decode(a.bytes()).trim()],
        ['first', 'second'],
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a lost connection says so and Retry tries again', (
    tester,
  ) async {
    final harness = _Harness();
    await harness.show(tester);
    await tester.tap(find.textContaining('notes.txt'));
    await tester.pump();
    harness.calls.single.completeError(
      const SyncWorkerException(
        SyncFailure(SyncFailureKind.network, 'invented'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Can\'t reach the server'), findsOneWidget);
    // It leaves by itself, Retry and all.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsNothing);

    await tester.tap(find.textContaining('notes.txt'));
    await tester.pump();
    harness.calls.removeLast().completeError(
      const SyncWorkerException(
        SyncFailure(SyncFailureKind.network, 'invented'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(harness.calls, hasLength(2));
    harness.calls.last.complete(_whole);
    await tester.pumpAndSettle();
    expect(harness.saved, hasLength(1));
  });

  testWidgets('an email gone from the server offers no Retry', (tester) async {
    final harness = _Harness();
    await harness.show(tester);
    await tester.tap(find.textContaining('notes.txt'));
    await tester.pump();
    harness.calls.single.completeError(
      const BodyUnavailableException(BodyProblem.gone),
    );
    await tester.pumpAndSettle();
    expect(find.text('This email is no longer on the server.'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('offline says so without trying', (tester) async {
    final harness = _Harness()..offline = true;
    await harness.show(tester);
    await tester.tap(find.textContaining('notes.txt'));
    await tester.pumpAndSettle();
    expect(harness.calls, isEmpty);
    expect(find.text(NeedsConnection.attachment), findsWidgets);
  });
}
