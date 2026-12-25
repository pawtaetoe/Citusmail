// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import '../app/app.dart' show appName;
import 'notice_previews.dart';

/// How the system shows several notifications of one app.
enum NoticeLayout {
  /// Android: one notification per message, bundled under a summary per
  /// account.
  grouped,

  /// Linux and Windows: separate notifications, so only the newest few
  /// and one "and N more".
  separate,
}

/// What one new-mail notification shows: worked out here, posted by
/// MailNotifier.
final class MailNotice {
  const MailNotice({
    required this.id,
    required this.title,
    required this.body,
    this.preview,
    this.messageId,
    this.code,
    this.lines = const [],
    this.more,
    this.receivedAt,
    this.isSummary = false,
  });

  /// The system's notification id (replaces an earlier one with the same).
  final int id;
  final String title;

  /// One line: the subject, or for a summary the senders.
  final String body;

  /// A short preview of the text, when previews are on.
  final String? preview;

  /// The message a tap opens.
  final MessageId? messageId;

  /// A verification code: the notification gets a Copy code button.
  final String? code;

  /// A summary's lines, "Sender — Subject", newest first.
  final List<String> lines;

  /// A summary's note on what its lines leave out ("and 3 more").
  final String? more;

  final DateTime? receivedAt;
  final bool isSummary;

  /// [body] with the [preview] under it.
  String get text => preview == null ? body : '$body\n$preview';

  /// What a tap hands back (see [MailNotices.messageIdOf]).
  String? get payload =>
      messageId == null ? null : 'message:${messageId!.value}';

  /// The Copy code button's action id, when there is a [code].
  String? get copyActionId => code == null || messageId == null
      ? null
      : CopyCodeAction.actionId(messageId!, code!);
}

/// Works out the notifications for new mail of one account.
abstract final class MailNotices {
  /// Separate notifications shown at most ([NoticeLayout.separate]); the
  /// rest are counted in one more.
  static const separateLimit = 5;

  /// Lines in a summary ([NoticeLayout.grouped]).
  static const summaryLines = 6;

  /// Characters of preview at most (about two lines).
  static const previewLength = 140;

  /// The same on Android, where swiping down shows about ten lines.
  static const expandedPreviewLength = 450;

  /// The notifications for [mail], in the order to post them (oldest
  /// first, so the newest ends up on top; a summary last).
  ///
  /// With [hideContent] (the app lock is on) only that there is new mail:
  /// no sender, subject, preview or code. Without [previews], sender and
  /// subject only: a code is not shown, but keeps its Copy code button.
  /// [texts]: the emails' own text, used before the server's preview.
  static List<MailNotice> build(
    Account account,
    NewMail mail, {
    required NoticeLayout layout,
    bool hideContent = false,
    bool previews = true,
    Map<MessageId, String> texts = const {},
  }) {
    final screened = mail.messages.where(quiet).length;
    if (screened > 0) {
      mail = NewMail(mail.accountId, [
        for (final m in mail.messages)
          if (!quiet(m)) m,
      ], total: mail.total - screened);
    }
    if (mail.isEmpty) return const [];
    if (hideContent) return [locked(account.id, mail.total)];
    final messages = mail.messages;
    MailNotice notice(StoredMessage m) =>
        _notice(m, previews: previews, text: texts[m.id], layout: layout);
    switch (layout) {
      case NoticeLayout.grouped:
        return [
          for (final m in messages) notice(m),
          if (messages.length > 1 || mail.total > messages.length)
            summary(account, mail, previews: previews),
        ];
      case NoticeLayout.separate:
        final shown = messages.length > separateLimit
            ? messages.sublist(messages.length - separateLimit)
            : messages;
        final rest = mail.total - shown.length;
        final restSenders = _senders(
          messages.sublist(0, messages.length - shown.length).reversed,
        );
        return [
          for (final m in shown) notice(m),
          if (rest > 0)
            MailNotice(
              id: summaryId(account.id),
              title: 'And $rest more new ${rest == 1 ? 'email' : 'emails'}',
              body: restSenders.isEmpty
                  ? account.email
                  : '${_joinSenders(restSenders)} · ${account.email}',
              isSummary: true,
            ),
        ];
    }
  }

  /// Mail waiting in the Screener, and snoozed mail, never notifies
  /// (NewMailTracker already leaves it out; [build] keeps it so for any
  /// other caller).
  static bool quiet(StoredMessage m) =>
      m.section == SmartSection.screener || m.section == SmartSection.snoozed;

  /// With the app lock on: only that [total] new emails came.
  static MailNotice locked(AccountId accountId, int total) => MailNotice(
    id: summaryId(accountId),
    title: total == 1 ? 'New mail' : '$total new emails',
    body: 'Unlock $appName to read ${total == 1 ? 'it' : 'them'}.',
    isSummary: true,
  );

  /// The notification for [m], back from snooze: "Back from snooze:
  /// sender" over its subject (and a preview, when previews are on). With
  /// [hideContent] (the app lock is on), only that a snoozed email is back.
  static MailNotice backFromSnooze(
    StoredMessage m, {
    required NoticeLayout layout,
    bool hideContent = false,
    bool previews = true,
    String? text,
  }) {
    if (hideContent) {
      return MailNotice(
        id: idFor(m.id),
        title: 'A snoozed email is back',
        body: 'Unlock $appName to read it.',
      );
    }
    return MailNotice(
      id: idFor(m.id),
      title: 'Back from snooze: ${senderName(m)}',
      body: _subjectOf(m, previews: previews),
      preview: previews ? _preview(text ?? m.snippet, layout) : null,
      messageId: m.id,
      receivedAt: m.listedAt,
    );
  }

