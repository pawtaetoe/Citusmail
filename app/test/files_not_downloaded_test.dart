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

final class _Harness {
  _Harness([MessageView? email]) : email = email ?? _whole;

  final MessageView email;
  final calls = <Completer<List<AttachmentView>?>>[];
  final saved = <AttachmentView>[];
  var offline = false;

  Future<void> show(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      theme: CitusmailTheme.light(),
      home: Scaffold(
        body: FilesNotDownloaded(
          files: [for (final a in email.attachments) FilePart.fromView(a)],
          trust: TrustReport.empty,
          offline: () => offline,
          download: () {
            final call = Completer<List<AttachmentView>?>();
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

    harness.calls.single.complete(_whole.attachments);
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

    harness.calls.single.complete(_sameNames.attachments);
    await tester.pump();
    expect(utf8.decode(harness.saved.single.bytes()).trim(), 'second');

    await tester.tap(find.textContaining('scan.pdf').first);
    await tester.pump();
    harness.calls.last.complete(_sameNames.attachments);
    await tester.pump();
    expect(utf8.decode(harness.saved.last.bytes()).trim(), 'first');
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

    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(harness.calls, hasLength(2));
    harness.calls.last.complete(_whole.attachments);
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
