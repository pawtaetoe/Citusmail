// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// "Available offline": which parts of an email are its text, and the
// email read from those parts alone.

import 'dart:convert';
import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_view/mail_view.dart';
import 'package:test/test.dart';

/// What a server's BODYSTRUCTURE says of [part] (as the client parses it).
ImapBodyPart structureOf(MimePart part) => ImapBodyPart(
  section: part.section,
  contentType: part.contentType,
  encoding: part.headers.value('content-transfer-encoding')?.trim(),
  size: part.rawSize,
  disposition: part.disposition,
  contentId: part.contentId,
  children: [
    if (part.isMultipart)
      for (final child in part.children) structureOf(child),
  ],
  embeddedBody: part.embeddedMessage == null
      ? null
      : structureOf(part.embeddedMessage!.root),
);

/// The header section of [raw], as BODY.PEEK[HEADER] returns it.
Uint8List headerOf(Uint8List raw) {
  final text = latin1.decode(raw);
  final end = text.indexOf('\r\n\r\n');
  return latin1.encode(text.substring(0, end + 4));
}

/// The raw bytes of each section in [sections], as BODY.PEEK[n] returns.
Map<String, Uint8List> sectionsOf(MimeMessage message, List<String> sections) =>
    {
      for (final part in message.root.allParts)
        if (sections.contains(part.section)) part.section: part.rawBody,
    };

const _mdn = 'disposition-notification';

Uint8List message(List<String> lines) =>
    Uint8List.fromList(utf8.encode(lines.join('\r\n')));

final _mixed = message([
  'From: Ana <ana@x.example>',
  'To: alice@citusmail.test',
  'Subject: =?utf-8?q?Caf=C3=A9_plans?=',
  'Date: Sun, 25 Oct 2026 10:00:00 +0000',
  'Message-ID: <plans@x.example>',
  'MIME-Version: 1.0',
  'Content-Type: multipart/mixed; boundary="outer"',
  '',
  '--outer',
  'Content-Type: multipart/alternative; boundary="alt"',
  '',
  '--alt',
  'Content-Type: text/plain; charset="utf-8"',
  'Content-Transfer-Encoding: quoted-printable',
  '',
  'Meet at the caf=C3=A9 at 10.',
  '--alt',
  'Content-Type: text/html; charset="utf-8"',
  'Content-Transfer-Encoding: base64',
  '',
  base64.encode(utf8.encode('<p>Meet at the <b>café</b> at 10.</p>')),
  '--alt--',
  '',
  '--outer',
  'Content-Type: application/pdf; name="ticket.pdf"',
  'Content-Disposition: attachment; filename="ticket.pdf"',
  'Content-Transfer-Encoding: base64',
  '',
  base64.encode(List.filled(3000, 7)),
  '--outer',
  'Content-Type: image/png',
  'Content-Disposition: inline',
  'Content-ID: <logo>',
  'Content-Transfer-Encoding: base64',
  '',
  base64.encode(List.filled(300, 1)),
  '--outer',
  'Content-Type: text/plain; name="notes.txt"',
  'Content-Disposition: attachment; filename="notes.txt"',
  '',
  'An attached text file.',
  '--outer',
  'Content-Type: message/rfc822',
  '',
  'From: Bob <bob@x.example>',
  'Subject: Forwarded',
  'Content-Type: text/plain',
  '',
  'The forwarded text.',
  '--outer--',
  '',
]);