  static MailNotice _notice(
    StoredMessage m, {
    required bool previews,
    required NoticeLayout layout,
    String? text,
  }) {
    final sender = senderName(m);
    final subject = m.subject?.trim();
    final code = m.shownCode;
    return MailNotice(
      id: idFor(m.id),
      title: code == null
          ? sender
          : previews
          ? 'Code $code from $sender'
          : 'Code from $sender',
      body: subject == null || subject.isEmpty
          ? '(no subject)'
          : previews || code == null
          ? subject
          : hideCode(subject, code),
      preview: previews ? _preview(text ?? m.snippet, layout) : null,
      messageId: m.id,
      code: code,
      receivedAt: m.receivedAt,
    );
  }

  /// An account's summary ([NoticeLayout.grouped]): the newest senders
  /// and subjects of [mail].
  static MailNotice summary(
    Account account,
    NewMail mail, {
    required bool previews,
  }) {
    final newest = mail.messages.reversed.toList();
    final lines = [
      for (final m in newest.take(summaryLines))
        '${senderName(m)} — ${_subjectOf(m, previews: previews)}',
    ];
    final more = mail.total - lines.length;
    return MailNotice(
      id: summaryId(account.id),
      title: mail.total == 1 ? '1 new email' : '${mail.total} new emails',
      body: _joinSenders(_senders(newest)),
      lines: lines,
      more: more > 0 ? 'and $more more' : null,
      isSummary: true,
    );
  }

  /// The sender's name, or address.
  static String senderName(StoredMessage m) {
    final from = m.from;
    final name = from?.displayName?.trim();
    if (name != null && name.isNotEmpty) return name;
    return from?.address ?? 'Unknown sender';
  }

  /// The code instead of the subject, with [previews] on.
  static String _subjectOf(StoredMessage m, {required bool previews}) {
    final code = m.shownCode;
    if (code != null && previews) return 'Code $code';
    final subject = m.subject?.trim();
    if (subject == null || subject.isEmpty) return '(no subject)';
    return code == null ? subject : hideCode(subject, code);
  }

  /// [text] with [code] (also written `482 913` or `482-913`) left out,
  /// for notifications without previews.
  static String hideCode(String text, String code) {
    final pattern = RegExp(
      [for (final c in code.split('')) RegExp.escape(c)].join('[ -]?'),
    );
    return text.replaceAll(pattern, '••••');
  }

  /// Distinct sender names, in the given order.
  static List<String> _senders(Iterable<StoredMessage> messages) =>
      {for (final m in messages) senderName(m)}.toList();

  /// "Alice, Bob, Carol, …"
  static String _joinSenders(List<String> senders) => senders.length <= 3
      ? senders.join(', ')
      : '${senders.take(3).join(', ')}, …';

  static String? _preview(String? source, NoticeLayout layout) {
    final text = NoticePreviews.clean(source ?? '');
    if (text.isEmpty) return null;
    final length = switch (layout) {
      NoticeLayout.grouped => expandedPreviewLength,
      NoticeLayout.separate => previewLength,
    };
    if (text.length <= length) return text;
    final cut = text.substring(0, length);
    final space = cut.lastIndexOf(' ');
    return '${(space > length * 0.6 ? cut.substring(0, space) : cut).trimRight()}…';
  }

  /// A message's notification id: below the reminders' range
  /// (0x20000000 and up) and the summaries' (0x40000000 and up).
  static int idFor(MessageId messageId) => messageId.value & 0x1FFFFFFF;

  /// The summary (or "and N more", or locked) notification of an account.
  static int summaryId(AccountId accountId) =>
      0x40000000 | (accountId.value & 0xFFFFFF);

  /// The message id in a tapped notification's payload.
  static MessageId? messageIdOf(String? payload) {
    final match = _messagePayload.firstMatch(payload ?? '');
    return match == null ? null : MessageId(int.parse(match[1]!));
  }

  /// A payload comes back from the system: only plain digits are read.
  static final _messagePayload = RegExp(r'^message:([0-9]{1,15})$');
}

/// The Copy code button: copies the code without opening the app, and
/// changes nothing in the mail (nothing is marked read).
///
/// The code travels in the button's action id (`copy:<message id>:<code>`),
/// so the button works without opening the encrypted database (on Android
/// it runs in a short background engine). Windows hands the id back as the
/// payload too.
abstract final class CopyCodeAction {
  static const label = 'Copy code';

  static String actionId(MessageId messageId, String code) =>
      'copy:${messageId.value}:$code';

  /// The message and code of a Copy code button, or null for anything else.
  static ({MessageId messageId, String code})? parse(String? id) {
    final match = _action.firstMatch(id ?? '');
    if (match == null) return null;
    return (messageId: MessageId(int.parse(match[1]!)), code: match[2]!);
  }

  /// An action id comes back from the system: plain digits, then a short
  /// code of printable characters (nothing else reaches the clipboard).
  static final _action = RegExp(r'^copy:([0-9]{1,15}):([\x20-\x7E]{1,64})$');

  /// Handles a notification response if it is a Copy code button: copies
  /// the code with [copy] and removes that message's notification with
  /// [dismiss] (Android already removed it). Returns whether it was one.
  static Future<bool> handle(
    String? actionId,
    String? payload, {
    required Future<void> Function(String code) copy,
    Future<void> Function(int notificationId)? dismiss,
  }) async {
    final action = parse(actionId) ?? parse(payload);
    if (action == null) return false;
    await copy(action.code);
    await dismiss?.call(MailNotices.idFor(action.messageId));
    return true;
  }
}
