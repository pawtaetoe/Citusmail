// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_trust/mail_trust.dart';
import 'package:mail_unsubscribe/mail_unsubscribe.dart';
import 'package:mail_view/mail_view.dart';

/// What the reading pane shows.
sealed class ReaderState {
  const ReaderState();

  StoredMessage? get message => null;
}

final class ReaderEmpty extends ReaderState {
  const ReaderEmpty();
}

final class ReaderLoading extends ReaderState {
  const ReaderLoading(this.message);

  @override
  final StoredMessage message;
}

final class ReaderReady extends ReaderState {
  const ReaderReady(
    this.message,
    this.view, {
    required this.to,
    required this.cc,
    required this.trust,
    required this.unsubscribe,
    this.unsubscribed,
    this.imagesShown = false,
    this.textOnly = false,
    this.files = const [],
    this.readBefore = false,
    this.ownMail = false,
  });

  @override
  final StoredMessage message;
  final MessageView view;

  /// What the message checks found (phishing signs, risky files).
  final TrustReport trust;

  /// How to unsubscribe from the message's list, if it has one.
  final UnsubscribePlan unsubscribe;

  /// When the user unsubscribed from this list, if they did.
  final Unsubscription? unsubscribed;

  /// Whether the message's remote images may load (the user asked, for
  /// this message or for this verified sender).
  final bool imagesShown;

  /// Only the text of the message is on the device ("Available
  /// offline"): its attachments are [files], listed from the server's
  /// structure, and download with the whole message when it is opened
  /// online.
  final bool textOnly;

  // Already read when opened: the provenance panel folds.
  final bool readBefore;

  // In Sent or Drafts, so never checked. Not judged by the address:
  // that can be forged.
  final bool ownMail;

  /// With [textOnly], the message's attachments (names, types, sizes).
  final List<FilePart> files;

  /// Whether images may be loaded at all: never for mail that looks like
  /// a scam.
  bool get imagesAllowed => trust.level != TrustLevel.danger;

  // Verified, and the address shown is at the domain that was checked.
  bool get senderVerified {
    final shown = Domains.normalize(message.from?.domain ?? '');
    final checked = Domains.normalize(
      view.message.from.firstOrNull?.domain ?? '',
    );
    return trust.verified && shown != null && shown == checked;
  }

  ReaderReady copyWith({
    StoredMessage? message,
    Unsubscription? unsubscribed,
    bool? imagesShown,
    bool? readBefore,
  }) => ReaderReady(
    message ?? this.message,
    view,
    to: to,
    cc: cc,
    trust: trust,
    unsubscribe: unsubscribe,
    unsubscribed: unsubscribed ?? this.unsubscribed,
    imagesShown: imagesShown ?? this.imagesShown,
    textOnly: textOnly,
    files: files,
    readBefore: readBefore ?? this.readBefore,
    ownMail: ownMail,
  );
  final List<MailAddress> to;
  final List<MailAddress> cc;
}

final class ReaderFailed extends ReaderState {
  const ReaderFailed(this.message, this.reason, {this.refused});

  @override
  final StoredMessage message;
  final String reason;

  /// The account, when its server refused the login: that is fixed, not
  /// retried.
  final Account? refused;
}
