// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_view/mail_view.dart';

import 'draft.dart';

/// Starts replies and forwards from a message the user is reading.
final class ReplyBuilder {
  ReplyBuilder(this._store);

  final MailStore _store;

  /// Quotes longer than this are cut.
  static const maxQuoteLength = 100000;

  /// The longest References header kept (oldest ids are dropped).
  static const maxReferences = 20;

  /// Reply to the sender (or the Reply-To address).
  Draft reply(StoredMessage message, MessageView view) =>
      _reply(message, view, all: false);

  /// Reply to the sender and everyone else on the message, except the
  /// address the reply is sent from.
  Draft replyAll(StoredMessage message, MessageView view) =>
      _reply(message, view, all: true);

  /// Whether [replyAll] writes to more people than [reply].
  bool hasOthers(StoredMessage message) {
    final one = _recipients(message, all: false);
    final all = _recipients(message, all: true);
    return all.to.length + all.cc.length > one.to.length;
  }

  /// Forward with the original's attachments, and the pictures its text
  /// showed (a pasted screenshot), but not logos: the forward is plain
  /// text, so they would be lost.
  Draft forward(StoredMessage message, MessageView view) {
    final header = StringBuffer('---------- Forwarded message ----------\n');
    if (message.from case final from?) {
      header.writeln('From: ${_display(from)}');
    }
    header.writeln('Date: ${_date(message.sentAt ?? message.receivedAt)}');
    header.writeln('Subject: ${message.subject ?? ''}');
    final to = _store.messages.addresses(message.id, 'to');
    if (to.isNotEmpty) header.writeln('To: ${to.map(_display).join(', ')}');
    final cc = _store.messages.addresses(message.id, 'cc');
    if (cc.isNotEmpty) header.writeln('Cc: ${cc.map(_display).join(', ')}');
    return Draft(
      accountId: message.accountId,
      subject: forwardSubject(message.subject),
      quote: '$header\n${_text(view)}',
      attachments: [
        for (final a in [
          ...view.attachments,
          for (final image in view.shownImages)
            if (!FilePart.fromView(image).isLayoutImage) image,
        ])
          DraftAttachment(
            fileName: a.fileName,
            mimeType: a.mimeType,
            bytes: a.bytes(),
          ),
      ],
    );
  }

  /// Forward the original whole, as an attached email ([raw], exactly as
  /// stored), with an empty text to write in.
  Draft forwardAsAttachment(StoredMessage message, Uint8List raw) => Draft(
    accountId: message.accountId,
    subject: forwardSubject(message.subject),
    attachments: [
      DraftAttachment(
        fileName: emlName(message.subject),
        mimeType: 'message/rfc822',
        bytes: raw,
      ),
    ],
  );

  /// A safe file name for a message saved or attached as an .eml file.
  static String emlName(String? subject) {
    final name = SafeFileName.from(subject, fallback: 'message');
    return name.toLowerCase().endsWith('.eml') ? name : '$name.eml';
  }

  ({List<MailAddress> to, List<MailAddress> cc}) _recipients(
    StoredMessage message, {
    required bool all,
  }) {
    // Only the address this reply is sent from counts as the user's: mail
    // from another of the user's own accounts is answered like anyone's.
    final own = _store.accounts.byId(message.accountId)?.email.toLowerCase();
    bool isOwn(MailAddress a) => a.address.toLowerCase() == own;

    final replyTo = _store.messages.addresses(message.id, 'reply_to');
    final sender = switch (message.from) {
      final from? => [from],
      null => _store.messages.addresses(message.id, 'from'),
    };
    final target = replyTo.isNotEmpty ? replyTo : sender;
    final seen = <String>{};
    List<MailAddress> unique(Iterable<MailAddress> list) => [
      for (final a in list)
        if (!isOwn(a) && seen.add(a.address.toLowerCase())) a,
    ];

    var to = unique(target);
    var cc = const <MailAddress>[];
    if (all) {
      to = [...to, ...unique(_store.messages.addresses(message.id, 'to'))];
      cc = unique(_store.messages.addresses(message.id, 'cc'));
    }
    // Replying to one's own sent message: reply to its recipients instead.
    if (to.isEmpty) to = unique(_store.messages.addresses(message.id, 'to'));
    return (to: to, cc: cc);
  }

