// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';

import 'package:citusmail/src/features/found/state/found_reads.dart';
import 'package:citusmail/src/features/inbox/state/message_reads.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The emoji's first half is the 20,000th code unit.
  final kept = 'a' * 19999;
  final raw = utf8.encode(
    'Content-Type: text/plain; charset=utf-8\r\n\r\n$kept🎟 and more',
  );

  test('the text a found page reads never ends in half an emoji', () {
    expect(readFoundMessage(raw, null, (text, _, _) => text), kept);
  });

  test('nor does the text of Subscriptions and Online accounts', () {
    expect(plainTexts([(raw, null)]).single, kept);
  });
}