void main() {
  test('only the text parts: never a file, an image or a forwarded email', () {
    final parsed = const MimeParser().parse(_mixed);
    final wanted = TextParts.wanted(structureOf(parsed.root));
    expect([for (final p in wanted) p.section], ['1.1', '1.2']);
    expect(
      [for (final p in wanted) p.contentType.mimeType],
      ['text/plain', 'text/html'],
    );
  });

  test('read from its parts, it shows as the whole email, without files', () {
    final parsed = const MimeParser().parse(_mixed);
    final root = structureOf(parsed.root);
    final sections = [for (final p in TextParts.wanted(root)) p.section];
    final view = MessageView.fromParts(
      headerOf(_mixed),
      root,
      sectionsOf(parsed, sections),
    );
    final whole = MessageView.parse(_mixed);
    expect(view.body.plainText, whole.body.plainText);
    expect(view.body.plainText, contains('café'));
    expect(view.isHtml, isTrue);
    expect(view.message.subject, 'Café plans');
    expect(view.message.messageId, 'plans@x.example');
    expect(view.attachments, isEmpty);
    expect(whole.attachments, isNotEmpty);
    // Nothing of the files is in what is kept.
    final raw = TextParts.assemble(
      headerOf(_mixed),
      root,
      sectionsOf(parsed, sections),
    );
    expect(latin1.decode(raw), isNot(contains('ticket.pdf')));
    expect(latin1.decode(raw), isNot(contains('forwarded text')));
    expect(raw.length, lessThan(_mixed.length ~/ 3));
  });

  test('an invitation keeps its calendar part, a receipt its '
      'notification: small text structures, never files', () {
    final invite = message([
      'From: Dana <dana@x.example>',
      'Subject: Invitation: Review',
      'MIME-Version: 1.0',
      'Content-Type: multipart/mixed; boundary="m"',
      '',
      '--m',
      'Content-Type: text/plain; charset=utf-8',
      '',
      'Review on Monday.',
      '--m',
      'Content-Type: text/calendar; charset=utf-8; method=REQUEST',
      '',
      'BEGIN:VCALENDAR',
      'METHOD:REQUEST',
      'BEGIN:VEVENT',
      'UID:review@x.example',
      'DTSTART:20261130T100000Z',
      'SUMMARY:Review',
      'END:VEVENT',
      'END:VCALENDAR',
      '--m',
      'Content-Type: application/ics; name="invite.ics"',
      'Content-Disposition: attachment; filename="invite.ics"',
      '',
      'BEGIN:VCALENDAR',
      'END:VCALENDAR',
      '--m--',
      '',
    ]);
    var parsed = const MimeParser().parse(invite);
    var root = structureOf(parsed.root);
    final sections = [for (final p in TextParts.wanted(root)) p.section];
    expect(sections, ['1', '2']);
    final view = MessageView.fromParts(
      headerOf(invite),
      root,
      sectionsOf(parsed, sections),
    );
    expect(view.invite?.summary, 'Review');
    expect(view.invite?.method, CalendarMethod.request);
    expect(view.attachments, isEmpty);

    final receipt = message([
      'From: Chloe <chloe@x.example>',
      'Subject: Read: Plans',
      'MIME-Version: 1.0',
      'Content-Type: multipart/report; boundary="r"; report-type=$_mdn',
      '',
      '--r',
      'Content-Type: text/plain; charset=utf-8',
      '',
      'Your message was displayed.',
      '--r',
      'Content-Type: message/disposition-notification',
      '',
      'Final-Recipient: rfc822;chloe@x.example',
      'Original-Message-ID: <plans@citusmail.test>',
      'Disposition: manual-action/MDN-sent-manually; displayed',
      '',
      '--r',
      'Content-Type: message/rfc822',
      '',
      'From: Maria <maria@citusmail.test>',
      'Subject: Plans',
      '',
      'The original, never downloaded.',
      '--r--',
      '',
    ]);
    parsed = const MimeParser().parse(receipt);
    root = structureOf(parsed.root);
    final reportSections = [for (final p in TextParts.wanted(root)) p.section];
    expect(reportSections, ['1', '2']);
    final raw = TextParts.assemble(
      headerOf(receipt),
      root,
      sectionsOf(parsed, reportSections),
    );
    final notice = DispositionNotification.fromMessage(
      const MimeParser().parse(raw),
    );
    expect(notice?.originalMessageId, 'plans@citusmail.test');
    expect(latin1.decode(raw), isNot(contains('never downloaded')));
  });

  group('a text part with a file name', () {
    List<String> text(String content, [String disposition = '']) => [
      'Content-Type: text/plain; charset=utf-8; name="body.txt"',
      if (disposition.isNotEmpty) 'Content-Disposition: $disposition',
      '',
      content,
    ];
    const inline = 'inline; filename="body.txt"';
    Uint8List mixed(List<List<String>> parts, {String kind = 'mixed'}) =>
        message([
          'From: Ana <ana@x.example>',
          'Subject: Plans',
          'MIME-Version: 1.0',
          'Content-Type: multipart/$kind; boundary="m"',
          '',
          for (final part in parts) ...['--m', ...part],
          '--m--',
          '',
        ]);
    const unnamed = ['Content-Type: text/plain', '', 'See the notes.'];

    // What is downloaded of [raw], which reads like the whole email.
    List<String> downloaded(Uint8List raw) {
      final parsed = const MimeParser().parse(raw);
      final root = structureOf(parsed.root);
      final sections = [for (final p in TextParts.wanted(root)) p.section];
      final view = MessageView.fromParts(
        headerOf(raw),
        root,
        sectionsOf(parsed, sections),
      );
      expect(
        view.body.plainText.trim(),
        MessageView.parse(raw).body.plainText.trim(),
      );
      return sections;
    }

    test('sent inline before any other text is the body', () {
      expect(downloaded(mixed([text('The body.', inline)])), ['1']);
      expect(
        downloaded(
          message([
            'From: Ana <ana@x.example>',
            'Subject: Plans',
            ...text('The body.', inline),
            '',
          ]),
        ),
        ['1'],
      );
    });

    test('in each of the alternatives is a version of the body', () {
      final raw = mixed([
        text('The body.', inline),
        [
          'Content-Type: text/html; charset=utf-8; name="body.html"',
          'Content-Disposition: inline',
          '',
          '<p>The body.</p>',
        ],
      ], kind: 'alternative');
      expect(downloaded(raw), ['1', '2']);
    });

    test('sent inline after other text is a file', () {
      expect(downloaded(mixed([unnamed, text('A file.', inline)])), ['1']);
      expect(
        downloaded(mixed([text('The body.', inline), text('A file.', inline)])),
        ['1'],
      );
    });

    test('after text too large to download is still a file', () {
      final parsed = const MimeParser().parse(
        mixed([
          ['Content-Type: text/plain', '', 'Long. ' * 20],
          text('A file.', inline),
        ]),
      );
      expect(TextParts.wanted(structureOf(parsed.root), maxBytes: 50), isEmpty);
    });

    test('attached, or not said to be inline, is a file', () {
      const attached = 'attachment; filename="body.txt"';
      expect(downloaded(mixed([text('A file.', attached)])), isEmpty);
      expect(downloaded(mixed([text('A file.')])), isEmpty);
    });
  });

  test('a plain email is its one part', () {
    final latin = Uint8List.fromList(
      latin1.encode(
        [
          'From: Ana <ana@x.example>',
          'Subject: Hi',
          'Content-Type: text/plain; charset=iso-8859-1; format=flowed',
          'Content-Transfer-Encoding: 8bit',
          '',
          'Grüße',
          '',
        ].join('\r\n'),
      ),
    );
    final parsed = const MimeParser().parse(latin);
    final root = structureOf(parsed.root);
    expect([for (final p in TextParts.wanted(root)) p.section], ['1']);
    final view = MessageView.fromParts(
      headerOf(latin),
      root,
      sectionsOf(parsed, ['1']),
    );
    expect(view.body.plainText.trim(), 'Grüße');
  });

  test('the boundary cannot be listed in a part beforehand', () {
    final listed = [for (var i = 0; i < 100; i++) '=_citusmail_text_${i}_1']
        .join('\r\n');
    final raw = message([
      'From: Ana <ana@x.example>',
      'MIME-Version: 1.0',
      'Content-Type: multipart/mixed; boundary="m"',
      '',
      '--m',
      'Content-Type: text/plain',
      '',
      listed,
      '--m--',
      '',
    ]);
    final parsed = const MimeParser().parse(raw);
    final root = structureOf(parsed.root);
    String boundary() {
      final assembled = TextParts.assemble(
        headerOf(raw),
        root,
        sectionsOf(parsed, ['1']),
      );
      expect(
        const MimeParser().parse(assembled).plainText?.trim(),
        listed.replaceAll('\r\n', '\n'),
      );
      return RegExp('boundary="([^"]+)"')
          .allMatches(latin1.decode(assembled))
          .single
          .group(1)!;
    }

    expect(boundary(), isNot(boundary()));
  });

  test('a damaged header line is left out with its folded lines', () {
    final raw = message([
      'From: Ana <ana@x.example>',
      'Content-Type: text/plain',
      'X broken line',
      ' folded on',
      'broken name: value',
      'Subject: Plans',
      '',
      'See you.',
    ]);
    final parsed = const MimeParser().parse(raw);
    final assembled = TextParts.assemble(
      headerOf(raw),
      structureOf(parsed.root),
      {'1': latin1.encode('See you.')},
    );
    expect(latin1.decode(assembled), isNot(contains('broken')));
    expect(latin1.decode(assembled), isNot(contains('folded on')));
    final view = MessageView.parse(assembled);
    expect(view.body.plainText.trim(), 'See you.');
    expect(view.message.subject, 'Plans');
  });

  test('a text part too large is left out; no text at all reads as empty', () {
    final parsed = const MimeParser().parse(_mixed);
    final root = structureOf(parsed.root);
    expect(TextParts.wanted(root, maxBytes: 10), isEmpty);
    final view = MessageView.fromParts(headerOf(_mixed), root, const {});
    expect(view.body.plainText.trim(), isEmpty);
    expect(view.message.subject, 'Café plans');
  });
}