  Draft _reply(StoredMessage message, MessageView view, {required bool all}) {
    final (:to, :cc) = _recipients(message, all: all);
    final messageId = message.messageId;
    // Without References, the parent's In-Reply-To names the message
    // before it (RFC 5322 3.6.4).
    final references = [
      if (message.references.isEmpty)
        ?message.inReplyTo
      else
        ...message.references,
      if (messageId != null && !message.references.contains(messageId))
        messageId,
    ];
    final from = message.from;
    final intro =
        'On ${_date(message.sentAt ?? message.receivedAt)}, ${from == null ? 'someone' : _display(from)} wrote:';
    return Draft(
      accountId: message.accountId,
      to: to,
      cc: cc,
      subject: replySubject(message.subject),
      quote: '$intro\n${_quote(_text(view))}',
      inReplyTo: messageId,
      references: references.length > maxReferences
          ? references.sublist(references.length - maxReferences)
          : references,
      answeredMessageId: message.id,
    );
  }

  /// The original's text for quoting: its plain-text version exactly as
  /// written when there is one, else the text of the (safe) HTML view.
  static String _text(MessageView view) {
    final text = (view.message.plainText ?? view.body.plainText).trimRight();
    return text.length > maxQuoteLength ? cutText(text, maxQuoteLength) : text;
  }

  static String _quote(String text) =>
      text.split('\n').map((line) => line.isEmpty ? '>' : '> $line').join('\n');

  /// The subject of a reply: `Re: ` once, whatever reply prefixes the
  /// original had (`RE:`, `AW:`, `SV: Re:` from other clients and
  /// languages), never `Re: Re: AW:`.
  static String replySubject(String? subject) =>
      'Re: ${_strip(subject?.trim() ?? '', _replyPrefixes)}';

  /// The subject of a forward: `Fwd: ` once, whatever forward prefixes
  /// the original had (`Fw:`, `FW:`, `WG:`, `TR:`), never `Fwd: Fw:`.
  /// A reply prefix after them stays (`Fwd: Re: Plans`).
  static String forwardSubject(String? subject) =>
      'Fwd: ${_strip(subject?.trim() ?? '', _forwardPrefixes)}';

  // A prefix, in any letter case, maybe counted (`Re[2]:`, `Re(2):`), with
  // the colon maybe after a space (French) or full width; repeated.
  static RegExp _prefixes(String words) => RegExp(
    '^(?:(?:$words)\\s*(?:\\[\\d+\\]|\\(\\d+\\))?\\s*[:\uFF1A]\\s*)+',
    caseSensitive: false,
  );

  /// Re (English, and many others), AW (German), SV (Swedish, Danish,
  /// Norwegian), Antw (Dutch), VS (Finnish), RES (Portuguese).
  static final _replyPrefixes = _prefixes('re|aw|sv|antw|vs|res');

  /// Fwd and Fw (English), WG (German), TR (French), RV (Spanish), VB
  /// (Swedish), VL (Finnish), Doorst (Dutch).
  static final _forwardPrefixes = _prefixes('fwd|fw|wg|tr|rv|vb|vl|doorst');

  static String _strip(String subject, RegExp prefixes) =>
      subject.replaceFirst(prefixes, '');

  static String _display(MailAddress a) => a.named(a.displayName?.trim());

  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  /// `Tue, 20 Oct 2026 at 09:01`, in local time.
  static String _date(DateTime when) {
    final d = when.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${_weekdays[d.weekday - 1]}, ${d.day} ${_months[d.month - 1]} ${d.year} '
        'at ${two(d.hour)}:${two(d.minute)}';
  }
}
