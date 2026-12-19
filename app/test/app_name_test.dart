// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('user-facing text names the app with appName, not a literal', () {
    // - app.dart defines appName.
    // - The notifier's Windows app id is an identifier, not text.
    // - iCalendar product ids are identifiers too.
    const allowed = {'app/app.dart', 'services/mail_notifier.dart'};
    final literal = RegExp(r'''['"][^'"\n]*\bCitusmail\b''');
    final found = [
      for (final file in Directory('lib/src').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          for (final (i, line) in file.readAsLinesSync().indexed)
            if (!line.trimLeft().startsWith('//') &&
                !line.contains('prodId') &&
                literal.hasMatch(line) &&
                !allowed.contains(
                  file.path.substring('lib/src/'.length).replaceAll(r'\', '/'),
                ))
              '${file.path}:${i + 1}',
    ];
    expect(found, isEmpty);
  });
}
