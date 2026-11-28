// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// Writes the made-up mail [MailModel] is trained and evaluated on as
/// JSON lines, for the embedding evaluation (tool/embeddings/): each
/// email's fields, its label, its hashed features and, for the held-out
/// mail, today's model's prediction. Nobody's real mail: the training
/// mail is the synthetic generator's, the held-out mail is the test
/// fixtures, the classifier evaluation sample, the held-out set and the
/// multilingual held-out set.
///
/// Run from packages/mail_sort:
///   dart run tool/export_mail_samples.dart OUT.jsonl
library;

import 'dart:convert';
import 'dart:io';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_sort/mail_sort.dart';

import '../test/mail_model_heldout.dart';
import '../test/mail_model_multilingual_heldout.dart';
import '../test/mail_types_eval_test.dart' as eval;
import 'mail_model/synthetic_mail.dart';

final _tags = RegExp(r'<[^>]*>');
final _space = RegExp(r'[ \t]+');

const _fixtureKinds = {
  'notifications/delivery.eml': MailKind.delivery,
  'notifications/password-reset.eml': MailKind.account,
};
const _evalAppointments = {'hello@snipstudio.com', 'appointments@movewell.com'};

/// The class of a held-out email, as far as its label tells: none for
/// anything not a kind (promotions are among them), a booking by type.
String _classOf(MailKind? kind, BookingType? type) {
  if (kind == null) return 'none';
  if (kind == MailKind.booking) return type?.name ?? 'booking';
  return kind.name;
}

Map<String, Object?> _row(
  String split,
  String source,
  String label,
  MailSample s, {
  MailKind? kind,
  BookingType? type,
  String template = '',
  String? lang,
}) {
  final f = MailModelFeatures.of(s);
  final p = MailModel.standard.classify(s);
  return {
    'split': split,
    'source': source,
    'label': label,
    'kind': kind?.name,
    'type': type?.name,
    'template': template,
    'lang': lang,
    'address': s.address,
    'domain': s.domain,
    'sender_name': s.senderName,
    'subject': s.subject,
    'text': s.text,
    'bulk': s.bulk,
    'embed_text': [s.senderName ?? '', s.subject, s.text].join('\n'),
    'buckets': f.buckets,
    'values': f.values,
    'model': [for (final c in MailClass.values) p[c]],
  };
}

void main(List<String> args) {
  final out = File(args.single).openWrite();
  var n = 0;
  void write(Map<String, Object?> row) {
    out.writeln(jsonEncode(row));
    n++;
  }

  for (final m in syntheticMail()) {
    write(
      _row(
        'train',
        'synthetic',
        m.label.name,
        m.sample,
        kind: m.label.kind,
        type: m.label.booking,
        template: m.template,
      ),
    );
  }
  final dir = Directory('../../test-data/mail');
  final files =
      dir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.eml'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  for (final file in files) {
    final name = file.path.substring(dir.path.length + 1);
    final m = const MimeParser().parse(file.readAsBytesSync());
    final from = m.from.firstOrNull;
    if (from == null) continue;
    final text =
        m.textBody?.decodeText().text ??
        (m.htmlBody?.decodeText().text ?? '')
            .replaceAll(_tags, ' ')
            .replaceAll(_space, ' ');
    final kind = _fixtureKinds[name];
    final address = from.address.toLowerCase();
    final l = Labelled(
      kind,
      address,
      from.displayName ?? '',
      m.subject ?? '',
      text,
      bulk:
          m.headers.value('list-id') != null ||
          m.headers.value('list-unsubscribe') != null,
    );
    write(_row('eval', 'fixture', _classOf(kind, null), l.sample, kind: kind));
  }
  for (final m in eval.evaluationSample) {
    final kind = _evalAppointments.contains(m.sample.address)
        ? MailKind.appointment
        : m.kind;
    write(_row('eval', 'eval', _classOf(kind, null), m.sample, kind: kind));
  }
  for (final m in heldOut) {
    write(
      _row(
        'eval',
        'held-out',
        _classOf(m.kind, m.type),
        m.sample,
        kind: m.kind,
        type: m.type,
      ),
    );
  }
  for (final MapEntry(key: lang, value: mail) in multilingualHeldOut.entries) {
    for (final m in mail) {
      write(
        _row(
          'eval',
          'multilingual',
          _classOf(m.kind, m.type),
          m.sample,
          kind: m.kind,
          type: m.type,
          lang: lang,
        ),
      );
    }
  }
  out.close();
  stdout.writeln('wrote $n emails to ${args.single}');
}
