// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';
import 'package:mail_extract/mail_extract.dart';
import 'package:mail_sort/mail_sort.dart';
import 'package:mail_view/mail_view.dart';

/// What [read] makes of a message: the downloaded body's text (capped),
/// the schema.org data in its raw HTML part (read before the HTML is made
/// safe to show, which drops the scripts holding JSON-LD) and its view.
/// With no readable body: the preview, no data and no view. Nothing in the
/// message is run.
T readFoundMessage<T>(
  Uint8List? raw,
  String? snippet,
  T Function(String text, List<SchemaThing> things, MessageView? view) read,
) {
  if (raw != null) {
    try {
      final view = MessageView.parse(raw);
      final text = view.body.plainText;
      final html = view.message.htmlBody?.decodeText().text;
      return read(
        cutText(text, 20000),
        html == null ? const [] : StructuredData.extract(html),
        view,
      );
    } on Object {
      // Unreadable: the preview stands in.
    }
  }
  return read(snippet ?? '', const [], null);
}
