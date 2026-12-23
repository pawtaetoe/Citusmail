// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_compose/mail_compose.dart';

import 'writing_help.dart';

/// A likely slip the user is asked about once before sending.
enum SendWarning { noSubject, noAttachment }

/// Soft checks before sending: the message can go out anyway.
abstract final class SendWarnings {
  // Words that say a file comes with the message (English, as the app).
  static final _mentionsFile = RegExp(
    r'\b(attached|attaching|attachments?|enclosed|enclosure|'
    r'see the (attached |enclosed )?files?)\b',
    caseSensitive: false,
  );

  // Where a quoted original starts inside the text the user wrote.
  static final _quoteStart = RegExp(
    r'^(On .+ wrote:|-+ ?Original Message ?-+)$',
    caseSensitive: false,
  );

  static Set<SendWarning> of(Draft draft) => {
    if (draft.subject.trim().isEmpty) SendWarning.noSubject,
    if (draft.attachments.isEmpty && mentionsAttachment(draft.body))
      SendWarning.noAttachment,
  };

  /// Whether the user's own text in [body] mentions a file; quoted lines
  /// and a quoted original below it don't count.
  static bool mentionsAttachment(String body) {
    final own = <String>[];
    for (final line in body.replaceAll('\r\n', '\n').split('\n')) {
      final trimmed = line.trim();
      if (trimmed == WritingHelp.forwardMark || _quoteStart.hasMatch(trimmed)) {
        break;
      }
      if (!trimmed.startsWith('>')) own.add(line);
    }
    return _mentionsFile.hasMatch(own.join('\n'));
  }
}
