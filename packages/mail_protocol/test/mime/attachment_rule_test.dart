// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Which parts are files: one rule for a parsed message and the server's
// BODYSTRUCTURE.

import 'dart:convert';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:test/test.dart';

/// Whether the part with these header values is a file, as (parsed, IMAP).
(bool, bool) isFile(String type, {String? disposition, String? name}) {
  final [main, sub] = type.split('/');
  final parsed = const MimeParser().parse(
    utf8.encode(
      [
        'Content-Type: $type${name == null ? '' : '; name="$name"'}',
        if (disposition != null) 'Content-Disposition: $disposition',
        '',
        'x',
      ].join('\r\n'),
    ),
  );
  final structure = ImapBodyPart(
    section: '1',
    contentType: ContentType(main, sub, MimeParameters({'name': ?name})),
    disposition: disposition == null ? null : ContentDisposition(disposition),
  );
  return (parsed.root.isAttachment, structure.isAttachment);
}

void main() {
  test('without a name, application, audio and video parts are files', () {
    for (final type in [
      'application/pdf',
      'application/octet-stream',
      'audio/wav',
      'video/mp4',
    ]) {
      expect(isFile(type), (true, true), reason: type);
      expect(isFile(type, disposition: 'inline'), (true, true), reason: type);
      expect(isFile(type, name: '  '), (true, true), reason: type);
    }
  });

  test('signatures, encryption, calendars and other types are not', () {
    for (final type in [
      'application/pgp-signature',
      'application/pgp-encrypted',
      'application/pkcs7-signature',
      'application/x-pkcs7-signature',
      'application/pkcs7-mime',
      'application/x-pkcs7-mime',
      'application/ics',
      'text/plain',
      'text/csv',
      'image/png',
      'message/delivery-status',
    ]) {
      expect(isFile(type), (false, false), reason: type);
      expect(isFile(type, name: ' '), (false, false), reason: type);
    }
  });

  test('a disposition neither inline nor attachment goes by the name', () {
    const other = 'form-data';
    expect(isFile('text/plain', disposition: other, name: 'a.txt'), (
      true,
      true,
    ));
    expect(isFile('text/plain', disposition: other), (false, false));
  });

  test('a named inline part is not a file, an attached one is', () {
    expect(isFile('application/pdf', disposition: 'inline', name: 'a.pdf'), (
      false,
      false,
    ));
    expect(isFile('image/png', disposition: 'attachment'), (true, true));
  });
}
