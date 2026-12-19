// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:citusmail/src/features/reader/ui/virus_total_check.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_lookup/mail_lookup.dart';

void main() {
  Future<void> check(
    WidgetTester tester,
    Future<VirusTotalReport> Function() lookup,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VirusTotalCheck(lookup: lookup, what: 'file'),
        ),
      ),
    );
    await tester.tap(find.textContaining('VirusTotal'));
    await tester.pumpAndSettle();
  }

  testWidgets('VirusTotal being down is said plainly', (tester) async {
    await check(
      tester,
      () async => throw const VirusTotalException(
        VirusTotalProblem.unavailable,
        'HTTP 502 from www.virustotal.com',
      ),
    );
    expect(
      find.text('VirusTotal couldn\'t check it. Try again later.'),
      findsOneWidget,
    );
    expect(find.textContaining('502'), findsNothing);
  });

  testWidgets('an unexpected error ends the check and is said plainly', (
    tester,
  ) async {
    final reported = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = reported.add;
    addTearDown(() => FlutterError.onError = previous);

    await check(
      tester,
      () async => throw const SocketException('Connection reset by peer'),
    );
    expect(
      find.text(
        'VirusTotal couldn\'t check it. Check your network connection and '
        'try again.',
      ),
      findsOneWidget,
    );
    expect(reported.single.exception, isA<SocketException>());
  });
}
