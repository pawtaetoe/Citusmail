// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:citusmail/src/core/text/problem_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const failed = 'Couldn\'t do it.';

  test('a network failure asks to check the connection', () {
    expect(
      problemText(failed, const SocketException('errno = 98')),
      'Couldn\'t do it. Check your network connection and try again.',
    );
    expect(
      problemText(failed, const HandshakeException('CERTIFICATE_VERIFY')),
      'Couldn\'t do it. Check your network connection and try again.',
    );
    expect(
      problemText(failed, const HttpException('Connection closed')),
      'Couldn\'t do it. Check your network connection and try again.',
    );
  });

  test('a timeout says it took too long', () {
    expect(
      problemText(failed, TimeoutException('after 30s')),
      'Couldn\'t do it. It took too long. Try again.',
    );
  });

  test('a file failure says the file may have moved', () {
    expect(
      problemText(failed, const FileSystemException('Cannot open', '/x')),
      'Couldn\'t do it. It may have moved, or access was denied.',
    );
  });

  test('anything else only asks to try again, never shows its text', () {
    expect(
      problemText(failed, const FormatException('Unexpected <')),
      'Couldn\'t do it. Try again.',
    );
    expect(
      problemText(failed, StateError('bug')),
      'Couldn\'t do it. Try again.',
    );
  });
}
